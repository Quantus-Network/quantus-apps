import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

Uint8List _id(int i) => (ZkWriter()..unsigned(BigInt.from(i), 32)).takeBytes();

ZkMessage viewPage({int size = 20, int start = 0}) {
  final w = ZkWriter()
    ..u32(start)
    ..u16(size)
    ..u32(start)
    ..u16(size);
  for (final base in [1, 1001]) {
    for (var i = start; i < start + size; i++) {
      w
        ..bytes(_id(base + i))
        ..bytes(_id(base + 2000 + i));
    }
  }
  return ZkMessage(ZkKind.view, knownNetworks.keys.first, AddressExtension.ss58AddressFromBytes(_id(1)), w.takeBytes());
}

ZkBook testBook() {
  final page = viewPage();
  return ZkBook(page.genesis, page.account)..addPage(page);
}

void main() {
  test('ZkMessage value equality, page count, and safe network label', () {
    final a = viewPage();
    final b = viewPage();
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(ZkMessage.pageCountFor(1), 1);
    expect(ZkMessage.pageCountFor(2000), 1);
    expect(ZkMessage.pageCountFor(2001), 2);
    expect(zkNetworkLabel(knownNetworks.keys.first), knownNetworks.values.first);
    expect(zkNetworkLabel('deadbeef0123456789abcdef'), 'deadbeef0123…');
  });

  test('pairing, extension, persisted indices, and atomic rejection of bad pages', () {
    final b = testBook();
    final account = Account(
      walletIndex: 3,
      index: AppConstants.encryptedAccountIndex,
      name: 'test',
      accountId: b.account,
      accountType: AccountType.encrypted,
      coldGenesis: b.genesis,
    );
    final roundtripped = Account.fromJson(account.copyWith(name: 'other').toJson());
    expect(roundtripped.coldBacked, isTrue);
    expect(roundtripped.isHardware, isTrue);

    expect(() => b.addPage(viewPage(start: 21)), throwsFormatException);
    expect(() => b.addPage(viewPage()), throwsFormatException);
    final broken = viewPage(start: 20);
    broken.body.setRange(12, 44, _id(1));
    expect(() => b.addPage(broken), throwsFormatException);
    expect(b.values, hasLength(40));

    b.addPage(viewPage(size: 200, start: 20));
    b.nextReceiveIndex = 7;
    b.nextChangeIndex = 3;
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.branches.last, hasLength(220));
    expect(restored.nextReceiveIndex, 7);
    expect(restored.nextChangeIndex, 3);
    expect(restored.lookup(b.account, BigInt.zero), b.lookup(b.account, BigInt.zero));
    expect(restored.lookup(b.account, BigInt.one), isNull);
  });

  test('137 mining deposits request counts 1 to 156, refill after 15 more', () {
    final b = testBook();
    final c = ZkCoverage(b, {for (final a in b.values.keys) a: BigInt.zero});
    c.counters[b.account] = BigInt.from(137);
    c.missing[b.account] = {for (int i = 1; i < 137; i++) BigInt.from(i)};
    final req = b.request(c.plan());
    expect(req.syncPageCount, 1);
    final r = req.ranges().single;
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

  test('independent branch gaps, sparse counts, and bounded requests', () {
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

  test('ViewingBookStore caches in memory for polling and handles large mining books', () async {
    final dir = await Directory.systemTemp.createTemp('zk-store-test');
    addTearDown(() => dir.delete(recursive: true));

    final secrets = <String, String>{};
    var secretReads = 0;
    var openCalls = 0;
    // Simple reversible test cipher (real ChaCha20-Poly1305 is tested in zk_native_test.dart).
    Uint8List xor({required List<int> key, required List<int> aad, required List<int> data}) =>
        Uint8List.fromList([for (var i = 0; i < data.length; i++) data[i] ^ key[i % key.length]]);

    final store = ViewingBookStore(
      readSecret: (k) async {
        secretReads++;
        return secrets[k];
      },
      writeSecret: (k, v) async => secrets[k] = v,
      deleteSecret: (k) async => secrets.remove(k),
      supportDir: () async => dir,
      seal: xor,
      open: ({required key, required aad, required data}) {
        openCalls++;
        return xor(key: key, aad: aad, data: data);
      },
    );

    final book = testBook();
    for (int i = 1; i <= 5000; i++) {
      book.values[book.account]!['$i'] = '0x${i.toRadixString(16).padLeft(64, '0')}';
    }
    await store.save(book);
    expect(secrets.length, 1);
    // Secret holds only the 32-byte key (44 base64 chars), never the book JSON.
    expect(secrets.values.single.length, 44);

    // Repeated loads hit the in-memory session cache with zero secret reads or decrypts.
    final readsAfterSave = secretReads;
    for (int i = 0; i < 10; i++) {
      final loaded = await store.load(book.genesis, book.account);
      expect(loaded!.values[book.account], hasLength(5001));
    }
    expect(secretReads, readsAfterSave);
    expect(openCalls, 0);

    // Cold restart (empty memory cache) reads the key once and decrypts from disk once.
    store.clearMemoryCache();
    final restarted = await store.load(book.genesis, book.account);
    expect(restarted!.values[book.account], hasLength(5001));
    expect(openCalls, 1);
    await store.load(book.genesis, book.account);
    expect(openCalls, 1);

    await ViewingBookStore.clearAllFiles(supportDir: () async => dir);
    store.clearMemoryCache();
    expect(await store.load(book.genesis, book.account), isNull);
  });

  test('ViewingBookStore.delete preserves book and file when secret deletion fails', () async {
    final dir = await Directory.systemTemp.createTemp('zk-store-rollback');
    addTearDown(() => dir.delete(recursive: true));

    final secrets = <String, String>{};
    var failDelete = true;
    Uint8List xor({required List<int> key, required List<int> aad, required List<int> data}) =>
        Uint8List.fromList([for (var i = 0; i < data.length; i++) data[i] ^ key[i % key.length]]);

    final store = ViewingBookStore(
      readSecret: (k) async => secrets[k],
      writeSecret: (k, v) async => secrets[k] = v,
      deleteSecret: (k) async {
        if (failDelete) throw StateError('Keychain refused deletion');
        secrets.remove(k);
      },
      supportDir: () async => dir,
      seal: xor,
      open: xor,
    );

    final book = testBook();
    book.values[book.account]!['1'] = '0x${'ab' * 32}';
    book.pending.add(
      ZkReservation(
        ZkMessage(ZkKind.payment, book.genesis, book.account, Uint8List.fromList([1, 2, 3])),
        ['0x${'ab' * 32}'],
        OfflineReview(
          batch: 1,
          batches: 1,
          recipient: Uint8List(32),
          amount: 10,
          changeIndex: null,
          change: 0,
          fee: BigInt.one,
          remainder: BigInt.zero,
          height: 5,
          inputs: 1,
        ),
      ),
    );
    await store.save(book);

    await expectLater(store.delete(book.genesis, book.account), throwsStateError);

    // Memory cache, encrypted file, and secure-storage key are all still intact.
    expect(secrets, hasLength(1));
    final fromMemory = await store.load(book.genesis, book.account);
    expect(fromMemory!.lookup(book.account, BigInt.one), '0x${'ab' * 32}');
    expect(fromMemory.pending, hasLength(1));

    // Also survives a cold restart (re-decrypting from disk).
    store.clearMemoryCache();
    final fromDisk = await store.load(book.genesis, book.account);
    expect(fromDisk!.lookup(book.account, BigInt.one), '0x${'ab' * 32}');
    expect(fromDisk.pending, hasLength(1));

    // Once keystore permits deletion, cleanup completes.
    failDelete = false;
    await store.delete(book.genesis, book.account);
    expect(secrets, isEmpty);
    store.clearMemoryCache();
    expect(await store.load(book.genesis, book.account), isNull);
  });
}
