import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/app.dart';
import 'package:quantus_cold_wallet/components/derivation_field.dart';
import 'package:quantus_cold_wallet/components/password_field.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/sealed_wallet_controller.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/add_account_screen.dart';
import 'package:quantus_cold_wallet/screens/import_wallet_screen.dart';
import 'package:quantus_cold_wallet/screens/key_created_screen.dart';
import 'package:quantus_cold_wallet/screens/key_lost_screen.dart';
import 'package:quantus_cold_wallet/screens/migrate_vault_screen.dart';
import 'package:quantus_cold_wallet/screens/root_gate.dart';
import 'package:quantus_cold_wallet/screens/settings_screen.dart';
import 'package:quantus_cold_wallet/screens/show_secret_phrase_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/screens/unlock_method_screen.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/account_fixtures.dart' show coldApp, launcher;
import 'fakes/fake_cold_keys.dart';
import 'fakes/fault_injecting_storage.dart';
import 'fakes/wallet_fakes.dart';

const otherMnemonic = 'legal winner thank year wave sausage worth useful legal winner thank yellow';

class _OldVaultController extends SealedWalletController {
  final passwords = <String>[];

  @override
  WalletState build() => const WalletState(status: WalletStatus.needsMigration, biometricEnabled: true);

  @override
  Future<bool> migrateLegacy(String password, {required bool protected}) async {
    passwords.add(password);
    return true;
  }
}

class _KeyLostController extends SealedWalletController {
  @override
  WalletState build() => WalletState(status: WalletStatus.keyLost, accounts: testAccounts);
}

