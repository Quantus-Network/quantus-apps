import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:convert/convert.dart' show hex;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/src/rust/api/cold_key.dart';
import 'package:quantus_sdk/src/rust/api/wormhole.dart';
import 'package:quantus_sdk/src/services/account_discovery_service.dart';
import 'package:quantus_sdk/src/services/encrypted_account_service.dart';
import 'package:quantus_sdk/src/services/hd_wallet_service.dart';
import 'package:quantus_sdk/src/services/network/active_network.dart';
import 'package:quantus_sdk/src/services/wormhole_coin_selection.dart';
import 'package:quantus_sdk/src/services/wormhole_send_service.dart';
import 'package:quantus_sdk/src/services/wormhole_utxo_service.dart';
import 'package:ss58/ss58.dart';

/// Deterministic wormhole address for HD index [index] (valid SS58 so
/// `getAccountId32` can decode it inside `send`). [seed] stands in for the
/// mnemonic: a different seed gives unrelated addresses at every index.
String addressAt(int index, {int seed = 0}) {
  final pubkey = Uint8List(32)
    ..[29] = seed
    ..[31] = index;
  return Address(prefix: 189, pubkey: pubkey).encode();
}

/// Change-branch counterpart of [addressAt], distinct at every index.
String changeAddressAt(int index, {int seed = 0}) {
  final pubkey = Uint8List(32)
    ..[29] = seed
    ..[30] = 1
    ..[31] = index;
  return Address(prefix: 189, pubkey: pubkey).encode();
}

const defaultMnemonic = 'test mnemonic';

String secretAt(int index) => '0x${(index + 1).toRadixString(16).padLeft(2, '0') * 32}';

String changeSecretAt(int index) => '0x${(index + 0x81).toRadixString(16).padLeft(2, '0') * 32}';

WormholeUtxo _utxo(int scaled, {int index = 0, bool isChange = false, String? nullifierHex}) => WormholeUtxo(
  transfer: WormholeTransfer(
    id: 't$scaled',
    blockHeight: 1,
    timestamp: DateTime(2026),
    fromId: 'from',
    toId: isChange ? changeAddressAt(index) : addressAt(index),
    amount: wormholeTokenFromScaled(scaled),
    toHash: '0x00',
    leafIndex: BigInt.from(scaled),
    transferCount: BigInt.one,
    extrinsicId: '',
    viaWormhole: false,
  ),
  // secretHex blank like production getUnspentUtxos (M11): spenders re-derive.
  owner: WormholeAddressInfo(
    index: index,
    isChange: isChange,
    address: isChange ? changeAddressAt(index) : addressAt(index),
    secretHex: '',
  ),
  nullifierHex: nullifierHex ?? '0xn$scaled',
);

class _FakeHdWallet extends HdWalletService {
  /// Counts derivations so tests can assert key pairs are re-derived on
  /// demand instead of served from a session cache (M11).
  int derivations = 0;

  /// Each batched call stretches the seed once, whatever its size.
  int batchDerivations = 0;

  /// Every index whose address or key pair was derived, per branch. The
  /// service's address-book owner check (external index 0 alone) is counted
  /// in [ownerChecks] instead.
  final derivedIndices = <int>[];
  final derivedChangeIndices = <int>[];
  int ownerChecks = 0;

  /// Seed per mnemonic; unknown mnemonics derive seed 0 (see [addressAt]).
  final seeds = <String, int>{};

  int _seedOf(String mnemonic) => seeds[mnemonic] ?? 0;

  WormholeKeyPair _pairAt(int index, {required bool isChange, int seed = 0}) => isChange
      ? WormholeKeyPair(
          address: changeAddressAt(index, seed: seed),
          addressHex: '0x${'00' * 30}01${(index).toRadixString(16).padLeft(2, '0')}',
          rewardsPreimageHex: '0x',
          secretHex: changeSecretAt(index),
        )
      : WormholeKeyPair(
          address: addressAt(index, seed: seed),
          addressHex: '0x${'00' * 31}${(index).toRadixString(16).padLeft(2, '0')}',
          rewardsPreimageHex: '0x',
          secretHex: secretAt(index),
        );

  @override
  WormholeKeyPair deriveWormholeKeyPair({required String mnemonic, int index = 0}) {
    derivations++;
    return _pairAt(index, isChange: false, seed: _seedOf(mnemonic));
  }

  @override
  WormholeKeyPair deriveWormholeChangeAddressKeyPair({required String mnemonic, int index = 0}) {
    derivations++;
    return _pairAt(index, isChange: true, seed: _seedOf(mnemonic));
  }

  @override
  Future<List<String>> deriveWormholeAddresses({
    required String mnemonic,
    required List<int> indices,
    bool isChange = false,
  }) async {
    if (indices.isEmpty) return const [];
    final seed = _seedOf(mnemonic);
    if (!isChange && indices.length == 1 && indices.single == 0) {
      ownerChecks++;
      return [addressAt(0, seed: seed)];
    }
    batchDerivations++;
    (isChange ? derivedChangeIndices : derivedIndices).addAll(indices);
    return [for (final i in indices) _pairAt(i, isChange: isChange, seed: seed).address];
  }

