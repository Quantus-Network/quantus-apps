import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonance_network_wallet/services/telemetry_identity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const user = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  /// The native side answering [answer] to what is asked on the channel, or
  /// failing with it when it is a [PlatformException]; keeps the methods asked.
  List<String> answerWith(Object? answer) {
    final asked = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(telemetryIdentityChannel, (call) async {
      asked.add(call.method);
      if (answer is PlatformException) throw answer;
      return answer;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(telemetryIdentityChannel, null));
    return asked;
  }

  test('is the mobile app, with the user TelemetryDeck sends as and the test mode it started with', () async {
    for (final testMode in [true, false]) {
      final asked = answerWith(user);
      final identity = MobileTelemetryIdentity(testMode: testMode);

      final read = await identity.read();

      expect(identity.app, 'mobile');
      expect(asked, ['clientUser']);
      expect(read.clientUser, user);
      expect(read.testMode, testMode);
    }
  });

  test('an answer that is not a SHA-256 in lowercase hex fails the read', () async {
    for (final answer in [null, 42, 'ABC', user.toUpperCase(), '${user}0', user.substring(1)]) {
      answerWith(answer);

      await expectLater(
        const MobileTelemetryIdentity(testMode: false).read(),
        throwsA(isA<FormatException>()),
        reason: '$answer',
      );
    }
  });

  test('TelemetryDeck not started fails the read', () async {
    answerWith(PlatformException(code: 'not_started'));

    await expectLater(
      const MobileTelemetryIdentity(testMode: false).read(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'not_started')),
    );
  });
}
