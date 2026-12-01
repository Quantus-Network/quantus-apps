import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// What a node says of itself.
@immutable
class NodeAnswer {
  const NodeAnswer({required this.chain, required this.block});

  /// The chain's name, as the node gives it.
  final String chain;

  /// The latest block the node has.
  final int block;
}

/// How asking a custom network's node and indexer went.
@immutable
class NetworkCheck {
  const NetworkCheck({required this.node, required this.indexerAnswers});

  /// Null when the node gave no answer.
  final NodeAnswer? node;

  /// Null when the indexer was not asked, which it is not once the node has
  /// given no answer.
  final bool? indexerAnswers;

  /// Whether the app can run on this network.
  bool get passed => node != null && indexerAnswers == true;
}

/// Asks a custom network's node and indexer whether they are there, before
/// the app is relaunched on them.
class NetworkProbe {
  NetworkProbe(this._client, {this.timeout = const Duration(seconds: 8)});

  final http.Client _client;

  /// How long each of them has to answer.
  final Duration timeout;

  Future<NetworkCheck> check(CustomNetwork network) async {
    final node = await _askNode(Uri.parse(network.rpcUrl));
    if (node == null) return const NetworkCheck(node: null, indexerAnswers: null);
    return NetworkCheck(node: node, indexerAnswers: await _indexerAnswers(Uri.parse(network.indexerUrl)));
  }

  Future<NodeAnswer?> _askNode(Uri url) async {
    try {
      final chain = await _rpc(url, 'system_chain');
      final header = await _rpc(url, 'chain_getHeader');
      if (chain is! String) throw FormatException('The chain name is not text: $chain');
      if (header is! Map || header['number'] is! String) throw FormatException('The header has no number: $header');
      return NodeAnswer(chain: chain, block: int.parse((header['number'] as String).substring(2), radix: 16));
    } catch (e) {
      quantusPrint('No answer from the node at $url: $e');
      return null;
    }
  }

  /// What the node answers to [method]; throws when it does not.
  Future<Object?> _rpc(Uri url, String method) async {
    final answer = await _post(url, {'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': <Object>[]});
    if (answer['error'] != null) throw FormatException('$method failed: ${answer['error']}');
    return answer['result'];
  }

  Future<bool> _indexerAnswers(Uri url) async {
    try {
      final answer = await _post(url, {'query': '{ __typename }'});
      if (answer['errors'] != null) throw FormatException('The query failed: ${answer['errors']}');
      if (answer['data'] is! Map) throw FormatException('The answer has no data: $answer');
      return true;
    } catch (e) {
      quantusPrint('No answer from the indexer at $url: $e');
      return false;
    }
  }

  /// The JSON object [url] answers [body] with; throws when it gives none.
  Future<Map<String, dynamic>> _post(Uri url, Map<String, Object?> body) async {
    final response = await _client
        .post(url, headers: {'content-type': 'application/json'}, body: jsonEncode(body))
        .timeout(timeout);
    if (response.statusCode != 200) throw FormatException('Status ${response.statusCode}');
    final answer = jsonDecode(response.body);
    if (answer is! Map<String, dynamic>) throw FormatException('Not a JSON object: $answer');
    return answer;
  }
}

final networkProbeProvider = Provider<NetworkProbe>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return NetworkProbe(client);
});