  @override
  Future<List<WormholeKeyPair>> deriveWormholeKeyPairs({
    required String mnemonic,
    required List<int> indices,
    bool isChange = false,
  }) async {
    if (indices.isEmpty) return const [];
    batchDerivations++;
    (isChange ? derivedChangeIndices : derivedIndices).addAll(indices);
    return [for (final i in indices) _pairAt(i, isChange: isChange, seed: _seedOf(mnemonic))];
  }
}

/// Stands in for the indexer: knows which addresses of seed [seed] have
/// been used and reports the probe positions holding one of them, so a probe
/// made of another seed's addresses finds nothing — just like the real one.
class _FakeDiscovery extends AccountDiscoveryService {
  Set<int> used;
  Set<int> usedChange = const {};
  int seed = 0;

  /// Width of the probe each scan makes through [addressesAt]; the real scan
  /// derives `gapLimit` indices per batch until the gap closes.
  int probeWidth = 20;

  /// `knownLength` of each scan, external branch then change branch per load.
  final knownLengths = <int>[];

  _FakeDiscovery(this.used) : super(_FakeHdWallet());

  @override
  Future<Set<int>> discoverUsedIndicesBatched({
    required Future<List<String>> Function(List<int> indices) addressesAt,
    int gapLimit = 20,
    int knownLength = 0,
  }) async {
    knownLengths.add(knownLength);
    final probed = await addressesAt([for (var i = 0; i < probeWidth; i++) i]);
    final known = {
      for (final i in used) addressAt(i, seed: seed),
      for (final i in usedChange) changeAddressAt(i, seed: seed),
    };
    return {
      for (var i = 0; i < probed.length; i++)
        if (known.contains(probed[i])) i,
    };
  }
}

WormholeSpend _spend() => WormholeSpend(
  extrinsicId: '0xe',
  blockHeight: 2,
  timestamp: DateTime(2026),
  outputs: const [],
  call: WormholeSpend.privateBatchCall,
);

class _FakeUtxoService extends WormholeUtxoService {
  WormholeUtxoResult result = const WormholeUtxoResult(received: [], spends: {});

  /// When set, [getUnspentUtxos] blocks until the completer resolves — lets
  /// tests race a slow load() against logout.
  Completer<void>? gate;

  /// Completes once a scan has reached [gate].
  final reached = Completer<void>();

  int scans = 0;

  /// Addresses handed to the latest scan.
  List<WormholeAddressInfo> scanned = const [];

  @override
  Future<WormholeUtxoResult> getUnspentUtxos({
    required List<WormholeAddressInfo> addresses,
    Future<Map<String, String>> Function(List<({String address, WormholeTransfer transfer})> missing)?
    computeMissingNullifiers,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    scans++;
    scanned = addresses;
    if (!reached.isCompleted) reached.complete();
    final g = gate;
    if (g != null) await g.future;
    return result;
  }
}

/// Immediately "submits" every batch, reporting one fake nullifier per leaf.
/// When [gate] is set, submission blocks until it resolves — lets tests race
/// a slow send() against logout or another send. When [error] is set,
/// submission throws it — lets tests exercise the failure path of send().
class _FakeSendService extends WormholeSendService {
  final capturedBatchesList = <List<List<WormholeLeafSpend>>>[];

  /// Copies of each leaf's secret taken at submission time — the live buffers
  /// are zeroized by EncryptedAccountService.send once the send finishes.
  final capturedSecretCopies = <Uint8List>[];
  Completer<void>? gate;
  Object? error;

  /// Completes once a send has reached [gate].
  final reached = Completer<void>();

  List<List<WormholeLeafSpend>>? get capturedBatches => capturedBatchesList.isEmpty ? null : capturedBatchesList.last;

