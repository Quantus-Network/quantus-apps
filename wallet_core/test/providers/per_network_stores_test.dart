import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/models/notification_models.dart';
import 'package:wallet_core/models/pending_multisig_creation_record.dart';
import 'package:wallet_core/providers/notification_provider.dart';
import 'package:wallet_core/providers/pending_cancellations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_creations_provider.dart';

import '../fakes.dart';

const _testnet = ChainNetwork(
  rpcEndpoints: ['https://node.test'],
  graphQlEndpoints: ['https://indexer.test'],
  storageScope: 'testnet',
);

final _draft = MultisigAccount(
  name: 'Multisig 1',
  accountId: 'qzNewMultisig',
  signers: const ['qzA', 'qzB'],
  threshold: 2,
  nonce: BigInt.zero,
  myMemberAccountId: 'qzA',
  creator: 'qzA',
);

final _note = NotificationData(
  id: 'first',
  accountId: 'account',
  type: NotificationType.info,
  intent: NotificationIntent.sentTokens,
  source: NotificationSource.push,
  title: 'Title',
  message: 'Message',
  accountName: 'Account',
  timestamp: DateTime(2026),
  persistent: true,
);

Future<Set<String>> _storedKeys() async => (await SharedPreferences.getInstance()).getKeys();

/// The app as it starts on [network], or on the build's when null, with what
/// the device already holds.
ProviderContainer _startedOn(ChainNetwork? network) {
  ActiveNetwork.debugSet(network);
  final container = ProviderContainer(overrides: WalletTestBed().overrides);
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => ActiveNetwork.debugSet(null));

  group('multisigs being created', () {
    Future<List<String>> pendingOn(ChainNetwork? network) async {
      final notifier = _startedOn(network).read(pendingMultisigCreationsProvider.notifier);
      await notifier.ready;
      return [for (final record in notifier.records) record.draft.accountId];
    }

    Future<void> createOn(ChainNetwork? network) async {
      final notifier = _startedOn(network).read(pendingMultisigCreationsProvider.notifier);
      await notifier.ready;
      final record = PendingMultisigCreationRecord(draft: _draft, networkFee: BigInt.one, submittedAt: DateTime.now());
      await notifier.add(record.toEvent(), _draft);
    }

    test('on the build\'s network they keep today\'s key', () async {
      await createOn(null);

      expect(await _storedKeys(), {'pending_multisig_creations'});
    });

    test('one started on testnet is pending on testnet only', () async {
      await createOn(_testnet);

      expect(await _storedKeys(), {'pending_multisig_creations@testnet'});
      expect(await pendingOn(null), isEmpty);
      expect(await pendingOn(_testnet), [_draft.accountId]);
    });

    test('one started on the build\'s network is not pending on testnet', () async {
      await createOn(null);

      expect(await pendingOn(_testnet), isEmpty);
      expect(await pendingOn(null), [_draft.accountId]);
    });
  });

  group('cancellations under way', () {
    /// The cancellations a start on [network] finds, once it has loaded them.
    Future<Set<String>> cancellingOn(ChainNetwork? network) async {
      final container = _startedOn(network);
      container.read(pendingCancellationsProvider);
      await pumpEventQueue();
      return container.read(pendingCancellationsProvider);
    }

    Future<void> cancelOn(ChainNetwork? network, String transactionId) async {
      final container = _startedOn(network);
      container.read(pendingCancellationsProvider);
      await pumpEventQueue();
      await container.read(pendingCancellationsProvider.notifier).addPendingCancellation(transactionId);
    }

    test('on the build\'s network they keep today\'s key', () async {
      await cancelOn(null, 'tx-1');

      expect(await _storedKeys(), {'pending_cancellations'});
    });

    test('one asked for on testnet is under way on testnet only', () async {
      await cancelOn(_testnet, 'tx-1');

      expect(await _storedKeys(), containsAll(['pending_cancellations@testnet']));
      expect(await cancellingOn(null), isEmpty);
      expect(await cancellingOn(_testnet), {'tx-1'});
    });

    test('one asked for on the build\'s network is not under way on testnet', () async {
      await cancelOn(null, 'tx-1');

      expect(await cancellingOn(_testnet), isEmpty);
      expect(await cancellingOn(null), {'tx-1'});
    });
  });

  group('the notifications kept', () {
    Future<List<String>> keptOn(ChainNetwork? network) async {
      final container = _startedOn(network);
      container.read(notificationProvider);
      await pumpEventQueue();
      return [for (final note in container.read(notificationProvider)) note.id];
    }

    Future<void> notifyOn(ChainNetwork? network) async {
      final container = _startedOn(network);
      container.read(notificationProvider);
      await pumpEventQueue();
      await container.read(notificationProvider.notifier).addNotification(_note);
      // The list is stored after the notification is raised, without the
      // caller waiting: that run of the app lasts until it has been.
      await pumpEventQueue();
    }

    Future<List<Object?>> storedUnder(String key) async => [
      for (final json in (await SharedPreferences.getInstance()).getStringList(key) ?? <String>[])
        jsonDecode(json)['id'],
    ];

    test('on the build\'s network they keep today\'s key', () async {
      await notifyOn(null);

      expect(await storedUnder('notifications'), ['first']);
      expect((await _storedKeys()).where((key) => key.contains('@')), isEmpty);
    });

    test('one raised on testnet is kept on testnet only', () async {
      await notifyOn(_testnet);

      expect(await storedUnder('notifications@testnet'), ['first']);
      expect(await storedUnder('notifications'), isEmpty);
      expect(await keptOn(null), isEmpty);
      expect(await keptOn(_testnet), ['first']);
    });

    test('one raised on the build\'s network is not kept on testnet', () async {
      await notifyOn(null);

      expect(await keptOn(_testnet), isEmpty);
      expect(await keptOn(null), ['first']);
    });
  });
}
