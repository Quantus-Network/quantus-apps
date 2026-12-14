part of 'encrypted_account_service.dart';

extension ViewingAccount on EncryptedAccountService {
  Future<ClaimResult> sendOffline({
    required WormholeSpendPlan plan,
    required String recipientAddress,
    required String circuitBinsDir,
    required ClaimProgressCallback onProgress,
    required ZkExchange exchange,
    required IsCancelledCallback isCancelled,
    required void Function(String) onTransactionSubmitted,
  }) async {
    final state = await load();
    final book = state.coverage!.book;
    if (plan.batches.any((batch) => batch.any((a) => a.changeScaled > 0))) {
      zkCheck(state.nextChangeIndex < book.branches.last.length, 'Import more change addresses');
    }
    zkCheck(state.canSpend(plan) && !book.values.containsKey(recipientAddress), 'Stale or invalid payment');
    var changeIndex = state.nextChangeIndex;
    final hashes = <String>[];
    var paid = BigInt.zero;
    var inputs = 0;
    try {
      for (final (i, batch) in plan.batches.indexed) {
        if (isCancelled()) throw const ClaimCancelled();
        final hasChange = batch.any((a) => a.changeScaled != 0);
        final pending = await _sendService.prepareOffline(
          book,
          batch,
          recipientAddress,
          hasChange ? changeIndex++ : null,
          i + 1,
          plan.batches.length,
        );
        if (isCancelled()) throw const ClaimCancelled();
        await updateBook(book.account, (b) {
          final reserved = b.pending.expand((p) => p.nullifiers).toSet();
          zkCheck(
            !pending.nullifiers.any(reserved.contains) &&
                (!hasChange || !b.pending.any((p) => p.changeIndex == pending.changeIndex)),
            'Already reserved',
          );
          b.pending.add(pending);
        });
        onProgress(ClaimProgressItem(step: 4, title: 'Cold wallet', completed: i, total: plan.batches.length));
        await completeOffline(pending, exchange, circuitBinsDir, isCancelled, (hash) {
          hashes.add(hash);
          onTransactionSubmitted(hash);
        });
        inputs += batch.length;
        paid += wormholeTokenFromScaled(batch.fold<int>(0, (s, a) => s + a.recipientScaled));
        onProgress(ClaimProgressItem(step: 6, title: 'Submitted', completed: i + 1, total: plan.batches.length));
      }
    } on ClaimCancelled {
      if (hashes.isEmpty) rethrow;
    }
    return ClaimResult(
      totalWithdrawn: paid,
      transfersProcessed: inputs,
      batchesSubmitted: hashes.length,
      txHashes: hashes,
      cancelled: hashes.length < plan.batches.length,
    );
  }

  Future<void> completeOffline(
    ZkReservation pending,
    ZkExchange exchange,
    String dir,
    IsCancelledCallback cancelled,
    void Function(String) submitted,
  ) async {
    if (cancelled()) throw const ClaimCancelled();
    final reply = await exchange(pending.request);
    if (reply == null || cancelled()) throw const ClaimCancelled();
    _checkNotDisposed();
    final book = (await getBook!())!;
    zkCheck(
      book.pending.any((p) => p.request.fingerprint == pending.request.fingerprint && p.transaction == null),
      'No matching payment',
    );
    final hash = await _sendService.submitOffline(book, pending, reply, dir, () => _disposed || cancelled());
    submitted(hash);
    await updateBook(book.account, (b) {
      b.pending.singleWhere((p) => p.request.fingerprint == pending.request.fingerprint).transaction = hash;
    });
  }

  Future<String> viewingReceiveAddress(String account) async {
    final state = await load();
    zkCheck(state.accountId == account && state.coverage != null, 'Viewing account changed');
    final book = state.coverage!.book;
    zkCheck(state.nextIndex < book.branches.first.length, 'Import more receive addresses');
    return book.branches.first[state.nextIndex];
  }

  Future<void> updateBook(String account, void Function(ZkBook book) update) => _withStateLock(() async {
    _checkNotDisposed();
    final book = await getBook!();
    zkCheck(book != null && book.account == account, 'Viewing account changed');
    update(book!);
    _checkNotDisposed();
    await saveBook!(book);
  });

  Future<EncryptedAccountState> _loadViewing(ZkBook book, IsCancelledCallback? cancelled) async {
    final (:height, :coverage) = await _utxoService.scanViewingBook(book);
    final used = coverage.counters.entries.where((e) => e.value > BigInt.zero).map((e) => e.key).toList();
    final transfers = used.isEmpty
        ? <String, List<WormholeTransfer>>{}
        : (await _utxoService.getTransfersToMany(used, isCancelled: cancelled)).byAddress;
    final received = <WormholeUtxo>[];
    for (final (branch, addresses) in book.branches.indexed) {
      for (final (index, address) in addresses.indexed) {
        final owner = WormholeAddressInfo(index: index, isChange: branch == 1, address: address, secretHex: '');
        final counts = <BigInt>{};
        for (final transfer in transfers[address] ?? const <WormholeTransfer>[]) {
          if (transfer.blockHeight > height) continue;
          zkCheck(
            transfer.toId == address &&
                transfer.transferCount < coverage.counters[address]! &&
                counts.add(transfer.transferCount),
            'Inconsistent transfer history',
          );
          final n = book.lookup(address, transfer.transferCount);
          if (n == null) {
            (coverage.missing[address] ??= {}).add(transfer.transferCount);
          } else {
            received.add(WormholeUtxo(transfer: transfer, owner: owner, nullifierHex: n));
          }
        }
      }
    }
    final spends = await _utxoService.viewingSpends(received);
    _checkNotDisposed();
    final settled = book.pending
        .where((p) => p.nullifiers.every(spends.containsKey) || (!coverage.updating && height > p.height + 4096))
        .map((p) => p.request.fingerprint)
        .toSet();
    if (settled.isNotEmpty) {
      void prune(ZkBook b) => b.pending.removeWhere((p) => settled.contains(p.request.fingerprint));
      await updateBook(book.account, prune);
      prune(book);
    }
    final reserved = book.pending.expand((p) => p.nullifiers).toSet();
    var changeIndex = coverage.nextIndex(1);
    var pending = BigInt.zero;
    for (final p in book.pending) {
      final index = p.changeIndex;
      if (index == null) continue;
      if (index >= changeIndex) changeIndex = index + 1;
      if (p.transaction != null && coverage.counters[book.branches.last[index]] == BigInt.zero) {
        pending += wormholeTokenFromScaled(p.change);
      }
    }
    return EncryptedAccountState(
      accountId: book.account,
      coverage: coverage,
      ownAddresses: book.values.keys.toSet(),
      received: received,
      spends: spends,
      utxos: received.where((u) => !reserved.contains(u.nullifierHex) && !spends.containsKey(u.nullifierHex)).toList(),
      pendingChangeToken: pending,
      nextIndex: coverage.nextIndex(0),
      nextChangeIndex: changeIndex,
    );
  }
}
