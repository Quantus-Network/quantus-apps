import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/services/windows_launcher.dart';

/// url_launcher's own channel, which it uses when no platform package has
/// registered itself, as in tests.
const _urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final url = Uri.parse('https://www.quantus.com/');

  /// What was asked, in order: of the runner's launcher and of url_launcher.
  late List<String> log;

  setUp(() => log = []);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WindowsLauncher.channel, null);
    messenger.setMockMethodCallHandler(_urlLauncherChannel, null);
  });

  /// The app on [platform]; the runner's launcher and url_launcher both answer
  /// [opened].
  OpenExternalUrl openOn(TargetPlatform platform, {required bool opened}) {
    debugDefaultTargetPlatformOverride = platform;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WindowsLauncher.channel, (call) async {
      log.add('launcher: ${call.method} ${call.arguments}');
      return opened;
    });
    messenger.setMockMethodCallHandler(_urlLauncherChannel, (call) async {
      log.add('url_launcher: ${call.method}');
      return opened;
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container.read(openExternalUrlProvider);
  }

  test('on Windows it has the runner open the link, so the browser gets the usual rules', () async {
    await openOn(TargetPlatform.windows, opened: true)(url);

    expect(log, ['launcher: openUrl {url: https://www.quantus.com/}']);
  });

  test('on Windows, a link nothing opened is raised', () async {
    await expectLater(openOn(TargetPlatform.windows, opened: false)(url), throwsA(isA<StateError>()));
    expect(log, ['launcher: openUrl {url: https://www.quantus.com/}']);
  });

  test('on Linux it opens the link through url_launcher, not the runner', () async {
    await openOn(TargetPlatform.linux, opened: true)(url);

    expect(log, ['url_launcher: launch']);
  });
}
