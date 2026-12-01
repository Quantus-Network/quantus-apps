import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/services/network_probe.dart';

const _local = CustomNetwork(rpcUrl: 'http://127.0.0.1:9944', indexerUrl: 'http://127.0.0.1:4350/v1/graphql');

http.Response _json(Object? body, {int status = 200}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

/// A node on the chain named "Quantus Local", at block 1204.
http.Response _node(http.Request request) {
  final call = jsonDecode(request.body) as Map<String, dynamic>;
  return _json({
    'jsonrpc': '2.0',
    'id': call['id'],
    'result': switch (call['method']) {
      'system_chain' => 'Quantus Local',
      'chain_getHeader' => {'number': '0x4b4', 'parentHash': '0x00'},
      final method => throw StateError('The probe asked the node for $method'),
    },
  });
}

http.Response _indexer(http.Request request) => _json({
  'data': {'__typename': 'query_root'},
});

/// Answers each request with what [node] or [indexer] gives for it, by the
/// URL it went to, and keeps the requests in [asked].
MockClient _network(
  List<http.Request> asked, {
  FutureOr<http.Response> Function(http.Request) node = _node,
  FutureOr<http.Response> Function(http.Request) indexer = _indexer,
}) => MockClient((request) async {
  asked.add(request);
  return switch ('${request.url}') {
    'http://127.0.0.1:9944' => await node(request),
    'http://127.0.0.1:4350/v1/graphql' => await indexer(request),
    final url => throw StateError('The probe asked $url'),
  };
});

void main() {
  late List<http.Request> asked;

  setUp(() => asked = []);

  NetworkProbe probe(MockClient client) => NetworkProbe(client, timeout: const Duration(milliseconds: 50));

  Iterable<String> askedOf(String url) => asked.where((request) => '${request.url}' == url).map((r) => r.body);

  group('a node that answers', () {
    test('gives its chain name and latest block, and the indexer is asked', () async {
      final check = await probe(_network(asked)).check(_local);

      expect(check.node?.chain, 'Quantus Local');
      expect(check.node?.block, 1204);
      expect(check.indexerAnswers, isTrue);
      expect(check.passed, isTrue);
    });

    test('is asked as JSON-RPC, by POST', () async {
      await probe(_network(asked)).check(_local);

      final calls = [for (final body in askedOf(_local.rpcUrl)) jsonDecode(body) as Map<String, dynamic>];
      expect([for (final call in calls) call['method']], ['system_chain', 'chain_getHeader']);
      expect(calls.every((call) => call['jsonrpc'] == '2.0' && call['params'] is List), isTrue);
      expect(asked.every((request) => request.method == 'POST'), isTrue);
      expect(asked.every((request) => request.headers['content-type']!.startsWith('application/json')), isTrue);
    });
  });

  group('a node is "no answer"', () {
    Future<NetworkCheck> checkWith(FutureOr<http.Response> Function(http.Request) node) =>
        probe(_network(asked, node: node)).check(_local);

    test('when it refuses the connection', () async {
      final check = await checkWith((_) => throw http.ClientException('Connection refused'));

      expect(check.node, isNull);
      expect(check.passed, isFalse);
    });

    test('when it does not answer in time', () async {
      final check = await checkWith((_) => Completer<http.Response>().future);

      expect(check.node, isNull);
    });

    test('when it answers with an error status', () async {
      expect((await checkWith((_) => _json({'error': 'no'}, status: 502))).node, isNull);
    });

    test('when it answers with something that is not JSON', () async {
      expect((await checkWith((_) => http.Response('<html>Welcome to nginx</html>', 200))).node, isNull);
    });

    test('when it answers with a JSON-RPC error', () async {
      final check = await checkWith(
        (_) => _json({
          'jsonrpc': '2.0',
          'id': 1,
          'error': {'code': -32601, 'message': 'Method not found'},
        }),
      );

      expect(check.node, isNull);
    });

    test('when its header has no block number', () async {
      final check = await checkWith((request) {
        final call = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({'jsonrpc': '2.0', 'id': call['id'], 'result': call['method'] == 'system_chain' ? 'Chain' : {}});
      });

      expect(check.node, isNull);
    });

    test('and the indexer is then not asked', () async {
      final check = await checkWith((_) => throw http.ClientException('Connection refused'));

      expect(check.indexerAnswers, isNull);
      expect(askedOf(_local.indexerUrl), isEmpty);
    });
  });

  group('the indexer', () {
    Future<NetworkCheck> checkWith(FutureOr<http.Response> Function(http.Request) indexer) =>
        probe(_network(asked, indexer: indexer)).check(_local);

    test('is asked one GraphQL query that any schema answers', () async {
      await probe(_network(asked)).check(_local);

      expect(askedOf(_local.indexerUrl).map(jsonDecode), [
        {'query': '{ __typename }'},
      ]);
    });

    test('fails when it answers with GraphQL errors', () async {
      final check = await checkWith(
        (_) => _json({
          'errors': [
            {'message': 'field not found'},
          ],
        }),
      );

      expect(check.node, isNotNull);
      expect(check.indexerAnswers, isFalse);
      expect(check.passed, isFalse);
    });

    test('fails when it answers with an error status', () async {
      expect((await checkWith((_) => _json({'data': {}}, status: 404))).indexerAnswers, isFalse);
    });

    test('fails when it answers with something that is not JSON', () async {
      expect((await checkWith((_) => http.Response('OK', 200))).indexerAnswers, isFalse);
    });

    test('fails when it refuses the connection', () async {
      final check = await checkWith((_) => throw http.ClientException('Connection refused'));

      expect(check.indexerAnswers, isFalse);
    });

    test('fails when it does not answer in time', () async {
      expect((await checkWith((_) => Completer<http.Response>().future)).indexerAnswers, isFalse);
    });
  });
}
