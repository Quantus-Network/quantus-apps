@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_sdk/src/rust/frb_generated.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'zk_message_test.dart' show testBook, viewPage;

class _Miner extends WormholeUtxoService {
  final String address;
  int extraBeyondCounter = 0;
  Set<String> spentNullifiers = {};
  _Miner(this.address, RpcEndpointService rpc) : super(rpc: rpc);

  @override
  Future<int> queryIndexedHeight() async => 11;

  @override
  Future<({Map<String, List<WormholeTransfer>> byAddress, Map<String, Map<String, String>> nullifiers, int safeCutoff})>
  getTransfersToMany(
    List<String> addresses, {
    String Function(String, WormholeTransfer)? nullifierFor,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    expect(addresses, [address]);
    expect(nullifierFor, isNull);
    return (
      byAddress: {
        address: [
          for (int i = 0; i < 137 + extraBeyondCounter; i++)
            WormholeTransfer(
              id: 't$i',
              blockHeight: 10,
              timestamp: DateTime(2026),
              fromId: '',
              toId: address,
              amount: wormholeScaleFactor * BigInt.from(10),
              toHash: '',
              leafIndex: BigInt.from(2000 + i),
              transferCount: BigInt.from(i),
              extrinsicId: '',
              viaWormhole: false,
            ),
        ],
      },
      nullifiers: <String, Map<String, String>>{},
      safeCutoff: 0,
    );
  }

  @override
  Future<Map<String, WormholeSpend>> checkNullifiersSpent(
    List<(String, String)> nullifiers, {
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    final spent = <String, WormholeSpend>{};
    for (final (n, _) in nullifiers) {
      if (n == nullifiers.first.$1 || spentNullifiers.contains(n)) {
        spent[n] = WormholeSpend(
          extrinsicId: 'spent',
          blockHeight: 11,
          timestamp: DateTime(2026),
          call: WormholeSpend.privateBatchCall,
          outputs: const [],
        );
      }
    }
    return spent;
  }
}

class _RetrySendService extends WormholeSendService {
  int submissions = 0;

  @override
  Future<String> submitOffline({
    required ZkBook book,
    required ZkReservation pending,
    required ZkMessage reply,
    required String circuitBinsDir,
    required IsCancelledCallback isCancelled,
    String? rpcUrl,
  }) async {
    submissions++;
    return '0xretried_$submissions';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
  });

  test('AEAD-encrypted viewing book follows the cold account through removal and logout', () async {
    final cache = await Directory.systemTemp.createTemp('zk-test');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => cache.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await cache.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsService()..resetForTest();
    await settings.initialize();
    settings.viewingBookStore.clearMemoryCache();
    await settings.addAccount(const Account(walletIndex: 0, index: 0, accountId: 'local', name: 'local'));

    final book = testBook();
    final cold = Account(
      walletIndex: 1,
      index: AppConstants.encryptedAccountIndex,
      accountId: book.account,
      name: 'cold',
      accountType: AccountType.encrypted,
      coldGenesis: book.genesis,
    );
    await settings.pairViewingBook(cold, book);
    expect((await settings.getActiveRegularAccount())!.coldBacked, isTrue);

    // Encrypted file exists on disk and secure storage holds only the 32-byte key.
    final files = cache.listSync().whereType<File>().where((f) => f.path.contains('zk_view_')).toList();
    expect(files, hasLength(1));
    final storedKeys = await const FlutterSecureStorage().readAll();
    expect(storedKeys.keys.where((k) => k.startsWith('zk_view_key_')), hasLength(1));
    expect(storedKeys.values.where((v) => v.length == 44), hasLength(1));

    // Decrypting after cold restart works via Rust ChaCha20-Poly1305.
    settings.viewingBookStore.clearMemoryCache();
    expect((await settings.viewingBook(1))!.branches, book.branches);
    expect(await settings.viewingBook(0), isNull);
    await expectLater(settings.pairViewingBook(cold, book), throwsFormatException);

    await settings.removeAccount(cold);
    expect((await settings.getActiveRegularAccount())!.accountId, 'local');
    expect((await const FlutterSecureStorage().readAll()).keys.where((k) => k.startsWith('zk_view_')), isEmpty);
    expect(cache.listSync().whereType<File>().where((f) => f.path.contains('zk_view_')), isEmpty);
  });

  test('offline viewing never touches mnemonic, handles fork skew, and prunes conflicted pending batches', () async {
    final book = testBook();
    const hash = '0x11';
    final rpc = RpcEndpointService.forUrls(
      ['https://node.test'],
      client: MockClient((request) async {
        final body = jsonDecode(request.body);
        final params = body['params'] as List;
        final Object result = switch (body['method']) {
          'chain_getBlockHash' => params.isEmpty ? hash : '0x${book.genesis}',
          'chain_getHeader' => {'number': '0xb'},
          'state_queryStorageAt' => [
            {
              'block': params.last,
              'changes': [
                for (final (i, key) in (params.first as List).indexed) [key, i == 0 ? '0x8900000000000000' : null],
              ],
            },
          ],
          _ => throw StateError('Unexpected RPC'),
        };
        return http.Response(jsonEncode({'result': result}), 200);
      }),
    );
    final miner = _Miner(book.account, rpc);
    final service = EncryptedAccountService(
      walletIndex: 8,
      getMnemonic: () => throw StateError('Unexpected seed access'),
      viewing: ColdViewingCustody(load: () async => book, save: (_) async {}),
      utxoService: miner,
    );
    addTearDown(service.dispose);

    final first = await service.load();
    expect(first.coverage!.unchecked, 136);
    expect(first.utxos, isEmpty);
    // Cheap receiveAddress() reads the persisted nextReceiveIndex without another load().
    expect(await service.receiveAddress(), book.branches.first[1]);
    expect(await service.ownsAddress(book.branches.last.last), isTrue);

    final request = book.request(first.coverage!.plan());
    final ns = Uint8List.fromList([
      for (int i = 1; i <= 156; i++) ...(ZkWriter()..unsigned(BigInt.from(i), 32)).takeBytes(),
    ]);
    book.addReply(request, request.replies(ns).single);
    final after = await service.load();
    expect(after.coverage!.unchecked, 0);
    expect(after.utxos, hasLength(136));
    expect(after.utxos.every((u) => u.owner.secretHex.isEmpty), isTrue);
    expect(after.maxSendable, greaterThan(BigInt.zero));

    // Transient fork skew (transferCount >= RPC counter) marks updating instead of crashing.
    miner.extraBeyondCounter = 2;
    final skewed = await service.load();
    expect(skewed.coverage!.updating, isTrue);
    miner.extraBeyondCounter = 0;

    // A pending batch with one input spent by a conflict is pruned immediately (not trapped 4,096 blocks).
    final fakeReq = ZkMessage(ZkKind.payment, book.genesis, book.account, Uint8List.fromList([1, 2, 3]));
    final fakeReview = OfflineReview(
      batch: 1,
      batches: 1,
      recipient: Uint8List(32),
      amount: 10,
      changeIndex: 0,
      change: 5,
      fee: BigInt.one,
      remainder: BigInt.zero,
      height: 11,
      inputs: 2,
    );
    final spentN = after.utxos[0].nullifierHex;
    final unspentN = after.utxos[1].nullifierHex;
    book.pending.add(ZkReservation(fakeReq, [spentN, unspentN], fakeReview));
    miner.spentNullifiers = {spentN};
    final pruned = await service.load();
    expect(book.pending, isEmpty);
    expect(pruned.utxos.any((u) => u.nullifierHex == unspentN), isTrue);
  });

  test('mobile RPC witness with short digest is accepted by Rust reviewer and spent inputs stop early', () async {
    final b = testBook();
    // Synthetic two-level tree with 32-byte short digest (zero-padded to 110 in Rust).
    const root = '0x791ae4226ea9591673cce7d7000c44547a72d059cf5424aa1a43214b90fc2dfd';
    final id = '0x${'01' * 32}';
    // Compute the exact header hash matching 1-byte compact(1) + 31 zero bytes = 32 bytes, zero-padded to 110.
    const anchor = '0x5558bf928e4118943fa15761625cbcbbfc981117658710ef6f6f1c25bcddb10a';
    var spent = false;
    final rpc = RpcEndpointService.forUrls(
      ['https://node.test'],
      client: MockClient((req) async {
        final r = jsonDecode(req.body);
        final params = r['params'] as List;
        final result = switch (r['method']) {
          'chain_getBlockHash' => params.isEmpty ? anchor : '0x${b.genesis}',
          'chain_getHeader' => {
            'number': '0x8',
            'parentHash': id,
            'stateRoot': id,
            'extrinsicsRoot': id,
            'digest': {
              // Compact(1) = 0x04 + 31 zero bytes = 32 bytes (< 110), zero-padded to 110 in Rust!
              'logs': ['0x${'00' * 31}'],
            },
          },
          'state_queryStorageAt' => [
            {
              'block': anchor,
              'changes': [
                [(params.first as List).single, spent ? '0x01' : null],
              ],
            },
          ],
          'zkTree_getMerkleProof' => {
            'leaf_index': 17,
            'depth': 2,
            'root': root,
            'leaf_data':
                (ZkWriter()
                      ..unsigned(BigInt.one, 32)
                      ..unsigned(BigInt.zero, 12)
                      ..unsigned(BigInt.from(1000000000000), 16))
                    .takeBytes(),
            'siblings': [
              List.filled(3, List.filled(32, 0)),
              List.filled(3, '0x5ebbc2cb478f57a92f682c6ad0c12092c424a6513dba8a59919df667a66fab0d'),
            ],
          },
          _ => throw StateError('Unexpected RPC'),
        };
        return http.Response(jsonEncode({'result': result}), 200);
      }),
    );
    final sender = WormholeSendService(rpc: rpc);
    final deposit = WormholeUtxo(
      owner: WormholeAddressInfo(index: 0, address: b.account, secretHex: ''),
      transfer: WormholeTransfer(
        id: 't',
        blockHeight: 7,
        timestamp: DateTime(2026),
        fromId: '',
        toId: b.account,
        amount: wormholeTokenFromScaled(100),
        toHash: '',
        leafIndex: BigInt.from(17),
        transferCount: BigInt.zero,
        extrinsicId: '',
        viaWormhole: false,
      ),
      nullifierHex: b.lookup(b.account, BigInt.zero)!,
    );
    final plan = selectWormholeInputs(utxos: [deposit], amountToken: wormholeTokenFromScaled(80));
    Future<ZkReservation> prepare() => sender.prepareOffline(
      book: b,
      batch: plan.batches.single,
      recipient: AddressExtension.ss58AddressFromBytes(Uint8List.fromList(List.filled(32, 2))),
      changeIndex: 0,
      batchNumber: 1,
      totalBatches: 1,
    );
    final pending = await prepare();
    expect(pending.change, 19);
    b.pending.add(pending);
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.pending.single.request, equals(pending.request));
    expect(restored.pending.single.request.digest, pending.request.digest);
    spent = true;
    await expectLater(prepare(), throwsFormatException);
  });

