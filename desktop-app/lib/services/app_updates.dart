import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The app's own updater: Sparkle, which only the macOS Developer ID (DMG)
/// build has (build_macos_dmg.sh puts it in). The App Store updates its copy,
/// and the Windows and Linux builds have none yet.
///
/// Sparkle checks once a day by itself and asks before installing; this
/// tells whether it is there and starts a check at once.
class AppUpdates {
  static const channel = MethodChannel('app.quantus/app_updates');

  /// Whether this build has the updater. On macOS the native side always
  /// answers, so its silence is an error rather than "none".
  Future<bool> isAvailable() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    final isAvailable = await channel.invokeMethod<bool>('isAvailable');
    if (isAvailable == null) throw StateError('The app did not say whether it has an updater.');
    return isAvailable;
  }

  /// Checks for a new version now, with Sparkle's own window.
  Future<void> checkForUpdates() => channel.invokeMethod<void>('checkForUpdates');
}

final appUpdatesProvider = Provider<AppUpdates>((ref) => AppUpdates());

/// Whether the app has its own updater, as [AppUpdates.isAvailable] says.
final hasAppUpdatesProvider = FutureProvider<bool>((ref) async {
  try {
    return await ref.read(appUpdatesProvider).isAvailable();
  } catch (e) {
    quantusPrint('Asking whether the app has an updater failed: $e');
    rethrow;
  }
});
