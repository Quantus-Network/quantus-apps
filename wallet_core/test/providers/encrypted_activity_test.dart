import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/combined_transactions_list.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/active_account_transactions_provider.dart';
import 'package:wallet_core/providers/filtered_all_transactions_provider.dart';
import 'package:wallet_core/providers/pending_encrypted_sends_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../fakes.dart';

const _recipient = 'qzrecipient';

void main() {
  final encrypted = makeAccount(1, accountType: AccountType.encrypted);
  final transparent = makeAccount(2);

  WormholeSendBatch batch(String hash) => WormholeSendBatch(
    extrinsicId: hash,
    blockHeight: 1,
    timestamp: DateTime(2026),
    inputs: const [],
    sentToken: BigInt.one,
    changeToken: BigInt.zero,
    feeToken: BigInt.zero,
  );

  /// The history's row of a send made of [hashes]' batches.
  WormholeTransferEvent sent(List<String> hashes) => WormholeTransferEvent(
    id: hashes.last,
    from: encrypted.accountId,
    to: _recipient,
    amount: BigInt.from(hashes.length),
    timestamp: DateTime(2026),
    fee: BigInt.zero,
    extrinsicHash: hashes.last,
    blockNumber: 1,
    batches: [for (final hash in hashes) batch(hash)],
  );

  final received = WormholeTransferEvent(
    id: 'r1',
    from: 'qzsender',
    to: encrypted.accountId,
    amount: BigInt.two,
    timestamp: DateTime(2026),
    fee: BigInt.zero,
    extrinsicHash: '0xpay',
    blockNumber: 1,
  );

  /// A wallet whose open account is [active], whose Encrypted account's
  /// history is [history], and whose Transparent accounts have none.
  ProviderContainer wallet(Account active, {List<TransactionEvent> history = const []}) {
    final settings = FakeSettingsService()..activeAccount = RegularAccount(active);
    final container = ProviderContainer(
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        activeAccountProvider.overrideWith((ref) => ActiveAccountNotifier(settings)),
        encryptedHistoryProvider.overrideWith((ref, walletIndex) => AsyncValue.data(history)),
        filteredTransactionsProviderFamily.overrideWith(
          (ref, params) => AsyncValue.data(CombinedTransactionsList.empty),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// Lists a send of 3 from [walletIndex]'s Encrypted account, hands
  /// [handedOver] over and, when [ends], ends it; answers its id.
  String send(
    ProviderContainer container, {
    int walletIndex = 0,
    List<String> handedOver = const [],
    bool ends = false,
  }) {
    final sends = container.read(pendingEncryptedSendsProvider.notifier);
    final id = sends.add(
      walletIndex: walletIndex,
      accountId: encrypted.accountId,
      recipient: _recipient,
      amount: BigInt.from(3),
      fee: BigInt.one,
    );
    for (final hash in handedOver) {
      sends.handedOver(id, hash);
    }
    if (ends) sends.end(id, txHashes: handedOver, amount: BigInt.from(3), fee: BigInt.one);
    return id;
  }

  Future<CombinedTransactionsList> listed(ProviderContainer container) async {
    final sub = container.listen(activeAccountTransactionsProvider(TransactionFilter.all), (_, _) {});
    addTearDown(sub.close);
    while (!sub.read().hasValue) {
      await Future<void>.delayed(Duration.zero);
    }
    return sub.read().requireValue;
  }

  test("an Encrypted account's send on its way is listed as pending, next to its history", () async {
    final container = wallet(encrypted, history: [received]);
    final id = send(container);

    final list = await listed(container);

    expect(list.pendingTransactions.map((tx) => tx.id), [id]);
    final row = list.pendingTransactions.single;
    expect(row.from, encrypted.accountId);
    expect(row.to, _recipient);
    expect(row.amount, BigInt.from(3));
    expect(list.otherTransfers.map((tx) => tx.id), ['r1']);
  });

  test('once the history holds every transaction of a send that ended, only its settled row is listed', () async {
    final container = wallet(
      encrypted,
      history: [
        sent(['0xa', '0xb']),
        received,
      ],
    );
    send(container, handedOver: ['0xa', '0xb'], ends: true);

    final list = await listed(container);

    expect(list.pendingTransactions, isEmpty);
    expect(list.otherTransfers.map((tx) => tx.id), ['0xb', 'r1']);
  });

  test('while a send still hands over batches, a history row of the ones indexed is not listed', () async {
    final container = wallet(
      encrypted,
      history: [
        sent(['0xa']),
        received,
      ],
    );
    final id = send(container, handedOver: ['0xa']);

    final list = await listed(container);

    expect(list.pendingTransactions.map((tx) => tx.id), [id]);
    expect(list.otherTransfers.map((tx) => tx.id), ['r1']);
  });

  test('while only some batches of a send that ended are indexed, their history row is not listed', () async {
    final container = wallet(
      encrypted,
      history: [
        sent(['0xa']),
        received,
      ],
    );
    final id = send(container, handedOver: ['0xa', '0xb'], ends: true);

    final list = await listed(container);

    expect(list.pendingTransactions.map((tx) => tx.id), [id]);
    expect(list.otherTransfers.map((tx) => tx.id), ['r1']);
  });

  test(
    'a history row that merged an earlier send with batches of one on its way lists the earlier send alone',
    () async {
      // A send cancelled after one batch, then a retry to the same recipient
      // within minutes: the history merges them into one row.
      final earlier = WormholeSendBatch(
        extrinsicId: '0xold',
        blockHeight: 7,
        timestamp: DateTime(2026, 1, 1, 10),
        inputs: const [],
        sentToken: BigInt.from(70),
        changeToken: BigInt.zero,
        feeToken: BigInt.from(3),
      );
      final merged = WormholeTransferEvent(
        id: '0xb1',
        from: encrypted.accountId,
        to: _recipient,
        amount: BigInt.from(71),
        timestamp: DateTime(2026, 1, 1, 10, 3),
        fee: BigInt.from(3),
        extrinsicHash: '0xb1',
        blockNumber: 9,
        batches: [earlier, batch('0xb1')],
      );
      final container = wallet(encrypted, history: [merged, received]);
      send(container, handedOver: ['0xold'], ends: true);
      final retry = send(container, handedOver: ['0xb1', '0xb2'], ends: true);

      final list = await listed(container);

      expect(list.pendingTransactions.map((tx) => tx.id), [retry]);
      expect(list.otherTransfers.map((tx) => tx.id), ['0xold', 'r1']);
      final row = list.otherTransfers.first as WormholeTransferEvent;
      expect(row.extrinsicHash, '0xold');
      expect(row.to, _recipient);
      expect(row.amount, BigInt.from(70));
      expect(row.fee, BigInt.from(3));
      expect(row.timestamp, DateTime(2026, 1, 1, 10));
      expect(row.blockNumber, 7);
      expect(row.batches.map((b) => b.extrinsicId), ['0xold']);
    },
  );

  test('a receipt in the same transaction as a batch of a send on its way is listed', () async {
    // The block author's share of the fee, when this wallet mined the block.
    final feeShare = WormholeTransferEvent(
      id: 'share',
      from: 'qzsender',
      to: encrypted.accountId,
      amount: BigInt.one,
      timestamp: DateTime(2026),
      fee: BigInt.zero,
      extrinsicHash: '0xa',
      blockNumber: 1,
    );
    final container = wallet(
      encrypted,
      history: [
        sent(['0xa']),
        feeShare,
      ],
    );
    send(container, handedOver: ['0xa']);

    final list = await listed(container);

    expect(list.otherTransfers.map((tx) => tx.id), ['share']);
  });

  test("another wallet's Encrypted send is not listed", () async {
    final container = wallet(encrypted, history: [received]);
    send(container, walletIndex: 1);

    final list = await listed(container);

    expect(list.pendingTransactions, isEmpty);
    expect(list.otherTransfers.map((tx) => tx.id), ['r1']);
  });

  test('a Transparent account does not list an Encrypted send', () async {
    final container = wallet(transparent);
    send(container);

    final list = await listed(container);

    expect(list.pendingTransactions, isEmpty);
  });
}
