part of 'wormhole_send_service.dart';

extension OfflineProofTransport on WormholeSendService {
  List<Uint8List> _raw(List<String> values) => [
    for (final value in values) Uint8List.fromList(hex.decode(value.substring(2))),
  ];

  Future<ZkReservation> prepareOffline(
    ZkBook book,
    List<WormholeLeafAssignment> batch,
    String recipient,
    int? changeIndex,
    int number,
    int total,
  ) async {
    zkCheck(changeIndex == null || changeIndex < book.branches.last.length, 'Import more change addresses');
    final op = WormholeOperation._(null);
    final ns = batch.map((a) => a.utxo.nullifierHex).toList();
    await _utxoService.checkNetwork(book.genesis);
    await _utxoService.checkUnspent(_raw(ns));
    final hash = await _getBestBlockHash(op);
    final header = await _getBlockHeader(op, hash);
    final height = WormholeSendService._hexToInt(header['number'] as String);
    Uint8List? root;
    int? depth;
    final inputs = BytesBuilder();
    for (final assignment in batch) {
      final u = assignment.utxo;
      final t = u.transfer;
      final owner = u.owner;
      final path = await _getZkMerkleProof(op, t.leafIndex, hash);
      final leaf = WormholeSendService._toBytes(path['leaf_data']);
      final r = ZkReader(leaf);
      zkCheck(
        t.blockHeight <= height &&
            BigInt.from(path['leaf_index'] as int) == t.leafIndex &&
            listEquals(r.take(32), getAccountId32(owner.address)) &&
            r.unsigned(8) == t.transferCount &&
            r.number(4) == 0 &&
            r.unsigned(16) == t.amount &&
            book.lookup(owner.address, t.transferCount) == u.nullifierHex,
        'Deposit differs from reviewed input',
      );
      r.finish();
      final current = WormholeSendService._toBytes(path['root']);
      root ??= current;
      depth ??= path['depth'] as int;
      final siblings = WormholeSendService._flattenSiblings(path['siblings'] as List);
      zkCheck(
        root.length == 32 && listEquals(root, current) && depth == path['depth'] && siblings.length == depth * 96,
        'Inconsistent Merkle paths',
      );
      // Rust recomputes the leaf hash from the deposit and verifies the entire path.
      inputs.add([owner.isChange ? 1 : 0, ...zkNumber(owner.index, 4), ...leaf, ...siblings]);
    }
    final amount = batch.fold<int>(0, (n, a) => n + a.recipientScaled);
    final body = Uint8List.fromList([
      ...zkNonce(),
      ...zkNumber(number, 2),
      ...zkNumber(total, 2),
      ...zkNumber(height, 4),
      ...WormholeSendService._hexBytes(hash),
      for (final key in ['parentHash', 'stateRoot', 'extrinsicsRoot'])
        ...WormholeSendService._hexBytes(header[key] as String),
      ...root!,
      ...WormholeSendService._encodeDigest(header['digest'] as Map<String, dynamic>),
      ...zkNumber(wormholeVolumeFeeBps, 4),
      ...getAccountId32(recipient),
      ...zkNumber(amount, 8),
      ...zkNumber(changeIndex ?? 0xffffffff, 4),
      batch.length,
      depth!,
      ...inputs.takeBytes(),
    ]);
    final review = await reviewOfflinePayment(body: body);
    zkCheck(
      review.change == batch.fold<int>(0, (s, a) => s + a.changeScaled) &&
          review.amount == amount &&
          listEquals(review.recipient, getAccountId32(recipient)) &&
          review.changeIndex == changeIndex &&
          review.inputs == batch.length &&
          review.height == height &&
          review.batch == number &&
          review.batches == total,
      'Payment amount mismatch',
    );
    return ZkReservation(ZkMessage(ZkKind.payment, book.genesis, book.account, body), ns, review);
  }

  Future<String> submitOffline(
    ZkBook book,
    ZkReservation pending,
    ZkMessage reply,
    String dir,
    IsCancelledCallback cancelled,
  ) async {
    final request = pending.request;
    zkCheck(request.genesis == book.genesis && request.account == book.account, 'Wrong payment account');
    final reader = request.response(reply, ZkKind.proof);
    final proof = reader.take(151156);
    reader.finish();
    final index = pending.changeIndex;
    final change = index == null ? Uint8List(32) : getAccountId32(book.branches.last[index]);
    final ns = _raw(pending.nullifiers);
    await CircuitManager().ensureAt(dir);
    await verifyOfflinePayment(body: request.body, proof: proof, change: change, nullifiers: ns, binsDir: dir);
    final op = WormholeOperation._(null);
    await _utxoService.checkNetwork(book.genesis);
    final anchor = await _rpcCall(op, 'chain_getBlockHash', [pending.height]);
    final tip = await _getBlockHeader(op, await _getBestBlockHash(op));
    final height = WormholeSendService._hexToInt(tip['number'] as String);
    zkCheck(
      height >= pending.height &&
          height - pending.height < 4080 &&
          anchor == '0x${hex.encode(request.body.sublist(24, 56))}',
      'Anchor expired or replaced',
    );
    await _utxoService.checkUnspent(ns);
    if (cancelled()) throw const ClaimCancelled();
    return _submitExtrinsic(op, proof);
  }
}
