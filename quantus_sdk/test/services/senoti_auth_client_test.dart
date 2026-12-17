import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

void main() {
  group('SenotiAuthClient.registerDevice', () {
    late List<http.Request> requests;
    var answer = 202;

    SenotiAuthClient client() => SenotiAuthClient(
      'https://senoti.test/api',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('', answer);
      }),
    );

    setUp(() {
      requests = [];
      answer = 202;
    });

    test('a phone registers its token, its platform and its addresses, and nothing else', () async {
      await client().registerDevice(addresses: ['qzMain', 'qzSavings'], deviceToken: 'fcm-token', platform: 'ios');

      expect(requests.single.method, 'POST');
      expect(requests.single.url, Uri.parse('https://senoti.test/api/devices'));
      expect(jsonDecode(requests.single.body), {
        'addresses': ['qzMain', 'qzSavings'],
        'device_token': 'fcm-token',
        'platform': 'ios',
      });
    });

    test('a Mac also says which of Apple\'s push services its token belongs to', () async {
      await client().registerDevice(
        addresses: ['qzMain'],
        deviceToken: 'apns-token',
        platform: 'macos',
        apnsEnvironment: 'development',
      );

      expect(jsonDecode(requests.single.body), {
        'addresses': ['qzMain'],
        'device_token': 'apns-token',
        'platform': 'macos',
        'apns_environment': 'development',
      });
    });

    test('a registration the service does not take fails', () async {
      answer = 500;

      await expectLater(
        client().registerDevice(addresses: ['qzMain'], deviceToken: 'apns-token', platform: 'macos'),
        throwsException,
      );
    });
  });

  group('SenotiAuthClient.removeAddress', () {
    late List<http.Request> requests;
    var answer = 202;
    var answerBody = '';

    SenotiAuthClient client() => SenotiAuthClient(
      'https://senoti.test/api',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(answerBody, answer);
      }),
    );

    setUp(() {
      requests = [];
      answer = 202;
      answerBody = '';
    });

    test('asks the service to stop pushing what one address receives to this device', () async {
      await client().removeAddress(address: 'qzSavings', deviceToken: 'fcm-token');

      expect(requests.single.method, 'DELETE');
      expect(requests.single.url, Uri.parse('https://senoti.test/api/devices/addresses'));
      expect(jsonDecode(requests.single.body), {'address': 'qzSavings', 'device_token': 'fcm-token'});
    });

    test('a removal the service does not take fails, with its answer', () async {
      answer = 500;
      answerBody = 'queue down';

      await expectLater(
        client().removeAddress(address: 'qzSavings', deviceToken: 'fcm-token'),
        throwsA(isA<Exception>().having((e) => '$e', 'message', allOf(contains('500'), contains('queue down')))),
      );
    });
  });

  group('SenotiAuthClient.registerSwapOutcome', () {
    late List<http.Request> requests;
    var answer = 202;
    var answerBody = '';

    SenotiAuthClient client() => SenotiAuthClient(
      'https://senoti.test/api',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(answerBody, answer);
      }),
    );

    const swap = {
      'from': 'QTC',
      'from_network': 'QTC',
      'to': 'USDC',
      'to_network': 'ETH',
      'size_usd': '<100',
      'rate': '0.099639',
    };

    Future<void> register({String? depositMemo}) => client().registerSwapOutcome(
      depositAddress: '0xdeposit',
      depositMemo: depositMemo,
      app: 'mobile',
      clientUser: 'a' * 64,
      testMode: false,
      swap: swap,
    );

    setUp(() {
      requests = [];
      answer = 202;
      answerBody = '';
    });

    test('asks the service to report how a swap ends, with what swap_started said of it, and nothing else', () async {
      await register();

      expect(requests.single.method, 'POST');
      expect(requests.single.url, Uri.parse('https://senoti.test/api/swap-outcomes'));
      expect(requests.single.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(requests.single.body), {
        'deposit_address': '0xdeposit',
        'deposit_memo': null,
        'app': 'mobile',
        'client_user': 'a' * 64,
        'test_mode': false,
        ...swap,
      });
    });

    test('a swap whose deposit carries a memo names it', () async {
      await register(depositMemo: '12345');

      expect((jsonDecode(requests.single.body) as Map<String, dynamic>)['deposit_memo'], '12345');
    });

    test('a registration the service does not take fails, with its answer', () async {
      answer = 400;
      answerBody = 'size_usd invalid';

      await expectLater(
        register(),
        throwsA(isA<Exception>().having((e) => '$e', 'message', allOf(contains('400'), contains('size_usd invalid')))),
      );
    });
  });

  group('SenotiAuthClient.submitSwapSupportReport', () {
    late List<http.Request> requests;
    var answer = 202;
    var answerBody = '';

    SenotiAuthClient client() => SenotiAuthClient(
      'https://senoti.test/api',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(answerBody, answer);
      }),
    );

    const sampleReport = {
      'app': 'mobile',
      'deposit_address': '0xdeposit',
      'correlation_id': 'corr-1',
      'description': 'Stuck swap',
    };

    setUp(() {
      requests = [];
      answer = 202;
      answerBody = '';
    });

    test('posts the swap support receipt to /swap-support-reports', () async {
      await client().submitSwapSupportReport(sampleReport);

      expect(requests.single.method, 'POST');
      expect(requests.single.url, Uri.parse('https://senoti.test/api/swap-support-reports'));
      expect(requests.single.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(requests.single.body), sampleReport);
    });

    test('throws with the service status and body when rejected', () async {
      answer = 400;
      answerBody = 'deposit_address is required';

      await expectLater(
        client().submitSwapSupportReport(sampleReport),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'message',
            allOf(contains('400'), contains('deposit_address is required')),
          ),
        ),
      );
    });
  });
}
