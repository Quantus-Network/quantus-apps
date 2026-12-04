import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/utils/window_return.dart';

/// Whether this computer can seal a new wallet's recovery phrase: on Windows,
/// whether Windows Hello is set up; elsewhere there is no seal to need it, so
/// always, without asking.
///
/// Asked again by [WindowsHelloReadyNotifier.checkAgain], and each time the
/// window comes back to the front: the person may have set Windows Hello up
/// in Settings meanwhile. Kept only while watched. A failed check is not
/// retried by itself.
final windowsHelloReadyProvider = AsyncNotifierProvider.autoDispose<WindowsHelloReadyNotifier, bool>(
  WindowsHelloReadyNotifier.new,
  retry: (_, _) => null,
);

class WindowsHelloReadyNotifier extends AsyncNotifier<bool> {
  @override
  FutureOr<bool> build() {
    if (defaultTargetPlatform != TargetPlatform.windows) return true;
    final window = listenForWindowReturn(() => unawaited(checkAgain()));
    ref.onDispose(window.dispose);
    return ref.watch(windowsHelloKeysProvider).isSupported();
  }

  /// Asks again. The answer in hand stays until the new one comes.
  Future<void> checkAgain() async {
    final next = await AsyncValue.guard(ref.read(windowsHelloKeysProvider).isSupported);
    if (ref.mounted) state = next;
  }
}
