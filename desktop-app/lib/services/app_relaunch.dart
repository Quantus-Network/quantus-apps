import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/app_exit.dart';
import 'package:quantus_desktop_wallet/services/window_chrome.dart';

/// Starts the program at the given path as a process of its own, which goes
/// on after this one has ended.
final startDetachedProcessProvider = Provider<Future<void> Function(String executable)>((ref) {
  return (executable) async {
    await Process.start(executable, const [], mode: ProcessStartMode.detached);
  };
});

/// Starts the app again and closes this one: the way a change that is read
/// at the start, such as the network, takes effect. Throws, and leaves this
/// one running, when the new one cannot be started.
///
/// On macOS the window opens the new instance (`MainFlutterWindow.swift`): an
/// app is opened through the system there, not by running its executable.
final appRelaunchProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await const WindowChrome().openNewInstance();
    } else {
      await ref.read(startDetachedProcessProvider)(Platform.resolvedExecutable);
    }
    ref.read(forceAppExitProvider)();
  };
});
