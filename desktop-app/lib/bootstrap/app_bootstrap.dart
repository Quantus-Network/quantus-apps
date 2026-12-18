import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:quantus_desktop_wallet/app.dart';
import 'package:quantus_desktop_wallet/constants.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/providers/notifications_provider.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:quantus_desktop_wallet/services/desktop_push_registration.dart';
import 'package:quantus_desktop_wallet/services/desktop_telemetry.dart';
import 'package:quantus_desktop_wallet/services/mac_push_registration.dart';
import 'package:quantus_desktop_wallet/services/memory_protection.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/services/windows_hello_phrase_seal.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/swap_preflight.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/shown_balances_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_core_overrides.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/swap_harness_service.dart';

/// Initializes everything the app needs before [buildApp] can run, and
/// answers with the network settings it started on. A build made with the swap
/// preflight's stand-in for QTC, or with the swap test harness, starts only as
/// a debug build.
///
/// The network is the one stored, set before the SDK first reads it: every
/// endpoint and every per-network store of this run follows from it. So is
/// the seal on recovery phrases, Windows Hello on Windows (finding 19) and the
/// wallet password on Linux (finding 67).
Future<NetworkSettings> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  checkSwapPreflightDefines(
    assetId: AppConstants.swapPreflightAssetId,
    address: AppConstants.swapPreflightAddress,
    isDebugBuild: kDebugMode,
  );
  checkSwapHarnessDefine(enabled: swapHarnessDefine, isDebugBuild: kDebugMode);
  final network = await FileNetworkSettingsStore().read();
  ActiveNetwork.use(chainNetworkOf(network));
  // Before anything holds the wallet password or a recovery phrase.
  blockMemoryReads(defaultTargetPlatform);
  SettingsService().usePhraseSeal(
    phraseSealFor(defaultTargetPlatform, const ChannelWindowsHelloKeys(), appWalletPasswordSeal),
  );
  // Signed with the team's keychain group, so every build reads the phrase.
  await QuantusSdk.init(macDataProtectionKeychain: true);
  return network;
}

/// The endpoints [settings] chooses, and where what belongs to that chain is
/// stored: under today's keys for the network the build was made for
/// ([buildKind]), so nothing stored before moves, and apart for any other.
/// Each custom chain is stored apart from the others ([customChainScope]).
ChainNetwork chainNetworkOf(NetworkSettings settings, {NetworkKind buildKind = NetworkSettings.buildKind}) {
  return switch (settings.kind) {
    NetworkKind.mainnet => ChainNetwork(
      rpcEndpoints: AppConstants.mainnetRpcEndpoints,
      graphQlEndpoints: AppConstants.mainnetGraphQlEndpoints,
      storageScope: buildKind == NetworkKind.mainnet ? '' : NetworkKind.mainnet.name,
    ),
    NetworkKind.testnet => ChainNetwork(
      rpcEndpoints: AppConstants.testnetRpcEndpoints,
      graphQlEndpoints: AppConstants.testnetGraphQlEndpoints,
      storageScope: buildKind == NetworkKind.testnet ? '' : NetworkKind.testnet.name,
    ),
    NetworkKind.custom => ChainNetwork(
      rpcEndpoints: [settings.custom!.rpcUrl],
      graphQlEndpoints: [settings.custom!.indexerUrl],
      storageScope: customChainScope(settings.custom!.rpcUrl),
    ),
  };
}

/// Where a custom chain's own data is stored: apart for each node, so that
/// one chain's multisigs, swaps and Encrypted account state never show on
/// another. A node is known by its URL, written in any of the ways that name
/// the same address (the host's case, a default port, a last slash).
///
/// The same chain reached through another node is kept apart too: what it
/// misses there is still kept for the first. A node whose URL now serves
/// another chain is not told apart.
String customChainScope(String rpcUrl) {
  final uri = Uri.parse(rpcUrl);
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final node = '${uri.scheme}://${uri.host}:${uri.port}$path${uri.hasQuery ? '?${uri.query}' : ''}';
  return 'custom-${sha256.convert(utf8.encode(node)).toString().substring(0, 16)}';
}

/// Stops an app from starting with the swap test harness ([swapHarnessDefine])
/// outside a debug build: the harness makes up 1Click's answers.
void checkSwapHarnessDefine({required bool enabled, required bool isDebugBuild}) {
  if (enabled && !isDebugBuild) throw StateError('SWAP_HARNESS is for debug builds only');
}

/// The desktop implementations of wallet_core's platform seams. With
/// [swapHarness] every swap runs through the test harness instead of 1Click.
List<Override> desktopWalletCoreOverrides({bool swapHarness = swapHarnessDefine}) => [
  ...walletCoreOverrides(
    telemetry: (ref) => ref.watch(desktopTelemetryProvider),
    telemetryIdentity: (ref) => ref.watch(desktopTelemetryIdentityProvider),
    // Only a Mac can be pushed to while the app is closed.
    pushRegistration: (ref) => defaultTargetPlatform == TargetPlatform.macOS
        ? ref.watch(macPushRegistrationProvider)
        : const DesktopPushRegistration(),
    localNotifications: (ref) => ref.watch(desktopLocalNotificationsProvider.notifier),
    userApproval: (ref) => ref.watch(systemApprovalProvider),
  ),
  // A swap awaiting its deposit has a row and a panel here like any other,
  // so it is still followed after a restart.
  keepsUnpaidSwapsProvider.overrideWithValue(true),
  // The app stays running out of sight to tell how a swap ended
  // (SwapEndNotifications), so its swaps are polled there too.
  swapsPollInBackgroundProvider.overrideWithValue(true),
  if (swapHarness)
    swapHarnessServiceProvider.overrideWith(
      (_) => SwapHarnessService(outcome: SwapStatus.parse(swapHarnessOutcomeDefine)),
    ),
  // The sidebar shows every account's balance, so each refresh of the active
  // account's reads theirs too. The encrypted accounts' come from their own
  // scan, which is too costly to run for an account no one has selected.
  shownBalanceAccountIdsProvider.overrideWith(
    (ref) => {
      for (final display in ref.watch(sidebarAccountsProvider))
        if (!isEncryptedAccount(display.account)) display.account.accountId,
    },
  ),
];

/// The root widget tree shared by production and tests, on the [network] the
/// app started on ([bootstrap]); the build's when not given. Tests pass
/// [overrides] to stand in for the device and the chain.
Widget buildApp({NetworkSettings? network, List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: [
      ...desktopWalletCoreOverrides(),
      if (network != null) networkInUseProvider.overrideWithValue(network),
      ...overrides,
    ],
    child: const QuantusDesktopApp(),
  );
}
