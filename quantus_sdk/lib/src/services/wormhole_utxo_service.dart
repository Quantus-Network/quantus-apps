import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:flutter/foundation.dart' show protected, visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:polkadart/polkadart.dart' show StateApi;
import 'package:quantus_sdk/generated/bell/pallets/wormhole.dart' as pallet;
import 'package:quantus_sdk/src/models/zk_message.dart';
import 'package:quantus_sdk/src/rust/api/wormhole.dart' as wormhole_ffi;
import 'package:quantus_sdk/src/services/hd_wallet_service.dart';
import 'package:quantus_sdk/src/services/network/redundant_endpoint.dart';
import 'package:quantus_sdk/src/services/substrate_service.dart';
import 'package:quantus_sdk/src/utils/print.dart';

/// Pallet the indexer records on the extrinsic of a transfer a proof paid out.
const String wormholePallet = 'Wormhole';

/// A transfer into one of the wallet's addresses: a leaf of the wormhole trie,
/// whatever paid it.
class WormholeTransfer {
  final String id;
  final int blockHeight;
  final DateTime timestamp;
  final String fromId;
  final String toId;
  final BigInt amount;
  final String toHash;
  final BigInt leafIndex;
  final BigInt transferCount;

  /// Hash of the extrinsic that paid this transfer; empty for mining rewards
  /// and genesis leaves, which no extrinsic produces.
  final String extrinsicId;

  /// True when a wormhole proof paid it: the receipt of an encrypted send, or
  /// change from one of this wallet's own.
  final bool viaWormhole;

  const WormholeTransfer({
    required this.id,
    required this.blockHeight,
    required this.timestamp,
    required this.fromId,
    required this.toId,
    required this.amount,
    required this.toHash,
    required this.leafIndex,
    required this.transferCount,
    required this.extrinsicId,
    required this.viaWormhole,
  });

  /// Reads an indexer row (which nests the pallet under `extrinsic`) or a
  /// cached one (which stores the flag).
  factory WormholeTransfer.fromJson(Map<String, dynamic> json) {
    return WormholeTransfer(
      id: json['id'] as String,
      blockHeight: json['blockHeight'] as int,
      timestamp: DateTime.parse(json['timestamp'] as String),
      fromId: json['fromId'] as String? ?? '',
      toId: json['toId'] as String? ?? '',
      amount: BigInt.parse(json['amount'] as String),
      toHash: json['toHash'] as String? ?? '',
      leafIndex: BigInt.parse(json['leafIndex'] as String),
      transferCount: BigInt.parse(json['transferCount'] as String),
      extrinsicId: json['extrinsicId'] as String? ?? '',
      viaWormhole:
          json['viaWormhole'] as bool? ?? (json['extrinsic'] as Map<String, dynamic>?)?['pallet'] == wormholePallet,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'blockHeight': blockHeight,
    'timestamp': timestamp.toIso8601String(),
    'fromId': fromId,
    'toId': toId,
    'amount': amount.toString(),
    'toHash': toHash,
    'leafIndex': leafIndex.toString(),
    'transferCount': transferCount.toString(),
    'extrinsicId': extrinsicId,
    'viaWormhole': viaWormhole,
  };

  @override
  String toString() =>
      'WormholeTransfer{id: $id, block: $blockHeight, amount: $amount, '
      'leafIndex: $leafIndex, transferCount: $transferCount}';
}

/// Position of the last row already fetched in the `(block_height asc, id asc)`
/// transfer order; the next page starts strictly after it.
class WormholeTransferCursor {
  final int blockHeight;
  final String id;

  const WormholeTransferCursor({required this.blockHeight, required this.id});

  WormholeTransferCursor.afterTransfer(WormholeTransfer transfer)
    : this(blockHeight: transfer.blockHeight, id: transfer.id);

  @override
  String toString() => 'WormholeTransferCursor(block: $blockHeight, id: $id)';
}

/// One page of transfers into [toAddress] above [afterBlock]; with [after]
/// set, the page strictly after that cursor.
class TransferPageRequest {
  final String toAddress;
  final int afterBlock;
  final WormholeTransferCursor? after;

  const TransferPageRequest({required this.toAddress, required this.afterBlock, this.after});

  /// The page following a full one that ended with [last].
  TransferPageRequest next(WormholeTransfer last) => TransferPageRequest(
    toAddress: toAddress,
    afterBlock: afterBlock,
    after: WormholeTransferCursor.afterTransfer(last),
  );

  @override
  String toString() => 'TransferPageRequest(to: $toAddress, afterBlock: $afterBlock, after: $after)';
}

/// One HD-derived wormhole address (index in the wormhole derivation sequence,
/// with [isChange] selecting the change branch of the derivation path) together
/// with the secret needed to compute nullifiers and spend proofs.
///
/// [secretHex] is required on input to [WormholeUtxoService.getUnspentUtxos]
/// (nullifier computation) but is always blanked on the [WormholeUtxo.owner]
/// of returned UTXOs: UTXOs are kept in long-lived app state, and secrets are
/// never cached — spenders re-derive from [index]/[isChange] when needed (M11).
class WormholeAddressInfo {
  final int index;
  final bool isChange;
  final String address;
  final String secretHex;

  const WormholeAddressInfo({
    required this.index,
    this.isChange = false,
    required this.address,
    required this.secretHex,
  });
}

/// A wormhole transfer together with the address that owns it.
class WormholeUtxo {
  final WormholeTransfer transfer;
  final WormholeAddressInfo owner;
  final String nullifierHex;

  const WormholeUtxo({required this.transfer, required this.owner, required this.nullifierHex});

  BigInt get amount => transfer.amount;
}

/// One exit of a wormhole proof. [id] is also the id of the [WormholeTransfer]
/// the exit created for its recipient.
class WormholeOutput {
  final String id;
  final String exitAccountId;
  final BigInt amount;

  const WormholeOutput({required this.id, required this.exitAccountId, required this.amount});

