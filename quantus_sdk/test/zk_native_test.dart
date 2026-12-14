@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_sdk/src/rust/frb_generated.dart';

import 'zk_message_test.dart' show viewPage, testBook;

class _Miner extends WormholeUtxoService {
  final String address;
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
          for (int i = 0; i < 137; i++)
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
    return {
      nullifiers.first.$1: WormholeSpend(
        extrinsicId: 'spent',
        blockHeight: 11,
        timestamp: DateTime(2026),
        call: WormholeSpend.privateBatchCall,
        outputs: [],
      ),
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await RustLib.init();
  });

  test('secure viewing package follows the hardware account through removal', () async {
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
    expect((await settings.viewingBook(1))!.branches, book.branches);
    expect(await settings.viewingBook(0), isNull);
    await expectLater(settings.pairViewingBook(cold, book), throwsFormatException);
    await settings.removeAccount(cold);
    expect((await settings.getActiveRegularAccount())!.accountId, 'local');
    expect((await const FlutterSecureStorage().readAll()).keys.where((k) => k.startsWith('zk_view_')), isEmpty);
  });

  test('offline viewing never touches mnemonic and omits unknown and already spent deposits', () async {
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
    final service = EncryptedAccountService(
      walletIndex: 8,
      getMnemonic: () => throw StateError('Unexpected seed access'),
      getBook: () async => book,
      utxoService: _Miner(book.account, rpc),
    );
    addTearDown(service.dispose);
    final first = await service.load();
    expect(first.coverage!.unchecked, 136);
    expect(first.utxos, isEmpty);
    expect(await service.viewingReceiveAddress(book.account), book.branches.first[1]);
    expect(await service.ownsAddress(book.branches.last.last), isTrue);
    final request = book.request(first.coverage!.plan());
    final ns = Uint8List.fromList([for (int i = 1; i <= 156; i++) ...zkNumber(i, 32)]);
    book.addReply(request, request.replies(ns).single);
    final after = await service.load();
    expect(after.coverage!.unchecked, 0);
    expect(after.utxos, hasLength(136));
    expect(after.utxos.every((u) => u.owner.secretHex.isEmpty), isTrue);
    expect(after.maxSendable, greaterThan(BigInt.zero));
  });

  test('mobile RPC witness is accepted by the Rust reviewer and spent inputs stop before proving', () async {
    final b = testBook();
    // Two-level synthetic tree using offline.rs request() with address 1 and one digest log.
    const anchor = '0x5558bf928e4118943fa15761625cbcbbfc981117658710ef6f6f1c25bcddb10a';
    const root = '0x791ae4226ea9591673cce7d7000c44547a72d059cf5424aa1a43214b90fc2dfd';
    final id = '0x${'01' * 32}';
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
              'logs': ['0x${'00' * 109}'],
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
            'leaf_data': [...zkNumber(1, 32), ...zkNumber(0, 12), ...zkNumber(1000000000000, 16)],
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
      b,
      plan.batches.single,
      AddressExtension.ss58AddressFromBytes(Uint8List.fromList(List.filled(32, 2))),
      0,
      1,
      1,
    );
    final pending = await prepare();
    expect(pending.change, 19);
    b.pending.add(pending);
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.pending.single.request.digest, pending.request.digest);
    spent = true;
    await expectLater(prepare(), throwsFormatException);
  });

  test('multi-page sync is bound to the request and survives interruption', () {
    final b = testBook();
    final ranges = [ViewingRange(branch: 0, index: 0, first: BigInt.one, count: 2001)];
    final request = b.request(ranges);
    final replies = request.replies(Uint8List.fromList([for (int i = 1; i <= 2001; i++) ...zkNumber(i, 32)]));
    expect(() => b.addReply(b.request(ranges), replies.first), throwsFormatException);
    b.addReply(request, replies.first);
    final restored = ZkBook.fromJson(jsonDecode(jsonEncode(b)) as Map<String, dynamic>);
    expect(restored.lookup(b.account, BigInt.from(2001)), isNull);
    restored.addReply(request, replies.last);
    expect(restored.lookup(b.account, BigInt.from(2001)), isNotNull);
    replies.first.body.last ^= 1;
    expect(() => restored.addReply(request, replies.first), throwsFormatException);
  });

  test('view and proof envelopes fit the existing animated QR scanner in reverse order', () {
    final view = viewPage(size: 200);
    final proof = view.reply(ZkKind.proof, Uint8List(151156));
    for (final (msg, size, bytes) in [(view, 300, 25714), (proof, 800, 151290)]) {
      final data = msg.encode();
      expect(data.length, bytes);
      final frames = encodeUrForQr(data: data, maxFragmentLength: size);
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
}
