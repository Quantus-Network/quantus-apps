import Cocoa
import FlutterMacOS
#if canImport(Sparkle)
import Sparkle
#endif

/// The app's own updater: Sparkle, in the Developer ID (DMG) build only,
/// which build_macos_dmg.sh makes with Sparkle in its pods and Sparkle's
/// settings in Info.plist. The App Store build, without Sparkle, says it has
/// none. `AppUpdates` in `lib/services/app_updates.dart` is the app's side.
///
/// Sparkle checks for a new version once a day and asks before installing it.
final class AppUpdates {
  static let shared = AppUpdates()

  #if canImport(Sparkle)
  /// Started as the window is set up; it runs the daily check from then on.
  private var updater: SPUStandardUpdaterController?
  #endif

  private var channel: FlutterMethodChannel?

  func register(with messenger: FlutterBinaryMessenger) {
    #if canImport(Sparkle)
    updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    #endif
    let channel = FlutterMethodChannel(name: "app.quantus/app_updates", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "isAvailable":
        result(self.isAvailable)
      case "checkForUpdates":
        #if canImport(Sparkle)
        if let updater = self.updater {
          updater.checkForUpdates(nil)
          result(nil)
          return
        }
        #endif
        result(FlutterError(code: "unavailable", message: "This build has no updater", details: nil))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private var isAvailable: Bool {
    #if canImport(Sparkle)
    return updater != nil
    #else
    return false
    #endif
  }
}