  @override
  Future<ClaimResult> sendSpends({
    required List<List<WormholeLeafSpend>> batches,
    required String circuitBinsDir,
    required ClaimProgressCallback onProgress,
    Future<void> Function(int batchIndex, List<String> nullifierHexes)? onBatchSubmitted,
    void Function(String txHash)? onTransactionSubmitted,
    Future<List<ProofOutput>> Function(List<SealedWormholeProofInput> inputs)? sealedProver,
    String? rpcUrl,
  }) async {
    capturedBatchesList.add(batches);
    for (final batch in batches) {
      for (final spend in batch) {
        capturedSecretCopies.add(Uint8List.fromList(spend.secret));
      }
    }
    if (!reached.isCompleted) reached.complete();
    final g = gate;
    if (g != null) await g.future;
    final err = error;
    if (err != null) throw err;
    for (var i = 0; i < batches.length; i++) {
      onTransactionSubmitted?.call('0xbatch$i');
      await onBatchSubmitted?.call(i, [for (final s in batches[i]) '0xsubmitted_${i}_${s.outputAmount1}']);
    }
    return ClaimResult(
      totalWithdrawn: BigInt.zero,
      transfersProcessed: batches.fold(0, (s, b) => s + b.length),
      batchesSubmitted: batches.length,
      txHashes: const ['0xhash'],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _FakeHdWallet hdWallet;
  late _FakeDiscovery discovery;
  late _FakeUtxoService utxoService;
  late _FakeSendService sendService;
  late EncryptedAccountService service;
  late String mnemonic;

  /// How often the service asked for the seed, and what holds its answer back.
  late int mnemonicReads;
  Completer<void>? mnemonicGate;

  setUp(() async {
    mnemonic = defaultMnemonic;
    mnemonicReads = 0;
    mnemonicGate = null;
    tempDir = await Directory.systemTemp.createTemp('enc_acct_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    hdWallet = _FakeHdWallet();
    discovery = _FakeDiscovery({});
    utxoService = _FakeUtxoService();
    sendService = _FakeSendService();
    service = EncryptedAccountService(
      walletIndex: 0,
      getMnemonic: () async {
        mnemonicReads++;
        await mnemonicGate?.future;
        return mnemonic;
      },
      hdWalletService: hdWallet,
      utxoService: utxoService,
      discoveryService: discovery,
      sendService: sendService,
    );
  });

  tearDown(() async {
    // Keep the static live-instance registry clean between tests.
    await service.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    await tempDir.delete(recursive: true);
  });

  Future<void> seedState({
    required int nextIndex,
    int? nextChangeIndex,
    List<PendingSpend> pendingSpends = const [],
    String? owner,
  }) async {
    final file = File('${tempDir.path}/encrypted_account_w0.json');
    await file.writeAsString(
      jsonEncode({
        'owner': ?owner,
        'nextIndex': nextIndex,
        'nextChangeIndex': ?nextChangeIndex,
        'pendingSpends': pendingSpends.map((e) => e.toJson()).toList(),
      }),
    );
  }

  Future<Map<String, dynamic>> readStateFile() async =>
      jsonDecode(await File('${tempDir.path}/encrypted_account_w0.json').readAsString()) as Map<String, dynamic>;

  group('load reconciliation', () {
    test('bumps nextIndex to one past the highest discovered index', () async {
      discovery.used = {0, 1, 2};
      final state = await service.load();
      expect(state.nextIndex, 3);
      expect((await readStateFile())['nextIndex'], 3);
    });

    test('bumps nextChangeIndex to one past the highest discovered change index', () async {
      discovery.used = {0};
      discovery.usedChange = {0, 1};
      final state = await service.load();
      expect(state.nextIndex, 1);
      expect(state.nextChangeIndex, 2);
      expect((await readStateFile())['nextChangeIndex'], 2);
    });

    test('keeps a persisted nextIndex that is ahead of discovery', () async {
      await seedState(nextIndex: 5, nextChangeIndex: 3);
      discovery.used = {0, 1};
      discovery.usedChange = {0};
      final state = await service.load();
      expect(state.nextIndex, 5);
      expect(state.nextChangeIndex, 3);
    });

    test('discovery is told how far each branch is known to extend', () async {
      await seedState(nextIndex: 5, nextChangeIndex: 3);
      await service.load();
      expect(discovery.knownLengths, [5, 3]);

      await service.load();
      expect(discovery.knownLengths, [5, 3, 5, 3]);
    });

    test('a legacy state file without nextChangeIndex loads with change index 0', () async {
      await seedState(nextIndex: 4);
      final state = await service.load();
      expect(state.nextIndex, 4);
      expect(state.nextChangeIndex, 0);
    });

    test('prunes a pending spend once nullifiers are spent and change arrived', () async {
      discovery.used = {0};
      discovery.usedChange = {0};
      utxoService.result = WormholeUtxoResult(
        received: [
          _utxo(100, nullifierHex: '0xa'),
          _utxo(500, nullifierHex: '0xc'),
          _utxo(70, isChange: true, nullifierHex: '0xd'),
        ],
        spends: {'0xa': _spend()},
      );
      await seedState(
        nextIndex: 1,
        nextChangeIndex: 1,
        pendingSpends: [
          PendingSpend(
            // '0xa' is reported spent on-chain and the change transfer to
            // change index 0 is indexed: fully confirmed.
            nullifiers: ['0xa'],
            changeAddress: changeAddressAt(0),
            changeAmountToken: wormholeTokenFromScaled(70),
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );

      final state = await service.load();
      expect(state.pendingChangeToken, BigInt.zero);
      expect(state.utxos.map((u) => u.nullifierHex), ['0xc', '0xd']);
      expect((await readStateFile())['pendingSpends'], isEmpty);
    });

    test('scans locally allocated change addresses before discovery knows them', () async {
      discovery.used = {0};
      final change = wormholeTokenFromScaled(70);
      // The indexer already holds the change transfer and the spend, but the
      // change address has not reached the account table yet.
      utxoService.result = WormholeUtxoResult(
        received: [
          _utxo(300, nullifierHex: '0xb'),
          _utxo(70, index: 2, isChange: true, nullifierHex: '0xd'),
        ],
        spends: {'0xb': _spend()},
      );
      await seedState(
        nextIndex: 1,
        nextChangeIndex: 3,
        pendingSpends: [
          PendingSpend(
            nullifiers: ['0xb'],
            changeAddress: changeAddressAt(2),
            changeAmountToken: change,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );

      final state = await service.load();
      expect(utxoService.scanned.where((a) => a.isChange).map((a) => a.index), [0, 1, 2]);
      expect(state.utxos.map((u) => u.nullifierHex), ['0xd']);
      expect(state.pendingChangeToken, BigInt.zero);
      expect(state.balance, change);
      expect(state.maxSendable, wormholeMaxSendable(state.utxos));
      expect(state.nextChangeIndex, 3);
      expect((await readStateFile())['pendingSpends'], isEmpty);
    });

    test('arrived change is spendable and not counted again while its inputs are still reported unspent', () async {
      discovery.used = {0};
      final change = wormholeTokenFromScaled(70);
      utxoService.result = WormholeUtxoResult(
        received: [
          _utxo(300, nullifierHex: '0xb'),
          _utxo(70, isChange: true, nullifierHex: '0xd'),
        ],
        spends: const {},
      );
      await seedState(
        nextIndex: 1,
        nextChangeIndex: 1,
        pendingSpends: [
          PendingSpend(
            nullifiers: ['0xb'],
            changeAddress: changeAddressAt(0),
            changeAmountToken: change,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );

      final state = await service.load();
      expect(state.utxos.map((u) => u.nullifierHex), ['0xd']);
      expect(state.pendingChangeToken, BigInt.zero);
      expect(state.balance, change);
      // Still pending: the input must stay hidden until the spend is indexed.
      expect(((await readStateFile())['pendingSpends'] as List).length, 1);
    });

    test('keeps an unconfirmed pending spend, hides its inputs and counts its change', () async {
      discovery.used = {0};
      final pendingChange = wormholeTokenFromScaled(70);
      utxoService.result = WormholeUtxoResult(
        // '0xb' is still reported unspent by the indexer (the spend hasn't
        // been indexed yet) so the record must be kept and '0xb' hidden.
        received: [
          _utxo(300, nullifierHex: '0xb'),
          _utxo(500, nullifierHex: '0xc'),
        ],
        spends: const {},
      );
      await seedState(
        nextIndex: 1,
        pendingSpends: [
          PendingSpend(
            nullifiers: ['0xb'],
            changeAddress: changeAddressAt(0),
            changeAmountToken: pendingChange,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );

      final state = await service.load();
      expect(state.utxos.map((u) => u.nullifierHex), ['0xc']);
      expect(state.pendingChangeToken, pendingChange);
      expect(state.balance, wormholeTokenFromScaled(500) + pendingChange);
      expect(((await readStateFile())['pendingSpends'] as List).length, 1);
    });

    test('drops an expired pending spend even when unconfirmed', () async {
      discovery.used = {0};
      utxoService.result = WormholeUtxoResult(
        received: [_utxo(300, nullifierHex: '0xb')],
        spends: const {},
      );
      await seedState(
        nextIndex: 1,
        pendingSpends: [
          PendingSpend(
            nullifiers: ['0xb'],
            changeAddress: changeAddressAt(0),
            changeAmountToken: wormholeTokenFromScaled(10),
            createdAtMs: DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
          ),
        ],
      );

      final state = await service.load();
      // Record dropped: input spendable again, change no longer counted.
      expect(state.utxos.map((u) => u.nullifierHex), ['0xb']);
      expect(state.pendingChangeToken, BigInt.zero);
      expect((await readStateFile())['pendingSpends'], isEmpty);
    });
  });

  group('send bookkeeping', () {
    final recipient = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x22))).encode();

    test('records nullifiers and change, and bumps nextChangeIndex, per submitted batch', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      expect(plan.changeToken, greaterThan(BigInt.zero));

      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});

      final json = await readStateFile();
      // The receive sequence is untouched; change consumed change index 0.
      expect(json['nextIndex'], 1);
      expect(json['nextChangeIndex'], 1);
      final pending = (json['pendingSpends'] as List).cast<Map<String, dynamic>>();
      expect(pending.length, 1);
      expect(pending[0]['nullifiers'], ['0xsubmitted_0_400']);
      expect(pending[0]['changeAddress'], changeAddressAt(0));
      expect(BigInt.parse(pending[0]['changeAmountToken'] as String), plan.changeToken);

      // Leaf spend wiring: full net split between recipient and change address.
      final spend = sendService.capturedBatches![0][0];
      expect(spend.exitAccount1, Address.decode(recipient).pubkey);
      expect(spend.outputAmount1, 400);
      expect(spend.exitAccount2, Address.decode(changeAddressAt(0)).pubkey);
      expect(spend.outputAmount2, wormholeScaledFromToken(plan.changeToken));
    });

    test('does not allocate a change address for an exact-max send', () async {
      await seedState(nextIndex: 1);
      final utxos = [_utxo(1000)];
      final plan = selectWormholeInputs(utxos: utxos, amountToken: wormholeMaxSendable(utxos));
      expect(plan.changeToken, BigInt.zero);

      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});

      final json = await readStateFile();
      expect(json['nextIndex'], 1);
      expect(json['nextChangeIndex'], 0);
      final pending = (json['pendingSpends'] as List).cast<Map<String, dynamic>>();
      expect(pending.length, 1);
      expect(pending[0]['changeAddress'], isNull);
      expect(BigInt.parse(pending[0]['changeAmountToken'] as String), BigInt.zero);
      expect(sendService.capturedBatches![0][0].exitAccount2, isNull);
    });
  });

  group('send cancelled before its operation starts', () {
    final recipient = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x22))).encode();

    test('a send cancelled before it begins reads no seed and starts no operation', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));

      await expectLater(
        service.send(
          plan: plan,
          recipientAddress: recipient,
          circuitBinsDir: '/unused',
          onProgress: (_) {},
          isCancelled: () => true,
        ),
        throwsA(isA<ClaimCancelled>()),
      );

      expect(mnemonicReads, 0);
      expect(sendService.capturedBatchesList, isEmpty);
    });

