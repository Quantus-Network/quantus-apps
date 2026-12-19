import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:quantus_sdk/src/constants/app_constants.dart';

/// 1Click answered [statusCode]. [message] is the reason it gave, null when
/// its answer named none; [body] is the whole answer, kept for the log.
class SwapApiException implements Exception {
  final int statusCode;
  final String? message;
  final String body;

  const SwapApiException(this.statusCode, this.message, {this.body = ''});

  @override
  String toString() => 'SwapApiException($statusCode): ${message ?? body}';
}

/// Transport for the NEAR Intents 1Click API, through our proxy, which adds
/// the partner key; an answer outside 2xx becomes a [SwapApiException].
class OneClickService {
  /// Longest any request may take before it fails.
  static const requestTimeout = Duration(seconds: 30);

  /// Longest a recipient lookup stays in flight.
  static const depositLookupTimeout = Duration(seconds: 10);

  final http.Client _client;
  final Uri _base;

  /// Answers so far. A deposit address is one for good, and 1Click never
  /// issues an address that already exists, so neither answer goes stale.
  final _depositAddresses = <String, bool>{};

  /// The last answer to each GET with its ETag, so asking again costs a 304
  /// and no body while the resource is unchanged.
  final _etagged = <Uri, (String, Object?)>{};

  OneClickService({http.Client? client, String endpoint = AppConstants.oneClickEndpoint})
    : _client = client ?? http.Client(),
      _base = Uri.parse(endpoint);

  /// Whether 1Click issued [address] as the deposit address of a swap funded
  /// on its origin chain. Such an address takes exactly the one deposit its
  /// quote expects. Each address is asked about once. The history route is
  /// invite-only: a 403 from 1Click is thrown, never read as "not a deposit".
  Future<bool> isDepositAddress(String address) async {
    final known = _depositAddresses[address];
    if (known != null) return known;
    final json = await send(
      'GET',
      '/v0/account/history',
      query: {'depositAddress': address, 'depositType': 'ORIGIN_CHAIN', 'limit': '1'},
    ).timeout(depositLookupTimeout);
    return _depositAddresses[address] = ((json as Map<String, dynamic>)['items'] as List<dynamic>).isNotEmpty;
  }

  /// Whether 1Click has already confirmed [address] as a deposit address in
  /// an [isDepositAddress] that got its answer; never asks.
  bool isKnownDepositAddress(String address) => _depositAddresses[address] ?? false;

  Future<Object?> send(String method, String path, {Map<String, Object>? body, Map<String, String>? query}) async {
    final uri = _base.replace(path: path, queryParameters: query);
    final cached = method == 'GET' ? _etagged[uri] : null;
    final headers = {'Content-Type': 'application/json', 'If-None-Match': ?cached?.$1};
    final response =
        await (method == 'GET'
                ? _client.get(uri, headers: headers)
                : _client.post(uri, headers: headers, body: jsonEncode(body)))
            .timeout(requestTimeout);
    if (response.statusCode == 304 && cached != null) return cached.$2;
    final ok = response.statusCode >= 200 && response.statusCode < 300;
    Object? json;
    try {
      json = jsonDecode(response.body);
    } on FormatException {
      if (ok) rethrow;
    }
    if (!ok) {
      final reason = switch (json is Map ? json['message'] : null) {
        String s => s.trim(),
        List l => l.join(', '),
        _ => '',
      };
      throw SwapApiException(response.statusCode, reason.isEmpty ? null : reason, body: response.body);
    }
    final etag = response.headers['etag'];
    if (method == 'GET' && etag != null) _etagged[uri] = (etag, json);
    return json;
  }
}
