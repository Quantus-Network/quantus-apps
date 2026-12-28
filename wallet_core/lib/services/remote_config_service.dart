import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const String remoteConfigCacheKey = 'remote_config_cache_v1';

class RemoteConfigService {
  /// A request that hangs would block later refreshes.
  static const _remoteTimeout = Duration(seconds: 15);

  /// Optimistic local starting config before any server verdict is cached.
  static final RemoteConfigModel _initialLocalConfig = RemoteConfigModel.defaults.withGeoNearAllowed(true);

  RemoteConfigService({QuersiService? quersiService, SettingsService? settingsService, bool ignoreCache = kDebugMode})
    : _quersiService = quersiService ?? QuersiService(),
      _settingsService = settingsService ?? SettingsService(),
      _ignoreCache = ignoreCache;

  final QuersiService _quersiService;
  final SettingsService _settingsService;
  final bool _ignoreCache;

  Future<RemoteConfigModel?> readRemoteConfig() async {
    try {
      final remoteData = await _quersiService.getRemoteConfig().timeout(_remoteTimeout);
      return remoteData;
    } catch (error) {
      quantusPrint('Remote config remote read failed: $error');
      return null;
    }
  }

  RemoteConfigModel readLocalConfig() {
    // In debug builds never trust the persisted cache: stale flags from an
    // earlier run can poison local state.
    if (_ignoreCache) {
      cacheConfig(RemoteConfigModel.defaults.toCacheJson());
      return _initialLocalConfig;
    }

    final jsonString = _settingsService.getString(remoteConfigCacheKey);

    if (jsonString == null || jsonString.isEmpty) {
      return _initialLocalConfig;
    }

    final decoded = jsonDecode(jsonString);
    return RemoteConfigModel.fromJson(decoded);
  }

  Future<void> cacheConfig(Object json) async {
    try {
      await _settingsService.setString(remoteConfigCacheKey, jsonEncode(json));
    } catch (error) {
      quantusPrint('Remote config local save failed: $error');
    }
  }
}
