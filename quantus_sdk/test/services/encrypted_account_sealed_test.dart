import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:ss58/ss58.dart';

String _addr(int index, {bool isChange = false}) {
  final pubkey = Uint8List(32)
    ..[30] = isChange ? 1 : 0
    ..[31] = index;
  return Address(prefix: 189, pubkey: pubkey).encode();
}

class _FakeHdWallet extends HdWalletService {
  @override
  Future<List<String>> deriveWormholeAddresses({
    required String mnemonic,
    required List<int> indices,
    int account = 0,
    bool isChange = false,
  }) async => [for (final i in indices) _addr(i, isChange: isChange)];
}

class _FakeDiscovery extends AccountDiscoveryService {
  final Set<String> usedAddresses;

  _FakeDiscovery(this.usedAddresses) : super(_FakeHdWallet());

  @override
  Future<Set<int>> discoverUsedIndicesBatched({
    required Future<List<String>> Function(List<int> indices) addressesAt,
    int gapLimit = 20,
    int knownLength = 0,
  }) async {
    final probeCount = knownLength + gapLimit;
    final indices = [for (var i = 0; i < probeCount; i++) i];
    final addrs = await addressesAt(indices);
    final used = <int>{};
    for (var i = 0; i < addrs.length; i++) {
      if (usedAddresses.contains(addrs[i])) used.add(i);
    }
    return used;
  }
}

class _FakeUtxoService extends WormholeUtxoService {
  final Map<String, List<WormholeTransfer>> transfersByAddress = {};
  final Map<String, String> cachedNullifiers = {};

  @override
  Future<WormholeUtxoResult> getUnspentUtxos({
    required List<WormholeAddressInfo> addresses,
    Future<Map<String, String>> Function(List<({String address, WormholeTransfer transfer})> missing)?
    computeMissingNullifiers,
    WormholeProgressCallback? onProgress,
    IsCancelledCallback? isCancelled,
  }) async {
    final missing = <({String address, WormholeTransfer transfer})>[];
    for (final info in addresses) {
      for (final t in transfersByAddress[info.address] ?? const <WormholeTransfer>[]) {
        if (!cachedNullifiers.containsKey(t.id)) {
          missing.add((address: info.address, transfer: t));
        }
      }
    }
    if (missing.isNotEmpty && computeMissingNullifiers != null) {
      final computed = await computeMissingNullifiers(missing);
      cachedNullifiers.addAll(computed);
    }
    final received = <WormholeUtxo>[];
    var uncached = 0;
    for (final info in addresses) {
      for (final t in transfersByAddress[info.address] ?? const <WormholeTransfer>[]) {
        final nullifier = cachedNullifiers[t.id];
        if (nullifier == null) {
          uncached++;
          continue;
        }
        received.add(WormholeUtxo(transfer: t, owner: info, nullifierHex: nullifier));
      }
    }
    return WormholeUtxoResult(received: received, spends: const {}, uncachedNullifierCount: uncached);
  }
}

class _FakeSendService extends WormholeSendService {
  List<List<WormholeLeafSpend>>? capturedBatches;
  bool invokedSealedProver = false;

  @override
  Future<ClaimResult> sendSpends({
    required List<List<WormholeLeafSpend>> batches,
    required String circuitBinsDir,
    required ClaimProgressCallback onProgress,
    Future<List<ProofOutput>> Function(List<SealedWormholeProofInput> inputs)? sealedProver,
    Future<void> Function(int batchIndex, List<String> nullifierHexes)? onBatchSubmitted,
    void Function(String txHash)? onTransactionSubmitted,
    String? rpcUrl,
  }) async {
    capturedBatches = batches;
    if (sealedProver != null) {
      invokedSealedProver = true;
      await sealedProver(const []);
    }
    await onBatchSubmitted?.call(0, const ['0xdeadbeef']);
    return ClaimResult(
      totalWithdrawn: wormholeTokenFromScaled(100),
      transfersProcessed: batches.fold(0, (sum, b) => sum + b.length),
      batchesSubmitted: batches.length,
      txHashes: const ['0xtx'],
    );
  }
}

class _FakeSealedKeyStore implements SealedWalletKeyStore {
  final List<String> prompts = [];
  int nullifierCalls = 0;
  int firstHashCalls = 0;
  int proofCalls = 0;
  int addressCalls = 0;

  @override
  bool get promptInProgress => false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> hasPhrase(int walletIndex) async => true;

  @override
  Future<void> sealPhrase(int walletIndex, String phrase) async {}

  @override
  Future<void> deletePhrase(int walletIndex) async {}

  @override
  Future<void> deleteAll(Iterable<int> walletIndices) async {}

  @override
  Future<List<AccountPublicKey>> deriveAccountKeys(
    int walletIndex,
    List<AccountPath> accounts, {
    required String prompt,
  }) async {
    prompts.add(prompt);
    return const [];
  }

  @override
  Future<Uint8List> signExtrinsic(
    Account account,
    Uint8List message, {
    required int specVersion,
    required String prompt,
  }) async {
    prompts.add(prompt);
    return Uint8List(0);
  }

