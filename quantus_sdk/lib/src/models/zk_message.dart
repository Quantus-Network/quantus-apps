import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/src/extensions/address_extension.dart';
import 'package:quantus_sdk/src/quantus_payload_parser.dart';
import 'package:quantus_sdk/src/rust/api/offline.dart';
import 'package:quantus_sdk/src/rust/api/wormhole.dart';
import 'package:quantus_sdk/src/services/wormhole_coin_selection.dart';

enum ZkKind { view, sync, nullifiers, payment, proof }

void zkCheck(bool valid, String reason) {
  if (!valid) throw FormatException(reason);
}

Uint8List zkNonce() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(16, (_) => random.nextInt(256)));
}

String zkNetworkLabel(String genesis) =>
    knownNetworks[genesis] ?? (genesis.length > 12 ? '${genesis.substring(0, 12)}…' : genesis);

class ZkWriter {
  final _buffer = BytesBuilder(copy: false);

  void u8(int value) {
    zkCheck(value >= 0 && value <= 0xff, 'u8 out of range');
    _buffer.addByte(value);
  }

  void u16(int value) {
    zkCheck(value >= 0 && value <= 0xffff, 'u16 out of range');
    final data = ByteData(2)..setUint16(0, value, Endian.little);
    _buffer.add(data.buffer.asUint8List());
  }

  void u32(int value) {
    zkCheck(value >= 0 && value <= 0xffffffff, 'u32 out of range');
    final data = ByteData(4)..setUint32(0, value, Endian.little);
    _buffer.add(data.buffer.asUint8List());
  }

  void u64(BigInt value) => unsigned(value, 8);

  void unsigned(BigInt value, int size) {
    zkCheck(!value.isNegative && value.bitLength <= size * 8, 'Number out of range');
    final out = Uint8List(size);
    var v = value;
    for (int i = 0; i < size; i++) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    _buffer.add(out);
  }

  void bytes(List<int> data) => _buffer.add(data);

  Uint8List takeBytes() => _buffer.takeBytes();
}

class ZkReader {
  final Uint8List data;
  final ByteData _view;
  int offset = 0;

  ZkReader(this.data) : _view = ByteData.sublistView(data);

  int get remaining => data.length - offset;

  Uint8List take(int length) {
    zkCheck(length >= 0 && length <= remaining, 'Invalid ZK message length');
    final start = offset;
    offset += length;
    return Uint8List.sublistView(data, start, offset);
  }

  Uint8List rest() => take(remaining);

  int u8() {
    zkCheck(remaining >= 1, 'Invalid ZK message length');
    return data[offset++];
  }

  int u16() {
    zkCheck(remaining >= 2, 'Invalid ZK message length');
    final value = _view.getUint16(offset, Endian.little);
    offset += 2;
    return value;
  }

  int u32() {
    zkCheck(remaining >= 4, 'Invalid ZK message length');
    final value = _view.getUint32(offset, Endian.little);
    offset += 4;
    return value;
  }

  BigInt u64() => unsigned(8);

  BigInt unsigned(int size) {
    final slice = take(size);
    var result = BigInt.zero;
    for (int i = size - 1; i >= 0; i--) {
      result = (result << 8) | BigInt.from(slice[i]);
    }
    return result;
  }

  void finish() => zkCheck(offset == data.length, 'Trailing data');
}

@immutable
class ZkMessage {
  static const magic = [81, 90, 75, 80]; // ASCII "QZKP"
  static const protocolVersion = 1;
  static const pageSize = 2000;
  static const aggregationArity = 7;

  static Uint8List? _cachedProfile;

  static Uint8List get _profile => _cachedProfile ??= offlineDigest(
    data: utf8.encode(
      'Quantus/Wormhole/${zkCircuitsVersion()}/$aggregationArity/0/$wormholeVolumeFeeBps/$wormholeScaleFactor/189189189/0',
    ),
  );

  final ZkKind kind;
  final String genesis;
  final String account;
  final Uint8List body;

  const ZkMessage(this.kind, this.genesis, this.account, this.body);

  static bool matches(Uint8List data) => data.length >= 4 && listEquals(data.sublist(0, 4), magic);