    test('a send cancelled while the seed is read starts no operation and frees its change index', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      expect(plan.changeToken, greaterThan(BigInt.zero));
      var cancelled = false;

      final gate = mnemonicGate = Completer<void>();
      final send = service.send(
        plan: plan,
        recipientAddress: recipient,
        circuitBinsDir: '/unused',
        onProgress: (_) {},
        isCancelled: () => cancelled,
      );
      await pumpEventQueue();
      expect(mnemonicReads, 1, reason: 'the send is waiting for the seed');
      cancelled = true;
      gate.complete();

      await expectLater(send, throwsA(isA<ClaimCancelled>()));
      expect(sendService.capturedBatchesList, isEmpty);

      // The change index the cancelled send had reserved goes to the next one.
      mnemonicGate = null;
      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});
      expect(sendService.capturedBatches![0][0].exitAccount2, Address.decode(changeAddressAt(0)).pubkey);
    });

    test('a send says each transaction it submits as it submits it', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      final submitted = <String>[];

      await service.send(
        plan: plan,
        recipientAddress: recipient,
        circuitBinsDir: '/unused',
        onProgress: (_) {},
        onTransactionSubmitted: submitted.add,
      );

      expect(submitted, ['0xbatch0']);
    });

    test('a send that is not cancelled goes through as before', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));

      final result = await service.send(
        plan: plan,
        recipientAddress: recipient,
        circuitBinsDir: '/unused',
        onProgress: (_) {},
        isCancelled: () => false,
      );

      expect(result.batchesSubmitted, 1);
      expect(sendService.capturedBatches![0][0].outputAmount1, 400);
      expect((await readStateFile())['nextChangeIndex'], 1);
    });
  });

  group('one scan at a time', () {
    test('a load started while another is in flight joins it', () async {
      discovery.used = {0};
      utxoService.gate = Completer<void>();
      final first = service.load();
      final second = service.load();
      await utxoService.reached.future;
      expect(utxoService.scans, 1);

      utxoService.gate!.complete();
      final states = await Future.wait([first, second]);
      expect(identical(states[0], states[1]), isTrue);
      expect(utxoService.scans, 1);

      // Once settled, the next load is a fresh scan.
      utxoService.gate = null;
      await service.load();
      expect(utxoService.scans, 2);
    });

    test('a failed scan is not handed to later callers', () async {
      discovery.used = {0};
      utxoService.gate = Completer<void>();
      final failing = service.load();
      await utxoService.reached.future;
      utxoService.gate!.completeError(StateError('indexer down'));
      await expectLater(failing, throwsA(isA<StateError>()));

      utxoService.gate = null;
      await service.load();
      expect(utxoService.scans, 2);
    });

    test('discardCachedState waits for the scan in flight before wiping', () async {
      discovery.used = {0};
      utxoService.gate = Completer<void>();
      final loading = service.load();
      var discarded = false;
      final discarding = service.discardCachedState().then((_) => discarded = true);
      await utxoService.reached.future;
      expect(discarded, isFalse);

      utxoService.gate!.complete();
      await loading;
      await discarding;
      expect(discarded, isTrue);
    });
  });

  group('address book', () {
    test('load derives every address at most once and attributes UTXOs to the right branch', () async {
      discovery.used = {0, 3};
      discovery.usedChange = {0, 1};
      final state = await service.load();

      // Discovery probed 0..19 on each branch; the used indices' key pairs
      // came from one batched call per branch, not a derivation per index.
      expect(hdWallet.derivations, 0);
      expect(hdWallet.derivedIndices.toSet(), {for (var i = 0; i < 20; i++) i});
      expect(hdWallet.derivedChangeIndices.toSet(), {for (var i = 0; i < 20; i++) i});
      // 2 address probes + 2 key-pair batches.
      expect(hdWallet.batchDerivations, 4);
      expect(state.accountId, addressAt(0));
      expect(state.ownAddresses, containsAll([addressAt(0), addressAt(3), changeAddressAt(0), changeAddressAt(1)]));
      expect(state.nextIndex, 4);
      expect(state.nextChangeIndex, 2);
    });

    test('ownsAddress and discardCachedState reuse addresses a load already derived', () async {
      discovery.used = {0, 1};
      discovery.usedChange = {0};
      await service.load();
      final before = hdWallet.batchDerivations;

      expect(await service.ownsAddress(addressAt(1)), isTrue);
      expect(await service.ownsAddress(changeAddressAt(0)), isTrue);
      expect(await service.ownsAddress(changeAddressAt(7)), isFalse);
      await service.discardCachedState();

      expect(hdWallet.batchDerivations, before);
      expect(hdWallet.derivations, 0);
      // Each entry point re-checks which seed the book belongs to.
      expect(hdWallet.ownerChecks, 5);
    });

    test('a different seed in the same wallet slot starts over: address book and persisted state', () async {
      // The first seed has handed out many receive and change indices and
      // has a spend in flight.
      await seedState(
        nextIndex: 30,
        nextChangeIndex: 50,
        pendingSpends: [
          PendingSpend(
            nullifiers: const ['0xn_old'],
            changeAddress: changeAddressAt(49),
            changeAmountToken: wormholeTokenFromScaled(500),
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );
      discovery.used = {0, 2};
      discovery.usedChange = {0};
      await service.load();
      expect(await service.ownsAddress(addressAt(2)), isTrue);
      expect((await readStateFile())['owner'], addressAt(0));

      // The wallet is deleted and another seed imported into the same index;
      // that seed has used external 0 and 1 and change 0 and 1.
      mnemonic = 'replacement mnemonic';
      hdWallet.seeds[mnemonic] = 7;
      discovery
        ..seed = 7
        ..used = {0, 1}
        ..usedChange = {0, 1};

      final state = await service.load();

      expect(state.accountId, addressAt(0, seed: 7));
      // Inheriting 30 / 50 would put the next receive and change addresses
      // past the gap limit, where no discovery would ever find the funds.
      expect(state.nextIndex, 2);
      expect(state.nextChangeIndex, 2);
      expect(state.pendingChangeToken, BigInt.zero);
      expect((await service.receiveKeyPair()).address, addressAt(2, seed: 7));
      expect((await readStateFile())['owner'], addressAt(0, seed: 7));
      expect(
        state.ownAddresses,
        containsAll([
          addressAt(0, seed: 7),
          addressAt(1, seed: 7),
          changeAddressAt(0, seed: 7),
          changeAddressAt(1, seed: 7),
        ]),
      );
      expect(state.ownAddresses, isNot(contains(addressAt(0))));
      expect(await service.ownsAddress(addressAt(1, seed: 7)), isTrue);
      expect(await service.ownsAddress(changeAddressAt(1, seed: 7)), isTrue);
      expect(await service.ownsAddress(addressAt(2)), isFalse);
      expect(await service.ownsAddress(changeAddressAt(0)), isFalse);
    });

    test('the same seed keeps its address book across loads', () async {
      discovery.used = {0};
      await service.load();
      final before = hdWallet.batchDerivations;
      await service.load();
      // Only the key-pair batch for the used index; the probes came from the book.
      expect(hdWallet.batchDerivations, before + 1);
    });

    test('a replacement seed does not inherit the change index of a send', () async {
      await seedState(nextIndex: 1, nextChangeIndex: 40, owner: addressAt(0));
      mnemonic = 'replacement mnemonic';
      hdWallet.seeds[mnemonic] = 7;
      discovery.seed = 7;
      final recipient = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x22))).encode();

      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});

      final exit2 = sendService.capturedBatches!.single.single.exitAccount2!;
      expect(Address(prefix: 189, pubkey: exit2).encode(), changeAddressAt(0, seed: 7));
      expect((await readStateFile())['nextChangeIndex'], 1);
    });

    test('a state file from before owners were recorded is adopted by the current seed', () async {
      await seedState(nextIndex: 5, nextChangeIndex: 3);
      discovery.used = {0};
      final state = await service.load();
      expect(state.nextIndex, 5);
      expect(state.nextChangeIndex, 3);
      expect((await readStateFile())['owner'], addressAt(0));
    });

    test('a new service instance for the same seed keeps the persisted indices', () async {
      discovery.used = {0, 1};
      discovery.usedChange = {0};
      await service.load();

      final again = EncryptedAccountService(
        walletIndex: 0,
        getMnemonic: () async => mnemonic,
        hdWalletService: hdWallet,
        utxoService: utxoService,
        discoveryService: discovery,
        sendService: sendService,
      );
      addTearDown(again.dispose);
      discovery.used = {0};
      discovery.usedChange = {};
      final state = await again.load();
      expect(state.nextIndex, 2);
      expect(state.nextChangeIndex, 1);
    });

    test('ownsAddress derives only the indices it has not seen', () async {
      await seedState(nextIndex: 2, nextChangeIndex: 1);
      expect(await service.ownsAddress(addressAt(2)), isTrue);
      // External 0 comes from the owner check; the probe derives the rest.
      expect(hdWallet.derivedIndices, [1, 2]);
      expect(hdWallet.derivedChangeIndices, isEmpty);

      expect(await service.ownsAddress(changeAddressAt(1)), isTrue);
      expect(hdWallet.derivedIndices, [1, 2]);
      expect(hdWallet.derivedChangeIndices, [0, 1]);

      // A later load that pushes nextIndex further derives only the new tail.
      await seedState(nextIndex: 4, nextChangeIndex: 1);
      expect(await service.ownsAddress(addressAt(4)), isTrue);
      expect(hdWallet.derivedIndices, [1, 2, 3, 4]);
    });

    test('the address book never holds a secret', () async {
      discovery.used = {0};
      final state = await service.load();
      for (final utxo in state.received) {
        expect(utxo.owner.secretHex, isEmpty);
      }
      // Key pairs for receiving still come from a fresh derivation.
      await service.receiveKeyPair();
      expect(hdWallet.derivations, 1);
    });
  });

  group('secret hygiene (M11)', () {
    final recipient = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x22))).encode();

    test('key pairs are re-derived on every call, never cached', () async {
      await seedState(nextIndex: 2);
      final before = hdWallet.derivations;
      await service.keyPairAt(0);
      await service.keyPairAt(0);
      await service.receiveKeyPair();
      expect(hdWallet.derivations, before + 3);
    });

    test('send re-derives input secrets from the owner index and zeroizes them afterwards', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));

      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});

      // The prover received the correct secret for the UTXO's owner index…
      expect(sendService.capturedSecretCopies.single, hex.decode(secretAt(0).replaceFirst('0x', '')));
      // …and the live buffer was zeroized once the send completed.
      final liveSecret = sendService.capturedBatches![0][0].secret;
      expect(liveSecret.every((b) => b == 0), isTrue);
    });

    test('send re-derives change-branch secrets for change-owned inputs', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(
        utxos: [_utxo(1000, isChange: true)],
        amountToken: wormholeTokenFromScaled(400),
      );

      await service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});

      expect(sendService.capturedSecretCopies.single, hex.decode(changeSecretAt(0).replaceFirst('0x', '')));
    });

    test('send zeroizes secrets even when the send fails', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      sendService.error = StateError('boom');

      await expectLater(
        service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {}),
        throwsA(isA<StateError>()),
      );
      final liveSecret = sendService.capturedBatches![0][0].secret;
      expect(liveSecret.every((b) => b == 0), isTrue);
    });
  });

  group('kept per network', () {
    const testnet = ChainNetwork(
      rpcEndpoints: ['https://node.test'],
      graphQlEndpoints: ['https://indexer.test'],
      storageScope: 'testnet',
    );
    File testnetFile() => File('${tempDir.path}/encrypted_account_w0@testnet.json');

    tearDown(() => ActiveNetwork.debugSet(null));

    test('on testnet the state is kept in a file of its own, and the build\'s network\'s is left alone', () async {
      await seedState(nextIndex: 5, nextChangeIndex: 3);
      ActiveNetwork.debugSet(testnet);
      discovery.used = {0, 1};

      final state = await service.load();

      expect(state.nextIndex, 2);
      expect((jsonDecode(await testnetFile().readAsString()) as Map<String, dynamic>)['nextIndex'], 2);
      expect((await readStateFile())['nextIndex'], 5);
    });

    test('a reset deletes the state of every network', () async {
      await seedState(nextIndex: 5);
      await testnetFile().writeAsString('{}');

      await EncryptedAccountService.clearAllPersistedState();

      expect(tempDir.listSync(), isEmpty);
    });
  });

  group('logout / dispose races', () {
    final recipient = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x22))).encode();
    File stateFile() => File('${tempDir.path}/encrypted_account_w0.json');

    test('a batch submitted after logout cannot recreate cleared state', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      sendService.gate = Completer<void>();
      final sendFuture = service.send(
        plan: plan,
        recipientAddress: recipient,
        circuitBinsDir: '/unused',
        onProgress: (_) {},
      );
      await sendService.reached.future;

      // Logout: quiesces every live instance, then wipes the state files.
      await EncryptedAccountService.clearAllPersistedState();
      expect(stateFile().existsSync(), isFalse);

      // The delayed batch submission now completes — its persistence callback
      // must fail on the disposed gate instead of resurrecting the file.
      sendService.gate!.complete();
      await expectLater(sendFuture, throwsA(isA<StateError>()));
      expect(stateFile().existsSync(), isFalse);
    });

    test('a load finishing after dispose cannot write state', () async {
      discovery.used = {0, 1};
      utxoService.gate = Completer<void>();
      final loadFuture = service.load();
      await utxoService.reached.future;

      await service.dispose();
      utxoService.gate!.complete();
      await expectLater(loadFuture, throwsA(isA<StateError>()));
      expect(stateFile().existsSync(), isFalse);
    });

    test('load and send refuse to start after dispose', () async {
      await seedState(nextIndex: 1);
      final plan = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      await service.dispose();
      await expectLater(service.load(), throwsA(isA<StateError>()));
      await expectLater(
        service.send(plan: plan, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {}),
        throwsA(isA<StateError>()),
      );
    });

    test('two overlapping sends allocate distinct change indices', () async {
      await seedState(nextIndex: 1);
      final plan1 = selectWormholeInputs(utxos: [_utxo(1000)], amountToken: wormholeTokenFromScaled(400));
      final plan2 = selectWormholeInputs(utxos: [_utxo(900)], amountToken: wormholeTokenFromScaled(300));
      expect(plan1.changeToken, greaterThan(BigInt.zero));
      expect(plan2.changeToken, greaterThan(BigInt.zero));

      sendService.gate = Completer<void>();
      final f1 = service.send(plan: plan1, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});
      final f2 = service.send(plan: plan2, recipientAddress: recipient, circuitBinsDir: '/unused', onProgress: (_) {});
      await sendService.reached.future;
      sendService.gate!.complete();
      await Future.wait([f1, f2]);

      expect(sendService.capturedBatchesList.length, 2);
      final change1 = sendService.capturedBatchesList[0][0][0].exitAccount2;
      final change2 = sendService.capturedBatchesList[1][0][0].exitAccount2;
      expect(change1, Address.decode(changeAddressAt(0)).pubkey);
      expect(change2, Address.decode(changeAddressAt(1)).pubkey);
    });
  });

  group('ownsAddress', () {
    test('recognizes both branches up to and including their next indices', () async {
      await seedState(nextIndex: 2, nextChangeIndex: 1);
      expect(await service.ownsAddress(addressAt(0)), isTrue);
      expect(await service.ownsAddress(addressAt(1)), isTrue);
      expect(await service.ownsAddress(addressAt(2)), isTrue);
      expect(await service.ownsAddress(addressAt(9)), isFalse);
      expect(await service.ownsAddress(changeAddressAt(0)), isTrue);
      expect(await service.ownsAddress(changeAddressAt(1)), isTrue);
      expect(await service.ownsAddress(changeAddressAt(9)), isFalse);
      final other = Address(prefix: 189, pubkey: Uint8List.fromList(List.filled(32, 0x33))).encode();
      expect(await service.ownsAddress(other), isFalse);
    });
  });

  group('PendingSpend', () {
    test('round-trips through JSON', () {
      final original = PendingSpend(
        nullifiers: ['0xabc', '0xdef'],
        changeAddress: 'addr_3',
        changeAmountToken: BigInt.from(123456),
        createdAtMs: 1700000000000,
      );
      final json = original.toJson();
      final restored = PendingSpend.fromJson(json);

      expect(restored.nullifiers, original.nullifiers);
      expect(restored.changeAddress, original.changeAddress);
      expect(restored.changeAmountToken, original.changeAmountToken);
      expect(restored.createdAtMs, original.createdAtMs);
    });

    test('round-trips with null changeAddress', () {
      final original = PendingSpend(
        nullifiers: ['0x01'],
        changeAddress: null,
        changeAmountToken: BigInt.zero,
        createdAtMs: 1700000000000,
      );
      final json = original.toJson();
      final restored = PendingSpend.fromJson(json);

      expect(restored.changeAddress, isNull);
      expect(restored.changeAmountToken, BigInt.zero);
    });

    test('loads a legacy file written with the changeAmountPlanck key', () {
      final restored = PendingSpend.fromJson({
        'nullifiers': ['0x01'],
        'changeAddress': 'addr_1',
        'changeAmountPlanck': '123456',
        'createdAtMs': 1700000000000,
      });

      expect(restored.changeAmountToken, BigInt.from(123456));
    });
  });

  group('EncryptedAccountState', () {
    EncryptedAccountState stateWith({List<WormholeUtxo> utxos = const [], BigInt? pendingChangeToken}) =>
        EncryptedAccountState(
          accountId: addressAt(0),
          ownAddresses: {addressAt(0)},
          received: utxos,
          spends: const {},
          utxos: utxos,
          pendingChangeToken: pendingChangeToken ?? BigInt.zero,
          nextIndex: 2,
          nextChangeIndex: 1,
        );

    test('balance includes pending change', () {
      final state = stateWith(utxos: [_utxo(100), _utxo(200)], pendingChangeToken: wormholeTokenFromScaled(50));
      final utxoSum = wormholeTokenFromScaled(100) + wormholeTokenFromScaled(200);
      expect(state.balance, utxoSum + wormholeTokenFromScaled(50));
    });

    test('maxSendable excludes pending change', () {
      final utxos = [_utxo(100), _utxo(200)];
      final state = stateWith(utxos: utxos, pendingChangeToken: wormholeTokenFromScaled(50));
      expect(state.maxSendable, wormholeMaxSendable(utxos));
    });
  });

  group('WormholeUtxoResult', () {
    test('utxos are the received transfers without a spend', () {
      final result = WormholeUtxoResult(
        received: [
          _utxo(100, nullifierHex: '0xa'),
          _utxo(200, nullifierHex: '0xb'),
        ],
        spends: {'0xa': _spend()},
      );
      expect(result.utxos.map((u) => u.nullifierHex), ['0xb']);
    });
  });
}