  factory WormholeOutput.fromJson(Map<String, dynamic> json) => WormholeOutput(
    id: json['id'] as String,
    exitAccountId: json['exitAccountId'] as String,
    amount: BigInt.parse(json['amount'] as String),
  );

  Map<String, dynamic> toJson() => {'id': id, 'exitAccountId': exitAccountId, 'amount': amount.toString()};
}

/// The proof extrinsic that consumed a nullifier, with every exit it paid.
/// [call] is the pallet call that settled it: a private batch is one client's
/// proof, a public batch bundles several clients' private batches.
class WormholeSpend {
  static const String privateBatchCall = 'verify_private_batch';

  /// [privateBatchCall] and its name before the public batch existed
  /// (renamed in the runtime on 2026-07-22; only testnet history has it).
  static const Set<String> privateBatchCalls = {privateBatchCall, 'verify_aggregated_proof'};

  final String extrinsicId;
  final int blockHeight;
  final DateTime timestamp;
  final String call;
  final List<WormholeOutput> outputs;

  /// Author of the block that settled the proof. The runtime mints the
  /// miner's share of the volume fee to this account, and the indexer lists
  /// that mint among [outputs] like any exit. Null when the spend was cached
  /// before this was recorded; such entries are re-queried on the next scan.
  final String? blockAuthor;

  const WormholeSpend({
    required this.extrinsicId,
    required this.blockHeight,
    required this.timestamp,
    required this.call,
    required this.outputs,
    this.blockAuthor,
  });

  /// Chain order of this spend: exit ids are `<block>-<hash>-<event index>`,
  /// zero-padded, so the earliest one sorts spends across and within blocks.
  String get position => outputs.map((o) => o.id).reduce((a, b) => a.compareTo(b) <= 0 ? a : b);

  factory WormholeSpend.fromJson(Map<String, dynamic> json) => WormholeSpend(
    extrinsicId: json['extrinsicId'] as String,
    blockHeight: json['blockHeight'] as int,
    timestamp: DateTime.parse(json['timestamp'] as String),
    call: json['call'] as String,
    outputs: [for (final o in json['outputs'] as List<dynamic>) WormholeOutput.fromJson(o as Map<String, dynamic>)],
    blockAuthor: json['blockAuthor'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'extrinsicId': extrinsicId,
    'blockHeight': blockHeight,
    'timestamp': timestamp.toIso8601String(),
    'call': call,
    'outputs': outputs.map((o) => o.toJson()).toList(),
    'blockAuthor': ?blockAuthor,
  };
}

/// Everything the indexer knows about a set of wormhole addresses: every
/// transfer they ever received and, for each spent one, the spend that
/// consumed it (keyed by nullifier hex).
class WormholeUtxoResult {
  final List<WormholeUtxo> received;
  final Map<String, WormholeSpend> spends;

  const WormholeUtxoResult({required this.received, required this.spends});

  List<WormholeUtxo> get utxos => received.where((u) => !spends.containsKey(u.nullifierHex)).toList();
}

typedef WormholeProgressCallback = void Function(int phase, int completed, {int? total});

/// Returns true if the caller wants the in-progress operation to abort.
typedef IsCancelledCallback = bool Function();

/// Thrown when an [IsCancelledCallback] returns true mid-flight.
class WormholeOperationCancelled implements Exception {
  const WormholeOperationCancelled();
  @override
  String toString() => 'Wormhole operation cancelled by caller';
}

class WormholeUtxoService {
  @visibleForTesting
  static const int transferPageSize = 300;

  /// Generation of both on-disk caches; bump on any format change. v3 keys the
  /// files by network as well as address, so Planck-era files are dropped
  /// instead of being read against mainnet; v6 records each transfer's
  /// timestamp and extrinsic and each spent nullifier's spend; v7 flags the
  /// transfers a wormhole proof paid; v8 bounds the scan watermark by the
  /// indexer's height — earlier watermarks could have passed receipts the
  /// indexer had not committed yet, so those files are rescanned.
  @visibleForTesting
  static const int cacheVersion = 8;
  static const int _nullifierBatchSize = 300;
  static const int _reorgDepth = 180;

  /// Addresses paged in one indexer request (see [transfersDocument]). An
  /// account that has sent many times owns one change address per send, so
  /// one request per address made every load pay one round trip per past
  /// send; a request of this many aliases returns up to
  /// `transferFetchBatchSize * transferPageSize` rows.
  @visibleForTesting
  static const int transferFetchBatchSize = 20;

  /// Transfer requests in flight at the same time.
  @visibleForTesting
  static const int transferFetchConcurrency = 6;

  static const String _transferSelection = r'''
    id
    blockHeight: block_height
    timestamp
    fromId: from_id
    toId: to_id
    amount
    toHash: to_hash
    leafIndex: leaf_index
    transferCount: transfer_count
    extrinsicId: extrinsic_id
    extrinsic { pallet }''';

  /// Alias under which the [i]th request's page comes back.
  static String _pageAlias(int i) => 't$i';

