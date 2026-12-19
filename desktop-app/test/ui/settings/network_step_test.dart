import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/services/app_relaunch.dart';
import 'package:quantus_desktop_wallet/services/background_mode.dart';
import 'package:quantus_desktop_wallet/services/network_probe.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_desktop_wallet/ui/components/segmented_control.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/settings/network_step.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';

import '../../fakes.dart';
import '../../services/fake_network_settings.dart';
import '../../../tool/support.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';

const _local = CustomNetwork(rpcUrl: 'http://127.0.0.1:9944', indexerUrl: 'http://127.0.0.1:4350/v1/graphql');

const _mainnetRevealed = NetworkSettings(kind: NetworkKind.mainnet, isRevealed: true);

Finder _inSheet(Finder matching) => find.descendant(of: find.byType(ShellSheetView), matching: matching);

Finder _line(String text) => find.descendant(of: find.byKey(NetworkStep.linesKey), matching: find.text(text));

Finder _fieldOf(Key key) => find.descendant(of: find.byKey(key), matching: find.byType(EditableText));

String _typedIn(WidgetTester tester, Key key) => tester.widget<EditableText>(_fieldOf(key)).controller.text;

SheetButton _relaunchButton(WidgetTester tester) => tester.widget<SheetButton>(find.byKey(NetworkStep.relaunchKey));

/// The app as it runs on a network, with what its Network step reaches.
class _App {
  _App(this.inUse) : store = FakeNetworkSettingsStore(inUse);

  /// What the network file held when the app started.
  final NetworkSettings inUse;
  final FakeNetworkSettingsStore store;
  final probe = FakeNetworkProbe();

  /// How many times the app was relaunched.
  int relaunches = 0;

  /// What a relaunch fails with, if it does.
  Object? relaunchFailure;

  /// Opens Main's wallet, then Settings. With [workUnderWay] a send is still
  /// being followed.
  Future<void> openSettings(WidgetTester tester, {bool workUnderWay = false}) async {
    final device = FakeWalletDevice()..store([mainAccount]);
    await pumpShell(
      tester,
      overrides: [
        ...device.overrides,
        systemApprovalProvider.overrideWithValue(FakeUserApproval()),
        networkInUseProvider.overrideWithValue(inUse),
        networkSettingsStoreProvider.overrideWithValue(store),
        networkProbeProvider.overrideWithValue(probe),
        appRelaunchProvider.overrideWithValue(() async {
          if (relaunchFailure case final failure?) throw failure;
          relaunches++;
        }),
        pendingWorkProvider.overrideWithValue(workUnderWay),
      ],
    );
    ProviderScope.containerOf(
      tester.element(find.byType(DesktopShell)),
    ).read(shellSheetProvider.notifier).open(ShellSheet.settings);
    await tester.pumpAndSettle();
  }

  /// Opens Settings, then its Network step.
  Future<void> openStep(WidgetTester tester, {bool workUnderWay = false}) async {
    await openSettings(tester, workUnderWay: workUnderWay);
    await _tap(tester, find.byKey(SettingsSheet.networkRowKey));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Presses Relaunch where the relaunch goes through: the step then stays
/// busy, as the app is closing, and its spinner never settles.
Future<void> _pressRelaunch(WidgetTester tester) async {
  await tester.tap(find.byKey(NetworkStep.relaunchKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _choose(WidgetTester tester, String segment) =>
    _tap(tester, find.descendant(of: find.byType(SegmentedControl<NetworkKind>), matching: find.text(segment)));

Future<void> _type(WidgetTester tester, Key field, String text) async {
  await tester.enterText(_fieldOf(field), text);
  await tester.pumpAndSettle();
}

void main() {
  group('the Network row in Settings', () {
    testOnMac('is not there on mainnet until it is revealed, nor is its group', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.mainnet)).openSettings(tester);

      expect(find.byKey(SettingsSheet.networkRowKey), findsNothing);
      expect(_inSheet(find.text('DEVELOPER')), findsNothing);
      expect(_inSheet(find.text('Network')), findsNothing);
    });

    testOnMac('once revealed, is in a group of its own under the others and names the network in use', (tester) async {
      await _App(_mainnetRevealed).openSettings(tester);

      final row = find.byKey(SettingsSheet.networkRowKey);
      expect(find.descendant(of: row, matching: find.text('Network')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('Mainnet')), findsOneWidget);
      expect(
        tester.getTopLeft(_inSheet(find.text('DEVELOPER'))).dy,
        greaterThan(tester.getBottomLeft(find.byKey(SettingsSheet.keyboardShortcutsRowKey)).dy),
      );
    });

    testOnMac('shows off mainnet without the reveal: on testnet', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.testnet)).openSettings(tester);

      expect(
        find.descendant(of: find.byKey(SettingsSheet.networkRowKey), matching: find.text('Testnet')),
        findsOneWidget,
      );
    });

    testOnMac('shows off mainnet without the reveal: on a custom network', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.custom, custom: _local)).openSettings(tester);

