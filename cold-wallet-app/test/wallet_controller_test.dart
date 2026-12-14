import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/app.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/fault_injecting_storage.dart';
import 'fakes/wallet_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FaultInjectingStorage storage;
  late FakeColdKeys keys;
  final vault = VaultService();

  setUp(() {
    storage = FaultInjectingStorage();
    FlutterSecureStoragePlatform.instance = storage;
    keys = FakeColdKeys();
  });

  Future<(ProviderContainer, WalletController)> boot({bool legacyPromptsOnCheck = false}) async {
    final container = ProviderContainer(
      overrides: [
        coldKeyServiceProvider.overrideWithValue(keys),
        legacyStorePromptsOnCheckProvider.overrideWithValue(legacyPromptsOnCheck),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(walletControllerProvider.notifier);
    await awaitInit(container);
    return (container, controller);
  }

  group('startup & sealing', () {
    test('empty device starts in needsSetup', () async {
      final (container, _) = await boot();
      expect(container.read(walletControllerProvider).status, WalletStatus.needsSetup);
    });

    test('createWallet seals phrase, verifies one read-back, and unlocks', () async {
      final (container, controller) = await boot();

      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);

      expect(container.read(walletControllerProvider).status, WalletStatus.unlocked);
      expect(keys.sealed, testMnemonic);
      expect(keys.prompted, hasLength(1));
      expect(container.read(accountsProvider), hasLength(1));
      expect(container.read(addressesProvider), hasLength(1));

      final (reloaded, _) = await boot();
      expect(reloaded.read(walletControllerProvider).status, WalletStatus.unlocked);
      expect(reloaded.read(accountsProvider).single.label, 'Main key');
    });

    test('cancelled read-back during createWallet deletes sealed phrase and keeps needsSetup', () async {
      final (container, controller) = await boot();
      keys.onPrompt = (_) async => keys.refuseNext = SealedKeyFailure.cancelled;

      await expectLater(
        controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts),
        throwsA(isA<VaultAccessCancelled>()),
      );

      expect(keys.sealed, isNull);
      expect(keys.deletes, 1);
      expect(container.read(walletControllerProvider).status, WalletStatus.needsSetup);
    });

    test('orphan sealed phrase without held accounts is cleaned up at startup', () async {
      keys.sealed = testMnemonic;
      final (container, _) = await boot();

      expect(keys.sealed, isNull);
      expect(keys.deletes, 1);
      expect(container.read(walletControllerProvider).status, WalletStatus.needsSetup);
    });

    test('missing sealed phrase with held accounts starts in keyLost and can be restored', () async {
      final (_, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);

      // Simulate OS wiping the sealed item when screen lock is disabled.
      keys.sealed = null;

      final (reloaded, restored) = await boot();
      expect(reloaded.read(walletControllerProvider).status, WalletStatus.keyLost);
      expect(reloaded.read(accountsProvider), hasLength(1));

      // Wrong recovery phrase is refused.
      await expectLater(restored.checkPhrase(otherMnemonic, testAccounts), throwsA(isA<KeyRefused>()));

      // Correct recovery phrase restores the wallet.
      await restored.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      expect(reloaded.read(walletControllerProvider).status, WalletStatus.unlocked);
      expect(keys.sealed, testMnemonic);
    });
  });

  group('signing, reveal, and accounts', () {
    test('signExtrinsic and signNear prompt each time and track promptInProgress', () async {
      final (container, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      final address = container.read(addressesProvider).keys.single;
      keys.prompted.clear();

      final gate = Completer<void>();
      keys.onPrompt = (_) => gate.future;

      final pending = controller.signExtrinsic(address, Uint8List.fromList([1, 2, 3]), specVersion: 1);
      await Future<void>.delayed(Duration.zero);
      expect(controller.promptInProgress, isTrue);

      gate.complete();
      final sig = await pending;
      expect(sig, isNotEmpty);
      expect(controller.promptInProgress, isFalse);
      expect(keys.prompted, hasLength(1));

      keys.onPrompt = null;
      await controller.signNear(address, NearPayloadKind.transaction, [4, 5, 6]);
      expect(keys.prompted, hasLength(2));
    });

    test('a NEAR signature is asked for by what it signs, and the kind reaches the key', () async {
      final (container, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      final address = container.read(addressesProvider).keys.single;

      await controller.signNear(address, NearPayloadKind.transaction, [1]);
      expect(keys.prompted.last, 'Sign this transaction');
      await controller.signNear(address, NearPayloadKind.delegateAction, [2]);
      expect(keys.prompted.last, 'Sign this delegate action');
      await controller.signNear(address, NearPayloadKind.message, [3]);
      expect(keys.prompted.last, 'Sign this message');

      expect(keys.nearSigned, [NearPayloadKind.transaction, NearPayloadKind.delegateAction, NearPayloadKind.message]);
    });

    test('signing with missing sealed key transitions state to keyLost', () async {
      final (container, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      final address = container.read(addressesProvider).keys.single;
      keys.sealed = null;

      await expectLater(
        controller.signExtrinsic(address, Uint8List.fromList([1]), specVersion: 1),
        throwsA(isA<KeyRefused>()),
      );
      expect(container.read(walletControllerProvider).status, WalletStatus.keyLost);
    });

    test('revealPhrase returns phrase on success and null when cancelled', () async {
      final (_, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);

      expect(await controller.revealPhrase(), testMnemonic);

      keys.refuseNext = SealedKeyFailure.cancelled;
      expect(await controller.revealPhrase(), isNull);
    });

    test('addAccount prompts once; rename and remove do not prompt', () async {
      final (container, controller) = await boot();
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      keys.prompted.clear();

      final second = ColdAccount(label: 'Savings', index: 1, scheme: DilithiumScheme.mlDsa87);
      await controller.addAccount(second);
      expect(keys.prompted, hasLength(1));
      expect(container.read(accountsProvider).map((a) => a.label), ['Main key', 'Savings']);

      await controller.renameAccount(second, 'Vault');
      expect(keys.prompted, hasLength(1));
      expect(container.read(accountsProvider).map((a) => a.label), ['Main key', 'Vault']);

      await controller.removeAccount(second);
      expect(keys.prompted, hasLength(1));
      expect(container.read(accountsProvider).map((a) => a.label), ['Main key']);

      expect(() => controller.removeAccount(testAccounts.first), throwsStateError);
    });

    test('wipe removes sealed phrase, held accounts, and any legacy vault', () async {
      await vault.createVault(mnemonic: testMnemonic, password: 'alpha', accounts: testAccounts);
      final (container, controller) = await boot();

      await controller.wipe();

      expect(container.read(walletControllerProvider).status, WalletStatus.needsSetup);
      expect(keys.sealed, isNull);
      expect(await vault.hasWallet(), isFalse);
    });
  });

  group('legacy vault migration', () {
    test('password vault migrates cleanly and discards old vault only after verification', () async {
      await vault.createVault(mnemonic: testMnemonic, password: 'alpha', accounts: testAccounts);
      final (container, controller) = await boot();

      expect(container.read(walletControllerProvider).status, WalletStatus.needsMigration);
      expect(container.read(walletControllerProvider).legacyHasDeviceKey, isFalse);

      // Wrong password returns false and leaves legacy vault intact.
      expect(await controller.migrateLegacy('wrong'), isFalse);
      expect(await vault.hasWallet(), isTrue);

      // Cancelled read-back during sealing keeps legacy vault intact.
      keys.onPrompt = (_) async => keys.refuseNext = SealedKeyFailure.cancelled;
      await expectLater(controller.migrateLegacy('alpha'), throwsA(isA<VaultAccessCancelled>()));
      expect(await vault.hasWallet(), isTrue);
      expect(keys.sealed, isNull);

      // Successful migration unlocks and deletes the old vault.
      keys.onPrompt = null;
      expect(await controller.migrateLegacy('alpha'), isTrue);
      expect(container.read(walletControllerProvider).status, WalletStatus.unlocked);
      expect(keys.sealed, testMnemonic);
      expect(await vault.hasWallet(), isFalse);
    });

    test('device-key vault migrates without password; invalidated device key falls back to password', () async {
      await vault.createVault(mnemonic: testMnemonic, password: 'alpha', accounts: testAccounts);
      final unlocked = await vault.unlockWithPassword('alpha');
      await vault.storeBiometricKey(unlocked.keyBytes, protected: true);

      // Simulate Android KeyPermanentlyInvalidatedException when reading legacy key.
      storage.failReadsOf = protectedKeyEntry;
      storage.failReadsWith = keyInvalidated;

      final (container, controller) = await boot(legacyPromptsOnCheck: true);
      expect(container.read(walletControllerProvider).status, WalletStatus.needsMigration);
      expect(container.read(walletControllerProvider).legacyHasDeviceKey, isTrue);

      expect(await controller.migrateLegacy(''), isFalse);
      expect(container.read(walletControllerProvider).legacyHasDeviceKey, isFalse);

      // Now password migration completes it.
      expect(await controller.migrateLegacy('alpha'), isTrue);
      expect(container.read(walletControllerProvider).status, WalletStatus.unlocked);
      expect(await vault.hasWallet(), isFalse);
    });

    test('startup survives protected-key check error and falls back to password migration', () async {
      await vault.createVault(mnemonic: testMnemonic, password: 'alpha', accounts: testAccounts);
      storage.unavailableKey = protectedKeyEntry;
      storage.unavailableWith = noDeviceLock;

      final (container, _) = await boot(legacyPromptsOnCheck: false);
      expect(container.read(walletControllerProvider).status, WalletStatus.needsMigration);
      expect(container.read(walletControllerProvider).legacyHasDeviceKey, isFalse);
    });
  });

  group('lifecycle interaction with biometric prompt', () {
    testWidgets('paused -> resumed during an active prompt does not invalidate sealAvailableProvider', (tester) async {
      var availabilityChecks = 0;
      keys.onAvailable = () async {
        availabilityChecks++;
        return true;
      };

      final container = ProviderContainer(
        overrides: [coldKeyServiceProvider.overrideWithValue(keys), isOnlineProvider.overrideWith((ref) => false)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ColdWalletApp()));
      await tester.pumpAndSettle();

      // Prime sealAvailableProvider.
      final sub = container.listen(sealAvailableProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(sealAvailableProvider.future);
      expect(availabilityChecks, 1);

      // Create wallet so we can hold a prompt open.
      final controller = container.read(walletControllerProvider.notifier);
      await controller.createWallet(mnemonic: testMnemonic, accounts: testAccounts);
      await tester.pumpAndSettle();
      availabilityChecks = 0;

      // Hold a signing prompt in flight and simulate Android BiometricPrompt pause -> resume.
      final gate = Completer<void>();
      keys.onPrompt = (_) => gate.future;
      final address = container.read(addressesProvider).keys.single;
      final signing = controller.signExtrinsic(address, Uint8List.fromList([1]), specVersion: 1);
      await tester.pump();
      expect(controller.promptInProgress, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(availabilityChecks, 0, reason: 'pause/resume caused by prompt overlay must not re-check availability');

      gate.complete();
      await signing;
      await tester.pumpAndSettle();

      // A genuine background pause -> resume outside a prompt DOES refresh availability.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(availabilityChecks, 1);
    });
  });
}
