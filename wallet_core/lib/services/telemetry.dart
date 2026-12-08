import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wallet_core/utils/unbound_seam.dart';

/// Where wallet_core reports analytics. Each app binds its own implementation
/// through `walletCoreOverrides`, because the analytics SDK is not available
/// on every platform.
abstract interface class Telemetry {
  /// Sends a generic event signal.
  void sendEvent(String eventName, {Map<String, String>? parameters});

  /// Sends an error signal tagged with [errorName]. Implementations must not
  /// forward the text of [error]: it can embed addresses, amounts or call data.
  void sendError(String errorName, {required Object error});
}

final telemetryProvider = Provider<Telemetry>((ref) => throw unboundSeam('telemetryProvider'));

/// The user the app's own signals are sent as, and whether they are test
/// signals.
typedef TelemetryUser = ({String clientUser, bool testMode});

/// Who the app's analytics say sent them, so that a service reporting on the
/// app's behalf (Senoti, for how a swap ended) files its signals under the
/// same user. Each app binds its own through `walletCoreOverrides`.
abstract interface class TelemetryIdentity {
  /// Which app this is: `mobile` or `desktop`.
  String get app;

  /// The hashed user the app's signals carry, and whether they are test
  /// signals. Fails when the app's analytics cannot say.
  Future<TelemetryUser> read();
}

final telemetryIdentityProvider = Provider<TelemetryIdentity>((ref) => throw unboundSeam('telemetryIdentityProvider'));
