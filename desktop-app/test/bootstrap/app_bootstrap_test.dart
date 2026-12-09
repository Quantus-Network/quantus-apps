import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_desktop_wallet/bootstrap/app_bootstrap.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/providers/notifications_provider.dart';
import 'package:quantus_desktop_wallet/services/desktop_push_registration.dart';
import 'package:quantus_desktop_wallet/services/desktop_telemetry.dart';
import 'package:quantus_desktop_wallet/services/mac_push_registration.dart';
import 'package:quantus_desktop_wallet/services/telemetry_user_store.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/services/local_notifications.dart';
import 'package:wallet_core/services/swap_harness_service.dart';
import 'package:wallet_core/services/push_registration.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/services/user_approval.dart';

class _FixedUserStore implements TelemetryUserStore {
  @override
  Future<String> userId() async => 'ABC';
}

/// Never TelemetryDeck itself, nor this computer's app support folder.
final _telemetryOverrides = [
  telemetryHttpClientProvider.overrideWithValue(MockClient((_) async => http.Response('OK', 200))),
  telemetryUserStoreProvider.overrideWithValue(_FixedUserStore()),
];

void main() {
  test('buildApp binds the desktop implementations of the wallet_core seams', () {
    final scope = buildApp() as ProviderScope;
    final container = ProviderContainer(overrides: [...scope.overrides, ..._telemetryOverrides]);
    addTearDown(container.dispose);

    expect(container.read(telemetryProvider), isA<DesktopTelemetry>());
    expect(container.read(pushRegistrationProvider), isA<DesktopPushRegistration>());
    // The very one whose status the app shows.
    expect(
      container.read(localNotificationsProvider),
      same(container.read(desktopLocalNotificationsProvider.notifier)),
    );
  });

  test('buildApp sends to the desktop\'s own TelemetryDeck app, with the phone\'s salt, as test signals in debug', () {
    final scope = buildApp() as ProviderScope;
    final container = ProviderContainer(overrides: [...scope.overrides, ..._telemetryOverrides]);
    addTearDown(container.dispose);

    final telemetry = container.read(telemetryProvider) as DesktopTelemetry;
    expect(telemetry.appId, '56C8354B-882C-4A7E-A50C-971B41F8010E');
    expect(telemetry.salt, 'QDay');
    expect(telemetry.isTestMode, kDebugMode);
    expect(container.read(telemetryProvider), same(container.read(desktopTelemetryProvider)));
  });

  test('buildApp tells Senoti the desktop telemetry user, salted as the phone\'s, test signals in debug', () async {
    final scope = buildApp() as ProviderScope;
    final container = ProviderContainer(overrides: [...scope.overrides, ..._telemetryOverrides]);
    addTearDown(container.dispose);

    final identity = container.read(telemetryIdentityProvider);
    final user = await identity.read();

    expect(identity, same(container.read(desktopTelemetryIdentityProvider)));
    expect(identity.app, 'desktop');
    expect(user.clientUser, sha256.convert(utf8.encode('ABCQDay')).toString());
    expect(user.testMode, kDebugMode);
  });

  test('buildApp registers a Mac for pushes, and nothing on Windows or Linux', () {
    final scope = buildApp() as ProviderScope;
    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final container = ProviderContainer(overrides: [...scope.overrides, ..._telemetryOverrides]);
      addTearDown(container.dispose);

      expect(
        container.read(pushRegistrationProvider),
        platform == TargetPlatform.macOS ? isA<MacPushRegistration>() : isA<DesktopPushRegistration>(),
        reason: '$platform',
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('buildApp binds the approval that wallet_core asks for to the system\'s own', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final scope = buildApp() as ProviderScope;
    final container = ProviderContainer(overrides: [...scope.overrides, ..._telemetryOverrides]);
    addTearDown(container.dispose);

    expect(container.read(userApprovalProvider), same(container.read(systemApprovalProvider)));
    expect(container.read(userApprovalProvider), isA<LocalAuthApproval>());
  });

  group('the network the app starts on, from the stored choice', () {
    const local = CustomNetwork(rpcUrl: 'http://127.0.0.1:9944', indexerUrl: 'http://127.0.0.1:4350/v1/graphql');

    test('mainnet: its two nodes and its indexer, stored under today\'s keys', () {
      final network = chainNetworkOf(const NetworkSettings(kind: NetworkKind.mainnet), buildKind: NetworkKind.mainnet);

      expect(network.rpcEndpoints, ['https://rpc1-mainnet.quantus.com', 'https://rpc2-mainnet.quantus.com']);
      expect(network.graphQlEndpoints, ['https://sqm.quantus.com/v1/graphql']);
      expect(network.storageScope, isEmpty);
    });

    test('testnet: its two nodes and its indexer, stored apart', () {
      final network = chainNetworkOf(const NetworkSettings(kind: NetworkKind.testnet), buildKind: NetworkKind.mainnet);

      expect(network.rpcEndpoints, ['https://a1-planck.quantus.cat', 'https://a2-planck.quantus.cat']);
      expect(network.graphQlEndpoints, ['https://sub2.quantus.com/v1/graphql']);
      expect(network.storageScope, 'testnet');
    });

    test('custom: its one node and its one indexer, stored apart', () {
      final network = chainNetworkOf(
        const NetworkSettings(kind: NetworkKind.custom, custom: local),
        buildKind: NetworkKind.mainnet,
      );

      expect(network.rpcEndpoints, ['http://127.0.0.1:9944']);
      expect(network.graphQlEndpoints, ['http://127.0.0.1:4350/v1/graphql']);
      expect(network.storageScope, matches(RegExp(r'^custom-[0-9a-f]{16}$')));
    });

    group('each custom chain is stored apart, known by its node', () {
      String scopeOf(String rpcUrl, {String indexerUrl = 'http://127.0.0.1:4350/v1/graphql'}) => chainNetworkOf(
        NetworkSettings(
          kind: NetworkKind.custom,
          custom: CustomNetwork(rpcUrl: rpcUrl, indexerUrl: indexerUrl),
        ),
        buildKind: NetworkKind.mainnet,
      ).storageScope;

      test('another node is another chain', () {
        expect(scopeOf('http://127.0.0.1:9955'), isNot(scopeOf('http://127.0.0.1:9944')));
        expect(scopeOf('http://127.0.0.1:9944/rpc'), isNot(scopeOf('http://127.0.0.1:9944')));
        expect(scopeOf('https://127.0.0.1:9944'), isNot(scopeOf('http://127.0.0.1:9944')));
        expect(scopeOf('http://node.example.com'), isNot(scopeOf('http://127.0.0.1:9944')));
      });

      test('the same node is the same chain, at every launch and whatever indexer it is paired with', () {
        expect(scopeOf('http://127.0.0.1:9944'), scopeOf('http://127.0.0.1:9944'));
        expect(
          scopeOf('http://127.0.0.1:9944', indexerUrl: 'http://127.0.0.1:4351/graphql'),
          scopeOf('http://127.0.0.1:9944'),
        );
      });

      test('the same node written differently is the same chain: the host\'s case, the default port, a last slash', () {
        expect(scopeOf('http://Node.Example.com'), scopeOf('http://node.example.com'));
        expect(scopeOf('http://node.example.com:80'), scopeOf('http://node.example.com'));
        expect(scopeOf('https://node.example.com:443/'), scopeOf('https://node.example.com'));
      });
    });

    test('a built-in network keeps its own endpoints whatever custom URLs are kept', () {
      final network = chainNetworkOf(
        const NetworkSettings(kind: NetworkKind.testnet, custom: local),
        buildKind: NetworkKind.mainnet,
      );

      expect(network.rpcEndpoints, ['https://a1-planck.quantus.cat', 'https://a2-planck.quantus.cat']);
    });

    test('in a build made for the test network, testnet keeps today\'s keys and mainnet is stored apart', () {
      NetworkSettings on(NetworkKind kind) => NetworkSettings(kind: kind, custom: local);

      expect(chainNetworkOf(on(NetworkKind.testnet), buildKind: NetworkKind.testnet).storageScope, isEmpty);
      expect(chainNetworkOf(on(NetworkKind.mainnet), buildKind: NetworkKind.testnet).storageScope, 'mainnet');
      expect(
        chainNetworkOf(on(NetworkKind.custom), buildKind: NetworkKind.testnet).storageScope,
        chainNetworkOf(on(NetworkKind.custom), buildKind: NetworkKind.mainnet).storageScope,
      );
    });

    test('with nothing stored it is the network the SDK takes for the build', () {
      final network = chainNetworkOf(NetworkSettings.ofBuild);

      expect(network.rpcEndpoints, ChainNetwork.ofBuild.rpcEndpoints);
      expect(network.graphQlEndpoints, ChainNetwork.ofBuild.graphQlEndpoints);
      expect(network.storageScope, ChainNetwork.ofBuild.storageScope);
    });
  });

  group('the swap test harness (SWAP_HARNESS)', () {
    test('stops the app from starting outside a debug build', () {
      expect(() => checkSwapHarnessDefine(enabled: true, isDebugBuild: false), throwsStateError);
      checkSwapHarnessDefine(enabled: true, isDebugBuild: true);
      checkSwapHarnessDefine(enabled: false, isDebugBuild: false);
    });

    test('runs every swap through the harness when on, and through 1Click when off', () {
      final withHarness = ProviderContainer(
        overrides: [...desktopWalletCoreOverrides(swapHarness: true), ..._telemetryOverrides],
      );
      addTearDown(withHarness.dispose);
      final without = ProviderContainer(
        overrides: [...desktopWalletCoreOverrides(swapHarness: false), ..._telemetryOverrides],
      );
      addTearDown(without.dispose);

      expect(withHarness.read(swapServiceProvider), isA<SwapHarnessService>());
      // Without it the swap service is 1Click's, read from the remote config.
      expect(without.read(swapHarnessServiceProvider), isNull);
    });
  });
}