  static int pageCountFor(int totalValues) {
    zkCheck(totalValues > 0, 'Empty sync request');
    return (totalValues + pageSize - 1) ~/ pageSize;
  }

  Uint8List encode() {
    final genesisBytes = hex.decode(genesis);
    zkCheck(genesisBytes.length == 32, 'Invalid genesis hash');
    final w = ZkWriter()
      ..bytes(magic)
      ..u8(protocolVersion)
      ..u8(kind.index + 1)
      ..bytes(genesisBytes)
      ..bytes(AddressExtension.accountIdFromSs58(account))
      ..bytes(_profile)
      ..bytes(body);
    return w.takeBytes();
  }

  Uint8List get digest => offlineDigest(data: encode());

  String get fingerprint => hex.encode(digest.sublist(0, 8)).toUpperCase();

  static ZkMessage decode(Uint8List bytes) {
    final r = ZkReader(bytes);
    zkCheck(matches(r.take(4)) && r.u8() == protocolVersion, 'Unknown ZK protocol');
    final tag = r.u8();
    zkCheck(tag >= 1 && tag <= ZkKind.values.length, 'Unknown message type');
    final genesis = hex.encode(r.take(32));
    final account = AddressExtension.ss58AddressFromBytes(r.take(32));
    zkCheck(knownNetworks.containsKey(genesis) && listEquals(_profile, r.take(32)), 'Unsupported network or circuit');
    return ZkMessage(ZkKind.values[tag - 1], genesis, account, Uint8List.fromList(r.rest()));
  }

  ZkMessage reply(ZkKind type, List<int> payload) {
    final w = ZkWriter()
      ..bytes(digest)
      ..bytes(payload);
    return ZkMessage(type, genesis, account, w.takeBytes());
  }

  ZkReader response(ZkMessage reply, ZkKind type) {
    final reader = ZkReader(reply.body);
    zkCheck(
      reply.kind == type && reply.genesis == genesis && reply.account == account && listEquals(reader.take(32), digest),
      'Reply does not match request',
    );
    return reader;
  }

  List<ViewingRange> ranges() {
    zkCheck(kind == ZkKind.sync, 'Expected sync request');
    final reader = ZkReader(body)..take(16); // nonce
    final count = reader.u16();
    zkCheck(count > 0 && count <= 64, 'Invalid range count');
    final ranges = <ViewingRange>[];
    var total = 0;
    for (int i = 0; i < count; i++) {
      final range = ViewingRange(branch: reader.u8(), index: reader.u32(), first: reader.u64(), count: reader.u16());
      total += range.count;
      zkCheck(
        range.branch < 2 &&
            range.index < 1 << 31 &&
            range.count > 0 &&
            (range.first + BigInt.from(range.count - 1)).bitLength <= 64 &&
            total <= 65535,
        'Invalid sync range',
      );
      if (ranges.isNotEmpty) {
        final last = ranges.last;
        zkCheck(
          range.branch > last.branch ||
              (range.branch == last.branch &&
                  (range.index > last.index ||
                      (range.index == last.index && range.first >= last.first + BigInt.from(last.count)))),
          'Overlapping sync ranges',
        );
      }
      ranges.add(range);
    }
    reader.finish();
    return ranges;
  }

  int get syncValueCount => ranges().fold<int>(0, (n, r) => n + r.count);

  int get syncPageCount => pageCountFor(syncValueCount);

  List<ZkMessage> replies(Uint8List values) {
    final count = syncValueCount;
    zkCheck(values.length == 32 * count, 'Wrong number of nullifiers');
    final pages = pageCountFor(count);
    return [
      for (int i = 0; i < pages; i++)
        reply(
          ZkKind.nullifiers,
          (ZkWriter()
                ..u16(i + 1)
                ..u16(pages)
                ..u16(min(pageSize, count - i * pageSize))
                ..bytes(values.sublist(i * pageSize * 32, min(values.length, (i + 1) * pageSize * 32))))
              .takeBytes(),
        ),
    ];
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ZkMessage &&
          kind == other.kind &&
          genesis == other.genesis &&
          account == other.account &&
          listEquals(body, other.body);

  @override
  int get hashCode => Object.hash(kind, genesis, account, Object.hashAll(body));
}

/// Keeps the exact reviewed request until its inputs settle or its anchor expires.
class ZkReservation {
  final ZkMessage request;
  final List<String> nullifiers;
  final int height;
  final int? changeIndex;
  final int change;
  String? transaction;

