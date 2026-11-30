import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';

/// What the network file held when this run started: the network the app is
/// on for as long as it runs. The app's start sets it, and tests do.
final networkInUseProvider = Provider<NetworkSettings>((ref) => NetworkSettings.ofBuild);

/// What the network file holds now: the network the next launch starts on, and
/// whether Settings shows the network.
final networkSettingsProvider = NotifierProvider<NetworkSettingsNotifier, NetworkSettings>(NetworkSettingsNotifier.new);

class NetworkSettingsNotifier extends Notifier<NetworkSettings> {
  @override
  NetworkSettings build() => ref.watch(networkInUseProvider);

  /// Stores [kind] for the next launch, with [custom] in place of the URLs
  /// kept. This run stays on the network it started on.
  Future<void> choose(NetworkKind kind, {CustomNetwork? custom}) => _write(state.choosing(kind, custom: custom));

  /// Shows the network in Settings from now on.
  Future<void> reveal() => _write(state.revealed());

  Future<void> _write(NetworkSettings settings) async {
    await ref.read(networkSettingsStoreProvider).write(settings);
    state = settings;
  }
}

/// Whether Settings shows the network: always off mainnet, where a person
/// must be able to see it and go back, and on mainnet once revealed.
final networkSettingShownProvider = Provider<bool>(
  (ref) =>
      ref.watch(networkInUseProvider).kind != NetworkKind.mainnet ||
      ref.watch(networkSettingsProvider.select((settings) => settings.isRevealed)),
);
