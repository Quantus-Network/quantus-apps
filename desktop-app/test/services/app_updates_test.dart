import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/app_updates.dart';

/// Records the calls the app makes to the native updater, which answers with
/// [answer].
List<MethodCall> _recordNativeCalls(WidgetTester tester, {Object? answer}) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(AppUpdates.channel, (call) async {
    calls.add(call);
    return answer;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(AppUpdates.channel, null));
  return calls;
}

void main() {
  testWidgets('off macOS there is no updater, and the native side is not asked', (tester) async {
    final calls = _recordNativeCalls(tester, answer: true);

    expect(await AppUpdates().isAvailable(), isFalse);
    expect(calls, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('on macOS the app says whether it has an updater', (tester) async {
    final calls = _recordNativeCalls(tester, answer: true);
    expect(await AppUpdates().isAvailable(), isTrue);
    expect(calls.single.method, 'isAvailable');

    _recordNativeCalls(tester, answer: false);
    expect(await AppUpdates().isAvailable(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets("on macOS an app that does not answer is an error, not 'no updater'", (tester) async {
    // With no handler the answer comes on the real event loop, not the test's
    // fake time.
    await tester.runAsync(() => expectLater(AppUpdates().isAvailable(), throwsA(isA<MissingPluginException>())));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('checkForUpdates asks the app to check now', (tester) async {
    final calls = _recordNativeCalls(tester);

    await AppUpdates().checkForUpdates();

    expect(calls.single.method, 'checkForUpdates');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
