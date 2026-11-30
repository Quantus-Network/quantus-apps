import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/utils/network_urls.dart';

void main() {
  group('a network URL is accepted', () {
    for (final url in [
      'http://127.0.0.1:9944',
      'https://rpc1-mainnet.quantus.com',
      'http://localhost:4350/v1/graphql',
      'https://sqm.quantus.com/v1/graphql',
      'HTTPS://Node.Example.com',
    ]) {
      test(url, () => expect(isNetworkUrl(url), isTrue));
    }
  });

  group('a network URL is refused', () {
    for (final (why, url) in [
      ('empty', ''),
      ('only spaces', '   '),
      ('no scheme', '127.0.0.1:9944'),
      ('no scheme, a name', 'rpc1-mainnet.quantus.com'),
      ('another scheme', 'ws://127.0.0.1:9944'),
      ('another scheme, secure', 'wss://rpc1-mainnet.quantus.com'),
      ('a file', 'file:///etc/hosts'),
      ('no host', 'http://'),
      ('no host, a path', 'https:///v1/graphql'),
      ('a space inside', 'http://127.0.0.1 :9944'),
      ('a space before', ' http://127.0.0.1:9944'),
      ('a space after', 'http://127.0.0.1:9944 '),
      ('two URLs', 'http://a.test http://b.test'),
      ('not a URL', 'http://[oops'),
    ]) {
      test(why, () => expect(isNetworkUrl(url), isFalse));
    }
  });

  group('the host and port of a network URL, as the footer names a custom network', () {
    test('with the port given', () => expect(networkHostAndPort('http://127.0.0.1:9944'), '127.0.0.1:9944'));

    test('without a port, the host alone', () {
      expect(networkHostAndPort('https://node.example.com/rpc'), 'node.example.com');
    });
  });
}