  test('multi-page sync is bound to the request and survives interruption', () {
    final b = testBook();
    final ranges = [ViewingRange(branch: 0, index: 0, first: BigInt.one, count: 2001)];
    final request = b.request(ranges);
    expect(request.syncPageCount, 2);
    final replies = request.replies(
      Uint8List.fromList([for (int i = 1; i <= 2001; i++) ...(ZkWriter()..unsigned(BigInt.from(i), 32)).takeBytes()]),
    );
    expect(() => b.addReply(b.request(ranges), replies.first), throwsFormatException);
    b.addReply(request, replies.first);
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.lookup(b.account, BigInt.from(2001)), isNull);
    restored.addReply(request, replies.last);
    expect(restored.lookup(b.account, BigInt.from(2001)), isNotNull);
    replies.first.body.last ^= 1;
    expect(() => restored.addReply(request, replies.first), throwsFormatException);
  });

  test('view, full nullifier page, and proof envelopes fit the scanner even at minimum density setting', () {
    final view = viewPage(size: 200);
    final book = testBook();
    final syncReq = book.request([ViewingRange(branch: 0, index: 0, first: BigInt.one, count: ZkMessage.pageSize)]);
    final fullNullifierPage = syncReq.replies(Uint8List(ZkMessage.pageSize * 32)).single;
    final proof = view.reply(ZkKind.proof, Uint8List(151156));

    // Verify all three payloads encode within the 256-frame scan cap when
    // clamped by minUrFragmentLength (including from ColdSettings.minQrBytes=50
    // and 225 bytes).
    for (final (msg, configured, extraFloor, bytes) in [
      (view, 50, null, 25714),
      (fullNullifierPage, 50, null, 64140),
      (fullNullifierPage, 225, null, 64140),
      (proof, 50, 800, 151290),
    ]) {
      final data = msg.encode();
      expect(data.length, bytes);
      final floor = extraFloor == null
          ? minUrFragmentLength(data.length)
          : math.max(extraFloor, minUrFragmentLength(data.length));
      final effective = math.max(configured, floor);
      final frames = encodeUrForQr(data: data, maxFragmentLength: effective);
      expect(frames.length, lessThanOrEqualTo(maxUrScanParts));
      final scan = UrScanAccumulator();
      UrScanResult? last;
      for (final frame in frames.reversed) {
        last = scan.add(frame);
      }
      final result = last as UrScanComplete;
      expect(ZkMessage.decode(result.payload).fingerprint, msg.fingerprint);
      data[70] ^= 1;
      expect(() => ZkMessage.decode(data), throwsFormatException);
    }
  });

  test('completeOffline allows retrying an unconfirmed reservation with an existing tx hash', () async {
    final book = testBook();
    final req = ZkMessage(ZkKind.payment, book.genesis, book.account, Uint8List.fromList([9, 8, 7]));
    final review = OfflineReview(
      batch: 1,
      batches: 1,
      recipient: Uint8List(32),
      amount: 10,
      changeIndex: null,
      change: 0,
      fee: BigInt.one,
      remainder: BigInt.zero,
      height: 10,
      inputs: 1,
    );
    final pending = ZkReservation(req, [book.lookup(book.account, BigInt.zero)!], review, transaction: '0xdropped');
    book.pending.add(pending);

    final sendService = _RetrySendService();
    final service = EncryptedAccountService(
      walletIndex: 9,
      getMnemonic: () => throw StateError('Unexpected seed access'),
      viewing: ColdViewingCustody(load: () async => book, save: (_) async {}),
      sendService: sendService,
    );
    addTearDown(service.dispose);

    final submitted = <String>[];
    await service.completeOffline(
      pending: pending,
      exchange: (r) async => r.reply(ZkKind.proof, Uint8List.fromList([1, 2, 3])),
      circuitBinsDir: '/unused',
      isCancelled: () => false,
      onTransactionSubmitted: submitted.add,
    );

    expect(sendService.submissions, 1);
    expect(submitted, ['0xretried_1']);
    expect(book.pending.single.transaction, '0xretried_1');
  });
}
