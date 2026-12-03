import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed25519;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _usdcEth = SwapToken(
  assetId: 'nep141:eth-0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48.omft.near',
  symbol: 'USDC',
  network: 'ETH',
  decimals: 6,
  usdPrice: 0.99966,
);
const _wnear = SwapToken(assetId: 'nep141:wrap.near', symbol: 'WNEAR', network: 'NEAR', decimals: 24, usdPrice: 3.47);
const _refund = '0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045';

/// The fee 1Click adds to the echoed request of a confidential quote.
const _oneClickFee = {'recipient': '2238fd089f1c92b206c218cd16b8676cb98964e0d50f8ab729c6396a81e07805', 'fee': 20};
const _recipient = 'qznQKhufTDfU3szAzfgCny7wMhxUN3qjEqneiRUNgC7MjSDyG';

/// Stands in for 1Click's signing key; responses the mock serves are signed with it.
final _managerKeyPair = ed25519.generateKey();
final _managerPublicKey = OneClickQuoteSignature.encodeKey(Uint8List.fromList(_managerKeyPair.publicKey.bytes));

Map<String, dynamic> _signed(Map<String, dynamic> response) {
  final message = utf8.encode(OneClickQuoteSignature.hash(response));
  return {
    ...response,
    'signature': OneClickQuoteSignature.encodeKey(ed25519.sign(_managerKeyPair.privateKey, message)),
  };
}

/// A preferences store that works as the Linux and Windows ones do: an edit
/// goes into the copy it keeps in [memory] first and is then written to
/// [disk], and a write that fails answers false with the edit still in memory.
class _DiskBackedStore extends SharedPreferencesStorePlatform {
  _DiskBackedStore(Map<String, Object> saved) : disk = {...saved}, memory = {...saved};

  Map<String, Object> disk;
  final Map<String, Object> memory;

  /// Whether a write reaches [disk].
  bool isWritable = true;

  _RefusedWrite? _refused;

  /// The next write waits until it is refused, then answers false; the
  /// writes after it are not held.
  _RefusedWrite refuseNextWrite() => _refused = _RefusedWrite();

  Future<bool> _write() async {
    if (_refused case final refused?) {
      _refused = null;
      refused._reached.complete();
      await refused._refused.future;
      return false;
    }
    if (!isWritable) return false;
    disk = {...memory};
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async => {...memory};

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    memory[key] = value;
    return _write();
  }

  @override
  Future<bool> remove(String key) async {
    memory.remove(key);
    return _write();
  }

  @override
  Future<bool> clear() async {
    memory.clear();
    return _write();
  }
}

class _RefusedWrite {
  final _reached = Completer<void>();
  final _refused = Completer<void>();

  /// Completes once the write is in memory and waiting for its answer.
  Future<void> get reached => _reached.future;

  /// Answers the write: refused.
  void refuse() => _refused.complete();
}

/// Makes the preferences read from and write to a [_DiskBackedStore] holding
/// [saved].
_DiskBackedStore _useStore(Map<String, Object> saved) {
  SharedPreferences.setMockInitialValues({});
  final store = _DiskBackedStore(saved);
  SharedPreferencesStorePlatform.instance = store;
  return store;
}

final _liveDeadline = DateTime.now().toUtc().add(const Duration(minutes: 30)).toIso8601String();

/// A quote answering the fixture request, or [request] when given.
Map<String, dynamic> _quoteResponse({
  bool dry = true,
  String? depositAddress,
  Map<String, dynamic>? request,
  String? liveDeadline,
}) => _signed({
  'quote': {
    'depositAddress': ?depositAddress,
    'amountIn': request?['amount'] ?? '10000000',
    'amountInFormatted': '10.0',
    'amountInUsd': '9.996620000000',
    'minAmountIn': request?['amount'] ?? '10000000',
    'amountOut': '2861051688077884367566500',
    'amountOutFormatted': '2.8610516880778843675665',
    'amountOutUsd': '9.956459874511',
    'minAmountOut': '2832441171197105523890835',
    if (!dry) 'deadline': liveDeadline ?? _liveDeadline,
    'timeEstimate': 45,
    'refundFee': '300000',
    'withdrawFee': '0',
  },
  'quoteRequest': {
    'dry': dry,
    'swapType': 'EXACT_INPUT',
    'slippageTolerance': 100,
    'originAsset': _usdcEth.assetId,
    'destinationAsset': _wnear.assetId,
    'amount': '10000000',
    'refundTo': _refund,
    'recipient': _recipient,
    'deadline': '2026-09-20T06:00:50.000Z',
    'confidentiality': 'basic',
    ...?request,
    'appFees': [_oneClickFee],
  },
  'timestamp': '2026-09-20T05:50:50.975Z',
  'correlationId': 'corr-1',
});

/// An exact-output quote answering [request]: [amountOut] arrives, or what was
/// asked for, for a payment with a 1% buffer over what the swap needs.
Map<String, dynamic> _exactOutputResponse(Map<String, dynamic> request, {String? amountOut}) {
  final dry = request['dry'] as bool;
  final response = _quoteResponse(dry: dry, depositAddress: dry ? null : '0xdeposit', request: request);
  (response['quote'] as Map<String, dynamic>).addAll({
    'amountIn': '57143717',
    'minAmountIn': '56572279',
    'amountOut': amountOut ?? request['amount'],
    'minAmountOut': amountOut ?? request['amount'],
  });
  return _signed(response);
}

Map<String, dynamic> _statusResponse(String status, {Map<String, dynamic>? details}) => {
  'correlationId': 'corr-2',
  'status': status,
  'updatedAt': '2026-09-20T05:55:00.000Z',
  'quoteResponse': _quoteResponse(dry: false, depositAddress: '0xdeposit'),
  'swapDetails': ?details,
};

/// CoinGecko's markets answer for the listing fixtures.
final _marketCaps = jsonEncode([
  {'id': 'bitcoin', 'symbol': 'btc', 'market_cap': 1.6e12, 'image': 'https://img.test/bitcoin.png'},
  {'id': 'usd-coin', 'symbol': 'usdc', 'market_cap': 7.3e10, 'image': 'https://img.test/usdc.png'},
  {'id': 'wrapped-near', 'symbol': 'wnear', 'market_cap': 1.2e8, 'image': null},
]);

/// CoinGecko's asset platforms answer: a logo for Ethereum and NEAR only.
final _platforms = jsonEncode([
  {
    'id': 'ethereum',
    'image': {'small': 'https://img.test/ethereum-chain.png'},
  },
  {
    'id': 'near-protocol',
    'image': {'small': 'https://img.test/near-chain.png'},
  },
]);

