import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// An Encrypted send of this session that its account's history may not
/// hold yet: listed as [event] from the moment it starts until the history
/// holds every transaction it handed to the chain, or for at most
/// [EncryptedAccountService.pendingSpendExpiry] after it ended, when its
/// spend is taken to have failed.
@immutable
class PendingEncryptedSend {
  const PendingEncryptedSend({
    required this.walletIndex,
    required this.event,
    this.txHashes = const [],
    this.hasEnded = false,
  });

  /// The wallet whose Encrypted account sends.
  final int walletIndex;

  /// Its row: from the Encrypted account to the recipient, what it pays and
  /// its fee, under the hash of the latest transaction handed over.
  final PendingTransactionEvent event;

  /// The transaction of each batch handed to the chain, in order.
  final List<String> txHashes;

  /// Whether it hands over nothing more: it finished, or stopped after some
  /// batches.
  final bool hasEnded;

  String get id => event.id;
}

/// The Encrypted sends of this session on their way, oldest first: each is
/// removed [EncryptedAccountService.pendingSpendExpiry] after it ended. A
/// wallet reset empties it.
final pendingEncryptedSendsProvider = NotifierProvider<PendingEncryptedSendsNotifier, List<PendingEncryptedSend>>(
  PendingEncryptedSendsNotifier.new,
);

/// A send's changes come from its proving, which may end after a wallet reset
/// has replaced this list with an empty one: a change for the list it was
/// made in is then dropped, its rows having gone with it.
class PendingEncryptedSendsNotifier extends Notifier<List<PendingEncryptedSend>> {
  /// The removal of each send that ended, by its id.
  final _removals = <String, Timer>{};

  @override
  List<PendingEncryptedSend> build() {
    ref.onDispose(() {
      for (final removal in _removals.values) {
        removal.cancel();
      }
    });
    return const [];
  }

  /// Lists a send of [amount] and [fee] from the Encrypted account
  /// [accountId] of wallet [walletIndex] to [recipient], starting now, and
  /// answers the id it is listed by.
  String add({
    required int walletIndex,
    required String accountId,
    required String recipient,
    required BigInt amount,
    required BigInt fee,
  }) {
    final now = DateTime.now();
    final send = PendingEncryptedSend(
      walletIndex: walletIndex,
      event: PendingTransactionEvent(
        tempId: 'encrypted_${now.microsecondsSinceEpoch}',
        from: accountId,
        to: recipient,
        amount: amount,
        timestamp: now,
        fee: fee,
      ),
    );
    state = [...state, send];
    return send.id;
  }

  /// Notes that the send [id] handed the transaction [txHash] to the chain.
  void handedOver(String id, String txHash) => _change(
    id,
    (send) => PendingEncryptedSend(
      walletIndex: send.walletIndex,
      event: send.event.copyWith(transactionState: TransactionState.pending, extrinsicHash: txHash),
      txHashes: [...send.txHashes, txHash],
    ),
  );

  /// Notes that the send [id] hands over nothing more: [txHashes] went out,
  /// paying [amount] for [fee]. With none, nothing went out, and it is no
  /// longer listed; otherwise it is removed once
  /// [EncryptedAccountService.pendingSpendExpiry] has passed.
  void end(String id, {required List<String> txHashes, required BigInt amount, required BigInt fee}) {
    if (!ref.mounted) return;
    if (txHashes.isEmpty) {
      _remove(id);
      return;
    }
    _removals[id] = Timer(EncryptedAccountService.pendingSpendExpiry, () => _remove(id));
    _change(
      id,
      (send) => PendingEncryptedSend(
        walletIndex: send.walletIndex,
        event: send.event.copyWith(
          transactionState: TransactionState.pending,
          extrinsicHash: txHashes.last,
          amount: amount,
          fee: fee,
        ),
        txHashes: txHashes,
        hasEnded: true,
      ),
    );
  }

  void _remove(String id) {
    if (!ref.mounted) return;
    _removals.remove(id);
    state = [
      for (final send in state)
        if (send.id != id) send,
    ];
  }

  void _change(String id, PendingEncryptedSend Function(PendingEncryptedSend send) change) {
    if (!ref.mounted) return;
    state = [for (final send in state) send.id == id ? change(send) : send];
  }
}

/// What the Encrypted account of wallet [walletIndex] lists: its [history],
/// and its [sends] the history does not hold whole yet, as pending
/// transactions. While a send's own row stands for its batches, a history
/// row is listed without them: of its other batches alone, or not at all.
({List<PendingTransactionEvent> pending, List<TransactionEvent> settled}) encryptedActivityOf(
  int walletIndex,
  List<TransactionEvent> history,
  List<PendingEncryptedSend> sends,
) {
  Iterable<String> hashesOf(TransactionEvent tx) => switch (tx) {
    WormholeTransferEvent(:final batches) when batches.isNotEmpty => batches.map((batch) => batch.extrinsicId),
    _ => [?tx.extrinsicHash],
  };
  final indexed = {for (final tx in history) ...hashesOf(tx)};
  final pending = [
    for (final send in sends)
      if (send.walletIndex == walletIndex && !(send.hasEnded && send.txHashes.every(indexed.contains))) send,
  ];
  final standingFor = {for (final send in pending) ...send.txHashes};
  return (
    pending: [for (final send in pending) send.event],
    settled: [for (final tx in history) ?_without(tx, standingFor)],
  );
}

/// [tx] without the batches in [standingFor]: itself when it has none of
/// them, null when it is all of them, and otherwise a row of the rest, as the
/// history lists a send of those batches alone.
TransactionEvent? _without(TransactionEvent tx, Set<String> standingFor) {
  if (tx is! WormholeTransferEvent || !tx.batches.any((batch) => standingFor.contains(batch.extrinsicId))) return tx;
  final rest = [
    for (final batch in tx.batches)
      if (!standingFor.contains(batch.extrinsicId)) batch,
  ];
  if (rest.isEmpty) return null;
  return WormholeTransferEvent(
    id: rest.last.extrinsicId,
    from: tx.from,
    to: tx.to,
    amount: rest.fold(BigInt.zero, (sum, batch) => sum + batch.sentToken),
    timestamp: rest.last.timestamp,
    fee: rest.fold(BigInt.zero, (sum, batch) => sum + batch.feeToken),
    extrinsicHash: rest.last.extrinsicId,
    blockNumber: rest.last.blockHeight,
    batches: rest,
  );
}
