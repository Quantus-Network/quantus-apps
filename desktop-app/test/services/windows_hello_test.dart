import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  late Object? Function(MethodCall call) answer;

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      ChannelWindowsHelloKeys.channel,
      (call) async {
        calls.add(call);
        return answer(call);
      },
    );
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      ChannelWindowsHelloKeys.channel,
      null,
    ),
  );

  const keys = ChannelWindowsHelloKeys();

  Matcher failsWith(WindowsHelloFailure failure) =>
      throwsA(isA<WindowsHelloException>().having((e) => e.failure, 'failure', failure));

  test('asks the runner by name, and passes the challenge and the signature as bytes', () async {
    final signature = Uint8List.fromList([9, 8, 7]);
    answer = (call) => switch (call.method) {
      'isSupported' => true,
      'sign' => signature,
      _ => null,
    };

    expect(await keys.isSupported(), isTrue);
    await keys.create('the key');
    expect(await keys.sign('the key', Uint8List.fromList([1, 2, 3])), signature);
    await keys.delete('the key');

    expect(calls.map((c) => c.method), ['isSupported', 'create', 'sign', 'delete']);
    expect(calls[1].arguments, {'name': 'the key'});
    expect(calls[2].arguments, {
      'name': 'the key',
      'challenge': Uint8List.fromList([1, 2, 3]),
    });
  });

  test('the runner\'s error codes become the failures the app tells apart', () async {
    for (final (code, failure) in [
      ('cancelled', WindowsHelloFailure.cancelled),
      ('keyGone', WindowsHelloFailure.keyGone),
      ('failed', WindowsHelloFailure.failed),
      ('badArguments', WindowsHelloFailure.failed),
    ]) {
      answer = (_) => throw PlatformException(code: code, message: 'from the runner');
      await expectLater(keys.sign('the key', Uint8List(1)), failsWith(failure), reason: code);
    }
  });

  test('a failure the runner names keeps its words in the detail', () async {
    answer = (_) => throw PlatformException(code: 'failed', message: 'SecurityDeviceLocked');

    await expectLater(
      keys.create('the key'),
      throwsA(isA<WindowsHelloException>().having((e) => e.detail, 'detail', contains('SecurityDeviceLocked'))),
    );
  });
}
