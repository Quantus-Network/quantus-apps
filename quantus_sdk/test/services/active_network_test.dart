import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _local = ChainNetwork(
  rpcEndpoints: ['http://127.0.0.1:9944'],
  graphQlEndpoints: ['http://127.0.0.1:4350/v1/graphql'],
  storageScope: 'custom',
);

void main() {
  setUp(() => ActiveNetwork.debugSet(null));
  tearDown(() => ActiveNetwork.debugSet(null));

  test('with nothing set, the network is the build\'s: its endpoints, and the keys as they are today', () {
    final network = ActiveNetwork.current;

    expect(network.rpcEndpoints, AppConstants.rpcEndpoints);
    expect(network.graphQlEndpoints, AppConstants.graphQlEndpoints);
    expect(network.storageScope, isEmpty);
    expect(ActiveNetwork.key('multisig_accounts_v1'), 'multisig_accounts_v1');
  });

  test('a network set at boot is the one the endpoint services are built for', () {
    ActiveNetwork.use(_local);

    expect(ActiveNetwork.current, same(_local));
    expect(RpcEndpointService().endpoints.map((e) => e.url), ['http://127.0.0.1:9944']);
    expect(GraphQlEndpointService().endpoints.map((e) => e.url), ['http://127.0.0.1:4350/v1/graphql']);
  });

  test('setting a network once it has been read throws: nothing may already be using another', () {
    ActiveNetwork.current;

    expect(() => ActiveNetwork.use(_local), throwsStateError);
    expect(ActiveNetwork.current.storageScope, isEmpty);
  });

  test('reading a key counts as reading the network', () {
    ActiveNetwork.key('notifications');

    expect(() => ActiveNetwork.use(_local), throwsStateError);
  });

  test('a network with a storage scope keeps what belongs to one chain under keys of its own', () {
    ActiveNetwork.use(_local);

    expect(ActiveNetwork.key('multisig_accounts_v1'), 'multisig_accounts_v1@custom');
    expect(ActiveNetwork.fileName('encrypted_account_w0', '.json'), 'encrypted_account_w0@custom.json');
  });

  test('a file of the build\'s network keeps the name it has today', () {
    expect(ActiveNetwork.fileName('encrypted_account_w0', '.json'), 'encrypted_account_w0.json');
  });
}
