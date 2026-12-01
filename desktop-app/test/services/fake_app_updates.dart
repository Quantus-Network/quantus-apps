import 'package:quantus_desktop_wallet/services/app_updates.dart';

/// An [AppUpdates] with an updater when [isAvailableNow], counting the checks
/// asked for in [checks].
class FakeAppUpdates implements AppUpdates {
  FakeAppUpdates({this.isAvailableNow = false});

  final bool isAvailableNow;
  int checks = 0;

  @override
  Future<bool> isAvailable() async => isAvailableNow;

  @override
  Future<void> checkForUpdates() async => checks++;
}