/// [handler] answers 1Click; CoinGecko answers [marketCaps] and [_platforms].
SwapService _service(
  Future<http.Response> Function(http.Request request) handler, {
  String? quantusAssetId,
  bool preflight = false,
  Future<http.Response> Function(http.Request request)? marketCaps,
}) => SwapService(
  endpoint: 'https://oneclick.test',
  client: MockClient(
    (r) => r.url.host != 'api.coingecko.com'
        ? handler(r)
        : r.url.path == '/api/v3/asset_platforms'
        ? Future.value(http.Response(_platforms, 200))
        : (marketCaps ?? (_) async => http.Response(_marketCaps, 200))(r),
  ),
  managerPublicKey: _managerPublicKey,
  quantusAssetId: quantusAssetId,
  preflight: preflight,
);

Map<String, dynamic> _sentRequest(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

Future<SwapQuote> _quote(SwapService service, {bool dry = true}) => service.getQuote(
  from: _usdcEth,
  to: _wnear,
  amount: BigInt.from(10000000),
  refundAddress: _refund,
  recipient: _recipient,
  dry: dry,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('getQuote', () {
    test('posts the 1Click quote request and parses the quote', () async {
      late Map<String, dynamic> sent;
      late http.Request request;
      final before = DateTime.now().toUtc();
      final service = _service((r) async {
        request = r;
        sent = jsonDecode(r.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_quoteResponse(request: _sentRequest(r))), 200);
      });

      final quote = await _quote(service);

      expect(request.method, 'POST');
      expect(request.url.toString(), 'https://oneclick.test/v0/quote');
      expect(sent, {
        'dry': true,
        'swapType': 'EXACT_INPUT',
        'slippageTolerance': 100,
        'originAsset': _usdcEth.assetId,
        'depositType': 'ORIGIN_CHAIN',
        'depositMode': 'SIMPLE',
        'destinationAsset': _wnear.assetId,
        'amount': '10000000',
        'refundTo': _refund,
        'refundType': 'ORIGIN_CHAIN',
        'recipient': _recipient,
        'recipientType': 'DESTINATION_CHAIN',
        'deadline': isA<String>(),
        'quoteWaitingTimeMs': 3000,
        'referral': 'quantus',
        'confidentiality': 'basic',
      });
      final deadline = DateTime.parse(sent['deadline'] as String);
      // The request deadline is sent at millisecond precision.
      expect(deadline.difference(before), greaterThan(SwapService.depositWindow - const Duration(seconds: 1)));
      expect(deadline.difference(before), lessThan(SwapService.depositWindow + const Duration(seconds: 10)));

      expect(quote.fromToken, _usdcEth);
      expect(quote.toToken, _wnear);
      expect(quote.swapType, SwapType.exactInput);
      expect(quote.amountIn, BigInt.from(10000000));
      expect(quote.minAmountIn, BigInt.from(10000000));
      expect(quote.amountOut, BigInt.parse('2861051688077884367566500'));
      expect(quote.minAmountOut, BigInt.parse('2832441171197105523890835'));
      expect(quote.amountInUsd, closeTo(9.99662, 1e-9));
      expect(quote.amountOutUsd, closeTo(9.956459874511, 1e-9));
      expect(quote.slippageBps, 100);
      expect(quote.refundAddress, _refund);
      expect(quote.recipient, _recipient);
      expect(quote.deadline, DateTime.parse(sent['deadline'] as String));
      expect(quote.timeEstimate, const Duration(seconds: 45));
      expect(quote.correlationId, 'corr-1');
      expect(quote.signature, startsWith('ed25519:'));
      expect(quote.depositAddress, isNull);
      expect(quote.withdrawFee, BigInt.zero);
      expect(quote.refundFee, BigInt.from(300000));
      expect(quote.feeBps, 20);
    });

    test('adds up the fee of every recipient, and a quote that names no fee has none', () async {
      Map<String, dynamic>? appFees;
      final service = _service((r) async {
        final response = _quoteResponse(request: _sentRequest(r));
        final echoed = response['quoteRequest'] as Map<String, dynamic>;
        if (appFees == null) {
          echoed.remove('appFees');
          (response['quote'] as Map<String, dynamic>)
            ..remove('withdrawFee')
            ..remove('refundFee');
        } else {
          echoed.addAll(appFees);
        }
        return http.Response(jsonEncode(response), 200);
      });

      final bare = await _quote(service);
      expect(
        (bare.withdrawFee, bare.refundFee, bare.feeBps, bare.feeAmount),
        (BigInt.zero, BigInt.zero, 0, BigInt.zero),
      );

      appFees = {
        'appFees': [
          _oneClickFee,
          {'fee': 20},
        ],
      };
      final charged = await _quote(service);
      expect((charged.feeBps, charged.feeAmount), (40, BigInt.from(40000)));
    });

    test('asks for a memo deposit on chains that need one', () async {
      late Map<String, dynamic> sent;
      final service = _service((r) async {
        sent = _sentRequest(r);
        return http.Response(jsonEncode(_quoteResponse(request: sent)), 200);
      });
      const xlm = SwapToken(assetId: 'nep245:xlm', symbol: 'XLM', network: 'STELLAR', decimals: 7, usdPrice: 0.2);
      await service.getQuote(
        from: xlm,
        to: _wnear,
        amount: BigInt.one,
        refundAddress: 'GREFUND',
        recipient: _recipient,
      );
      expect(sent['depositMode'], 'MEMO');
    });

    test('gives a deposit from a slow chain two hours', () async {
      late Map<String, dynamic> sent;
      final before = DateTime.now().toUtc();
      final service = _service((r) async {
        sent = _sentRequest(r);
        return http.Response(jsonEncode(_quoteResponse(request: sent)), 200);
      });
      const btc = SwapToken(assetId: 'nep141:btc.omft.near', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 1);
      await service.getQuote(from: btc, to: _wnear, amount: BigInt.one, refundAddress: _refund, recipient: _recipient);
      final deadline = DateTime.parse(sent['deadline'] as String);
      expect(SwapService.depositWindowFor('BTC'), const Duration(hours: 2));
      expect(deadline.difference(before), greaterThan(const Duration(hours: 2) - const Duration(seconds: 1)));
      expect(deadline.difference(before), lessThan(const Duration(hours: 2, seconds: 10)));
    });

    test('rejects a quote whose signature does not cover its deposit address', () async {
      final service = _service((r) async {
        final tampered = _quoteResponse(depositAddress: '0xdeposit', request: _sentRequest(r));
        (tampered['quote'] as Map<String, dynamic>)['depositAddress'] = '0xattacker';
        return http.Response(jsonEncode(tampered), 200);
      });
      await expectLater(
        _quote(service, dry: false),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('signature'))),
      );
    });

    test('rejects a signed quote that answers a different request', () async {
      final service = _service(
        (r) async => http.Response(jsonEncode(_quoteResponse(request: {..._sentRequest(r), 'amount': '999'})), 200),
      );
      await expectLater(
        _quote(service),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('amount'))),
      );
    });

    test('rejects a quote that prices a different input amount', () async {
      final service = _service((r) async {
        final response = _quoteResponse(request: _sentRequest(r));
        (response['quote'] as Map<String, dynamic>)['amountIn'] = '999';
        return http.Response(jsonEncode(_signed(response)), 200);
      });
      await expectLater(
        _quote(service),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('999'))),
      );
    });

    test('quotes an exact output: the amount arrives, the payment holds the slippage buffer', () async {
      final sent = <Map<String, dynamic>>[];
      final service = _service((r) async {
        sent.add(_sentRequest(r));
        return http.Response(jsonEncode(_exactOutputResponse(sent.last)), 200);
      });
      final tenNear = BigInt.parse('10000000000000000000000000');

      final quote = await service.getQuote(
        from: _usdcEth,
        to: _wnear,
        amount: tenNear,
        swapType: SwapType.exactOutput,
        refundAddress: _refund,
        recipient: _recipient,
      );
      expect(sent.single['swapType'], 'EXACT_OUTPUT');
      expect(sent.single['amount'], '$tenNear');
      expect(quote.swapType, SwapType.exactOutput);
      expect(quote.amountOut, tenNear);
      expect(quote.minAmountOut, tenNear);
      expect(quote.amountIn, BigInt.from(57143717));
      expect(quote.minAmountIn, BigInt.from(56572279));

      final order = await service.createSwap(quote);
      expect(sent.last, containsPair('dry', false));
      expect(sent.last, containsPair('swapType', 'EXACT_OUTPUT'));
      expect(sent.last, containsPair('amount', '$tenNear'));
      expect(order.quote.amountIn, BigInt.from(57143717));
    });

    test('rejects an exact-output quote that pays out a different amount', () async {
      final service = _service(
        (r) async => http.Response(jsonEncode(_exactOutputResponse(_sentRequest(r), amountOut: '999')), 200),
      );
      await expectLater(
        service.getQuote(
          from: _usdcEth,
          to: _wnear,
          amount: BigInt.from(1000),
          swapType: SwapType.exactOutput,
          refundAddress: _refund,
          recipient: _recipient,
        ),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('amountOut'))),
      );
    });

    test('rejects a quote that echoes another deadline', () async {
      final service = _service(
        (r) async => http.Response(
          jsonEncode(_quoteResponse(request: {..._sentRequest(r), 'deadline': '2026-01-01T00:00:00.000Z'})),
          200,
        ),
      );
      await expectLater(
        _quote(service),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('deadline'))),
      );
    });

    test('sends no API key header: the proxy adds it', () async {
      late http.Request request;
      final service = _service((r) async {
        request = r;
        return http.Response(jsonEncode(_quoteResponse(request: _sentRequest(r))), 200);
      });
      await _quote(service);
      expect(request.headers.containsKey('X-API-Key'), isFalse);
    });

    test('surfaces the server message on a rejected quote', () async {
      final service = _service(
        (_) async => http.Response('{"message":"refundTo is not valid","correlationId":"c","path":"/v0/quote"}', 400),
      );
      await expectLater(
        _quote(service),
        throwsA(
          isA<SwapApiException>()
              .having((e) => e.statusCode, 'statusCode', 400)
              .having((e) => e.message, 'message', 'refundTo is not valid'),
        ),
      );
    });

    test('joins a list of validation messages', () async {
      final service = _service(
        (_) async => http.Response('{"message":["amount must be a string","dry required"]}', 400),
      );
      await expectLater(
        _quote(service),
        throwsA(isA<SwapApiException>().having((e) => e.message, 'message', 'amount must be a string, dry required')),
      );
    });

    test('keeps a non-JSON error body as the message', () async {
      final service = _service((_) async => http.Response('<html>502 Bad Gateway</html>', 502));
      await expectLater(
        _quote(service),
        throwsA(
          isA<SwapApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.message, 'message', '<html>502 Bad Gateway</html>'),
        ),
      );
    });
  });

  group('createSwap', () {
    test('re-quotes live and keeps the deposit address and live deadline', () async {
      final sentDry = <bool>[];
      final service = _service((r) async {
        final dry = (jsonDecode(r.body) as Map<String, dynamic>)['dry'] as bool;
        sentDry.add(dry);
        return http.Response(
          jsonEncode(_quoteResponse(dry: dry, depositAddress: dry ? null : '0xdeposit', request: _sentRequest(r))),
          200,
        );
      });

      final order = await service.createSwap(await _quote(service));

      expect(sentDry, [true, false]);
      expect(order.status, SwapStatus.pendingDeposit);
      expect(order.depositAddress, '0xdeposit');
      expect(order.quote.deadline.difference(DateTime.now()), greaterThan(const Duration(minutes: 29)));

      final saved = await service.getSavedLiveQuotes();
      expect(saved, hasLength(1));
      expect(saved.single['signature'], startsWith('ed25519:'));
      expect((saved.single['quote'] as Map)['depositAddress'], '0xdeposit');
      expect(order.amountOut, isNull);
    });

    test('refuses a live quote whose deposit deadline is too near', () async {
      final service = _service((r) async {
        final sent = _sentRequest(r);
        final dry = sent['dry'] as bool;
        final soon = DateTime.now().toUtc().add(const Duration(minutes: 1)).toIso8601String();
        return http.Response(
          jsonEncode(
            _quoteResponse(dry: dry, depositAddress: dry ? null : '0xdeposit', liveDeadline: soon, request: sent),
          ),
          200,
        );
      });
      await expectLater(
        service.createSwap(await _quote(service)),
        throwsA(isA<SwapQuoteIntegrityException>().having((e) => e.message, 'message', contains('deadline'))),
      );
    });

    test('refuses a live quote without a deposit address', () async {
      final service = _service((r) async => http.Response(jsonEncode(_quoteResponse(request: _sentRequest(r))), 200));
      await expectLater(service.createSwap(await _quote(service)), throwsA(isA<StateError>()));
    });

    group('when storage refuses to save the live quote', () {
      const liveQuotesKey = 'flutter.swap_live_quotes';
      const earlier = '{"correlationId":"earlier"}';

      SwapService liveService() => _service((r) async {
        final sent = _sentRequest(r);
        final dry = sent['dry'] as bool;
        return http.Response(
          jsonEncode(_quoteResponse(dry: dry, depositAddress: dry ? null : '0xdeposit', request: sent)),
          200,
        );
      });

      test('the swap is refused, and the saved live quotes stay what storage holds', () async {
        final store = _useStore({
          liveQuotesKey: [earlier],
        });
        final service = liveService();
        final quote = await _quote(service);
        store.isWritable = false;

        await expectLater(service.createSwap(quote), throwsA(isA<SwapLiveQuoteWriteException>()));

        expect(await service.getSavedLiveQuotes(), [
          {'correlationId': 'earlier'},
        ]);
        expect(store.memory, store.disk);
      });

      test('a first live quote refused leaves nothing saved', () async {
        final store = _useStore({});
        final service = liveService();
        final quote = await _quote(service);
        store.isWritable = false;

        await expectLater(service.createSwap(quote), throwsA(isA<SwapLiveQuoteWriteException>()));

        expect(await service.getSavedLiveQuotes(), isEmpty);
        expect(store.memory, isEmpty);
      });

      test('the next swap saves its live quote first once storage takes writes again', () async {
        final store = _useStore({
          liveQuotesKey: [earlier],
        });
        final service = liveService();
        final quote = await _quote(service);
        store.isWritable = false;
        await expectLater(service.createSwap(quote), throwsA(isA<SwapLiveQuoteWriteException>()));

        store.isWritable = true;
        await service.createSwap(quote);

        final saved = await service.getSavedLiveQuotes();
        expect(saved, hasLength(2));
        expect((saved.first['quote'] as Map)['depositAddress'], '0xdeposit');
        expect(saved.last, {'correlationId': 'earlier'});
        expect(store.disk[liveQuotesKey], hasLength(2));
      });

      test('a refused save does not erase the live quote another swap saved meanwhile', () async {
        final store = _useStore({});
        var liveQuotes = 0;
        // Each swap gets its own deposit address, as 1Click reserves one per swap.
        SwapService distinctLiveService() => _service((r) async {
          final sent = _sentRequest(r);
          final dry = sent['dry'] as bool;
          return http.Response(
            jsonEncode(
              _quoteResponse(dry: dry, depositAddress: dry ? null : '0xdeposit${++liveQuotes}', request: sent),
            ),
            200,
          );
        });
        final first = distinctLiveService();
        // The second swap comes from another service, as after the service is rebuilt.
        final second = distinctLiveService();
        final firstQuote = await _quote(first);
        final secondQuote = await _quote(second);

        final refused = store.refuseNextWrite();
        final firstSwap = first.createSwap(firstQuote);
        await refused.reached;
        final secondSwap = second.createSwap(secondQuote);
        await pumpEventQueue();
        refused.refuse();

        await expectLater(firstSwap, throwsA(isA<SwapLiveQuoteWriteException>()));
        await secondSwap;
        expect(
          [for (final q in await second.getSavedLiveQuotes()) (q['quote'] as Map)['depositAddress']],
          ['0xdeposit2'],
        );
        expect(store.disk, store.memory);
      });
    });
  });

  group('getSwapStatus', () {
    late SwapOrder order;

    setUp(() async {
      final service = _service(
        (r) async =>
            http.Response(jsonEncode(_quoteResponse(depositAddress: '0xdeposit', request: _sentRequest(r))), 200),
      );
      order = await service.createSwap(await _quote(service));
    });

    test('queries by deposit address and maps every 1Click status', () async {
      for (final status in SwapStatus.values) {
        late http.Request request;
        final service = _service((r) async {
          request = r;
          return http.Response(jsonEncode(_statusResponse(status.wire)), 200);
        });
        final updated = await service.getSwapStatus(order);
        expect(request.method, 'GET');
        expect(request.url.toString(), 'https://oneclick.test/v0/status?depositAddress=0xdeposit');
        expect(updated.status, status);
        expect(updated.quote, same(order.quote));
      }
    });

    test('reads the settled amounts, refund reason and transaction hashes', () async {
      final service = _service(
        (_) async => http.Response(
          jsonEncode(
            _statusResponse(
              'SUCCESS',
              details: {
                'amountOut': '2850000000000000000000000',
                'refundedAmount': '',
                'originChainTxHashes': [
                  {'hash': '0xorigin', 'explorerUrl': 'https://x/0xorigin'},
                ],
                'destinationChainTxHashes': [
                  {'hash': '0xabc', 'explorerUrl': 'https://x/0xabc'},
                ],
              },
            ),
          ),
          200,
        ),
      );
      final updated = await service.getSwapStatus(order);
      expect(updated.amountOut, BigInt.parse('2850000000000000000000000'));
      expect(updated.refundedAmount, isNull);
      expect(updated.originTxHashes, ['0xorigin']);
      expect(updated.destinationTxHashes, ['0xabc']);

      final refunded = await _service(
        (_) async => http.Response(
          jsonEncode(
            _statusResponse('REFUNDED', details: {'refundedAmount': '9700000', 'refundReason': 'Quote expired'}),
          ),
          200,
        ),
      ).getSwapStatus(order);
      expect(refunded.refundedAmount, BigInt.from(9700000));
      expect(refunded.refundReason, 'Quote expired');
    });

    test('submits the deposit transaction hash for its deposit address', () async {
      late http.Request request;
      final service = _service((r) async {
        request = r;
        return http.Response(jsonEncode(_statusResponse('KNOWN_DEPOSIT_TX')), 200);
      });
      await service.submitDeposit(order, '0xtx');
      expect(request.method, 'POST');
      expect(request.url.toString(), 'https://oneclick.test/v0/deposit/submit');
      expect(jsonDecode(request.body), {'txHash': '0xtx', 'depositAddress': '0xdeposit'});
    });

    test('rejects a status it does not know', () async {
      final service = _service((_) async => http.Response(jsonEncode(_statusResponse('SOMETHING_NEW')), 200));
      await expectLater(service.getSwapStatus(order), throwsA(isA<FormatException>()));
    });

    test('throws on an unknown deposit address', () async {
      final service = _service(
        (_) async => http.Response('{"message":"Deposit address 0xdeposit not found","statusCode":404}', 404),
      );
      await expectLater(
        service.getSwapStatus(order),
        throwsA(isA<SwapApiException>().having((e) => e.statusCode, 'statusCode', 404)),
      );
    });
  });

  group('saved addresses', () {
    test('keeps addresses per network, most recent first, without duplicates', () async {
      SharedPreferences.setMockInitialValues({});
      final service = _service((_) async => throw StateError('no HTTP expected'));
      await service.saveAddress('ETH', '0xa');
      await service.saveAddress('ETH', '0xb');
      await service.saveAddress('ETH', '0xa');
      await service.saveAddress('SOL', 'sol1');
      expect(await service.getSavedAddresses('ETH'), ['0xa', '0xb']);
      expect(await service.getSavedAddresses('SOL'), ['sol1']);
      expect(await service.getSavedAddresses('BTC'), isEmpty);
    });

    test('removes one address from its network, leaving the others and the other networks as they were', () async {
      SharedPreferences.setMockInitialValues({});
      final service = _service((_) async => throw StateError('no HTTP expected'));
      await service.saveAddress('ETH', '0xa');
      await service.saveAddress('ETH', '0xb');
      await service.saveAddress('SOL', '0xa');

      await service.removeSavedAddress('ETH', '0xa');

      expect(await service.getSavedAddresses('ETH'), ['0xb']);
      expect(await service.getSavedAddresses('SOL'), ['0xa']);
    });

    test('removing an address that is not saved changes nothing', () async {
      SharedPreferences.setMockInitialValues({});
      final service = _service((_) async => throw StateError('no HTTP expected'));
      await service.saveAddress('ETH', '0xa');

      await service.removeSavedAddress('ETH', '0xzz');
      await service.removeSavedAddress('BTC', '0xa');

      expect(await service.getSavedAddresses('ETH'), ['0xa']);
      expect(await service.getSavedAddresses('BTC'), isEmpty);
    });

    group('when storage refuses the write', () {
      const ethKey = 'flutter.swap_saved_addresses_eth';

      test('a save throws, and the saved addresses stay what storage holds', () async {
        final store = _useStore({
          ethKey: ['0xa'],
        });
        final service = _service((_) async => throw StateError('no HTTP expected'));
        store.isWritable = false;

        await expectLater(service.saveAddress('ETH', '0xb'), throwsA(isA<SwapSavedAddressesWriteException>()));

        expect(await service.getSavedAddresses('ETH'), ['0xa']);
        expect(store.memory, store.disk);
      });

      test('a first save throws, and nothing is saved', () async {
        final store = _useStore({});
        final service = _service((_) async => throw StateError('no HTTP expected'));
        store.isWritable = false;

        await expectLater(service.saveAddress('ETH', '0xa'), throwsA(isA<SwapSavedAddressesWriteException>()));

        expect(await service.getSavedAddresses('ETH'), isEmpty);
        expect(store.memory, isEmpty);
      });

      test('a removal throws, and the address stays saved', () async {
        final store = _useStore({
          ethKey: ['0xa', '0xb'],
        });
        final service = _service((_) async => throw StateError('no HTTP expected'));
        store.isWritable = false;

        await expectLater(service.removeSavedAddress('ETH', '0xa'), throwsA(isA<SwapSavedAddressesWriteException>()));

        expect(await service.getSavedAddresses('ETH'), ['0xa', '0xb']);
        expect(store.memory, store.disk);
      });

      test('a save goes through once storage takes writes again', () async {
        final store = _useStore({
          ethKey: ['0xa'],
        });
        final service = _service((_) async => throw StateError('no HTTP expected'));
        store.isWritable = false;
        await expectLater(service.saveAddress('ETH', '0xb'), throwsA(isA<SwapSavedAddressesWriteException>()));

        store.isWritable = true;
        await service.saveAddress('ETH', '0xb');

        expect(await service.getSavedAddresses('ETH'), ['0xb', '0xa']);
        expect(store.disk[ethKey], ['0xb', '0xa']);
      });

      test('a refused save does not erase an address another save stored meanwhile', () async {
        final store = _useStore({
          ethKey: ['0xa'],
        });
        final service = _service((_) async => throw StateError('no HTTP expected'));
        // The other save comes from another service, as after the service is rebuilt.
        final other = _service((_) async => throw StateError('no HTTP expected'));

        final refused = store.refuseNextWrite();
        final refusedSave = service.saveAddress('ETH', '0xb');
        await refused.reached;
        final otherSave = other.saveAddress('ETH', '0xc');
        await pumpEventQueue();
        refused.refuse();

        await expectLater(refusedSave, throwsA(isA<SwapSavedAddressesWriteException>()));
        await otherSave;
        expect(await service.getSavedAddresses('ETH'), ['0xc', '0xa']);
        expect(store.disk, store.memory);
      });

      test('a refused removal does not erase an address saved meanwhile', () async {
        final store = _useStore({
          ethKey: ['0xa', '0xb'],
        });
        final service = _service((_) async => throw StateError('no HTTP expected'));
        final other = _service((_) async => throw StateError('no HTTP expected'));

        final refused = store.refuseNextWrite();
        final refusedRemoval = service.removeSavedAddress('ETH', '0xa');
        await refused.reached;
        final otherSave = other.saveAddress('ETH', '0xc');
        await pumpEventQueue();
        refused.refuse();

        await expectLater(refusedRemoval, throwsA(isA<SwapSavedAddressesWriteException>()));
        await otherSave;
        expect(await service.getSavedAddresses('ETH'), ['0xc', '0xa', '0xb']);
        expect(store.disk, store.memory);
      });
    });
  });

  group('SwapToken', () {
    test('names known networks, Quantus included', () {
      expect(_usdcEth.networkName, 'Ethereum');
      expect(_wnear.networkName, 'NEAR');
      expect(_usdcEth.isQuantus, isFalse);
      const quantus = SwapToken(
        assetId: 'nep141:qtc.omft.near',
        symbol: 'QTC',
        network: SwapToken.quantusNetwork,
        decimals: 12,
        usdPrice: 1,
        isQuantus: true,
      );
      expect(quantus.networkName, 'Quantus');
      expect(quantus.isQuantus, isTrue);
    });
  });

  group('OneClickQuoteSignature', () {
    const stagingKey = 'ed25519:5J5tkaxyPoR3Q9S8LXfo5bWnXK5Z2bctJ4mB9gENh7co';
    final stagingRequest = {
      'depositMode': 'SIMPLE',
      'swapType': 'EXACT_INPUT',
      'slippageTolerance': 100,
      'originAsset': '1cs_v1:btc:native:coin',
      'depositType': 'ORIGIN_CHAIN',
      'destinationAsset': 'nep141:eth-0xdac17f958d2ee523a2206206994597c13d831ec7.stft.near',
      'amount': '10000',
      'refundTo': 'bc1q6mte80265ghwq4vsrpm9lnaz46uvdreu9z8wly',
      'refundType': 'ORIGIN_CHAIN',
      'recipient': '0xcac3C41676deF4FE375E57118f3eB83A99105577',
      'recipientType': 'DESTINATION_CHAIN',
      'deadline': '2026-06-23T19:00:00.000Z',
      'confidentiality': 'public',
      'quoteWaitingTimeMs': 0,
      'appFees': [
        {'recipient': '5880ad2b362620fadf759cbceb1cd5737ce8c6ed7fb8e9942881e6731f9247dd', 'fee': 10},
      ],
    };
    final stagingLive = {
      'correlationId': 'd4f1b110-46cc-4682-aa3f-44d81ffe4b80',
      'timestamp': '2026-06-23T17:10:41.104Z',
      'signature': 'ed25519:53wcpim7FDNLbBHVezUpakthWq2TR9Lag3PwW3e8Cxmz4bFEodcc4rui5BiVHRRaHocYE9URVapzJD8JxLNDs8K9',
      'quoteRequest': {'dry': false, ...stagingRequest},
      'quote': {
        'amountIn': '10000',
        'amountInFormatted': '0.0001',
        'amountInUsd': '6.237600000000',
        'minAmountIn': '10000',
        'amountOut': '5931560',
        'amountOutFormatted': '5.93156',
        'amountOutUsd': '5.925171709880',
        'minAmountOut': '5872244',
        'timeEstimate': 812,
        'refundFee': '1900',
        'withdrawFee': '300000',
        'deadline': '2026-06-26T19:00:00.000Z',
        'timeWhenInactive': '2026-06-26T19:00:00.000Z',
        'depositAddress': 'bc1q873cxltdc560dth6tpwqpehq9uvhxxcdgwnmnw',
      },
    };
    final stagingDry = {
      'correlationId': '7d6d78f0-601f-4022-9735-854a22ed9dcb',
      'timestamp': '2026-06-23T17:10:55.616Z',
      'signature': 'ed25519:3yVRcYGXRVj2YqrUng4Ne2yiWgh9YQfer46KW6sXiWzoyRHgsifwDp1HSZW7VLRTdKXoMgxJce22LQ9dcoihyfu5',
      'quoteRequest': {'dry': true, ...stagingRequest},
      'quote': {
        'amountIn': '10000',
        'amountInFormatted': '0.0001',
        'amountInUsd': '6.237600000000',
        'minAmountIn': '10000',
        'amountOut': '5935024',
        'amountOutFormatted': '5.935024',
        'amountOutUsd': '5.928631979152',
        'minAmountOut': '5875673',
        'timeEstimate': 812,
        'refundFee': '1900',
        'withdrawFee': '300000',
      },
    };

    test('verifies the TypeScript SDK staging fixtures, live and dry', () {
      expect(OneClickQuoteSignature.verify(stagingLive, managerPublicKey: stagingKey), isTrue);
      expect(OneClickQuoteSignature.verify(stagingDry, managerPublicKey: stagingKey), isTrue);
    });

    test('ignores the null routing fields the status endpoint adds', () {
      final fromStatus = {
        ...stagingLive,
        'quoteRequest': {
          ...stagingLive['quoteRequest'] as Map<String, dynamic>,
          'virtualChainRecipient': null,
          'virtualChainRefundRecipient': null,
          'referral': null,
        },
      };
      expect(OneClickQuoteSignature.verify(fromStatus, managerPublicKey: stagingKey), isTrue);
    });

    test('rejects a tampered deposit address, a foreign key and malformed signatures', () {
      final tampered = {
        ...stagingLive,
        'quote': {
          ...stagingLive['quote'] as Map<String, dynamic>,
          'depositAddress': 'bc1q0000000000000000000000000000000000000000',
        },
      };
      expect(OneClickQuoteSignature.verify(tampered, managerPublicKey: stagingKey), isFalse);
      expect(OneClickQuoteSignature.verify(stagingLive), isFalse);
      final malformed = {...stagingLive, 'signature': 'ed25519:not-base58-0OIl'};
      expect(OneClickQuoteSignature.verify(malformed, managerPublicKey: stagingKey), isFalse);
      expect(OneClickQuoteSignature.verify({...stagingLive, 'signature': null}, managerPublicKey: stagingKey), isFalse);
    });

    test('prints JSON the way json-stable-stringify does', () {
      final json = OneClickQuoteSignature.stableJson({
        'b': 1.0,
        'a': ['x', 2.5, null],
        'c': {'z': true, 'y': 'q"'},
      });
      expect(json, '{"a":["x",2.5,null],"b":1,"c":{"y":"q\\"","z":true}}');
    });
  });

  group('SwapStatus', () {
    test('only success, refunded and failed are final', () {
      expect(SwapStatus.values.where((s) => s.isFinal), [SwapStatus.success, SwapStatus.refunded, SwapStatus.failed]);
    });
  });

  group('getFromTokens', () {
    final tokens = [
      {
        'assetId': 'nep141:wrap.near',
        'decimals': 24,
        'blockchain': 'near',
        'symbol': 'wNEAR',
        'price': 3.47,
        'coingeckoId': 'wrapped-near',
      },
      {'assetId': 'nep141:base-usdc.omft.near', 'decimals': 6, 'blockchain': 'base', 'symbol': 'USDC', 'price': 1.0},
      {
        'assetId': _usdcEth.assetId,
        'decimals': 6,
        'blockchain': 'eth',
        'symbol': 'USDC',
        'price': 0.99966,
        'coingeckoId': 'usd-coin',
      },
      {
        'assetId': 'nep141:btc.omft.near',
        'decimals': 8,
        'blockchain': 'btc',
        'symbol': 'BTC',
        'price': 80496,
        'coingeckoId': 'bitcoin',
      },
      {'assetId': 'nep141:dead.omft.near', 'decimals': 18, 'blockchain': 'eth', 'symbol': 'DEAD', 'price': 0},
      {'assetId': 'nep141:qtc.omft.near', 'decimals': 12, 'blockchain': 'qtc', 'symbol': 'QTC', 'price': 1.5},
      {
        'assetId': '1cs_v1:near:nep141:qtc.omft.near',
        'decimals': 12,
        'blockchain': 'near',
        'symbol': 'QTC',
        'price': 1.5,
      },
      {'assetId': 'nep141:other-qtc.omft.near', 'decimals': 18, 'blockchain': 'eth', 'symbol': 'QTC', 'price': 9},
    ];

    SwapService listing(List<Map<String, dynamic>> list, {String? quantusAssetId, bool preflight = false}) => _service(
      (r) async => http.Response(jsonEncode(list), 200),
      quantusAssetId: quantusAssetId,
      preflight: preflight,
    );

    test(
      'takes QTC from the listing by its chain, whatever its asset id, and keeps it out of the other tokens',
      () async {
        final service = listing(tokens);
        final quantus = await service.getListedQuantusToken();
        expect(quantus, isNotNull);
        expect(quantus!.assetId, 'nep141:qtc.omft.near');
        expect(quantus.isQuantus, isTrue);
        expect(quantus.networkName, 'Quantus');
        expect(quantus.decimals, AppConstants.decimals);
        expect(quantus.usdPrice, 1.5);
        final listed = await service.getFromTokens();
        expect(listed.first, quantus);
        expect(listed.where((t) => t.symbol == 'QTC'), [quantus]);
      },
    );

    test('revalidates the listing by its ETag and keeps the body on a 304', () async {
      final sent = <String?>[];
      var price = 1.5;
      var version = 'W/"v1"';
      final service = _service((r) async {
        sent.add(r.headers['If-None-Match']);
        if (r.headers['If-None-Match'] == version) return http.Response('', 304);
        final body = [
          for (final t in tokens) t['symbol'] == 'QTC' ? {...t, 'price': price} : t,
        ];
        return http.Response(jsonEncode(body), 200, headers: {'etag': version});
      });
      expect((await service.getListedQuantusToken())!.usdPrice, 1.5);
      await service.getFromTokens(forceRefresh: true);
      expect((await service.getListedQuantusToken())!.usdPrice, 1.5);
      price = 2;
      version = 'W/"v2"';
      await service.getFromTokens(forceRefresh: true);
      expect((await service.getListedQuantusToken())!.usdPrice, 2);
      expect(sent, [null, 'W/"v1"', 'W/"v1"']);
    });

    test('has no listed QTC until 1Click adds it', () async {
      final service = listing(tokens.where((t) => t['symbol'] != 'QTC').toList());
      expect(await service.getListedQuantusToken(), isNull);
    });

    test('a configured asset id names QTC when 1Click lists it under another chain code', () async {
      const listedId = 'nep141:quantus-network.omft.near';
      final service = listing([
        ...tokens.where((t) => t['blockchain'] != 'qtc'),
        {'assetId': listedId, 'decimals': 12, 'blockchain': 'qntm', 'symbol': 'QTC', 'price': 2},
      ], quantusAssetId: listedId);
      final quantus = await service.getListedQuantusToken();
      expect(quantus!.assetId, listedId);
      expect(quantus.isQuantus, isTrue);
      expect(quantus.network, SwapToken.quantusNetwork);
      expect(quantus.usdPrice, 2);
      final listed = await service.getFromTokens();
      expect(listed.first.assetId, listedId);
      expect(listed.skip(1).map((t) => t.assetId), isNot(contains(listedId)));
    });

    test('a configured asset id picks QTC out of several tokens on Quantus', () async {
      final crowded = [
        ...tokens,
        {'assetId': 'nep141:wqtc.omft.near', 'decimals': 12, 'blockchain': 'qtc', 'symbol': 'QTC', 'price': 1.4},
      ];
      await expectLater(listing(crowded).getListedQuantusToken(), throwsA(isA<StateError>()));
      final quantus = await listing(crowded, quantusAssetId: 'nep141:wqtc.omft.near').getListedQuantusToken();
      expect(quantus!.assetId, 'nep141:wqtc.omft.near');
    });

    test('the only QTC among several tokens on Quantus is the listed one', () async {
      final service = listing([
        ...tokens,
        {'assetId': 'nep141:usdc-q.omft.near', 'decimals': 6, 'blockchain': 'qtc', 'symbol': 'USDC', 'price': 1},
      ]);
      expect((await service.getListedQuantusToken())!.assetId, 'nep141:qtc.omft.near');
    });

    test('a configured asset id 1Click does not list leaves QTC unlisted', () async {
      final service = listing(tokens, quantusAssetId: 'nep141:elsewhere.omft.near');
      expect(await service.getListedQuantusToken(), isNull);
    });

    test('refuses a QTC listing whose decimals differ from the chain', () async {
      final service = listing([
        {'assetId': 'nep141:qtc.omft.near', 'decimals': 18, 'blockchain': 'qtc', 'symbol': 'QTC', 'price': 1},
      ]);
      await expectLater(service.getListedQuantusToken(), throwsA(isA<StateError>()));
    });

    test('refuses to quote or create a swap for a QTC token that is not the current listing', () async {
      final service = listing(tokens);
      const stale = SwapToken(
        assetId: 'nep141:old-qtc.omft.near',
        symbol: 'QTC',
        network: SwapToken.quantusNetwork,
        decimals: 12,
        usdPrice: 1,
        isQuantus: true,
      );
      for (final (from, to) in [(stale, _usdcEth), (_usdcEth, stale)]) {
        await expectLater(
          service.getQuote(from: from, to: to, amount: BigInt.one, refundAddress: _refund, recipient: _recipient),
          throwsA(isA<SwapQuoteIntegrityException>()),
        );
      }
    });

    test('a preflight stand-in keeps its own network and decimals and leaves the other tokens', () async {
      final service = listing(tokens, quantusAssetId: 'nep141:wrap.near', preflight: true);
      final standIn = await service.getListedQuantusToken();
      expect(standIn!.isQuantus, isTrue);
      expect(standIn.symbol, 'WNEAR');
      expect(standIn.network, 'NEAR');
      expect(standIn.decimals, 24);
      final listed = await service.getFromTokens();
      expect(listed.first, standIn);
      expect(listed.map((t) => t.symbol), ['WNEAR', 'USDC', 'BTC', 'USDC']);
    });

    test('a QTC listing without a price leaves swaps unavailable', () async {
      final service = listing([
        {'assetId': 'nep141:qtc.omft.near', 'decimals': 12, 'blockchain': 'qtc', 'symbol': 'QTC', 'price': 0},
      ]);
      expect(await service.getListedQuantusToken(), isNull);
    });

    test("prefers a coin's own chain, else the main networks, and names where each logo lives", () async {
      final service = listing([
        ...tokens,
        {'assetId': '1cs_v1:sol:spl:A7bd', 'decimals': 8, 'blockchain': 'sol', 'symbol': 'ZEC', 'price': 50},
        {'assetId': 'nep141:zec.omft.near', 'decimals': 8, 'blockchain': 'zec', 'symbol': 'ZEC', 'price': 50},
        {'assetId': '1cs_v1:sol:spl:3ZLe', 'decimals': 24, 'blockchain': 'sol', 'symbol': 'wNEAR', 'price': 4},
        {'assetId': '1cs_v1:sol:spl:8SMM', 'decimals': 9, 'blockchain': 'sol', 'symbol': 'RHEA', 'price': 1},
        {'assetId': 'nep141:rhea.near', 'decimals': 18, 'blockchain': 'near', 'symbol': 'RHEA', 'price': 1},
        {'assetId': '1cs_v1:aptos:aptos-fa:0x1', 'decimals': 8, 'blockchain': 'aptos', 'symbol': 'AAVE', 'price': 200},
      ]);
      final bySymbol = <String, SwapToken>{};
      for (final t in await service.getFromTokens()) {
        bySymbol.putIfAbsent(t.symbol, () => t);
      }
      expect(bySymbol['ZEC']!.assetId, 'nep141:zec.omft.near');
      expect(bySymbol['ZEC']!.iconAssetId, 'nep141:zec.omft.near');
      expect(bySymbol['WNEAR']!.assetId, 'nep141:wrap.near');
      expect(bySymbol['RHEA']!.assetId, '1cs_v1:sol:spl:8SMM');
      expect(bySymbol['RHEA']!.iconAssetId, 'nep141:rhea.near');
      expect(bySymbol['AAVE']!.iconAssetId, isNull);
      expect(bySymbol['USDC']!.iconAssetId, _usdcEth.assetId);
    });

    test('lists QTC first, USDC second, the main listings by market cap, then the other chains', () async {
      final asked = <String>[];
      final service = _service(
        (r) async {
          expect(r.url.toString(), 'https://oneclick.test/v0/tokens');
          return http.Response(jsonEncode(tokens), 200);
        },
        marketCaps: (r) async {
          expect(r.url.path, '/api/v3/coins/markets');
          expect(r.url.queryParameters['vs_currency'], 'usd');
          asked.addAll(r.url.queryParameters['ids']!.split(','));
          return http.Response(_marketCaps, 200);
        },
      );

      final result = await service.getFromTokens();

      expect(result.map((t) => '${t.symbol}-${t.network}'), [
        'QTC-QTC',
        'USDC-ETH',
        'BTC-BTC',
        'WNEAR-NEAR',
        'USDC-BASE',
      ]);
      expect(asked, unorderedEquals(['wrapped-near', 'usd-coin', 'bitcoin', 'near-protocol', 'base', 'ethereum']));
      expect(result.map((t) => t.networkImageUrl), [
        null,
        'https://img.test/ethereum-chain.png',
        'https://img.test/bitcoin.png',
        'https://img.test/near-chain.png',
        null,
      ]);
      expect(result.first.isQuantus, isTrue);
      final usdc = result[1];
      expect(usdc.assetId, _usdcEth.assetId);
      expect(usdc.network, 'ETH');
      expect(usdc.decimals, 6);
      expect(usdc.usdPrice, 0.99966);
    });

    test('ranks a bridged stand-in or a coin without a market cap after the ranked ones, by chain', () async {
      final service = listing([
        {'assetId': 'nep141:new.near', 'decimals': 18, 'blockchain': 'near', 'symbol': 'NEW', 'price': 2},
        {
          'assetId': '1cs_v1:sol:spl:xbtc',
          'decimals': 8,
          'blockchain': 'sol',
          'symbol': 'xBTC',
          'price': 80000,
          'coingeckoId': 'bitcoin',
        },
        ...tokens,
      ]);
      final listed = await service.getFromTokens();
      expect(listed.map((t) => '${t.symbol}-${t.network}'), [
        'QTC-QTC',
        'USDC-ETH',
        'BTC-BTC',
        'WNEAR-NEAR',
        'XBTC-SOL',
        'NEW-NEAR',
        'USDC-BASE',
      ]);
      expect(listed.map((t) => t.marketCapUsd), [0, 7.3e10, 1.6e12, 1.2e8, 0, 0, 0]);
      expect(listed.map((t) => t.imageUrl), [
        null,
        'https://img.test/usdc.png',
        'https://img.test/bitcoin.png',
        null,
        'https://img.test/bitcoin.png',
        null,
        null,
      ]);
    });

    test("keeps 1Click's order when CoinGecko fails", () async {
      final service = _service(
        (r) async => http.Response(jsonEncode(tokens), 200),
        marketCaps: (_) async => http.Response('{"status":{"error_code":429}}', 429),
      );
      expect((await service.getFromTokens()).map((t) => t.symbol), ['QTC', 'USDC', 'WNEAR', 'BTC', 'USDC']);
    });

    test(
      'ranks a token on other chains by market cap, then by chain, without deprecated or repeated listings',
      () async {
        Map<String, Object> usdt(String chain, {String? suffix}) => {
          'assetId': 'nep141:usdt-$chain${suffix ?? ''}.near',
          'decimals': 6,
          'blockchain': chain,
          'symbol': 'USDT',
          'price': 1,
          'coingeckoId': 'tether',
        };
        final service = _service(
          (r) async => http.Response(
            jsonEncode([
              ...tokens,
              usdt('near'),
              usdt('bsc'),
              usdt('tron'),
              usdt('tron', suffix: '-second'),
              usdt('eth'),
              usdt('sol'),
              {...usdt('plasma'), 'symbol': 'USDT0(DEPRECATED)'},
            ]),
            200,
          ),
          marketCaps: (_) async => http.Response(
            jsonEncode([
              ...jsonDecode(_marketCaps) as List<dynamic>,
              {'id': 'tether', 'symbol': 'usdt', 'market_cap': 1.8e11, 'image': null},
            ]),
            200,
          ),
        );
        final listed = await service.getFromTokens();
        expect(listed.map((t) => '${t.symbol}-${t.network}'), [
          'QTC-QTC',
          'USDC-ETH',
          'BTC-BTC',
          'USDT-ETH',
          'WNEAR-NEAR',
          'USDT-SOL',
          'USDT-TRON',
          'USDT-BSC',
          'USDT-NEAR',
          'USDC-BASE',
        ]);
        expect(listed.singleWhere((t) => t.symbol == 'USDT' && t.network == 'TRON').assetId, 'nep141:usdt-tron.near');
      },
    );

    test('lists every token when USDC is not listed, and caches the listing', () async {
      var tokenCalls = 0;
      final service = _service((r) async {
        tokenCalls++;
        return http.Response(jsonEncode(tokens.where((t) => t['symbol'] != 'USDC').toList()), 200);
      });

      expect((await service.getFromTokens()).map((t) => t.symbol), ['QTC', 'BTC', 'WNEAR']);
      expect((await service.getFromTokens()).map((t) => t.symbol), ['QTC', 'BTC', 'WNEAR']);
      expect(tokenCalls, 1);
      await service.getFromTokens(forceRefresh: true);
      expect(tokenCalls, 2);
    });

    test('throws when 1Click rejects the token list', () async {
      final service = _service((_) async => http.Response('{"message":"nope"}', 500));
      await expectLater(service.getFromTokens(), throwsA(isA<SwapApiException>()));
    });
  });
}
