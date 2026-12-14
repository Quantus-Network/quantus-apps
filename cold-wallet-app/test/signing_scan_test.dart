import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';
import 'package:quantus_cold_wallet/services/signing_scan.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/near_signer_fakes.dart';
import 'near_signer/vectors.dart';

void main() {
  final message = randomBytes(500);
  NearSignerSender sender({int sessionId = 0xC0DE0001}) =>
      NearSignerSender(message, sessionId: sessionId, fragmentSize: 100);

  test('collects NEAR Signer frames into the message and its session', () {
    final scan = SigningScan(ur: fakeUrCollector());
    final frames = sender();

    expect(scan.add(frames.frame(0).text), isTrue);
    expect((scan.scanned, scan.total, scan.request), (1, 5, null));
    expect(scan.add(frames.frame(0).text), isFalse, reason: 'a frame already seen');
    expect(scan.add('NS1:not a frame'), isFalse);
    expect(scan.add('https://example.com'), isFalse);
    expect((scan.scanned, scan.total), (1, 5));

    for (var sequence = 1; sequence < 5; sequence++) {
      expect(scan.add(frames.frame(sequence).text), isTrue);
    }
    expect((scan.scanned, scan.total), (5, 5));
    final request = scan.request as NearSignerScan;
    expect(request.sessionId, 0xC0DE0001);
    expect(request.message, message);
  });

  test('needs no UR collector for a NEAR Signer transfer', () {
    final scan = SigningScan(ur: () => throw StateError('no UR code was shown'));
    final frames = sender();
    for (var sequence = 0; sequence < 5; sequence++) {
      scan.add(frames.frame(sequence).text);
    }
    expect(scan.request, isA<NearSignerScan>());
  });

  test('collects the hot wallet\'s UR parts into the payload', () {
    final scan = SigningScan(ur: fakeUrCollector(payload: [9, 8, 7]));

    expect(scan.add('ur:bytes/1-3/aaaa'), isTrue);
    expect((scan.scanned, scan.total, scan.request), (1, 3, null));
    expect(scan.add('ur:bytes/1-3/aaaa'), isFalse);
    expect(scan.add('ur:bytes/3-3/cccc'), isTrue);
    expect(scan.add('ur:bytes/2-3/bbbb'), isTrue);
    expect((scan.scanned, scan.total), (3, 3));
    expect((scan.request as UrScan).payload, [9, 8, 7]);
  });

  test('a stray code of the other transfer disturbs nothing', () {
    final scan = SigningScan(ur: fakeUrCollector());
    final frames = sender();

    scan.add('ur:bytes/1-3/aaaa');
    scan.add(frames.frame(0).text);
    expect((scan.scanned, scan.total), (1, 5), reason: 'the count is of the transfer that last advanced');
    scan.add('ur:bytes/2-3/bbbb');
    expect((scan.scanned, scan.total), (2, 3));
    for (var sequence = 1; sequence < 5; sequence++) {
      scan.add(frames.frame(sequence).text);
    }
    expect(scan.request, isA<NearSignerScan>());
    expect((scan.scanned, scan.total), (5, 5));
  });

  test('reports UR parts that pile up without completing', () {
    final scan = SigningScan(ur: fakeUrCollector(parts: 5, maxParts: 2));
    scan.add('ur:bytes/1-5/aaaa');
    scan.add('ur:bytes/2-5/bbbb');
    expect(() => scan.add('ur:bytes/3-5/cccc'), throwsA(isA<UrScanLimitException>()));
  });

  test('reports what the UR decoder says', () {
    final scan = SigningScan(ur: fakeUrCollector(parts: 1, decodeError: const FormatException('not bytes')));
    expect(
      () => scan.add('ur:bytes/aaaa'),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', 'not bytes')),
    );
  });

  test('reports NEAR Signer frames that contradict each other', () {
    final scan = SigningScan(ur: fakeUrCollector());
    final other = NearSignerSender(randomBytes(400, seed: 9), sessionId: 0xC0DE0001, fragmentSize: 100);

    scan.add(sender().frame(0).text);
    expect(
      () => scan.add(other.frame(1).text),
      throwsA(isA<ReceiveInvalid>().having((e) => e.reason, 'reason', contains('disagree'))),
    );
  });
}
