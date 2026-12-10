import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_desktop_wallet/ui/settings/network_step.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';

import '../../fakes.dart';
import '../../services/fake_network_settings.dart';

const _mainnet = NetworkSettings(kind: NetworkKind.mainnet);

/// Opens Main's wallet on the network [store] holds.
Future<void> _open(WidgetTester tester, FakeNetworkSettingsStore store) async {
  final device = FakeWalletDevice()..store([mainAccount]);
  await pumpShell(
    tester,
    overrides: [
      ...device.overrides,
      systemApprovalProvider.overrideWithValue(FakeUserApproval()),
      networkInUseProvider.overrideWithValue(store.stored),
      networkSettingsStoreProvider.overrideWithValue(store),
    ],
  );
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

/// Presses the key of each letter of [word], one after another.
Future<void> _typeKeys(WidgetTester tester, String word) async {
  for (final letter in word.toLowerCase().split('')) {
    await tester.sendKeyEvent(LogicalKeyboardKey.findKeyByKeyId(letter.codeUnitAt(0))!);
  }
  await tester.pumpAndSettle();
}

bool _settingsIsOpen() => find.byType(SettingsSheet).evaluate().isNotEmpty;

void main() {
  testOnMac('typing "freedommoney" with no text field focused opens Settings with the Network row, and it is '
      'remembered', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);
    expect(_container(tester).read(networkSettingShownProvider), isFalse);

    await _typeKeys(tester, 'freedommoney');

    expect(_settingsIsOpen(), isTrue);
    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
    expect(store.writes, [const NetworkSettings(kind: NetworkKind.mainnet, isRevealed: true)]);
  });

  testOnWindowsAndLinux('it does so on Windows and Linux too', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);

    await _typeKeys(tester, 'freedommoney');

    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
  });

  testOnMac('capitals count as their letters, typed with Shift', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await _typeKeys(tester, 'reedom');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftRight);
    await _typeKeys(tester, 'oney');

    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
  });

  testOnMac('before the last letter nothing shows', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);

    await _typeKeys(tester, 'freedommone');

    expect(_settingsIsOpen(), isFalse);
    expect(store.writes, isEmpty);
  });

  testOnMac('a wrong letter starts the word over', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);

    await _typeKeys(tester, 'freedomxmoney');
    expect(_settingsIsOpen(), isFalse);
    expect(store.writes, isEmpty);

    // Over from the wrong letter itself, when it is the word's first.
    await _typeKeys(tester, 'freefreedommoney');
    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
  });

  testOnMac('another key between the letters starts the word over', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);

    await _typeKeys(tester, 'freedom');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _typeKeys(tester, 'money');

    expect(_settingsIsOpen(), isFalse);
    expect(store.writes, isEmpty);
  });

  for (final modifier in [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft]) {
    testOnMac('a letter pressed with ${modifier.keyLabel} is a command, not a letter of the word', (tester) async {
      final store = FakeNetworkSettingsStore(_mainnet);
      await _open(tester, store);

      await _typeKeys(tester, 'freedommone');
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(store.writes, isEmpty);

      // Nor does the letter alone then finish it: the command started it over.
      await _typeKeys(tester, 'y');
      expect(store.writes, isEmpty);
      expect(find.byKey(SettingsSheet.networkRowKey), findsNothing);
    });
  }

  testOnMac('typing it in a text field does nothing', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);
    await _container(tester).read(shellSheetProvider.notifier).open(ShellSheet.send);
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(ShellSheetView), matching: find.byType(EditableText)).first;
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

    await _typeKeys(tester, 'freedommoney');

    expect(store.writes, isEmpty);
    expect(_container(tester).read(networkSettingShownProvider), isFalse);
    expect(_container(tester).read(shellSheetProvider), ShellSheet.send);
  });

  testOnMac('with another sheet open and no text field focused, it is remembered and the sheet stays', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);
    await _container(tester).read(shellSheetProvider.notifier).open(ShellSheet.about);
    await tester.pumpAndSettle();

    await _typeKeys(tester, 'freedommoney');

    expect(store.writes, [const NetworkSettings(kind: NetworkKind.mainnet, isRevealed: true)]);
    expect(_container(tester).read(shellSheetProvider), ShellSheet.about);
  });

  testOnMac('with Settings open on its list, the Network row appears there', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet);
    await _open(tester, store);
    await _container(tester).read(shellSheetProvider.notifier).open(ShellSheet.settings);
    await tester.pumpAndSettle();
    expect(find.byKey(SettingsSheet.networkRowKey), findsNothing);

    await _typeKeys(tester, 'freedommoney');

    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
    expect(find.byType(NetworkStep), findsNothing);
  });

  testOnMac('once revealed, typing it again opens Settings and stores nothing more', (tester) async {
    final store = FakeNetworkSettingsStore(const NetworkSettings(kind: NetworkKind.mainnet, isRevealed: true));
    await _open(tester, store);

    await _typeKeys(tester, 'freedommoney');

    expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
    expect(store.writes, isEmpty);
  });

  testOnMac('if it cannot be remembered, nothing is shown', (tester) async {
    final store = FakeNetworkSettingsStore(_mainnet)..writeFailure = const FileSystemException('Disk full');
    await _open(tester, store);

    await _typeKeys(tester, 'freedommoney');

    expect(_settingsIsOpen(), isFalse);
    expect(_container(tester).read(networkSettingShownProvider), isFalse);
  });
}
