import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/services/remote_notifications_registration.dart';

import '../fakes.dart';

void main() {
  final main = makeAccount(0);
  final savings = makeAccount(1);
  final spare = makeAccount(2);
  final encrypted = makeAccount(3, accountType: AccountType.encrypted);
  final team = MultisigAccount(
    name: 'Team',
    accountId: 'qzteam${'x' * 40}',
    signers: [main.accountId, 'qzthem${'x' * 40}'],
    threshold: 2,
    nonce: BigInt.zero,
    myMemberAccountId: main.accountId,
  );

  ProviderContainer containerOf(WalletTestBed bed) {
    final container = ProviderContainer(overrides: bed.overrides);
    addTearDown(container.dispose);
    return container;
  }

  group('unregisterRemovedAddressesBestEffort', () {
    test('removes the address of each removed account', () async {
      final bed = WalletTestBed()..settings.accounts.add(main);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, accounts: [savings, spare]);

      expect(bed.pushRegistration.unregisteredAddresses, [savings.accountId, spare.accountId]);
    });

    test('removes the address of a removed multisig', () async {
      final bed = WalletTestBed()..settings.accounts.add(main);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, multisigs: [team]);

      expect(bed.pushRegistration.unregisteredAddresses, [team.accountId]);
    });

    test('never sends an Encrypted account\'s address', () async {
      final bed = WalletTestBed()..settings.accounts.add(main);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, accounts: [encrypted, savings]);

      expect(bed.pushRegistration.unregisteredAddresses, [savings.accountId]);
    });

    test('keeps an address an account or multisig still on the device has', () async {
      final bed = WalletTestBed();
      bed.settings.accounts.addAll([main, savings]);
      bed.settings.multisigs.add(team);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, accounts: [savings, spare], multisigs: [team]);

      expect(bed.pushRegistration.unregisteredAddresses, [spare.accountId]);
    });

    test('does nothing when remote notifications are off', () async {
      final bed = WalletTestBed(remoteConfig: RemoteConfigModel.fromJson({'enableRemoteNotifications': false}))
        ..settings.accounts.add(main);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, accounts: [savings], multisigs: [team]);

      expect(bed.pushRegistration.unregisteredAddresses, isEmpty);
    });

    test('reports a failed removal to telemetry, does not throw, and still removes the others', () async {
      final bed = WalletTestBed()..settings.accounts.add(main);
      bed.pushRegistration.failingRemovals.add(savings.accountId);

      await unregisterRemovedAddressesBestEffort(containerOf(bed).read, accounts: [savings, spare], multisigs: [team]);

      expect(bed.pushRegistration.unregisteredAddresses, [spare.accountId, team.accountId]);
      expect(bed.telemetry.errors, ['unregisterRemovedAddresses']);
    });

    testWidgets('a removal the push service does not answer is given up after 15 s and reported; the next is tried', (
      tester,
    ) async {
      final bed = WalletTestBed()..settings.accounts.add(main);
      bed.pushRegistration.holdRemovals = Completer<void>();
      var done = false;

      unawaited(
        unregisterRemovedAddressesBestEffort(
          containerOf(bed).read,
          accounts: [savings, spare],
        ).then((_) => done = true),
      );
      await tester.pump(const Duration(seconds: 14));
      expect(bed.pushRegistration.unregisteredAddresses, [savings.accountId]);
      await tester.pump(const Duration(seconds: 1));
      expect(bed.pushRegistration.unregisteredAddresses, [savings.accountId, spare.accountId]);
      expect(bed.telemetry.errors, ['unregisterRemovedAddresses']);
      await tester.pump(const Duration(seconds: 15));

      expect(done, isTrue);
      expect(bed.telemetry.errors, ['unregisterRemovedAddresses', 'unregisterRemovedAddresses']);
    });

    test('reads all it needs when called: the reader may be gone before the removals are made', () async {
      final bed = WalletTestBed()..settings.accounts.add(main);
      bed.pushRegistration.failingRemovals.add(savings.accountId);
      final container = containerOf(bed);
      var gone = false;
      T read<T>(ProviderListenable<T> provider) =>
          gone ? throw StateError('the screen that called is gone') : container.read(provider);

      final removal = unregisterRemovedAddressesBestEffort(read, accounts: [savings, spare]);
      gone = true;
      await removal;

      expect(bed.pushRegistration.unregisteredAddresses, [spare.accountId]);
      expect(bed.telemetry.errors, ['unregisterRemovedAddresses']);
    });
  });
}
