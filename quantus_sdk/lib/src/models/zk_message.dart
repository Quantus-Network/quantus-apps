import 'dart:convert';
import 'dart:math';

import 'package:convert/convert.dart';
import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/src/extensions/address_extension.dart';
import 'package:quantus_sdk/src/quantus_payload_parser.dart';
import 'package:quantus_sdk/src/rust/api/offline.dart';

enum ZkKind { view, sync, nullifiers, payment, proof }

void zkCheck(bool valid, String reason) {
  if (!valid) throw FormatException(reason);
}

Uint8List zkNumber(int value, int bytes) => zkUnsigned(BigInt.from(value), bytes);

Uint8List zkUnsigned(BigInt value, int bytes) {
  zkCheck(!value.isNegative && value.bitLength <= bytes * 8, 'Number out of range');
  return Uint8List.fromList([for (int i = 0; i < bytes; i++) ((value >> (8 * i)) & BigInt.from(255)).toInt()]);
}

Uint8List zkNonce() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(16, (_) => random.nextInt(256)));
}

class ZkReader {
  final Uint8List data;
  int offset = 0;
  ZkReader(this.data);
  Uint8List take(int length) {
    zkCheck(length >= 0 && length <= data.length - offset, 'Invalid ZK message length');
    final start = offset;
    offset += length;
    return Uint8List.sublistView(data, start, offset);
  }

  BigInt unsigned(int size) => take(size).reversed.fold(BigInt.zero, (v, b) => (v << 8) + BigInt.from(b));
  int number(int size) => unsigned(size).toInt();
  void finish() => zkCheck(offset == data.length, 'Trailing data');
}

class ZkMessage {
  static const magic = [81, 90, 75, 80];
  static const pageSize = 2000;
  static final _profile = offlineDigest(data: utf8.encode('Quantus/Wormhole/4.3.0/7/0/4/10000000000/189189189/0'));
  final ZkKind kind;
  final String genesis;
  final String account;
  final Uint8List body;
  ZkMessage(this.kind, this.genesis, this.account, this.body);
  static bool matches(Uint8List data) => data.length >= 4 && listEquals(data.sublist(0, 4), magic);
  Uint8List encode() => Uint8List.fromList([
    ...magic,
    1,
    kind.index + 1,
    ...hex.decode(genesis),
    ...AddressExtension.accountIdFromSs58(account),
    ..._profile,
    ...body,
  ]);
  Uint8List get digest => offlineDigest(data: encode());
  String get fingerprint => hex.encode(digest.sublist(0, 8)).toUpperCase();
  static ZkMessage decode(Uint8List bytes) {
    final r = ZkReader(bytes);
    zkCheck(matches(r.take(4)) && r.number(1) == 1, 'Unknown ZK protocol');
    final tag = r.number(1);
    zkCheck(tag >= 1 && tag <= ZkKind.values.length, 'Unknown message type');
    final genesis = hex.encode(r.take(32));
    final account = AddressExtension.ss58AddressFromBytes(r.take(32));
    zkCheck(knownNetworks.containsKey(genesis) && listEquals(_profile, r.take(32)), 'Unsupported network or circuit');
    return ZkMessage(ZkKind.values[tag - 1], genesis, account, r.take(bytes.length - r.offset));
  }

