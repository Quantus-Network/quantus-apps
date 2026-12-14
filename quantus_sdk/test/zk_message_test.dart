import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

Uint8List _id(int i) => zkNumber(i, 32);

ZkMessage viewPage({int size = 20, int start = 0}) {
  final spec = [...zkNumber(start, 4), ...zkNumber(size, 2)];
  return ZkMessage(
    ZkKind.view,
    knownNetworks.keys.first,
    AddressExtension.ss58AddressFromBytes(_id(1)),
    Uint8List.fromList([
      ...spec,
      ...spec,
      for (final base in [1, 1001])
        for (var i = start; i < start + size; i++) ...[..._id(base + i), ..._id(base + 2000 + i)],
    ]),
  );
}

ZkBook testBook() {
  final page = viewPage();
  return ZkBook(page.genesis, page.account)..addPage(page);
}

void main() {
  test('pairing, extension, storage and atomic rejection of bad pages', () {
    final b = testBook();
    final account = Account(
      walletIndex: 3,
      index: AppConstants.encryptedAccountIndex,
      name: 'test',
      accountId: b.account,
      accountType: AccountType.encrypted,
      coldGenesis: b.genesis,
    );
    expect(Account.fromJson(account.copyWith(name: 'other').toJson()).coldBacked, isTrue);
    expect(() => b.addPage(viewPage(start: 21)), throwsFormatException);
    expect(() => b.addPage(viewPage()), throwsFormatException);
    final broken = viewPage(start: 20);
    broken.body.setRange(12, 44, _id(1));
    expect(() => b.addPage(broken), throwsFormatException);
    expect(b.values, hasLength(40));
    b.addPage(viewPage(size: 200, start: 20));
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.branches.last, hasLength(220));
    expect(restored.lookup(b.account, BigInt.zero), b.lookup(b.account, BigInt.zero));
    expect(restored.lookup(b.account, BigInt.one), isNull);
  });

  test('137 mining deposits request counts 1 to 156, refill after 15 more', () {
    final b = testBook();
    final c = ZkCoverage(b, {for (final a in b.values.keys) a: BigInt.zero});
    c.counters[b.account] = BigInt.from(137);
    c.missing[b.account] = {for (int i = 1; i < 137; i++) BigInt.from(i)};
    final r = b.request(c.plan()).ranges().single;
    expect((r.branch, r.index, r.first, r.count), (0, 0, BigInt.one, 156));
    for (int i = 1; i <= 156; i++) {
      b.values[b.account]!['$i'] = 'n$i';
    }
    c.missing.clear();
    c.counters[b.account] = BigInt.from(151);
    expect(c.low, isFalse);
    c.counters[b.account] = BigInt.from(152);
    expect(c.low, isTrue);
    expect(c.plan().single.first, BigInt.from(157));
    expect(c.plan().single.count, 15);
  });

  test('independent branch gaps, sparse counts and bounded requests', () {
    final b = testBook();
    final c = ZkCoverage(b, {for (final a in b.values.keys) a: BigInt.zero});
    final a = b.branches.last[7];
    c.counters[a] = BigInt.from(900);
    c.missing[a] = {BigInt.one, BigInt.from(3), BigInt.from(4)};
    expect(c.nextIndex(0), 0);
    expect(c.nextIndex(1), 8);
    final ranges = c.plan();
    expect(ranges.map((r) => (r.branch, r.index, r.count)), [(1, 7, 1), (1, 7, 2), (1, 7, 20)]);
    final preload = c.plan(preload: b.account, reserve: 100).first;
    expect((preload.first, preload.count), (BigInt.one, 99));
    c.missing[a] = {for (int i = 1; i < 200; i += 2) BigInt.from(i)};
    expect(c.plan(), hasLength(64));
    expect(() => b.request([ranges.first, ranges.first]).ranges(), throwsFormatException);
  });
}