/// What the screens show and ask on a device that seals the recovery phrase,
/// in the words of the platform they run on.
void main() {
  final iphone = TargetPlatformVariant.only(TargetPlatform.iOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'check phrase';

  late FakeColdKeys keys;

  setUp(() {
    FlutterSecureStoragePlatform.instance = FaultInjectingStorage();
    SharedPreferences.setMockInitialValues({});
    keys = FakeColdKeys();
  });

  /// A launch over what the device holds now, with [controller] standing in
  /// for the wallet when the state itself is what the test sets up.
  Future<ProviderContainer> launch(
    WidgetTester tester, {
    SealedWalletController Function() controller = SealedWalletController.new,
  }) async {
    final container = ProviderContainer(
      overrides: [
        walletControllerProvider.overrideWith(controller),
        coldKeyServiceProvider.overrideWithValue(keys),
        coldAuthServiceProvider.overrideWithValue(FakeColdAuth(biometrics: true)),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() => awaitInit(container));
    return container;
  }

  Future<ProviderContainer> launchWithWallet(WidgetTester tester) async {
    final container = await launch(tester);
    await container
        .read(walletControllerProvider.notifier)
        .createWallet(mnemonic: testMnemonic, accounts: testAccounts, protected: true);
    return container;
  }

  Future<void> pump(WidgetTester tester, ProviderContainer container, Widget home) async {
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: coldApp(home)));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, ProviderContainer container, Widget screen) async {
    await pump(tester, container, launcher(screen));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  WalletState stateOf(ProviderContainer container) => container.read(walletControllerProvider);

  group('a new key', () {
    final screen = UnlockMethodScreen(mnemonic: testMnemonic, accounts: testAccounts);

    testWidgets('is created behind Face ID alone, with no passcode choice', (tester) async {
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Sign with Face ID'), findsOneWidget);
      expect(find.textContaining('Asked for every signature, with no passcode fallback.'), findsOneWidget);
      expect(find.text('Use Passcode only'), findsNothing);
      expect(keys.sealed, isNull);

      await tester.tap(find.text('Enable Face ID'));
      await tester.pumpAndSettle();

      expect(find.byType(KeyCreatedScreen), findsOneWidget);
      expect(keys.sealed, testMnemonic);
      expect(keys.sealedUnder, SealPolicy.biometry);
      expect(stateOf(container).status, WalletStatus.unlocked);
      expect(stateOf(container).mnemonic, isNull);
    }, variant: iphone);

    testWidgets('is created behind biometrics on Android, in its words', (tester) async {
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Sign with biometrics'), findsOneWidget);
      expect(find.textContaining('with no screen lock fallback. Changing biometrics'), findsOneWidget);

      await tester.tap(find.text('Enable biometrics'));
      await tester.pumpAndSettle();

      expect(find.byType(KeyCreatedScreen), findsOneWidget);
      expect(keys.sealedUnder, SealPolicy.biometry);
    }, variant: android);

    testWidgets('is created behind the passcode where no biometric is enrolled, and told what that means', (
      tester,
    ) async {
      keys.available = SealPolicy.devicePasscode;
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Sign with your passcode'), findsOneWidget);
      expect(find.textContaining('Anyone who knows your passcode can sign, so set up Face ID'), findsOneWidget);
      expect(find.text('Enable Face ID'), findsNothing);

      await tester.tap(find.text('Use your passcode'));
      await tester.pumpAndSettle();

      expect(find.byType(KeyCreatedScreen), findsOneWidget);
      expect(keys.sealedUnder, SealPolicy.devicePasscode);
    }, variant: iphone);

    testWidgets('is not created without a screen lock, and there is no way around it but setting one', (tester) async {
      keys.available = null;
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Set a passcode first'), findsOneWidget);
      expect(find.text(lockRequiredMessage), findsOneWidget);
      expect(find.text('Enable Face ID'), findsNothing);
      expect(find.text('Continue anyway'), findsNothing);

      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('Set a passcode first'), findsOneWidget);
      expect(keys.sealed, isNull);
      expect(stateOf(container).status, WalletStatus.needsSetup);

      keys.available = SealPolicy.devicePasscode;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('Sign with your passcode'), findsOneWidget);
    }, variant: iphone);

    testWidgets('is not created while the phone cannot tell what it enforces, and says why', (tester) async {
      keys.unanswered = SealedKeyFailure.unavailable;
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Could not check device security'), findsOneWidget);
      expect(find.text('Set a passcode first'), findsNothing);
      expect(find.text('Secure storage failed.\nfake device'), findsOneWidget);
      expect(find.text('Enable Face ID'), findsNothing);

      keys.unanswered = null;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('Sign with Face ID'), findsOneWidget);
      expect(keys.sealed, isNull);
    }, variant: iphone);

    testWidgets('asks to allow Face ID in Settings when permission is denied, not to set a passcode', (tester) async {
      keys.unanswered = SealedKeyFailure.biometryDenied;
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Allow Face ID first'), findsOneWidget);
      expect(find.textContaining('Face ID is turned off for this app.'), findsOneWidget);
      expect(find.text('Set a passcode first'), findsNothing);
      expect(find.textContaining('Secure storage failed.'), findsNothing);

      keys.unanswered = null;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('Sign with Face ID'), findsOneWidget);
    }, variant: iphone);

    testWidgets('uses Touch ID copy on a Touch ID iPhone', (tester) async {
      keys.biometry = BiometryKind.touchId;
      final container = await launch(tester);
      await open(tester, container, screen);

      expect(find.text('Sign with Touch ID'), findsOneWidget);
      expect(find.text('Enable Touch ID'), findsOneWidget);
      expect(find.textContaining('Face ID'), findsNothing);
    }, variant: iphone);

    testWidgets('keeps the current screen instead of flashing a Loader while refreshing sealPolicy', (tester) async {
      final container = await launch(tester);
      await open(tester, container, screen);
      expect(find.text('Sign with Face ID'), findsOneWidget);

      final refreshGate = Completer<void>();
      keys.onAvailablePolicy = () => refreshGate.future;
      container.invalidate(sealPolicyProvider);
      await tester.pump();

      expect(find.text('Sign with Face ID'), findsOneWidget);
      expect(find.byType(Loader), findsNothing);

      refreshGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Sign with Face ID'), findsOneWidget);
    }, variant: iphone);

    testWidgets('Check again clears stale errors and cancellation state', (tester) async {
      final container = await launch(tester);
      await open(tester, container, screen);
      keys.refuseNext = SealedKeyFailure.cancelled;

      await tester.tap(find.text('Enable Face ID'));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled. Tap to try again.'), findsOneWidget);

      keys.available = null;
      container.invalidate(sealPolicyProvider);
      await tester.pumpAndSettle();
      expect(find.text('Check again'), findsOneWidget);

      keys.available = SealPolicy.biometry;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('Cancelled. Tap to try again.'), findsNothing);
      expect(find.text('Sign with Face ID'), findsOneWidget);
    }, variant: iphone);

    testWidgets('is not created by a dismissed prompt, which can be tried again', (tester) async {
      final container = await launch(tester);
      await open(tester, container, screen);
      keys.refuseNext = SealedKeyFailure.cancelled;

      await tester.tap(find.text('Enable Face ID'));
      await tester.pumpAndSettle();

      expect(find.text('Cancelled. Tap to try again.'), findsOneWidget);
      expect(keys.sealed, isNull);

      await tester.tap(find.text('Enable Face ID'));
      await tester.pumpAndSettle();

      expect(find.byType(KeyCreatedScreen), findsOneWidget);
      expect(keys.sealed, testMnemonic);
    }, variant: iphone);
  });

  group('a key behind the passcode', () {
    Future<ProviderContainer> launchBehindPasscode(WidgetTester tester) {
      keys.available = SealPolicy.devicePasscode;
      return launchWithWallet(tester);
    }

    testWidgets('is called the weaker way in Settings, with what would strengthen it', (tester) async {
      final container = await launchBehindPasscode(tester);
      await pump(tester, container, const SettingsScreen());

      expect(find.textContaining('Your passcode, every time. Weaker than Face ID'), findsOneWidget);
      expect(find.textContaining('Set up Face ID in the system settings to move the signing key'), findsOneWidget);
      expect(keys.prompts, 1);
    }, variant: iphone);

    testWidgets('moves behind Face ID from Settings once Face ID is set up', (tester) async {
      final container = await launchBehindPasscode(tester);
      keys.available = SealPolicy.biometry;
      await pump(tester, container, const SettingsScreen());

      await tester.tap(find.textContaining('Tap to move the signing key behind it.'));
      await tester.pumpAndSettle();

      expect(keys.sealedUnder, SealPolicy.biometry);
      expect(keys.prompted, [
        'Confirm your new signing key',
        'Unlock your current signing key',
        'Confirm Face ID for your signing key',
      ]);
      expect(find.textContaining('Face ID, every time.'), findsOneWidget);
      expect(find.text('Signing key moved behind Face ID.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }, variant: iphone);

    testWidgets('ignores a second tap while moving behind biometrics is already in flight', (tester) async {
      final container = await launchBehindPasscode(tester);
      keys.available = SealPolicy.biometry;
      await pump(tester, container, const SettingsScreen());

      final gate = Completer<void>();
      keys.onPrompt = () => gate.future;

      await tester.tap(find.textContaining('Tap to move the signing key behind it.'));
      await tester.pump();
      await tester.tap(find.textContaining('Tap to move the signing key behind it.'));
      await tester.pump();

      gate.complete();
      await tester.pumpAndSettle();

      expect(keys.prompts, 3);
      expect(keys.sealedUnder, SealPolicy.biometry);
      expect(find.textContaining('has not moved'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }, variant: iphone);

    testWidgets('shows key removed instead of Checking forever when key is lost while open', (tester) async {
      final container = await launchWithWallet(tester);
      keys.sealed = null;
      await pump(tester, container, const SettingsScreen());

      expect(find.text('Checking the signing key…'), findsNothing);
      expect(find.textContaining('no longer holds the signing key'), findsOneWidget);
      expect(stateOf(container).status, WalletStatus.keyLost);
    }, variant: iphone);

    testWidgets('stays behind the passcode when the move is dismissed', (tester) async {
      final container = await launchBehindPasscode(tester);
      keys.available = SealPolicy.biometry;
      await pump(tester, container, const SettingsScreen());
      keys.refuseNext = SealedKeyFailure.cancelled;

      await tester.tap(find.textContaining('Tap to move the signing key behind it.'));
      await tester.pumpAndSettle();

      expect(find.text('Cancelled. The signing key has not moved.'), findsOneWidget);
      expect(keys.sealedUnder, SealPolicy.devicePasscode);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }, variant: iphone);
  });

  group('the recovery phrase', () {
    testWidgets('is shown only after its own prompt', (tester) async {
      final container = await launchWithWallet(tester);
      await pump(tester, container, const SettingsScreen());

      expect(find.textContaining('Face ID, every time.'), findsOneWidget);

      await tester.tap(find.text('Show secret phrase'));
      await tester.pumpAndSettle();

      expect(keys.prompts, 2);
      expect(find.byType(ShowSecretPhraseScreen), findsOneWidget);
      expect(find.text('abandon'), findsNothing);

      await tester.tap(find.text('Tap to reveal'));
      await tester.pump();
      expect(find.text('abandon'), findsNWidgets(11));
    }, variant: iphone);

    testWidgets('stays closed when the prompt is dismissed', (tester) async {
      final container = await launchWithWallet(tester);
      await pump(tester, container, const SettingsScreen());
      keys.refuseNext = SealedKeyFailure.cancelled;

      await tester.tap(find.text('Show secret phrase'));
      await tester.pumpAndSettle();

      expect(find.byType(ShowSecretPhraseScreen), findsNothing);
      expect(find.text('Could not confirm it is you.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('re-hides immediately on inactive before hidden pops the screen', (tester) async {
      final container = await launchWithWallet(tester);
      await open(tester, container, const ShowSecretPhraseScreen(phrase: testMnemonic));
      await tester.tap(find.text('Tap to reveal'));
      await tester.pump();
      expect(find.text('abandon'), findsNWidgets(11));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      expect(find.byType(ShowSecretPhraseScreen), findsOneWidget);
      expect(find.text('abandon'), findsNothing);

      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(find.byType(ShowSecretPhraseScreen), findsNothing);
    });

    testWidgets('is put away when the app leaves the foreground', (tester) async {
      final container = await launchWithWallet(tester);
      await open(tester, container, const ShowSecretPhraseScreen(phrase: testMnemonic));
      expect(find.byType(ShowSecretPhraseScreen), findsOneWidget);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(find.byType(ShowSecretPhraseScreen), findsNothing);
    });
  });

  testWidgets('an account is added with one prompt, and no address is derived before it', (tester) async {
    final container = await launchWithWallet(tester);
    await open(tester, container, const AddAccountScreen());
    await tester.tap(find.text('ADVANCED'));
    await tester.pumpAndSettle();

    expect(find.text('The address is derived when you add this account.'), findsOneWidget);
    expect(keys.prompts, 1);

    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();

    expect(find.byType(AddAccountScreen), findsNothing);
    expect(keys.prompts, 2);
    expect(stateOf(container).accounts.map((a) => a.label), ['Main key', 'Account 2']);
  });

  group('a key the device removed', () {
    testWidgets('routes the app to its restore screen', (tester) async {
      final container = await launch(tester, controller: _KeyLostController.new);
      await pump(tester, container, const RootGate());

      expect(find.byType(KeyLostScreen), findsOneWidget);
      expect(find.text('Restore your key'), findsOneWidget);
      expect(find.text('Reset wallet…'), findsOneWidget);
    });

    testWidgets('comes back with the phrase of this wallet and no other', (tester) async {
      await launchWithWallet(tester);
      keys.sealed = null;
      final container = await launch(tester);
      expect(stateOf(container).status, WalletStatus.keyLost);
      await open(tester, container, const KeyLostScreen());

      await tester.tap(find.text('Enter Recovery Phrase'));
      await tester.pumpAndSettle();
      expect(find.byType(ImportWalletScreen), findsOneWidget);
      expect(find.text('Restore Key'), findsNWidgets(2));
      expect(find.byType(DerivationField), findsNothing);

      await tester.enterText(find.byType(TextField), otherMnemonic);
      await tester.pump();
      await tester.tap(find.widgetWithText(QuantusButton, 'Restore Key'));
      await tester.pumpAndSettle();
      expect(find.text('This recovery phrase belongs to a different wallet.'), findsOneWidget);
      expect(find.byType(UnlockMethodScreen), findsNothing);

      await tester.enterText(find.byType(TextField), testMnemonic);
      await tester.pump();
      await tester.tap(find.widgetWithText(QuantusButton, 'Restore Key'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable Face ID'));
      await tester.pumpAndSettle();

      expect(find.text('open'), findsOneWidget);
      expect(find.byType(KeyCreatedScreen), findsNothing);
      expect(keys.sealed, testMnemonic);
      expect(stateOf(container).status, WalletStatus.unlocked);
    }, variant: iphone);
  });

  group('a wallet behind an old device key', () {
    testWidgets('moves without asking for a password', (tester) async {
      final controller = _OldVaultController();
      final container = await launch(tester, controller: () => controller);
      await pump(tester, container, const MigrateVaultScreen());

      expect(find.text('Face ID for every signature'), findsOneWidget);
      expect(find.textContaining('behind Face ID alone'), findsOneWidget);
      expect(find.textContaining('You are asked up to twice now'), findsOneWidget);
      expect(find.byType(PasswordField), findsNothing);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(controller.passwords, ['']);
    }, variant: iphone);

    testWidgets('says it moves behind the passcode where no biometric is enrolled', (tester) async {
      keys.available = SealPolicy.devicePasscode;
      final container = await launch(tester, controller: _OldVaultController.new);
      await pump(tester, container, const MigrateVaultScreen());

      expect(find.text('Your passcode for every signature'), findsOneWidget);
      expect(find.textContaining('behind your passcode alone'), findsOneWidget);
    }, variant: iphone);

    testWidgets('stays where it is until the phone has a screen lock', (tester) async {
      keys.available = null;
      final controller = _OldVaultController();
      final container = await launch(tester, controller: () => controller);
      await pump(tester, container, const MigrateVaultScreen());

      expect(find.text('Set a screen lock first'), findsOneWidget);
      expect(find.text(lockRequiredMessage), findsOneWidget);
      expect(find.text('Continue'), findsNothing);

      keys.available = SealPolicy.devicePasscode;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Your screen lock for every signature'), findsOneWidget);
      expect(controller.passwords, isEmpty);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(controller.passwords, ['']);
    });

    testWidgets('says so when the phone cannot tell what it enforces, and moves once it can', (tester) async {
      keys.unanswered = SealedKeyFailure.unavailable;
      final controller = _OldVaultController();
      final container = await launch(tester, controller: () => controller);
      await pump(tester, container, const MigrateVaultScreen());

      expect(find.text('Could not check device security'), findsOneWidget);
      expect(find.text('Set a passcode first'), findsNothing);
      expect(find.textContaining('Secure storage failed.\nfake device'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);

      keys.unanswered = null;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Face ID for every signature'), findsOneWidget);
      expect(find.textContaining('Secure storage failed.'), findsNothing);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(controller.passwords, ['']);
    }, variant: iphone);

    testWidgets('does not move when the phone stops telling what it enforces, and says so', (tester) async {
      final controller = _OldVaultController();
      final container = await launch(tester, controller: () => controller);
      await pump(tester, container, const MigrateVaultScreen());
      keys.unanswered = SealedKeyFailure.unavailable;

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(controller.passwords, isEmpty);
      expect(find.text('Could not check device security'), findsOneWidget);
      expect(find.text('Secure storage failed. Nothing was changed.'), findsOneWidget);

      keys.unanswered = null;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Secure storage failed.'), findsNothing);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(controller.passwords, ['']);
    }, variant: iphone);

    testWidgets('shows Allow Face ID first on biometryDenied and waits while policy is loading', (tester) async {
      final gate = Completer<void>();
      keys.onAvailablePolicy = () => gate.future;
      keys.unanswered = SealedKeyFailure.biometryDenied;
      final container = await launch(tester, controller: _OldVaultController.new);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: coldApp(const MigrateVaultScreen())),
      );
      await tester.pump();

      expect(find.byType(Loader), findsOneWidget);
      expect(find.text('Face ID for every signature'), findsNothing);
      expect(find.text('Continue'), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Allow Face ID first'), findsOneWidget);
      expect(find.textContaining('Secure storage failed.'), findsNothing);
    }, variant: iphone);
  });

  testWidgets('SignNearTransactionScreen shows key removed instead of Wallet is locked when key is lost', (
    tester,
  ) async {
    final container = await launch(tester, controller: _KeyLostController.new);
    final tx = NearTransaction(
      signerId: 'alice.near',
      publicKey: 'mldsa65:abc',
      publicKeyBytes: Uint8List.fromList([1, 2, 3]),
      signsWithMlDsa65: true,
      nonce: BigInt.one,
      receiverId: 'bob.near',
      blockHash: 'hash',
      actions: const [],
      hash: Uint8List(32),
    );
    await pump(
      tester,
      container,
      SignNearTransactionScreen(
        request: NearSigningRequest(network: 'mainnet', transaction: Uint8List.fromList([1])),
        transaction: tx,
      ),
    );

    expect(find.text('Signing key removed'), findsOneWidget);
    expect(find.text('Wallet is locked'), findsNothing);
  }, variant: iphone);

  testWidgets('pausing and resuming during an active biometric prompt does not invalidate sealPolicyProvider', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        walletControllerProvider.overrideWith(SealedWalletController.new),
        coldKeyServiceProvider.overrideWithValue(keys),
        coldAuthServiceProvider.overrideWithValue(FakeColdAuth(biometrics: true)),
        isOnlineProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() => awaitInit(container));
    await container
        .read(walletControllerProvider.notifier)
        .createWallet(mnemonic: testMnemonic, accounts: testAccounts, protected: true);

    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ColdWalletApp()));
    await tester.pumpAndSettle();

    // Seed sealPolicyProvider with one active listener (as Settings/UnlockMethod has).
    final sub = container.listen(sealPolicyProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(sealPolicyProvider.future);
    final checksBeforePrompt = keys.availableChecks;

    // Hold a biometric prompt in flight and simulate Android's paused -> resumed overlay cycle.
    final gate = Completer<void>();
    keys.onPrompt = () => gate.future;
    final signing = container
        .read(walletControllerProvider.notifier)
        .signExtrinsic(FakeColdKeys.keyOf(testMnemonic, testAccounts.single).address, Uint8List(4), specVersion: 148);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    gate.complete();
    await signing;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(keys.availableChecks, checksBeforePrompt);

    // Pausing and resuming outside a prompt (e.g. returning from OS Settings) DOES refresh it.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await container.read(sealPolicyProvider.future);

    expect(keys.availableChecks, checksBeforePrompt + 1);
  });
}
