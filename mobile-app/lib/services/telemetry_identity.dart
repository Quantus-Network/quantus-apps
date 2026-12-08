import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wallet_core/services/telemetry.dart';

/// Whether the app's signals are test signals: in a debug build. TelemetryDeck
/// starts with it, and Senoti is told it, so both file signals alike.
const mobileTelemetryTestMode = kDebugMode;

/// The app's own channel to the user TelemetryDeck's native SDK sends the
/// app's signals as. The Flutter plugin has no getter for it.
const telemetryIdentityChannel = MethodChannel('app.quantus/telemetry_identity');

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

/// The user the phone's signals are sent as, for Senoti to report how a swap
/// ended under it: the hashed user from TelemetryDeck's native SDK, and the
/// [testMode] TelemetryDeck started with.
class MobileTelemetryIdentity implements TelemetryIdentity {
  const MobileTelemetryIdentity({required this.testMode});

  final bool testMode;

  @override
  String get app => 'mobile';

  /// Fails when TelemetryDeck has not started, or answers anything but a
  /// SHA-256 in lowercase hex.
  @override
  Future<TelemetryUser> read() async {
    final clientUser = await telemetryIdentityChannel.invokeMethod<Object?>('clientUser');
    if (clientUser is! String || !_sha256Hex.hasMatch(clientUser)) {
      throw const FormatException('TelemetryDeck answered no hashed user');
    }
    return (clientUser: clientUser, testMode: testMode);
  }
}
