import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/app_exit.dart';
import 'package:quantus_desktop_wallet/services/app_relaunch.dart';
import 'package:quantus_desktop_wallet/services/window_chrome.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// What happened, in order: what the window was asked, the processes
  /// started, and the app quitting.
  late List<String> log;

  setUp(() => log = []);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      WindowChrome.channel,
      null,
    );
  });

  /// The app on [platform]; the window and the system answer with [failure]
  /// when asked for a new instance, if given.
  ProviderContainer appOn(TargetPlatform platform, {Object? failure}) {
    debugDefaultTargetPlatformOverride = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(WindowChrome.channel, (
      call,
    ) async {
      log.add('window: ${call.method}');
      if (failure != null) throw failure;
      return null;
    });
    final container = ProviderContainer(
      overrides: [
        startDetachedProcessProvider.overrideWithValue((executable) async {
          log.add('process: $executable');
          if (failure != null) throw failure;
        }),
        forceAppExitProvider.overrideWithValue(() => log.add('quit')),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('on macOS it asks the window to open a new instance of the app, then quits', () async {
    await appOn(TargetPlatform.macOS).read(appRelaunchProvider)();

    expect(log, ['window: openNewInstance', 'quit']);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('on ${platform.name} it starts the running executable again, then quits', () async {
      await appOn(platform).read(appRelaunchProvider)();

      expect(log, ['process: ${Platform.resolvedExecutable}', 'quit']);
    });
  }

  test('on macOS, a new instance that cannot be opened is raised and the app does not quit', () async {
    final relaunch = appOn(
      TargetPlatform.macOS,
      failure: PlatformException(code: 'relaunch', message: 'The application could not be opened'),
    ).read(appRelaunchProvider);

    await expectLater(relaunch(), throwsA(isA<PlatformException>()));
    expect(log, ['window: openNewInstance']);
  });

  test('on Windows, an executable that cannot be started is raised and the app does not quit', () async {
    final relaunch = appOn(
      TargetPlatform.windows,
      failure: const ProcessException('quantus.exe', [], 'Access is denied'),
    ).read(appRelaunchProvider);

    await expectLater(relaunch(), throwsA(isA<ProcessException>()));
    expect(log, ['process: ${Platform.resolvedExecutable}']);
  });
}
