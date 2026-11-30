import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _local = CustomNetwork(rpcUrl: 'http://127.0.0.1:9944', indexerUrl: 'http://127.0.0.1:4350/v1/graphql');

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('network_settings_store_test');
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => folder.delete(recursive: true));

  FileNetworkSettingsStore store({NetworkKind buildKind = NetworkKind.mainnet}) =>
      FileNetworkSettingsStore(directory: () async => folder, buildKind: buildKind);

  File file() => File('${folder.path}/network.json');

  group('nothing stored', () {
    test('is the build\'s network, not revealed: mainnet', () async {
      final settings = await store().read();

      expect(settings.kind, NetworkKind.mainnet);
      expect(settings.custom, isNull);
      expect(settings.isRevealed, isFalse);
      // Reading makes no file.
      expect(await file().exists(), isFalse);
    });

    test('is testnet for a build made for the test network', () async {
      expect((await store(buildKind: NetworkKind.testnet).read()).kind, NetworkKind.testnet);
    });

    test('the build is for the test network when made with RUN_ON_TESTNET, which this one is not', () {
      expect(NetworkSettings.buildKind, NetworkKind.mainnet);
    });
  });

  group('a stored choice is read back', () {
    test('testnet', () async {
      await store().write(const NetworkSettings(kind: NetworkKind.testnet));

      expect(await store().read(), const NetworkSettings(kind: NetworkKind.testnet));
    });

    test('a custom network, with its two URLs', () async {
      await store().write(const NetworkSettings(kind: NetworkKind.custom, custom: _local, isRevealed: true));

      final settings = await store().read();
      expect(settings.kind, NetworkKind.custom);
      expect(settings.custom?.rpcUrl, 'http://127.0.0.1:9944');
      expect(settings.custom?.indexerUrl, 'http://127.0.0.1:4350/v1/graphql');
      expect(settings.isRevealed, isTrue);
    });

    test('in a file of its own in the app support folder', () async {
      await store().write(const NetworkSettings(kind: NetworkKind.custom, custom: _local, isRevealed: true));

      expect(jsonDecode(await file().readAsString()), {
        'network': 'custom',
        'custom': {'rpcUrl': 'http://127.0.0.1:9944', 'indexerUrl': 'http://127.0.0.1:4350/v1/graphql'},
        'revealed': true,
      });
    });

    test('a stored mainnet wins over a build made for the test network', () async {
      await store().write(const NetworkSettings(kind: NetworkKind.mainnet));

      expect((await store(buildKind: NetworkKind.testnet).read()).kind, NetworkKind.mainnet);
    });
  });

  test('the custom URLs are kept when a built-in network is chosen', () async {
    await store().write(const NetworkSettings(kind: NetworkKind.custom, custom: _local));
    final stored = await store().read();

    await store().write(stored.choosing(NetworkKind.testnet));

    final settings = await store().read();
    expect(settings.kind, NetworkKind.testnet);
    expect(settings.custom, _local);
  });

  group('a file that cannot be read throws', () {
    Future<void> holds(String text) => file().writeAsString(text);

    test('broken JSON', () async {
      await holds('{"network": ');

      await expectLater(store().read(), throwsFormatException);
    });

    test('a network this app does not know', () async {
      await holds('{"network": "moonnet", "custom": null, "revealed": false}');

      await expectLater(store().read(), throwsFormatException);
    });

    test('a custom network without its URLs', () async {
      await holds('{"network": "custom", "custom": null, "revealed": false}');

      await expectLater(store().read(), throwsFormatException);
    });
  });

  test('a custom network is not made without its URLs', () {
    expect(() => NetworkSettings(kind: NetworkKind.custom), throwsAssertionError);
    expect(() => const NetworkSettings(kind: NetworkKind.testnet).choosing(NetworkKind.custom), throwsArgumentError);
  });

  test('a wallet reset, which clears the wallet\'s preferences, leaves the choice and the reveal', () async {
    await store().write(const NetworkSettings(kind: NetworkKind.testnet, isRevealed: true));
    final prefs = await SharedPreferences.getInstance();
    // Nothing of it is in the preferences a reset clears.
    expect(prefs.getKeys(), isEmpty);

    await prefs.clear();

    expect(await store().read(), const NetworkSettings(kind: NetworkKind.testnet, isRevealed: true));
  });
}