  /// One document that pages several addresses at once, one aliased
  /// `transfer` field per request, so a load pays one round trip per
  /// [transferFetchBatchSize] addresses instead of one per address.
  ///
  /// Each field filters and orders on scalar columns only so Postgres can
  /// walk the `(to_id, block_height, id)` index in output order; a nested
  /// `to { id }` or `block { height }` predicate would force a join and a
  /// sort.
  ///
  /// Still one address per field, never an `_in` over all of them: Hasura
  /// renders `_in` as `to_id = ANY(array)`, and with `ORDER BY block_height,
  /// id` the planner then refuses the composite index (live Planck: parallel
  /// seq scan over 2.4M rows + top-N sort, ~900ms, for a 1M-row inbox)
  /// whereas `_eq` is an index-only range scan that stops at
  /// [transferPageSize] rows (~2ms).
  ///
  /// A first page takes rows above the request's `afterBlock`; a later page
  /// takes rows strictly after its `(block_height, id)` cursor, written as
  /// `height >= h AND NOT (height = h AND id <= id)` rather than an `_or` so
  /// the planner keeps a single ordered index range scan instead of a
  /// BitmapOr followed by a sort. The cursor row is itself above
  /// `afterBlock`, so that bound is implied.
  @visibleForTesting
  static String transfersDocument(List<TransferPageRequest> requests) {
    final declarations = <String>[r'$limit: Int!'];
    final fields = <String>[];
    for (var i = 0; i < requests.length; i++) {
      final after = requests[i].after;
      declarations.add('\$to$i: String!');
      final String where;
      if (after == null) {
        declarations.add('\$afterBlock$i: Int!');
        where = '{ to_id: {_eq: \$to$i}, block_height: {_gt: \$afterBlock$i} }';
      } else {
        declarations.add('\$cursorHeight$i: Int!');
        declarations.add('\$cursorId$i: String!');
        where =
            '{\n'
            '      to_id: {_eq: \$to$i}\n'
            '      block_height: {_gte: \$cursorHeight$i}\n'
            '      _not: {block_height: {_eq: \$cursorHeight$i}, id: {_lte: \$cursorId$i}}\n'
            '    }';
      }
      fields.add(
        '  ${_pageAlias(i)}: transfer(\n'
        '    where: $where\n'
        '    order_by: [{block_height: asc}, {id: asc}]\n'
        '    limit: \$limit\n'
        '  ) {\n'
        '$_transferSelection\n'
        '  }',
      );
    }
    return 'query Transfers(${declarations.join(', ')}) {\n${fields.join('\n')}\n}';
  }

  static Map<String, dynamic> _transfersVariables(List<TransferPageRequest> requests, int limit) {
    final variables = <String, dynamic>{'limit': limit};
    for (var i = 0; i < requests.length; i++) {
      final request = requests[i];
      variables['to$i'] = request.toAddress;
      final after = request.after;
      if (after == null) {
        variables['afterBlock$i'] = request.afterBlock;
      } else {
        variables['cursorHeight$i'] = after.blockHeight;
        variables['cursorId$i'] = after.id;
      }
    }
    return variables;
  }

  final GraphQlEndpointService _graphQlEndpoint;
  final RpcEndpointService _rpcEndpoint;

  /// Defaults to the app-wide endpoints; pass both to discover on another chain.
  WormholeUtxoService({GraphQlEndpointService? graphQl, RpcEndpointService? rpc})
    : _graphQlEndpoint = graphQl ?? GraphQlEndpointService(),
      _rpcEndpoint = rpc ?? RpcEndpointService();

  static void _log(String msg) => quantusPrint('[WormholeUtxo] $msg');

  static String _addressHash(Uint8List raw32) => wormhole_ffi.computeAddressHashHex(rawAddress: raw32);

  static String _addressHashOf(String ss58Address) => _addressHash(Uint8List.fromList(getAccountId32(ss58Address)));

  static void _throwIfCancelled(IsCancelledCallback? isCancelled) {
    if (isCancelled?.call() == true) throw const WormholeOperationCancelled();
  }

  // --- Cache ---

  static const int _idLength = 16;

  String? _networkId;

  /// Namespace of this chain's caches: the first 16 hex chars of its genesis
  /// hash, so a chain switch never reads another chain's transfers, scan
  /// height, or spent nullifiers. Fetched once per instance.
  @visibleForTesting
  Future<String> networkId() async {
    if (_networkId != null) return _networkId!;
    final result = await _rpc('chain_getBlockHash', [0]);
    final hash = result is String ? result.replaceFirst('0x', '') : '';
    if (hash.length < _idLength) throw Exception('chain_getBlockHash(0) returned no genesis hash: $result');
    return _networkId = hash.substring(0, _idLength);
  }

  static String _cachePrefix(String addressHash) => addressHash.substring(0, _idLength);

  static String _cacheName(String kind, String networkId, String prefix) =>
      'wormhole_${kind}_v${cacheVersion}_${networkId}_$prefix.json';

  /// Matches every generation of [prefix]'s cache files, including a `.tmp`
  /// left behind by an interrupted [_writeAtomically].
  static bool _isCacheFileFor(String name, String prefix) =>
      (name.startsWith('wormhole_cache_') || name.startsWith('wormhole_nullifiers')) &&
      (name.endsWith('_$prefix.json') || name.endsWith('_$prefix.json.tmp'));

  static final RegExp _currentGeneration = RegExp(
    '^wormhole_(cache|nullifiers)_v${cacheVersion}_[0-9a-fA-F]{$_idLength}_[0-9a-fA-F]{$_idLength}\\.json\$',
  );

  static String _fileName(FileSystemEntity entity) =>
      entity.uri.pathSegments.isEmpty ? entity.path : entity.uri.pathSegments.last;

  Future<File> _cacheFile(String kind, String addressHash) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/${_cacheName(kind, await networkId(), _cachePrefix(addressHash))}');
  }

  /// Write-then-rename, so a reader (or a second scan of the same wallet)
  /// never sees a half-written file. A torn cache would be dropped on load
  /// and silently force a rescan from genesis.
  static Future<void> _writeAtomically(File file, String contents) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(contents, flush: true);
    await tmp.rename(file.path);
  }

  /// Deletes every cache file of [addressHash] from an earlier generation.
  /// Current-generation files of other networks stay, so switching chains
  /// back and forth does not rescan.
  @visibleForTesting
  static Future<void> deleteStaleCaches(String addressHash) => deleteStaleCachesFor([addressHash]);

