import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:polkadart/polkadart.dart';
import 'package:polkadart/substrate/era.dart' as polkadart_era;
import 'package:quantus_sdk/generated/bell/pallets/balances.dart' as balances_pallet;
import 'package:quantus_sdk/generated/bell/types/sp_runtime/multiaddress/multi_address.dart' as multi_address;
import 'package:quantus_sdk/quantus_sdk.dart';

class _RecordingProvider extends Provider {
  final List<(String, List<dynamic>)> calls = [];
  final FutureOr<RpcResponse> Function(String method, List<dynamic> params) handler;

  _RecordingProvider(this.handler);

  @override
  Future<RpcResponse> send(String method, List<dynamic> params) async {
    calls.add((method, params));
    return await handler(method, params);
  }

  @override
  Future<SubscriptionResponse> subscribe(
    String method,
    List<dynamic> params, {
    FutureOr<void> Function(String subscription)? onCancel,
  }) => throw UnimplementedError();

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {}

  @override
  bool isConnected() => true;
}

class _FakeRpcEndpointService extends RpcEndpointService {
  final _RecordingProvider _provider;

  _FakeRpcEndpointService(this._provider) : super.forUrls(const ['https://rpc.test']);

  @override
  Future<T> providerTask<T>(Future<T> Function(Provider provider) task) => task(_provider);
}

void main() {
  const finalizedHash = '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const genesisHash = '0x1111111111111111111111111111111111111111111111111111111111111111';
  const finalizedNumber = 611193;
  const bestNumber = 611293;

  final dest = const multi_address.$MultiAddress().id(List<int>.filled(32, 2));
  final call = const balances_pallet.Txs().transferAllowDeath(dest: dest, value: BigInt.from(1000));
  const account = Account(
    walletIndex: 0,
    index: 0,
    name: 'Test',
    accountId: AppConstants.debugTestAddress,
    scheme: DilithiumScheme.mlDsa87,
  );

  _RecordingProvider buildProvider({bool failFinalizedHead = false}) => _RecordingProvider((method, params) {
    return switch (method) {
      'state_getRuntimeVersion' => RpcResponse(
        id: 1,
        result: {
          'specName': 'quantus',
          'implName': 'quantus',
          'authoringVersion': 1,
          'specVersion': 153,
          'implVersion': 1,
          'transactionVersion': 6,
          'stateVersion': 1,
          'apis': <dynamic>[],
        },
      ),
      'chain_getBlockHash' when params.length == 1 && params.first == 0 => RpcResponse(id: 2, result: genesisHash),
      'chain_getFinalizedHead' =>
        failFinalizedHead
            ? RpcResponse(id: 3, error: {'code': -32000, 'message': 'finalized head unavailable'})
            : RpcResponse(id: 3, result: finalizedHash),
      'chain_getHeader' when params.isEmpty => RpcResponse(
        id: 4,
        result: {'number': '0x${bestNumber.toRadixString(16)}'},
      ),
      'chain_getHeader' when params.length == 1 && params.first == finalizedHash => RpcResponse(
        id: 5,
        result: {'number': '0x${finalizedNumber.toRadixString(16)}'},
      ),
      'system_accountNextIndex' => RpcResponse(id: 6, result: 42),
      _ => throw StateError('Unexpected RPC call: $method($params)'),
    };
  });

  test('mortal era constants exceed finalization depth and stay within cold-wallet expectation', () {
    expect(AppConstants.txMortalEraPeriodBlocks, 256);
    expect(AppConstants.coldWalletTxMortalEraPeriodBlocks, 256);
    expect(AppConstants.txMortalEraPeriodBlocks, greaterThan(AppConstants.finalizationDepthBlocks));
    expect(
      AppConstants.coldWalletTxMortalEraPeriodBlocks,
      lessThanOrEqualTo(AppConstants.coldWalletLongestExpectedEraPeriodBlocks),
    );
  });

  test('getExtrinsicPayload anchors mortality to chain_getFinalizedHead with 256-block era', () async {
    final provider = buildProvider();
    final service = SubstrateService.forTesting(_FakeRpcEndpointService(provider));

    final data = await service.getExtrinsicPayload(account, call, isSigned: false);

    expect(data.blockNumber, finalizedNumber);
    expect(data.blockHash, finalizedHash.replaceFirst('0x', ''));
    expect(data.nonce, 42);

    // Must fetch finalized head and its matching header — never unfinalized best head.
    expect(provider.calls.any((c) => c.$1 == 'chain_getFinalizedHead'), isTrue);
    expect(
      provider.calls.any((c) => c.$1 == 'chain_getHeader' && c.$2.length == 1 && c.$2.first == finalizedHash),
      isTrue,
    );
    expect(provider.calls.any((c) => c.$1 == 'chain_getBlockHash' && c.$2.isEmpty), isFalse);
    expect(provider.calls.any((c) => c.$1 == 'chain_getHeader' && c.$2.isEmpty), isFalse);

    // Verify encoded era bytes in the extrinsic match mortal(finalizedNumber, 256).
    final expectedEraHex = polkadart_era.Era.codec.encodeMortal(finalizedNumber, 256);
    final payloadHex = data.payload.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(payloadHex, contains(expectedEraHex));
  });

  test('getCurrentBlockNumber still returns best block number', () async {
    final provider = buildProvider();
    final service = SubstrateService.forTesting(_FakeRpcEndpointService(provider));

    expect(await service.getCurrentBlockNumber(), bestNumber);
  });

  test('fails early when chain_getFinalizedHead returns an RPC error', () async {
    final provider = buildProvider(failFinalizedHead: true);
    final service = SubstrateService.forTesting(_FakeRpcEndpointService(provider));

    await expectLater(
      service.getExtrinsicPayload(account, call, isSigned: false),
      throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('chain_getFinalizedHead'))),
    );
  });
}