  @override
  Future<String> revealPhrase(int walletIndex, {required String prompt}) async {
    prompts.add(prompt);
    return 'phrase';
  }

  @override
  Future<List<String>> deriveWormholeAddresses(int walletIndex, List<String> paths, {required String prompt}) async {
    addressCalls++;
    prompts.add(prompt);
    return [
      for (final p in paths)
        () {
          final parts = p.split('/');
          final isChange = parts[4].startsWith('1');
          final index = int.parse(parts[5].replaceAll("'", ''));
          return _addr(index, isChange: isChange);
        }(),
    ];
  }

  @override
  Future<String> deriveWormholeFirstHash(int walletIndex, String path, {required String prompt}) async {
    firstHashCalls++;
    prompts.add(prompt);
    return '0x1234567890abcdef';
  }

  @override
  Future<List<String>> computeWormholeNullifiers(
    int walletIndex,
    List<WormholeNullifierTarget> targets, {
    required String prompt,
  }) async {
    nullifierCalls++;
    prompts.add(prompt);
    return [for (final t in targets) '0xnull_${t.transferCount}'];
  }

  @override
  Future<List<ProofOutput>> generateWormholeProofs(
    int walletIndex,
    List<SealedWormholeProofInput> inputs, {
    required String prompt,
  }) async {
    proofCalls++;
    prompts.add(prompt);
    return const [];
  }

  @override
  void cancelWormholeProve() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('encrypted_sealed_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
  });

  tearDown(() async {
    await EncryptedAccountService.disposeAll();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('sealed lookahead + nullifier caching never prompts in background polls', () async {
    final sealed = _FakeSealedKeyStore();
    final utxos = _FakeUtxoService();
    final discovery = _FakeDiscovery({_addr(0)});
    final sendService = _FakeSendService();

    final service = EncryptedAccountService(
      walletIndex: 0,
      getMnemonic: () async => throw StateError('getMnemonic must never be called when sealed'),
      sealedKeyStore: sealed,
      fallbackOwnerAddress: _addr(0),
      hdWalletService: _FakeHdWallet(),
      utxoService: utxos,
      discoveryService: discovery,
      sendService: sendService,
    );

    // Seed lookahead from in-memory phrase (as during creation/import/migration).
    await service.seedLookaheadFromMnemonic('seed words');
    expect(sealed.prompts, isEmpty);

    // Receive address and self-send check use cached public lookahead: 0 prompts.
    expect(await service.receiveAddress(), _addr(0));
    expect(await service.ownsAddress(_addr(0)), isTrue);
    expect(sealed.prompts, isEmpty);

    // New deposit arrives while app is polling in background: 0 prompts, needsSync=true.
    utxos.transfersByAddress[_addr(0)] = [
      WormholeTransfer(
        id: 'tx-1',
        blockHeight: 10,
        timestamp: DateTime(2026),
        fromId: 'sender',
        toId: _addr(0),
        amount: wormholeTokenFromScaled(200),
        toHash: '0x00',
        leafIndex: BigInt.one,
        transferCount: BigInt.from(7),
        extrinsicId: '',
        viaWormhole: false,
      ),
    ];

    final bgState = await service.load();
    expect(bgState.needsSync, isTrue);
    expect(bgState.uncachedDepositCount, 1);
    expect(sealed.prompts, isEmpty);

    // Explicit user sync prompts once, computes nullifier in Rust, and caches it.
    final synced = await service.syncWithPrompt(prompt: 'Sync private balance');
    expect(synced.needsSync, isFalse);
    expect(synced.uncachedDepositCount, 0);
    expect(synced.utxos, hasLength(1));
    expect(synced.utxos.single.nullifierHex, '0xnull_7');
    expect(sealed.nullifierCalls, 1);
    expect(sealed.prompts, ['Sync private balance']);

    // Subsequent background poll sees the UTXO with 0 additional prompts!
    final nextBg = await service.load();
    expect(nextBg.needsSync, isFalse);
    expect(nextBg.utxos, hasLength(1));
    expect(sealed.prompts, hasLength(1));

    // Inner hash prompts once inside Rust without exposing wormhole secret.
    expect(await service.receiveInnerHash(prompt: 'Show inner hash'), '0x1234567890abcdef');
    expect(sealed.firstHashCalls, 1);

    // Sealed send invokes sealedProver with empty Dart secret + derivationPath.
    final plan = selectWormholeInputs(utxos: synced.utxos, amountToken: wormholeTokenFromScaled(100));
    await SealedWalletKeyStore.withPrompt(
      'Confirm send',
      () => service.send(plan: plan, recipientAddress: _addr(99), circuitBinsDir: tempDir.path, onProgress: (_) {}),
    );
    expect(sendService.invokedSealedProver, isTrue);
    expect(sealed.proofCalls, 1);
    final leaf = sendService.capturedBatches!.single.single;
    expect(leaf.secret, isEmpty);
    expect(leaf.derivationPath, HdWalletService.wormholePath(index: 0));
  });
}