  /// [deleteStaleCaches] for many addresses with a single directory listing.
  static Future<void> deleteStaleCachesFor(Iterable<String> addressHashes) async {
    try {
      final prefixes = addressHashes.map(_cachePrefix).toSet();
      if (prefixes.isEmpty) return;
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = _fileName(entity);
        if (prefixes.any((p) => _isCacheFileFor(name, p)) && !_currentGeneration.hasMatch(name)) {
          await entity.delete();
          _log('Deleted stale cache: $name');
        }
      }
    } catch (e) {
      _log('Stale cache delete failed (non-fatal): $e');
    }
  }

  /// Reads the transfer cache of one address; callers sweep stale
  /// generations first ([deleteStaleCachesFor]) so a scan of many addresses
  /// lists the cache directory once rather than once per address.
  Future<_TransferCache> _loadTransferCache(String addressHash) async {
    try {
      final file = await _cacheFile('cache', addressHash);
      if (!await file.exists()) return _TransferCache.empty();
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return _TransferCache.fromJson(json);
    } catch (e) {
      _log('Transfer cache load failed: $e');
      return _TransferCache.empty();
    }
  }

  @visibleForTesting
  Future<int> cachedTransferHeight(String addressHash) async {
    await deleteStaleCaches(addressHash);
    return (await _loadTransferCache(addressHash)).cachedUpToBlock;
  }

  Future<void> _saveTransferCache(String addressHash, _TransferCache cache) async {
    try {
      await _writeAtomically(await _cacheFile('cache', addressHash), jsonEncode(cache.toJson()));
      _log('Transfer cache saved: ${cache.transfers.length} transfers up to block ${cache.cachedUpToBlock}');
    } catch (e) {
      _log('Transfer cache save failed: $e');
    }
  }

  @visibleForTesting
  Future<Map<String, WormholeSpend>> loadSpentNullifiers(String addressHash) async {
    await deleteStaleCaches(addressHash);
    return _loadSpentNullifiers(addressHash);
  }

  Future<Map<String, WormholeSpend>> _loadSpentNullifiers(String addressHash) async {
    try {
      final file = await _cacheFile('nullifiers', addressHash);
      if (!await file.exists()) return {};
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return json.map((nullifier, spend) => MapEntry(nullifier, WormholeSpend.fromJson(spend as Map<String, dynamic>)));
    } catch (e) {
      _log('Nullifier cache load failed: $e');
      return {};
    }
  }

  @visibleForTesting
  Future<void> saveSpentNullifiers(String addressHash, Map<String, WormholeSpend> spent) async {
    try {
      await _writeAtomically(
        await _cacheFile('nullifiers', addressHash),
        jsonEncode(spent.map((nullifier, spend) => MapEntry(nullifier, spend.toJson()))),
      );
      _log('Nullifier cache saved: ${spent.length} spent nullifiers');
    } catch (e) {
      _log('Nullifier cache save failed: $e');
    }
  }

  /// Deletes transfer / nullifier caches only for the given [addresses].
  static Future<void> clearCachesForAddresses(List<String> addresses) async {
    try {
      final prefixes = addresses.map((a) => _cachePrefix(_addressHashOf(a))).toSet();
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) return;
      var deleted = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = _fileName(entity);
        if (prefixes.any((p) => _isCacheFileFor(name, p))) {
          await entity.delete();
          deleted++;
        }
      }
      _log('clearCachesForAddresses: deleted $deleted file(s) for ${addresses.length} addresses');
    } catch (e) {
      _log('clearCachesForAddresses failed (non-fatal): $e');
    }
  }

  /// Deletes every on-disk wormhole transfer / nullifier cache. Call on logout
  /// so a new wallet never reuses another wallet's UTXO discovery state.
  static Future<void> clearAllCaches() async {
    try {
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) return;
      var deleted = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = _fileName(entity);
        if (name.startsWith('wormhole_cache_') || name.startsWith('wormhole_nullifiers')) {
          await entity.delete();
          deleted++;
        }
      }
      _log('clearAllCaches: deleted $deleted file(s)');
    } catch (e) {
      _log('clearAllCaches failed (non-fatal): $e');
    }
  }

  // --- RPC ---

  Future<void> checkNetwork(String genesis) async {
    zkCheck(await _rpc('chain_getBlockHash', [0]) == '0x$genesis', 'Wrong viewing network');
  }

  pallet.Queries get _storageKeys => pallet.Queries(StateApi(_rpcEndpoint.providerFor(_rpcEndpoint.bestEndpointUrl)));

  Future<Map<String, String?>> _storageAt(Iterable<String> keys, String hash) async {
    final remaining = keys.toSet();
    final results = await _rpc('state_queryStorageAt', [remaining.toList(), hash]) as List;
    final block = results.single as Map;
    zkCheck(block['block'] == hash, 'Mismatched storage block');
    final values = <String, String?>{};
    for (final item in block['changes'] as List) {
      final key = item[0] as String;
      zkCheck(remaining.remove(key), 'Unexpected storage key');
      values[key] = item[1] as String?;
    }
    zkCheck(remaining.isEmpty, 'Incomplete storage response');
    return values;
  }

  Future<({int height, ZkCoverage coverage})> scanViewingBook(ZkBook book) async {
    await checkNetwork(book.genesis);
    final hash = await _rpc('chain_getBlockHash', []) as String;
    final header = await _rpc('chain_getHeader', [hash]) as Map;
    final height = int.parse(header['number'] as String);
    final queries = _storageKeys;
    final addresses = book.values.keys.toList();
    final counters = <String, BigInt>{};
    for (int i = 0; i < addresses.length; i += 100) {
      final keys = {
        for (final address in addresses.skip(i).take(100))
          '0x${hex.encode(queries.transferCountKey(getAccountId32(address)))}': address,
      };
      final values = await _storageAt(keys.keys, hash);
      for (final MapEntry(key: key, value: data) in values.entries) {
        final address = keys[key]!;
        if (data == null) {
          counters[address] = BigInt.zero;
        } else {
          zkCheck(data.length == 18 && data.startsWith('0x'), 'Invalid transfer count');
          counters[address] = ZkReader(Uint8List.fromList(hex.decode(data.substring(2)))).unsigned(8);
        }
      }
    }
    final coverage = ZkCoverage(book, counters);
    if (counters.values.any((n) => n > BigInt.zero)) {
      coverage.updating = await queryIndexedHeight() < height;
    }
    return (height: height, coverage: coverage);
  }

  Future<void> checkUnspent(List<Uint8List> nullifiers) async {
    final queries = _storageKeys;
    final keys = {for (final n in nullifiers) '0x${hex.encode(queries.usedNullifiersKey(n))}'};
    zkCheck(keys.length == nullifiers.length && keys.isNotEmpty, 'Invalid deposit selection');
    final hash = await _rpc('chain_getBlockHash', []) as String;
    final values = await _storageAt(keys, hash);
    zkCheck(values.values.every((data) => data == null || data == '0x00'), 'Deposit spent or invalid response');
  }

  Future<Map<String, WormholeSpend>> viewingSpends(List<WormholeUtxo> received) => checkNullifiersSpent([
    for (final u in received)
      (u.nullifierHex, _addressHash(Uint8List.fromList(hex.decode(u.nullifierHex.substring(2))))),
  ]);

  Future<dynamic> _rpc(String method, List<dynamic> params) async {
    final body = jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params});
    final response = await _rpcEndpoint.post(body: body);
    if (response.statusCode != 200) {
      throw Exception('$method HTTP ${response.statusCode}: ${response.body}');
    }
    final parsed = jsonDecode(response.body) as Map<String, dynamic>;
    if (parsed['error'] != null) {
      throw Exception('$method RPC error: ${parsed['error']}');
    }
    return parsed['result'];
  }

  /// Current chain head (best block) height. Throws if RPC fails — callers must
  /// not advance the cache from a fabricated value.
  Future<int> _getChainHeight() async {
    final result = await _rpc('chain_getHeader', []);
    final numberHex = result is Map ? result['number'] as String? : null;
    if (numberHex == null) {
      throw Exception('chain_getHeader returned no number: $result');
    }
    final height = int.parse(numberHex.replaceFirst('0x', ''), radix: 16);
    _log('Chain height from RPC: $height');
    return height;
  }

  // --- GraphQL queries ---

  /// Posts [query] and returns its `data`; HTTP and GraphQL errors throw,
  /// transient indexer failures are retried ([GraphQlEndpointService.query]).
  Future<Map<String, dynamic>> _graphQlData(String label, String query, Map<String, dynamic> variables) async {
    final sw = Stopwatch()..start();
    try {
      final data = await _graphQlEndpoint.query(document: query, variables: variables);
      _log('$label query: elapsed=${sw.elapsedMilliseconds}ms');
      return data;
    } catch (e) {
      _log('$label query FAILED after ${sw.elapsedMilliseconds}ms: $e');
      rethrow;
    }
  }

  /// Height of the newest block the indexer has committed. Transfers in
  /// blocks above it are not queryable yet, however far the chain is.
  @protected
  @visibleForTesting
  Future<int> queryIndexedHeight() async {
    final rows = await _graphQlRows(
      'indexed height',
      'query IndexedHeight { block(order_by: {height: desc}, limit: 1) { height } }',
      const {},
      'block',
    );
    return rows.isEmpty ? 0 : rows.single['height'] as int;
  }

  /// Posts [query] and returns the rows of its [field].
  Future<List<Map<String, dynamic>>> _graphQlRows(
    String label,
    String query,
    Map<String, dynamic> variables,
    String field,
  ) async {
    final data = await _graphQlData(label, query, variables);
    return ((data[field] as List<dynamic>?) ?? const []).cast<Map<String, dynamic>>();
  }

  /// One page per request, in request order, each in `(block_height, id)`
  /// order — all from a single indexer round trip ([transfersDocument]).
  @protected
  @visibleForTesting
  Future<List<List<WormholeTransfer>>> queryTransferPages(
    List<TransferPageRequest> requests, {
    int limit = transferPageSize,
  }) async {
    if (requests.isEmpty) return const [];
    _log('transfers query: ${requests.length} addresses, limit=$limit');
    final data = await _graphQlData('transfers', transfersDocument(requests), _transfersVariables(requests, limit));
    final pages = [
      for (var i = 0; i < requests.length; i++)
        ((data[_pageAlias(i)] as List<dynamic>?) ?? const [])
            .cast<Map<String, dynamic>>()
            .map(WormholeTransfer.fromJson)
            .toList(),
    ];
    _log('transfers query: received ${pages.fold<int>(0, (sum, p) => sum + p.length)} transfers');
    return pages;
  }

  /// Walks every transfer into each address of [afterBlockByAddress] above
  /// its block, following the `(block_height, id)` cursor of each full page.
  /// Pages are requested [transferFetchBatchSize] addresses at a time, up to
  /// [transferFetchConcurrency] requests in flight; each round asks only for
  /// the addresses whose last page was full.
  @visibleForTesting
  Future<Map<String, List<WormholeTransfer>>> fetchAllTransfersToMany(
    Map<String, int> afterBlockByAddress, {
    void Function(String address, int fetched)? onFetched,
    IsCancelledCallback? isCancelled,
  }) async {
    final totalSw = Stopwatch()..start();
    final all = <String, List<WormholeTransfer>>{for (final a in afterBlockByAddress.keys) a: []};
    var pending = [
      for (final e in afterBlockByAddress.entries) TransferPageRequest(toAddress: e.key, afterBlock: e.value),
    ];
    var round = 0;
    while (pending.isNotEmpty) {
      _throwIfCancelled(isCancelled);
      round++;
      final continuing = <TransferPageRequest>[];
      final batches = [
        for (var i = 0; i < pending.length; i += transferFetchBatchSize)
          pending.sublist(i, (i + transferFetchBatchSize).clamp(0, pending.length)),
      ];
      await _forEachConcurrently(batches, transferFetchConcurrency, (batch) async {
        _throwIfCancelled(isCancelled);
        final pages = await queryTransferPages(batch, limit: transferPageSize);
        if (pages.length != batch.length) {
          throw StateError('Indexer returned ${pages.length} pages for ${batch.length} requests');
        }
        for (var i = 0; i < batch.length; i++) {
          final request = batch[i];
          final page = pages[i];
          for (final t in page) {
            if (t.toId != request.toAddress) {
              throw StateError('Indexer returned transfer to unrequested address ${t.toId}');
            }
          }
          final fetched = all[request.toAddress]!..addAll(page);
          onFetched?.call(request.toAddress, fetched.length);
          if (page.length >= transferPageSize) continuing.add(request.next(page.last));
        }
      });
      _log(
        'Round $round: ${pending.length} addresses paged, ${continuing.length} continue '
        '(${totalSw.elapsedMilliseconds}ms elapsed)',
      );
      pending = continuing;
    }
    final total = all.values.fold<int>(0, (sum, l) => sum + l.length);
    _log(
      'Fetched $total total transfers for ${afterBlockByAddress.length} addresses in ${totalSw.elapsedMilliseconds}ms',
    );
    return all;
  }

  /// [fetchAllTransfersToMany] for one address.
  @visibleForTesting
  Future<List<WormholeTransfer>> fetchAllTransfers({
    required String toAddress,
    required int afterBlock,
    IsCancelledCallback? isCancelled,
  }) async {
    final fetched = await fetchAllTransfersToMany({toAddress: afterBlock}, isCancelled: isCancelled);
    return fetched[toAddress]!;
  }

  // --- Nullifiers ---

  /// Looks up which of [nullifierHashes] are already spent on-chain. Returns a
  /// map from nullifier hash to the spend that consumed it; its block height
  /// lets callers decide whether the entry is reorg-safe to persist.
  Future<Map<String, WormholeSpend>> _querySpentNullifierHashes(List<String> nullifierHashes) async {
    const query = r'''
query SpentNullifiers($hashes: [String!]!) {
  wormholeNullifiers: wormhole_nullifier(where: { nullifier_hash: {_in: $hashes } }, limit: 1000) {
    nullifierHash: nullifier_hash
    extrinsicId: wormhole_extrinsic_id
    timestamp
    block { height minedBy: mined_by_id }
    wormholeExtrinsic { extrinsic { call } outputs { id exitAccountId: exit_account_id amount } }
  }
}''';

    _log('nullifiers query: ${nullifierHashes.length} hashes');
    final rows = await _graphQlRows('nullifiers', query, {'hashes': nullifierHashes}, 'wormholeNullifiers');
    final found = <String, WormholeSpend>{};
    for (final m in rows) {
      final extrinsic = m['wormholeExtrinsic'] as Map<String, dynamic>;
      final block = m['block'] as Map<String, dynamic>;
      found[m['nullifierHash'] as String] = WormholeSpend(
        extrinsicId: m['extrinsicId'] as String,
        blockHeight: block['height'] as int,
        timestamp: DateTime.parse(m['timestamp'] as String),
        call: (extrinsic['extrinsic'] as Map<String, dynamic>)['call'] as String,
        outputs: [
          for (final o in extrinsic['outputs'] as List<dynamic>) WormholeOutput.fromJson(o as Map<String, dynamic>),
        ],
        blockAuthor: block['minedBy'] as String?,
      );
    }
    _log('nullifiers query: ${found.length} spent out of ${nullifierHashes.length} queried');
    return found;
  }

  /// Returns a map from nullifier hex to the spend that consumed it. Callers
  /// are responsible for deciding which entries are reorg-safe to persist
  /// (see `getUnspentUtxos`).
  @visibleForTesting
  Future<Map<String, WormholeSpend>> checkNullifiersSpent(
    List<(String nullifierHex, String nullifierHash)> nullifiers, {
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    if (nullifiers.isEmpty) return {};

    final totalSw = Stopwatch()..start();
    final hashToNullifier = <String, String>{};
    for (final (nulHex, nulHash) in nullifiers) {
      hashToNullifier[nulHash] = nulHex;
    }

    final allHashes = hashToNullifier.keys.toList();
    final spent = <String, WormholeSpend>{};
    onProgress?.call(3, 0, total: nullifiers.length);

    for (int i = 0; i < allHashes.length; i += _nullifierBatchSize) {
      _throwIfCancelled(isCancelled);
      final batch = allHashes.sublist(i, (i + _nullifierBatchSize).clamp(0, allHashes.length));
      final batchNum = (i ~/ _nullifierBatchSize) + 1;
      final spentBatch = await _querySpentNullifierHashes(batch);
      for (final entry in spentBatch.entries) {
        final nulHex = hashToNullifier[entry.key];
        if (nulHex != null) spent[nulHex] = entry.value;
      }
      final checked = (i + batch.length).clamp(0, nullifiers.length);
      onProgress?.call(3, checked, total: nullifiers.length);
      _log(
        'Nullifier batch $batchNum: checked ${batch.length}, total checked: $checked (${totalSw.elapsedMilliseconds}ms elapsed)',
      );
    }

    _log('Nullifiers: ${spent.length} spent out of ${nullifiers.length} (${totalSw.elapsedMilliseconds}ms total)');
    return spent;
  }

  // --- Public API ---

  /// Fetches every wormhole transfer ever sent to any of [addresses] and
  /// returns them grouped by address, along with the reorg-safe block cutoff
  /// used for caching.
  ///
  /// Each address keeps its own on-disk cache and is paged with its own
  /// aliased `_eq` field, many per request ([transfersDocument]). The cache
  /// only advances to `safeCutoff = scannedHeight - reorgDepth`, where
  /// `scannedHeight` is the chain head or the indexer's newest block,
  /// whichever is lower: entries below the cutoff never need rewriting on a
  /// reorg, and a block the indexer has not committed yet is never marked as
  /// scanned. Transfers above `safeCutoff` simply aren't cached and are
  /// re-queried next time.
  ///
  /// With [nullifierFor], each transfer's nullifier is returned too (keyed by
  /// transfer id, per address): computed once and kept in the address's cache
  /// beside the transfer, so a load only hashes transfers it has not seen.
  /// Without it, nullifiers already cached are kept as they are.
  Future<({Map<String, List<WormholeTransfer>> byAddress, Map<String, Map<String, String>> nullifiers, int safeCutoff})>
  getTransfersToMany(
    List<String> addresses, {
    String Function(String address, WormholeTransfer transfer)? nullifierFor,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    final sw = Stopwatch()..start();
    _log('getTransfersToMany START (${addresses.length} addresses)');

    final heights = await Future.wait([_getChainHeight(), queryIndexedHeight()]);
    final chainHeight = heights[0];
    final indexedHeight = heights[1];
    final scannedHeight = chainHeight < indexedHeight ? chainHeight : indexedHeight;
    final safeCutoff = (scannedHeight - _reorgDepth).clamp(0, scannedHeight);
    _log('chainHeight=$chainHeight indexedHeight=$indexedHeight safeCutoff=$safeCutoff');

    final hashes = {for (final a in addresses) a: _addressHashOf(a)};
    await deleteStaleCachesFor(hashes.values);
    final caches = <String, _TransferCache>{};
    var cachedCount = 0;
    for (final address in addresses) {
      final cache = await _loadTransferCache(hashes[address]!);
      caches[address] = cache;
      cachedCount += cache.transfers.length;
    }
    _log('Caches: $cachedCount transfers across ${addresses.length} addresses');
    if (cachedCount > 0) onProgress?.call(1, cachedCount);

    _throwIfCancelled(isCancelled);

    // Cache invariant: every entry has blockHeight <= cachedUpToBlock, so a
    // GraphQL filter of `height_gt: cachedUpToBlock` correctly fetches only
    // what we don't already have.
    final fetchedSoFar = <String, int>{for (final a in addresses) a: 0};
    int fetchedCount() => fetchedSoFar.values.fold(0, (sum, n) => sum + n);
    final newByAddress = await fetchAllTransfersToMany(
      {
        for (final a in addresses)
          if (caches[a]!.cachedUpToBlock < scannedHeight) a: caches[a]!.cachedUpToBlock,
      },
      onFetched: (address, n) {
        fetchedSoFar[address] = n;
        onProgress?.call(1, cachedCount + fetchedCount());
      },
      isCancelled: isCancelled,
    );

    final byAddress = <String, List<WormholeTransfer>>{};
    final nullifiersByAddress = <String, Map<String, String>>{};
    var computed = 0;
    for (final address in addresses) {
      _throwIfCancelled(isCancelled);
      final cache = caches[address]!;
      final cachedIds = {for (final t in cache.transfers) t.id};
      final fetched = (newByAddress[address] ?? const <WormholeTransfer>[])
          .where((t) => !cachedIds.contains(t.id))
          .toList();
      final all = [...cache.transfers, ...fetched];
      byAddress[address] = all;
      final nullifiers = <String, String>{...cache.nullifiers};
      var uncachedNullifiers = 0;
      if (nullifierFor != null) {
        for (final t in all) {
          if (nullifiers.containsKey(t.id)) continue;
          nullifiers[t.id] = nullifierFor(address, t);
          computed++;
          if (t.blockHeight <= safeCutoff) uncachedNullifiers++;
        }
      }
      nullifiersByAddress[address] = nullifiers;
      // Cache only the reorg-safe slice; the caller still sees recent
      // (above-cutoff) transfers so balances / claims include them. Rewrite
      // the file only when it gains a transfer or a nullifier, or its scan
      // height would fall more than a reorg depth behind — the query window
      // stays bounded while an idle address (one change output, long ago) is
      // not re-encoded on every load. The watermark never moves down (the
      // cutoff can, when the indexer falls behind): every cached transfer
      // stays at or below it, so the next query never refetches one.
      final newSafe = fetched.where((t) => t.blockHeight <= safeCutoff).toList();
      if (newSafe.isEmpty && uncachedNullifiers == 0 && safeCutoff - cache.cachedUpToBlock < _reorgDepth) continue;
      final safeTransfers = [...cache.transfers, ...newSafe];
      await _saveTransferCache(
        hashes[address]!,
        _TransferCache(
          cachedUpToBlock: safeCutoff > cache.cachedUpToBlock ? safeCutoff : cache.cachedUpToBlock,
          transfers: safeTransfers,
          nullifiers: {for (final t in safeTransfers) t.id: ?nullifiers[t.id]},
        ),
      );
    }
    onProgress?.call(1, cachedCount + fetchedCount());

    _log(
      'getTransfersToMany DONE: ${cachedCount + fetchedCount()} transfers, '
      '$computed nullifiers computed (${sw.elapsedMilliseconds}ms)',
    );
    return (byAddress: byAddress, nullifiers: nullifiersByAddress, safeCutoff: safeCutoff);
  }

  /// Runs [action] over [items] with at most [limit] in flight. After a
  /// failure no further item is started; the first error is rethrown once the
  /// actions already running have settled, so nothing is left in flight.
  static Future<void> _forEachConcurrently<T>(
    Iterable<T> items,
    int limit,
    Future<void> Function(T item) action,
  ) async {
    final iterator = items.iterator;
    Object? firstError;
    StackTrace? firstStackTrace;
    Future<void> worker() async {
      while (firstError == null && iterator.moveNext()) {
        try {
          await action(iterator.current);
        } catch (e, st) {
          firstError ??= e;
          firstStackTrace ??= st;
        }
      }
    }

    await Future.wait([for (var i = 0; i < limit; i++) worker()]);
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStackTrace!);
  }

  Future<({List<WormholeTransfer> transfers, int safeCutoff})> getTransfersTo(
    String wormholeAddress, {
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    final fetched = await getTransfersToMany([wormholeAddress], onProgress: onProgress, isCancelled: isCancelled);
    return (transfers: fetched.byAddress[wormholeAddress]!, safeCutoff: fetched.safeCutoff);
  }

  /// Scans every transfer ever received on [addresses] and looks up which of
  /// them are spent. Each transfer is attributed to its owning address (whose
  /// secret is needed to spend it); each spend carries the consuming extrinsic
  /// and its exits so callers can reconstruct the account's history.
  Future<WormholeUtxoResult> getUnspentUtxos({
    required List<WormholeAddressInfo> addresses,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    _log('getUnspentUtxos(${addresses.length} addresses)');
    final hdWalletService = HdWalletService();
    final secretByAddress = {for (final a in addresses) a.address: a.secretHex};
    final fetched = await getTransfersToMany(
      addresses.map((a) => a.address).toList(),
      nullifierFor: (address, transfer) =>
          hdWalletService.computeNullifier(secretHex: secretByAddress[address]!, transferCount: transfer.transferCount),
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    final safeCutoff = fetched.safeCutoff;
    final totalTransfers = fetched.byAddress.values.fold<int>(0, (sum, l) => sum + l.length);
    if (totalTransfers == 0) {
      _log('getUnspentUtxos: no transfers found');
      return const WormholeUtxoResult(received: [], spends: {});
    }

    final uncheckedPairs = <(String, String)>[];
    final received = <WormholeUtxo>[];
    final ownerHashByNullifier = <String, String>{};
    final cachedSpentByOwner = <String, Map<String, WormholeSpend>>{};
    final spends = <String, WormholeSpend>{};
    int processed = 0;
    int skipped = 0;

    for (final owner in addresses) {
      final ownerHash = _addressHashOf(owner.address);
      final cachedSpent = await _loadSpentNullifiers(ownerHash);
      cachedSpentByOwner[ownerHash] = cachedSpent;
      spends.addAll(cachedSpent);

      final nullifiers = fetched.nullifiers[owner.address]!;
      for (final transfer in fetched.byAddress[owner.address]!) {
        _throwIfCancelled(isCancelled);
        final nullifierHex = nullifiers[transfer.id]!;
        // The secret is used only for the nullifier — the returned UTXO
        // carries a blanked owner so no secret is retained in app state (M11).
        final redactedOwner = WormholeAddressInfo(
          index: owner.index,
          isChange: owner.isChange,
          address: owner.address,
          secretHex: '',
        );
        received.add(WormholeUtxo(transfer: transfer, owner: redactedOwner, nullifierHex: nullifierHex));
        ownerHashByNullifier[nullifierHex] = ownerHash;
        // A cached spend without its block author predates that field; ask
        // again so the fee-share exit can be told apart from the recipient.
        if (cachedSpent[nullifierHex]?.blockAuthor != null) {
          skipped++;
        } else {
          final nullifierBytes = hex.decode(nullifierHex.replaceFirst('0x', ''));
          final nullifierHash = _addressHash(Uint8List.fromList(nullifierBytes));
          uncheckedPairs.add((nullifierHex, nullifierHash));
        }
        processed++;
        onProgress?.call(2, processed, total: totalTransfers);
      }
    }
    _log('Computed nullifiers: $skipped cached-spent, ${uncheckedPairs.length} to check');

    if (uncheckedPairs.isNotEmpty) {
      final newSpent = await checkNullifiersSpent(uncheckedPairs, onProgress: onProgress, isCancelled: isCancelled);
      // In-memory: every spent nullifier we've seen, including ones in
      // unfinalized blocks — must not be re-claimed in this call.
      spends.addAll(newSpent);
      // Persist: only entries from finalized blocks (height <= safeCutoff),
      // each in its owning address's cache. Unfinalized ones get re-queried
      // next call so a reorg can correct them.
      var unfinalizedCount = 0;
      final toPersistByOwner = <String, Map<String, WormholeSpend>>{
        for (final e in cachedSpentByOwner.entries) e.key: {...e.value},
      };
      final changedOwners = <String>{};
      for (final entry in newSpent.entries) {
        if (entry.value.blockHeight > safeCutoff) {
          unfinalizedCount++;
          continue;
        }
        final ownerHash = ownerHashByNullifier[entry.key]!;
        final cached = cachedSpentByOwner[ownerHash]![entry.key];
        if (cached == null || cached.blockAuthor != entry.value.blockAuthor) changedOwners.add(ownerHash);
        toPersistByOwner[ownerHash]![entry.key] = entry.value;
      }
      for (final ownerHash in changedOwners) {
        await saveSpentNullifiers(ownerHash, toPersistByOwner[ownerHash]!);
      }
      _log('Nullifier persistence: skipped $unfinalizedCount above cutoff $safeCutoff');
    }

    final result = WormholeUtxoResult(received: received, spends: spends);
    _log('getUnspentUtxos: ${result.utxos.length} unspent out of $totalTransfers total');
    return result;
  }

  Future<List<WormholeTransfer>> getUnspentTransfers({
    required String wormholeAddress,
    required String secretHex,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    final result = await getUnspentUtxos(
      addresses: [WormholeAddressInfo(index: 0, address: wormholeAddress, secretHex: secretHex)],
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    return result.utxos.map((u) => u.transfer).toList();
  }

  Future<BigInt> getUnspentBalance({
    required String wormholeAddress,
    required String secretHex,
    IsCancelledCallback? isCancelled,
  }) async {
    _log('getUnspentBalance($wormholeAddress)');
    final unspent = await getUnspentTransfers(
      wormholeAddress: wormholeAddress,
      secretHex: secretHex,
      isCancelled: isCancelled,
    );
    final balance = unspent.fold<BigInt>(BigInt.zero, (sum, t) => sum + t.amount);
    _log('getUnspentBalance: $balance token units (${unspent.length} unspent transfers)');
    return balance;
  }
}

class _TransferCache {
  final int cachedUpToBlock;
  final List<WormholeTransfer> transfers;

  /// Nullifier hex by transfer id, for the transfers whose nullifier a scan
  /// has computed. Absent from files written before nullifiers were cached.
  final Map<String, String> nullifiers;

  _TransferCache({required this.cachedUpToBlock, required this.transfers, this.nullifiers = const {}});

  factory _TransferCache.empty() => _TransferCache(cachedUpToBlock: 0, transfers: []);

  factory _TransferCache.fromJson(Map<String, dynamic> json) {
    final transfers = (json['transfers'] as List<dynamic>)
        .map((t) => WormholeTransfer.fromJson(t as Map<String, dynamic>))
        .toList();
    return _TransferCache(
      cachedUpToBlock: json['cachedUpToBlock'] as int,
      transfers: transfers,
      nullifiers: (json['nullifiers'] as Map<String, dynamic>?)?.cast<String, String>() ?? const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'cachedUpToBlock': cachedUpToBlock,
    'transfers': transfers.map((t) => t.toJson()).toList(),
    'nullifiers': nullifiers,
  };
}
