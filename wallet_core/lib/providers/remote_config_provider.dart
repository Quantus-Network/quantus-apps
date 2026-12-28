import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'dart:async';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/services/remote_config_service.dart';

final remoteConfigServiceProvider = Provider<RemoteConfigService>((ref) {
  return RemoteConfigService();
});

final remoteConfigProvider = StateNotifierProvider<RemoteConfigNotifier, RemoteConfigModel>((ref) {
  return RemoteConfigNotifier(ref.read(remoteConfigServiceProvider));
});

class RemoteConfigNotifier extends StateNotifier<RemoteConfigModel> {
  final RemoteConfigService _service;

  /// Counts refreshes. An answer to an older refresh is discarded: the device
  /// may have moved since that request went out.
  int _generation = 0;
  bool _refreshQueued = false;
  Future<void>? _inFlight;

  /// Completes once no refresh is in flight. A caller about to act on the
  /// location waits for this rather than reading a verdict that is being
  /// replaced.
  Future<void> get settled => _inFlight ?? Future.value();

  /// Cached flags (or optimistic initial flags on first launch), refreshed in
  /// the background.
  RemoteConfigNotifier(this._service) : super(_service.readLocalConfig()) {
    syncConfig();
  }

  /// Refreshes the flags in the background and completes once the latest
  /// answer is in. Keeps the current verdict while the request is in flight so
  /// the UI does not flicker; a failed refresh revokes location permission. A
  /// refresh asked for while one is in flight makes that one's answer obsolete
  /// and runs as soon as it ends, so the latest location verdict is always the
  /// one checked.
  Future<void> syncConfig() {
    _generation++;
    _refreshQueued = true;
    return _inFlight ??= _refreshWhileQueued().whenComplete(() => _inFlight = null);
  }

  Future<void> _refreshWhileQueued() async {
    while (_refreshQueued) {
      _refreshQueued = false;
      final generation = _generation;
      try {
        final remote = await _service.readRemoteConfig();
        if (generation != _generation) continue;
        if (remote != null) {
          _service.cacheConfig(remote.toCacheJson());
          if (mounted && remote != state) state = remote;
        } else {
          _revokeGeoOnFailure();
        }
      } catch (e) {
        quantusPrint('Remote config remote refresh failed: $e');
        if (generation == _generation) _revokeGeoOnFailure();
      }
    }
  }

  void _revokeGeoOnFailure() {
    if (!mounted || !state.geoNearAllowed) return;
    final revoked = state.withGeoNearAllowed(false);
    _service.cacheConfig(revoked.toCacheJson());
    state = revoked;
  }
}