  ZkMessage reply(ZkKind type, List<int> payload) =>
      ZkMessage(type, genesis, account, Uint8List.fromList([...digest, ...payload]));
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
    final reader = ZkReader(body)..take(16);
    final count = reader.number(2);
    zkCheck(count > 0 && count <= 64, 'Invalid range count');
    final ranges = <ViewingRange>[];
    int total = 0;
    for (int i = 0; i < count; i++) {
      final range = ViewingRange(
        branch: reader.number(1),
        index: reader.number(4),
        first: reader.unsigned(8),
        count: reader.number(2),
      );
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

  List<ZkMessage> replies(Uint8List values) {
    final count = ranges().fold<int>(0, (n, r) => n + r.count);
    zkCheck(values.length == 32 * count, 'Wrong number of nullifiers');
    final pages = (count + pageSize - 1) ~/ pageSize;
    return [
      for (int i = 0; i < pages; i++)
        reply(ZkKind.nullifiers, [
          ...zkNumber(i + 1, 2),
          ...zkNumber(pages, 2),
          ...zkNumber(min(pageSize, count - i * pageSize), 2),
          ...values.sublist(i * pageSize * 32, min(values.length, (i + 1) * pageSize * 32)),
        ]),
    ];
  }
}

/// Keep the exact reviewed request until its inputs settle or its anchor expires.
class ZkReservation {
  final ZkMessage request;
  final List<String> nullifiers;
  final int height;
  final int? changeIndex;
  final int change;
  String? transaction;
  ZkReservation(this.request, this.nullifiers, OfflineReview review)
    : height = review.height,
      changeIndex = review.changeIndex,
      change = review.change;
  ZkReservation.fromJson(Map<String, dynamic> json)
    : request = ZkMessage.decode(base64Decode(json['request'] as String)),
      nullifiers = List<String>.from(json['nullifiers'] as List),
      height = json['height'] as int,
      changeIndex = json['index'] as int?,
      change = json['change'] as int,
      transaction = json['transaction'] as String?;
  Map<String, dynamic> toJson() => {
    'request': base64Encode(request.encode()),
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
  ZkBook(this.genesis, this.account) : branches = [[], []], values = {}, pending = [];
  ZkBook.fromJson(Map<String, dynamic> json)
    : genesis = json['network'] as String,
      account = json['account'] as String,
      pending = [for (final entry in json['pending'] as List) ZkReservation.fromJson(entry as Map<String, dynamic>)],
      branches = [for (final b in json['branches'] as List) List<String>.from(b as List)],
      values = (json['values'] as Map<String, dynamic>).map((k, v) => MapEntry(k, Map<String, String>.from(v as Map)));
  Map<String, dynamic> toJson() => {
    'network': genesis,
    'account': account,
    'branches': branches,
    'values': values,
    'pending': pending,
  };
  String? lookup(String address, BigInt count) => values[address]?[count.toString()];
  void addPage(ZkMessage page) {
    zkCheck(page.kind == ZkKind.view && page.account == account && page.genesis == genesis, 'Wrong viewing package');
    final r = ZkReader(page.body);
    final specs = [for (var b = 0; b < 2; b++) (r.number(4), r.number(2))];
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

  ZkMessage request(List<ViewingRange> ranges) => ZkMessage(
    ZkKind.sync,
    genesis,
    account,
    Uint8List.fromList([
      ...zkNonce(),
      ...zkNumber(ranges.length, 2),
      for (final range in ranges) ...[
        range.branch,
        ...zkNumber(range.index, 4),
        ...zkUnsigned(range.first, 8),
        ...zkNumber(range.count, 2),
      ],
    ]),
  );

  ({int page, int total}) addReply(ZkMessage request, ZkMessage reply) {
    zkCheck(request.genesis == genesis && request.account == account, 'Sync for wrong account');
    final reader = request.response(reply, ZkKind.nullifiers);
    final page = reader.number(2), total = reader.number(2), n = reader.number(2);
    final ranges = request.ranges();
    final count = ranges.fold<int>(0, (n, r) => n + r.count);
    const size = ZkMessage.pageSize;
    zkCheck(
      total == (count + size - 1) ~/ size && page >= 1 && page <= total && n == min(size, count - (page - 1) * size),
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
  int nextIndex(int branch) {
    final addresses = book.branches[branch];
    return addresses.lastIndexWhere((a) => counters[a]! > BigInt.zero) + 1;
  }

  final missing = <String, Set<BigInt>>{};
  ZkCoverage(this.book, this.counters);
  int get unchecked => missing.values.fold(0, (n, set) => n + set.length);
  bool _needsReserve(String address, BigInt next) {
    // Count zero comes with every address. Only refilled addresses should prompt.
    if (book.values[address]!.length <= 1) return false;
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
        final next = counters[address]!;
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
