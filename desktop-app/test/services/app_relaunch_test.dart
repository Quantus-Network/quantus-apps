import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/app_exit.dart';
import 'package:quantus_desktop_wallet/services/app_relaunch.dart';
import 'package:quantus_desktop_wallet/services/window_chrome.dart';
import 'package:quantus_desktop_wallet/services/windows_launcher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// What happened, in order: what the window or the runner's launcher was
  /// asked, the processes started, and the app quitting.
  late List<String> log;

  setUp(() => log = []);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WindowChrome.channel, null);
    messenger.setMockMethodCallHandler(WindowsLauncher.channel, null);
  });

  /// The app on [platform]; the window, the runner's launcher and the system
  /// answer with [failure] when asked for a new instance, if given.
  ProviderContainer appOn(TargetPlatform platform, {Object? failure}) {
    debugDefaultTargetPlatformOverride = platform;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WindowChrome.channel, (call) async {
      log.add('window: ${call.method}');
      if (failure != null) throw failure;
      return null;
    });
    messenger.setMockMethodCallHandler(WindowsLauncher.channel, (call) async {
      log.add('launcher: ${call.method}');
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

  test(
    'on Windows it asks the runner to start the app again, so the new one gets the usual rules, then quits',
    () async {
      await appOn(TargetPlatform.windows).read(appRelaunchProvider)();

      expect(log, ['launcher: relaunch', 'quit']);
    },
  );

  test('on Linux it starts the running executable again, then quits', () async {
    await appOn(TargetPlatform.linux).read(appRelaunchProvider)();

    expect(log, ['process: ${Platform.resolvedExecutable}', 'quit']);
  });

  test('on macOS, a new instance that cannot be opened is raised and the app does not quit', () async {
    final relaunch = appOn(
      TargetPlatform.macOS,
      failure: PlatformException(code: 'relaunch', message: 'The application could not be opened'),
    ).read(appRelaunchProvider);

    await expectLater(relaunch(), throwsA(isA<PlatformException>()));
    expect(log, ['window: openNewInstance']);
  });

  test('on Windows, a new instance the runner cannot start is raised and the app does not quit', () async {
    final relaunch = appOn(
      TargetPlatform.windows,
      failure: PlatformException(code: 'relaunch', message: 'CreateProcessAsUserW failed (error 5)'),
    ).read(appRelaunchProvider);

    await expectLater(relaunch(), throwsA(isA<PlatformException>()));
    expect(log, ['launcher: relaunch']);
  });

  test('on Linux, an executable that cannot be started is raised and the app does not quit', () async {
    final relaunch = appOn(
      TargetPlatform.linux,
      failure: const ProcessException('quantus', [], 'Permission denied'),
    ).read(appRelaunchProvider);

    await expectLater(relaunch(), throwsA(isA<ProcessException>()));
    expect(log, ['process: ${Platform.resolvedExecutable}']);
  });
}
