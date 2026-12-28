import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/services/remote_config_service.dart';

import '../fakes.dart';

/// Answers each remote read only when the test completes it.
class _SlowRemoteConfigService extends FakeRemoteConfigService {
  _SlowRemoteConfigService(super.config);

  final responses = <Completer<RemoteConfigModel?>>[];

  @override
  Future<RemoteConfigModel?> readRemoteConfig() {
    final response = Completer<RemoteConfigModel?>();
    responses.add(response);
    return response.future;
  }
}

class _RecordingRemoteConfigService extends FakeRemoteConfigService {
  _RecordingRemoteConfigService(super.config, {super.remote});

  final cached = <Object>[];

  @override
  Future<void> cacheConfig(Object json) async => cached.add(json);
}

void main() {
  final allowed = RemoteConfigModel.fromJson(const {'geoNearAllowed': true});
  const denied = RemoteConfigModel.defaults;

  test('remote config models compare by their flags', () {
    expect(RemoteConfigModel.fromJson(const {}), RemoteConfigModel.defaults);
    expect(RemoteConfigModel.fromJson(const {}).hashCode, RemoteConfigModel.defaults.hashCode);
    expect(allowed, isNot(RemoteConfigModel.defaults));
  });

  test('swap requires an explicit location allowance in parsed config', () {
    expect(RemoteConfigModel.defaults.geoNearAllowed, isFalse);
    expect(RemoteConfigModel.defaults.swapAvailable, isFalse);
    expect(RemoteConfigModel.fromJson(const {}).swapAvailable, isFalse);
    expect(allowed.swapAvailable, isTrue);
    expect(denied.swapAvailable, isFalse);
    expect(RemoteConfigModel.fromJson(allowed.toCacheJson()), allowed);
  });

  test('the Quantus swap asset id is null unless the remote config names one', () {
    expect(RemoteConfigModel.defaults.swapQuantusAssetId, isNull);
    expect(RemoteConfigModel.fromJson(const {'swapQuantusAssetId': ''}).swapQuantusAssetId, isNull);
    final named = RemoteConfigModel.fromJson(const {'swapQuantusAssetId': 'nep141:qtc.omft.near'});
    expect(named.swapQuantusAssetId, 'nep141:qtc.omft.near');
    expect(RemoteConfigModel.fromJson(named.toCacheJson()), named);
    expect(named, isNot(RemoteConfigModel.defaults));
  });

  test('the NEAR Intents recipient check is on unless the remote config turns it off', () {
    expect(RemoteConfigModel.fromJson(const {}).enableOneClickNearWarning, isTrue);
    final off = RemoteConfigModel.fromJson(const {'enableOneClickNearWarning': false});
    expect(off.enableOneClickNearWarning, isFalse);
    expect(RemoteConfigModel.fromJson(off.toCacheJson()), off);
  });

  test('local config assumes swap is allowed initially, then remembers cached verdicts', () async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().initialize();
    final service = RemoteConfigService(ignoreCache: false);

    expect(service.readLocalConfig().swapAvailable, isTrue);

    await service.cacheConfig(denied.toCacheJson());
    expect(service.readLocalConfig().swapAvailable, isFalse);

    await service.cacheConfig(allowed.toCacheJson());
    expect(service.readLocalConfig().swapAvailable, isTrue);
  });

  test('the cached location verdict holds until the server answers, and fails closed on error', () async {
    final offline = RemoteConfigNotifier(FakeRemoteConfigService(allowed));
    expect(offline.state.swapAvailable, isTrue);
    await offline.settled;
    expect(offline.state.swapAvailable, isFalse);

    final deniedCached = RemoteConfigNotifier(FakeRemoteConfigService(denied, remote: allowed));
    expect(deniedCached.state.swapAvailable, isFalse);
    await deniedCached.settled;
    expect(deniedCached.state.swapAvailable, isTrue);
  });

  test('a refresh that fails keeps other cached flags, denies swap, and caches the revocation', () async {
    final cached = RemoteConfigModel.fromJson(const {'geoNearAllowed': true, 'enableMultisig': false});
    final service = _RecordingRemoteConfigService(cached);
    final notifier = RemoteConfigNotifier(service);
    await notifier.settled;
    expect(notifier.state, cached.withGeoNearAllowed(false));
    expect(service.cached.last, cached.withGeoNearAllowed(false).toCacheJson());
  });

  test('a refresh keeps the verdict while its answer is pending, then takes the answer', () async {
    final service = _SlowRemoteConfigService(allowed);
    final notifier = RemoteConfigNotifier(service);
    expect(notifier.state.swapAvailable, isTrue);
    service.responses.single.complete(allowed);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isTrue);

    unawaited(notifier.syncConfig());
    expect(notifier.state.swapAvailable, isTrue);
    expect(service.responses, hasLength(2));
    service.responses.last.complete(denied);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isFalse);

    unawaited(notifier.syncConfig());
    expect(notifier.state.swapAvailable, isFalse);
    service.responses.last.complete(allowed);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isTrue);
  });

  test('a refresh overlapping an earlier one discards the earlier answer without flickering and asks again', () async {
    final service = _SlowRemoteConfigService(allowed);
    final notifier = RemoteConfigNotifier(service);
    unawaited(notifier.syncConfig());
    expect(service.responses, hasLength(1));

    service.responses.single.complete(denied);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isTrue);
    expect(service.responses, hasLength(2));

    service.responses.last.complete(denied);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isFalse);

    unawaited(notifier.syncConfig());
    expect(notifier.state.swapAvailable, isFalse);
    expect(service.responses, hasLength(3));
    service.responses.last.complete(allowed);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.swapAvailable, isTrue);
  });

  test('syncConfig and settled complete only once the latest answer is in', () async {
    final service = _SlowRemoteConfigService(allowed);
    final notifier = RemoteConfigNotifier(service);
    var synced = false;
    var settled = false;
    unawaited(notifier.syncConfig().then((_) => synced = true));
    unawaited(notifier.settled.then((_) => settled = true));
    await Future<void>.delayed(Duration.zero);
    expect(synced, isFalse);
    expect(settled, isFalse);

    service.responses.first.complete(denied);
    await Future<void>.delayed(Duration.zero);
    expect(synced, isFalse);
    expect(service.responses, hasLength(2));

    service.responses.last.complete(allowed);
    await Future<void>.delayed(Duration.zero);
    expect(synced, isTrue);
    expect(settled, isTrue);
    expect(notifier.state.swapAvailable, isTrue);
    var idle = false;
    unawaited(notifier.settled.then((_) => idle = true));
    await Future<void>.delayed(Duration.zero);
    expect(idle, isTrue);
  });

  Future<(int, List<Object>)> changesAfterSync(RemoteConfigModel? remote) async {
    final service = _RecordingRemoteConfigService(allowed, remote: remote);
    final notifier = RemoteConfigNotifier(service);
    var changes = 0;
    notifier.addListener((_) => changes++, fireImmediately: false);
    await notifier.settled;
    return (changes, service.cached);
  }

  test('syncing an unchanged remote config does not notify listeners and still caches it', () async {
    final (changes, cached) = await changesAfterSync(allowed);
    expect(changes, 0);
    expect(cached, [allowed.toCacheJson()]);
  });

  test('syncing a changed remote config notifies listeners once', () async {
    final (deniedChanges, _) = await changesAfterSync(denied);
    expect(deniedChanges, 1);
    final (failedChanges, _) = await changesAfterSync(null);
    expect(failedChanges, 1);
  });

  test('a failed recheck revokes a previously allowed location', () async {
    final service = FakeRemoteConfigService(denied, remote: allowed);
    final notifier = RemoteConfigNotifier(service);
    await notifier.settled;
    expect(notifier.state.swapAvailable, isTrue);

    service.remote = null;
    await notifier.syncConfig();
    expect(notifier.state.swapAvailable, isFalse);
  });
}