      expect(
        find.descendant(of: find.byKey(SettingsSheet.networkRowKey), matching: find.text('Custom')),
        findsOneWidget,
      );
    });
  });

  group('the Network step', () {
    testOnMac('fades the edges of what scrolls', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      expectScrollingFades(tester, find.byType(NetworkStep));
    });

    testOnMac('is built on the shared sheet frame', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      expectSheetFrame(tester);
    });

    testOnMac('opens on the network in use: both nodes and the indexer listed, "in use", nothing to relaunch to', (
      tester,
    ) async {
      await _App(_mainnetRevealed).openStep(tester);

      expect(
        tester.widget<SegmentedControl<NetworkKind>>(find.byKey(NetworkStep.segmentsKey)).value,
        NetworkKind.mainnet,
      );
      expect(_line('NETWORK'), findsOneWidget);
      expect(_line('Mainnet'), findsOneWidget);
      expect(_line('RPC'), findsOneWidget);
      expect(_line('https://rpc1-mainnet.quantus.com'), findsOneWidget);
      expect(_line('https://rpc2-mainnet.quantus.com'), findsOneWidget);
      expect(_line('INDEXER'), findsOneWidget);
      expect(_line('https://sqm.quantus.com/v1/graphql'), findsOneWidget);
      expect(_line('STATE'), findsOneWidget);
      expect(_line('in use'), findsOneWidget);
      // The second node is under the first, with no label of its own.
      expect(
        tester.getTopLeft(_line('https://rpc2-mainnet.quantus.com')).dx,
        tester.getTopLeft(_line('https://rpc1-mainnet.quantus.com')).dx,
      );

      final button = _relaunchButton(tester);
      expect(button.label, 'Relaunch');
      expect(button.isDisabled, isTrue);
      expect(find.byKey(NetworkStep.rpcFieldKey), findsNothing);
    });

    testOnMac('says what choosing another network does', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      expect(
        _inSheet(
          find.text(
            'Quantus closes and opens again on the network you choose. Your wallets and accounts stay; '
            'multisigs, activity and swaps are kept apart for each network.',
          ),
        ),
        findsOneWidget,
      );
    });

    testOnMac('is named Network, under Settings', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      final header = find.byType(ShellSheetHeader);
      expect(find.descendant(of: header, matching: find.text('Network')), findsOneWidget);
      expect(find.descendant(of: header, matching: find.text('Settings')), findsOneWidget);
    });

    testOnMac('on testnet it opens on Testnet, in use', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.testnet)).openStep(tester);

      expect(_line('Planck testnet'), findsOneWidget);
      expect(_line('in use'), findsOneWidget);
      expect(_relaunchButton(tester).isDisabled, isTrue);
    });

    testOnMac('choosing Testnet lists its two nodes and its indexer, says Mainnet is in use, and offers to relaunch '
        'on it', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      await _choose(tester, 'Testnet');

      expect(_line('Planck testnet'), findsOneWidget);
      expect(_line('https://a1-planck.quantus.cat'), findsOneWidget);
      expect(_line('https://a2-planck.quantus.cat'), findsOneWidget);
      expect(_line('https://sub2.quantus.com/v1/graphql'), findsOneWidget);
      expect(_line('not in use · Mainnet is'), findsOneWidget);
      expect(_line('https://rpc1-mainnet.quantus.com'), findsNothing);

      final button = _relaunchButton(tester);
      expect(button.label, 'Relaunch on Testnet');
      expect(button.isDisabled, isFalse);
    });

    testOnMac('going back to the network in use leaves nothing to relaunch to', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      await _choose(tester, 'Testnet');
      await _choose(tester, 'Mainnet');

      expect(_line('in use'), findsOneWidget);
      expect(_relaunchButton(tester).isDisabled, isTrue);
    });

    testOnMac('pressing Relaunch on Testnet stores testnet, then relaunches once', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Testnet');

      await _pressRelaunch(tester);

      expect(app.store.writes, [const NetworkSettings(kind: NetworkKind.testnet, isRevealed: true)]);
      expect(app.relaunches, 1);
      // The app is closing: the step stays busy.
      expect(_relaunchButton(tester).isLoading, isTrue);
    });

    testOnMac('a press of the disabled Relaunch does nothing', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);

      await tester.tap(find.byKey(NetworkStep.relaunchKey), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
    });

    testOnMac('if the choice cannot be stored, nothing relaunches and the step says why', (tester) async {
      final app = _App(_mainnetRevealed)..store.writeFailure = const FileSystemException('Disk full');
      await app.openStep(tester);
      await _choose(tester, 'Testnet');

      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      expect(app.relaunches, 0);
      expect(_inSheet(find.textContaining('Couldn’t save the network: ')), findsOneWidget);
      expect(_inSheet(find.textContaining('Disk full')), findsOneWidget);
      // It can be tried again.
      expect(_relaunchButton(tester).isLoading, isFalse);
      expect(_relaunchButton(tester).isDisabled, isFalse);
    });

    testOnMac('if the app cannot relaunch itself after storing, the step says to quit and open it again', (
      tester,
    ) async {
      final app = _App(_mainnetRevealed)..relaunchFailure = PlatformException(code: 'relaunch');
      await app.openStep(tester);
      await _choose(tester, 'Testnet');

      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      expect(app.store.stored.kind, NetworkKind.testnet);
      expect(
        _inSheet(find.text('Testnet is saved, but Quantus couldn’t relaunch itself. Quit it and open it again.')),
        findsOneWidget,
      );
      expect(_relaunchButton(tester).isLoading, isFalse);
    });

    testOnMac('with work under way, Relaunch is disabled and a line says why', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester, workUnderWay: true);
      await _choose(tester, 'Testnet');

      expect(_relaunchButton(tester).label, 'Relaunch on Testnet');
      expect(_relaunchButton(tester).isDisabled, isTrue);
      expect(_inSheet(find.text('Something is still under way. Relaunch once it has finished.')), findsOneWidget);

      await tester.tap(find.byKey(NetworkStep.relaunchKey), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
    });

    testOnMac('with no work under way, that line is not there', (tester) async {
      await _App(_mainnetRevealed).openStep(tester);

      expect(_inSheet(find.text('Something is still under way. Relaunch once it has finished.')), findsNothing);
    });

    testOnMac('Cancel returns to the list of settings with nothing stored', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Testnet');

      await _tap(tester, find.byKey(NetworkStep.cancelKey));

      expect(find.byType(NetworkStep), findsNothing);
      expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
      // The row still names the network in use.
      expect(
        find.descendant(of: find.byKey(SettingsSheet.networkRowKey), matching: find.text('Mainnet')),
        findsOneWidget,
      );
    });

    testOnMac('Back returns to the list of settings with nothing stored', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Testnet');

      await _tap(tester, find.byKey(ShellSheetHeader.backKey));

      expect(find.byType(NetworkStep), findsNothing);
      expect(find.byKey(SettingsSheet.networkRowKey), findsOneWidget);
      expect(app.store.writes, isEmpty);
    });

    testOnMac('the segments work from the keyboard, and a screen reader hears which network is chosen', (tester) async {
      final handle = tester.ensureSemantics();
      await _App(_mainnetRevealed).openStep(tester);

      // From the sheet's start, Tab comes to the segments within a few stops.
      bool segmentsHaveFocus() {
        final ring = tester.widget<DecoratedBox>(find.byKey(SegmentedControl.focusRingKey));
        return (ring.decoration as BoxDecoration).border != null;
      }

      for (var stops = 0; stops < 6 && !segmentsHaveFocus(); stops++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(segmentsHaveFocus(), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(_line('Planck testnet'), findsOneWidget);
      final testnet = tester.getSemantics(find.bySemanticsLabel('Testnet')).getSemanticsData();
      final mainnet = tester
          .getSemantics(
            find.descendant(of: find.byKey(NetworkStep.segmentsKey), matching: find.bySemanticsLabel('Mainnet')),
          )
          .getSemanticsData();
      expect(testnet.flagsCollection.isSelected.toBoolOrNull(), isTrue);
      expect(mainnet.flagsCollection.isSelected.toBoolOrNull(), isFalse);
      handle.dispose();
    });
  });

  group('a custom network', () {
    testOnMac('shows a field for the node and one for the indexer, empty the first time, with nothing checked', (
      tester,
    ) async {
      await _App(_mainnetRevealed).openStep(tester);

      await _choose(tester, 'Custom');

      expect(_inSheet(find.text('RPC URL')), findsOneWidget);
      expect(_inSheet(find.text('INDEXER URL')), findsOneWidget);
      expect(_typedIn(tester, NetworkStep.rpcFieldKey), isEmpty);
      expect(_typedIn(tester, NetworkStep.indexerFieldKey), isEmpty);
      expect(_line('not checked'), findsNWidgets(2));
      expect(_line('not in use · Mainnet is'), findsOneWidget);
      expect(_relaunchButton(tester).label, 'Relaunch on Custom');
      expect(_relaunchButton(tester).isDisabled, isFalse);
    });

    testOnMac('its fields are filled with the URLs stored before', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.mainnet, custom: _local, isRevealed: true)).openStep(tester);

      await _choose(tester, 'Custom');

      expect(_typedIn(tester, NetworkStep.rpcFieldKey), 'http://127.0.0.1:9944');
      expect(_typedIn(tester, NetworkStep.indexerFieldKey), 'http://127.0.0.1:4350/v1/graphql');
    });

    testOnMac('in use: the step opens on it with its URLs, "in use", and nothing to relaunch to until one is '
        'changed', (tester) async {
      await _App(const NetworkSettings(kind: NetworkKind.custom, custom: _local)).openStep(tester);

      expect(_typedIn(tester, NetworkStep.rpcFieldKey), 'http://127.0.0.1:9944');
      expect(_line('in use'), findsOneWidget);
      expect(_relaunchButton(tester).label, 'Relaunch');
      expect(_relaunchButton(tester).isDisabled, isTrue);

      await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9955');

      expect(_line('in use'), findsNothing);
      expect(_line('not in use · Custom is'), findsOneWidget);
      expect(_relaunchButton(tester).label, 'Relaunch on Custom');
      expect(_relaunchButton(tester).isDisabled, isFalse);
    });

    group('in use: its node and indexer are asked as the step opens', () {
      const inUse = NetworkSettings(kind: NetworkKind.custom, custom: _local);

      testOnMac('both lines say how they answered, and nothing else changes', (tester) async {
        final app = _App(inUse);
        await app.openStep(tester);

        expect(app.probe.checked, [_local]);
        expect(_line('Quantus Local · block 1,204  [OK]'), findsOneWidget);
        expect(_line('answers  [OK]'), findsOneWidget);
        expect(_line('in use'), findsOneWidget);
        expect(_relaunchButton(tester).isDisabled, isTrue);
        expect(app.store.writes, isEmpty);
        expect(app.relaunches, 0);
      });

      testOnMac(
        'while they are asked the lines say "checking…", and the fields, segments and button stay as they are',
        (tester) async {
          final app = _App(inUse)..probe.hold = Completer<void>();
          await app.openStep(tester);

          expect(_line('checking…'), findsNWidgets(2));
          expect(tester.widget<EditableText>(_fieldOf(NetworkStep.rpcFieldKey)).readOnly, isFalse);
          expect(tester.widget<EditableText>(_fieldOf(NetworkStep.indexerFieldKey)).readOnly, isFalse);
          expect(
            tester.widget<SegmentedControl<NetworkKind>>(find.byKey(NetworkStep.segmentsKey)).onChanged,
            isNotNull,
          );
          expect(_relaunchButton(tester).isLoading, isFalse);

          app.probe.hold!.complete();
          await tester.pumpAndSettle();
          expect(_line('answers  [OK]'), findsOneWidget);
        },
      );

      testOnMac('a node that does not answer: [FAILED] on its line, the indexer not checked, nothing stored, no '
          'relaunch', (tester) async {
        final app = _App(inUse)..probe.answer = nodeDown;
        await app.openStep(tester);

        expect(_line('no answer from 127.0.0.1:9944  [FAILED]'), findsOneWidget);
        expect(_line('not checked'), findsOneWidget);
        expect(app.store.writes, isEmpty);
        expect(app.relaunches, 0);
      });

      testOnMac('a URL changed while they are asked: their answer comes too late and is not shown', (tester) async {
        final app = _App(inUse)..probe.hold = Completer<void>();
        await app.openStep(tester);

        await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9955');
        app.probe.hold!.complete();
        await tester.pumpAndSettle();

        expect(_line('not checked'), findsNWidgets(2));
        expect(_line('Quantus Local · block 1,204  [OK]'), findsNothing);
      });

      testOnMac('another custom network saved but not relaunched on: reopened, the step shows its URLs and asks '
          'nothing, so no answer of the one in use is shown beside them', (tester) async {
        const other = CustomNetwork(rpcUrl: 'http://127.0.0.1:9955', indexerUrl: 'http://127.0.0.1:4351/v1/graphql');
        final app = _App(inUse)..relaunchFailure = PlatformException(code: 'relaunch');
        await app.openStep(tester);
        await _type(tester, NetworkStep.rpcFieldKey, other.rpcUrl);
        await _type(tester, NetworkStep.indexerFieldKey, other.indexerUrl);
        await _tap(tester, find.byKey(NetworkStep.relaunchKey));
        expect(app.store.writes, [const NetworkSettings(kind: NetworkKind.custom, custom: other)]);
        expect(app.relaunches, 0);

        await _tap(tester, find.byKey(NetworkStep.cancelKey));
        await _tap(tester, find.byKey(SettingsSheet.networkRowKey));

        expect(_typedIn(tester, NetworkStep.rpcFieldKey), other.rpcUrl);
        expect(_typedIn(tester, NetworkStep.indexerFieldKey), other.indexerUrl);
        // Asked as the step first opened, then for the other one on Relaunch;
        // not again on reopening.
        expect(app.probe.checked, [_local, other]);
        expect(_line('not checked'), findsNWidgets(2));
        expect(_line('Quantus Local · block 1,204  [OK]'), findsNothing);
        expect(_line('not in use · Custom is'), findsOneWidget);
      });
    });

    testOnMac('not in use: nothing is asked as the step opens, nor when Custom is picked with its URLs stored', (
      tester,
    ) async {
      final app = _App(const NetworkSettings(kind: NetworkKind.mainnet, custom: _local, isRevealed: true));
      await app.openStep(tester);

      await _choose(tester, 'Custom');

      expect(app.probe.checked, isEmpty);
      expect(_line('not checked'), findsNWidgets(2));
    });

    testOnMac('a URL that is not valid shows its error under its field, and nothing is asked', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Custom');
      await _type(tester, NetworkStep.rpcFieldKey, '127.0.0.1:9944');
      await _type(tester, NetworkStep.indexerFieldKey, 'http://127.0.0.1:4350/v1/graphql');

      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      final error = _inSheet(find.text('Enter the RPC URL, starting with http:// or https://'));
      expect(error, findsOneWidget);
      expect(tester.getTopLeft(error).dy, greaterThan(tester.getBottomLeft(_fieldOf(NetworkStep.rpcFieldKey)).dy));
      expect(tester.getTopLeft(error).dy, lessThan(tester.getTopLeft(_fieldOf(NetworkStep.indexerFieldKey)).dy));
      expect(_inSheet(find.text('Enter the indexer URL, starting with http:// or https://')), findsNothing);
      expect(app.probe.checked, isEmpty);
      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
    });

    testOnMac('both fields empty: each says so, and nothing is asked', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Custom');

      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      expect(_inSheet(find.text('Enter the RPC URL, starting with http:// or https://')), findsOneWidget);
      expect(_inSheet(find.text('Enter the indexer URL, starting with http:// or https://')), findsOneWidget);
      expect(app.probe.checked, isEmpty);
    });

    testOnMac('a field\'s error goes once the field is changed', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Custom');
      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9944');

      expect(_inSheet(find.text('Enter the RPC URL, starting with http:// or https://')), findsNothing);
      expect(_inSheet(find.text('Enter the indexer URL, starting with http:// or https://')), findsOneWidget);
    });

    /// Chooses Custom, types [_local]'s URLs with spaces around them, and
    /// presses Relaunch.
    Future<void> relaunchOnLocal(WidgetTester tester) async {
      await _choose(tester, 'Custom');
      await _type(tester, NetworkStep.rpcFieldKey, ' http://127.0.0.1:9944 ');
      await _type(tester, NetworkStep.indexerFieldKey, 'http://127.0.0.1:4350/v1/graphql\n');
      await tester.tap(find.byKey(NetworkStep.relaunchKey));
      await tester.pump();
    }

    testOnMac('a node that does not answer: [FAILED] on its line, the indexer not checked, nothing stored, no '
        'relaunch', (tester) async {
      final app = _App(_mainnetRevealed)..probe.answer = nodeDown;
      await app.openStep(tester);

      await relaunchOnLocal(tester);
      await tester.pumpAndSettle();

      // Asked without the spaces typed around the URLs.
      expect(app.probe.checked, [_local]);
      expect(_line('no answer from 127.0.0.1:9944  [FAILED]'), findsOneWidget);
      expect(_line('not checked'), findsOneWidget);
      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
      expect(_relaunchButton(tester).isLoading, isFalse);
    });

    testOnMac('the node answers and the indexer does not: [OK] and [FAILED], nothing stored', (tester) async {
      final app = _App(_mainnetRevealed)..probe.answer = indexerDown;
      await app.openStep(tester);

      await relaunchOnLocal(tester);
      await tester.pumpAndSettle();

      expect(_line('Quantus Local · block 1,204  [OK]'), findsOneWidget);
      expect(_line('no answer from 127.0.0.1:4350  [FAILED]'), findsOneWidget);
      expect(app.store.writes, isEmpty);
      expect(app.relaunches, 0);
    });

    testOnMac('both answer: both lines [OK], the network stored with its URLs, then one relaunch', (tester) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);

      await relaunchOnLocal(tester);
      await tester.pump(const Duration(milliseconds: 300));

      expect(_line('Quantus Local · block 1,204  [OK]'), findsOneWidget);
      expect(_line('answers  [OK]'), findsOneWidget);
      expect(app.store.writes, [const NetworkSettings(kind: NetworkKind.custom, custom: _local, isRevealed: true)]);
      expect(app.relaunches, 1);
    });

    testOnMac('while its node and indexer are asked, the button is busy and the fields and segments are locked', (
      tester,
    ) async {
      final app = _App(_mainnetRevealed)..probe.hold = Completer<void>();
      await app.openStep(tester);

      await relaunchOnLocal(tester);

      expect(_relaunchButton(tester).isLoading, isTrue);
      expect(_line('checking…'), findsNWidgets(2));
      expect(tester.widget<EditableText>(_fieldOf(NetworkStep.rpcFieldKey)).readOnly, isTrue);
      expect(tester.widget<EditableText>(_fieldOf(NetworkStep.indexerFieldKey)).readOnly, isTrue);
      expect(tester.widget<SegmentedControl<NetworkKind>>(find.byKey(NetworkStep.segmentsKey)).onChanged, isNull);
      expect(app.store.writes, isEmpty);

      app.probe.hold!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(app.relaunches, 1);
    });

    testOnMac('changing a URL after a check puts its lines back to "not checked"', (tester) async {
      final app = _App(_mainnetRevealed)..probe.answer = nodeDown;
      await app.openStep(tester);
      await relaunchOnLocal(tester);
      await tester.pumpAndSettle();

      await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9955');

      expect(_line('not checked'), findsNWidgets(2));
      expect(_line('no answer from 127.0.0.1:9944  [FAILED]'), findsNothing);
    });

    testOnMac('choosing Testnet after typing a custom network keeps what was typed, and stores none of it', (
      tester,
    ) async {
      final app = _App(_mainnetRevealed);
      await app.openStep(tester);
      await _choose(tester, 'Custom');
      await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9944');

      await _choose(tester, 'Testnet');
      await _choose(tester, 'Custom');
      expect(_typedIn(tester, NetworkStep.rpcFieldKey), 'http://127.0.0.1:9944');

      await _choose(tester, 'Testnet');
      await _pressRelaunch(tester);
      expect(app.store.writes, [const NetworkSettings(kind: NetworkKind.testnet, isRevealed: true)]);
    });
  });

  group('the smallest window, 960 by 640', () {
    // Whether it fits is measured in the fonts the app ships with: the test
    // font draws every letter a full square, far wider than Geist.
    setUpAll(loadRealFonts);

    Future<void> shrink(WidgetTester tester) async {
      tester.view.physicalSize = const Size(960, 640);
      await tester.pumpAndSettle();
    }

    testOnMac('fits a built-in network\'s step, its buttons within the window', (tester) async {
      await _App(_mainnetRevealed).openStep(tester, workUnderWay: true);
      await _choose(tester, 'Testnet');

      await shrink(tester);

      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(NetworkStep.relaunchKey)).bottom, lessThan(640));
      expect(tester.getRect(find.byKey(NetworkStep.segmentsKey)).top, greaterThan(0));
    });

    testOnMac('fits a custom network\'s step at its tallest: both field errors, or failed lines and a failure', (
      tester,
    ) async {
      final app = _App(_mainnetRevealed)..relaunchFailure = PlatformException(code: 'relaunch');
      await app.openStep(tester, workUnderWay: false);
      await _choose(tester, 'Custom');
      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      await shrink(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(NetworkStep.relaunchKey)).bottom, lessThan(640));

      await _type(tester, NetworkStep.rpcFieldKey, 'http://127.0.0.1:9944');
      await _type(tester, NetworkStep.indexerFieldKey, 'http://127.0.0.1:4350/v1/graphql');
      await _tap(tester, find.byKey(NetworkStep.relaunchKey));

      expect(_inSheet(find.textContaining('couldn’t relaunch itself')), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(NetworkStep.relaunchKey)).bottom, lessThan(640));
      expect(tester.getRect(find.byKey(NetworkStep.segmentsKey)).top, greaterThan(0));
    });
  });
}
