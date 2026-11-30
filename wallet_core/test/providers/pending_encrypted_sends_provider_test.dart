import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/pending_encrypted_sends_provider.dart';

const _walletIndex = 0;
const _from = 'qzencrypted';
const _recipient = 'qzrecipient';
const _justBefore = Duration(minutes: 59, seconds: 59);
const _rest = Duration(seconds: 1);

void main() {
  ProviderContainer list() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(pendingEncryptedSendsProvider, (_, _) {});
    return container;
  }

  PendingEncryptedSendsNotifier sendsOf(ProviderContainer container) =>
      container.read(pendingEncryptedSendsProvider.notifier);

  String add(ProviderContainer container) => sendsOf(
    container,
  ).add(walletIndex: _walletIndex, accountId: _from, recipient: _recipient, amount: BigInt.two, fee: BigInt.one);

  void end(ProviderContainer container, String id, List<String> hashes) =>
      sendsOf(container).end(id, txHashes: hashes, amount: BigInt.two, fee: BigInt.one);

  List<String> listed(ProviderContainer container) => [
    for (final send in container.read(pendingEncryptedSendsProvider)) send.id,
  ];

  ({List<PendingTransactionEvent> pending, List<TransactionEvent> settled}) activityOf(
    ProviderContainer container,
    List<TransactionEvent> history,
  ) => encryptedActivityOf(_walletIndex, history, container.read(pendingEncryptedSendsProvider));

  WormholeTransferEvent batchRow(String hash) => WormholeTransferEvent(
    id: hash,
    from: _from,
    to: _recipient,
    amount: BigInt.one,
    timestamp: DateTime(2026),
    fee: BigInt.zero,
    extrinsicHash: hash,
    blockNumber: 1,
    batches: [
      WormholeSendBatch(
        extrinsicId: hash,
        blockHeight: 1,
        timestamp: DateTime(2026),
        inputs: const [],
        sentToken: BigInt.one,
        changeToken: BigInt.zero,
        feeToken: BigInt.zero,
      ),
    ],
  );

  testWidgets('a send the history never holds goes an hour after it ended', (tester) async {
    final container = list();
    final id = add(container);
    sendsOf(container).handedOver(id, '0xa');
    end(container, id, const ['0xa']);

    await tester.pump(_justBefore);
    expect(listed(container), [id]);
    expect(activityOf(container, const []).pending.map((tx) => tx.id), [id]);

    await tester.pump(_rest);
    expect(listed(container), isEmpty);
    expect(activityOf(container, const []).pending, isEmpty);
    expect(activityOf(container, const []).settled, isEmpty);
  });

  testWidgets('a send still proving is kept past the hour, which counts from its end', (tester) async {
    final container = list();
    final id = add(container);
    sendsOf(container).handedOver(id, '0xa');

    await tester.pump(const Duration(hours: 2));
    expect(listed(container), [id]);

    end(container, id, const ['0xa']);
    await tester.pump(_justBefore);
    expect(listed(container), [id]);
    await tester.pump(_rest);
    expect(listed(container), isEmpty);
  });

  testWidgets('once given up on, the batches that did arrive show as their own rows', (tester) async {
    final container = list();
    final id = add(container);
    sendsOf(container)
      ..handedOver(id, '0xa')
      ..handedOver(id, '0xb');
    end(container, id, const ['0xa', '0xb']);
    final history = [batchRow('0xa')];

    final waiting = activityOf(container, history);
    expect(waiting.pending.map((tx) => tx.id), [id]);
    expect(waiting.settled, isEmpty);

    await tester.pump(EncryptedAccountService.pendingSpendExpiry);
    final given = activityOf(container, history);
    expect(given.pending, isEmpty);
    expect(given.settled.map((tx) => tx.id), ['0xa']);
  });

  testWidgets('a send that sent nothing goes at once, with nothing left to remove later', (tester) async {
    final container = list();
    final id = add(container);
    end(container, id, const []);
    expect(listed(container), isEmpty);

    final later = add(container);
    await tester.pump(const Duration(hours: 2));
    expect(listed(container), [later]);
  });

  testWidgets('a wallet reset before the hour leaves no removal to come', (tester) async {
    final container = list();
    final id = add(container);
    end(container, id, const ['0xa']);
    await tester.pump(const Duration(minutes: 10));

    container.invalidate(pendingEncryptedSendsProvider);
    final after = add(container);
    await tester.pump(const Duration(minutes: 49));
    end(container, after, const ['0xb']);
    await tester.pump(const Duration(minutes: 2));

    expect(listed(container), [after]);
    // Inside the test, so the hour of the send still listed is not left
    // waiting when it ends.
    container.dispose();
  });
}