  ZkReservation(this.request, this.nullifiers, OfflineReview review, {this.transaction})
    : height = review.height,
      changeIndex = review.changeIndex,
      change = review.change;

  ZkReservation._({
    required this.request,
    required this.nullifiers,
    required this.height,
    required this.changeIndex,
    required this.change,
    this.transaction,
  });

  factory ZkReservation.fromJson(Map<String, dynamic> json) {
    final reqJson = json['request'];
    final ZkMessage request;
    if (reqJson is Map<String, dynamic>) {
      request = ZkMessage(
        ZkKind.values.byName(reqJson['kind'] as String),
        reqJson['genesis'] as String,
        reqJson['account'] as String,
        base64Decode(reqJson['body'] as String),
      );
    } else {
      request = ZkMessage.decode(base64Decode(reqJson as String));
    }
    return ZkReservation._(
      request: request,
      nullifiers: List<String>.from(json['nullifiers'] as List),
      height: json['height'] as int,
      changeIndex: json['index'] as int?,
      change: json['change'] as int,
      transaction: json['transaction'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'request': {
      'kind': request.kind.name,
      'genesis': request.genesis,
      'account': request.account,
      'body': base64Encode(request.body),
    },
    'nullifiers': nullifiers,
    'height': height,
    'index': changeIndex,
    'change': change,
    'transaction': transaction,
  };
}

typedef ZkExchange = Future<ZkMessage?> Function(ZkMessage request);

class ZkBook {
  final String genesis;
  final String account;
  final List<List<String>> branches;
  final Map<String, Map<String, String>> values;
  final List<ZkReservation> pending;

  /// Cached next unused indices from the last viewing scan so [receiveAddress]
  /// can answer immediately without blocking on a full network scan.
  int nextReceiveIndex;
  int nextChangeIndex;

  ZkBook(this.genesis, this.account)
    : branches = [[], []],
      values = {},
      pending = [],
      nextReceiveIndex = 0,
      nextChangeIndex = 0;

  ZkBook.fromJson(Map<String, dynamic> json)
    : genesis = json['network'] as String,
      account = json['account'] as String,
      branches = [for (final b in json['branches'] as List) List<String>.from(b as List)],
      values = (json['values'] as Map<String, dynamic>).map((k, v) => MapEntry(k, Map<String, String>.from(v as Map))),
      pending = [for (final entry in json['pending'] as List) ZkReservation.fromJson(entry as Map<String, dynamic>)],
      nextReceiveIndex = (json['nextReceiveIndex'] as int?) ?? 0,
      nextChangeIndex = (json['nextChangeIndex'] as int?) ?? 0;

  Map<String, dynamic> toJson() => {
    'network': genesis,
    'account': account,
    'branches': branches,
    'values': values,
    'pending': pending,
    'nextReceiveIndex': nextReceiveIndex,
    'nextChangeIndex': nextChangeIndex,
  };

  String? lookup(String address, BigInt count) => values[address]?[count.toString()];

  void addPage(ZkMessage page) {
    zkCheck(page.kind == ZkKind.view && page.account == account && page.genesis == genesis, 'Wrong viewing package');
    final r = ZkReader(page.body);
    final specs = [for (var b = 0; b < 2; b++) (r.u32(), r.u16())];
    zkCheck(specs.first == specs.last, 'Receive and change pages must advance together');
    final additions = <({int branch, String address, String value})>[];
    final seen = values.keys.toSet();
    for (var b = 0; b < 2; b++) {
      final (start, count) = specs[b];
      zkCheck(
        count > 0 && count <= 200 && start + count <= 1 << 31 && branches[b].length == start,
        'Expected the next address page',
      );
      for (var i = 0; i < count; i++) {
        final address = AddressExtension.ss58AddressFromBytes(r.take(32));
        zkCheck(
          seen.add(address) && (b != 0 || i + start != 0 || account == address),
          'Duplicate or invalid viewing address',
        );
        additions.add((branch: b, address: address, value: '0x${hex.encode(r.take(32))}'));
      }
    }
    r.finish();
    for (final item in additions) {
      branches[item.branch].add(item.address);
      values[item.address] = {'0': item.value};
    }
  }

  ZkMessage request(List<ViewingRange> ranges) {
    final w = ZkWriter()
      ..bytes(zkNonce())
      ..u16(ranges.length);
    for (final range in ranges) {
      w
        ..u8(range.branch)
        ..u32(range.index)
        ..u64(range.first)
        ..u16(range.count);
    }
    return ZkMessage(ZkKind.sync, genesis, account, w.takeBytes());
  }

  ({int page, int total}) addReply(ZkMessage request, ZkMessage reply) {
    zkCheck(request.genesis == genesis && request.account == account, 'Sync for wrong account');
    final reader = request.response(reply, ZkKind.nullifiers);
    final page = reader.u16(), total = reader.u16(), n = reader.u16();
    final ranges = request.ranges();
    final count = ranges.fold<int>(0, (sum, r) => sum + r.count);
    const size = ZkMessage.pageSize;
    zkCheck(
      total == ZkMessage.pageCountFor(count) && page >= 1 && page <= total && n == min(size, count - (page - 1) * size),
      'Unexpected sync page',
    );
    var cursor = 0;
    final entries = <(String, String, String)>[];
    for (final range in ranges) {
      zkCheck(range.index < branches[range.branch].length, 'Unknown address');
      final address = branches[range.branch][range.index];
      for (int i = 0; i < range.count; i++, cursor++) {
        if (cursor < (page - 1) * size || cursor >= page * size) continue;
        final key = range.first + BigInt.from(i);
        final value = '0x${hex.encode(reader.take(32))}';
        final existing = lookup(address, key);
        zkCheck(existing == null || existing == value, 'Conflicting nullifier');
        entries.add((address, key.toString(), value));
      }
    }
    reader.finish();
    for (final (address, key, value) in entries) {
      values[address]![key] = value;
    }
    return (page: page, total: total);
  }
}

class ZkCoverage {
  final ZkBook book;
  final Map<String, BigInt> counters;
  bool updating = false;
  final missing = <String, Set<BigInt>>{};

  ZkCoverage(this.book, this.counters);

  int nextIndex(int branch) {
    final addresses = book.branches[branch];
    return addresses.lastIndexWhere((a) => (counters[a] ?? BigInt.zero) > BigInt.zero) + 1;
  }

  int get unchecked => missing.values.fold(0, (n, set) => n + set.length);

  bool _needsReserve(String address, BigInt next) {
    // Count zero comes with every address. Only refilled addresses should prompt.
    if ((book.values[address]?.length ?? 0) <= 1) return false;
    for (int i = 0; i <= 5; i++) {
      if (book.lookup(address, next + BigInt.from(i)) == null) return true;
    }
    return false;
  }

  bool get low => counters.entries.any((e) => _needsReserve(e.key, e.value));

  List<ViewingRange> plan({String? preload, int reserve = 20}) {
    final ranges = <ViewingRange>[];
    var total = 0;
    for (final (branch, addresses) in book.branches.indexed) {
      for (final (index, address) in addresses.indexed) {
        final next = counters[address] ?? BigInt.zero;
        final counts = {...?missing[address]};
        if (counts.isNotEmpty || address == preload || _needsReserve(address, next)) {
          for (int i = 0; i < (address == preload ? reserve : 20); i++) {
            final c = next + BigInt.from(i);
            if (book.lookup(address, c) == null) counts.add(c);
          }
        }
        final sorted = counts.toList()..sort();
        for (int i = 0; i < sorted.length;) {
          if (ranges.length == 64 || total == 65535) return ranges;
          final first = sorted[i++];
          var length = 1;
          while (i < sorted.length && total + length < 65535 && sorted[i] == first + BigInt.from(length)) {
            i++;
            length++;
          }
          ranges.add(ViewingRange(branch: branch, index: index, first: first, count: length));
          total += length;
        }
      }
    }
    return ranges;
  }
}
