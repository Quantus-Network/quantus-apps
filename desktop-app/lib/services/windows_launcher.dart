import 'package:flutter/services.dart';

/// Starts programs for the app on Windows, through the runner
/// (`app_launcher.cpp`). Once the app protects itself from the user's other
/// programs (`process_protection.cpp`), a program it starts the usual way
/// gets the app's strict rules and cannot even open its own token: a new
/// instance of the app would refuse to start, a browser might not run. The
/// runner starts them with a copy of the app's token from before the
/// protection, so they get the usual rules.
class WindowsLauncher {
  const WindowsLauncher();

  static const channel = MethodChannel('com.quantus.desktop-wallet/launcher');

  /// Starts another instance of the app. Completes once it is started, and
  /// throws when it could not be.
  Future<void> relaunch() => channel.invokeMethod<void>('relaunch');

  /// Has Windows open [url] with the program set for it, and says whether one
  /// was: false when none is set. Throws when it could not be asked.
  Future<bool> openUrl(Uri url) async {
    final opened = await channel.invokeMethod<bool>('openUrl', {'url': url.toString()});
    if (opened == null) throw StateError('The runner did not say whether $url was opened');
    return opened;
  }
}
