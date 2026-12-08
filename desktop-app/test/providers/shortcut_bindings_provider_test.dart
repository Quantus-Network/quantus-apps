import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/app_command.dart';
import 'package:quantus_desktop_wallet/models/shortcut_bindings.dart';
import 'package:quantus_desktop_wallet/providers/shortcut_bindings_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_presence_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/logout_service.dart';
import 'package:wallet_core/services/telemetry.dart';

import '../fakes.dart';

class _RecordingTelemetry implements Telemetry {
  final errors = <String>[];

  @override
  void sendEvent(String eventName, {Map<String, String>? parameters}) {}

  @override
  void sendError(String errorName, {required Object error}) => errors.add(errorName);
}

const _cmdJ = KeyCombo(LogicalKeyboardKey.keyJ, KeyModifiers(meta: true));
const _cmdK = KeyCombo(LogicalKeyboardKey.keyK, KeyModifiers(meta: true));
const _cmdP = KeyCombo(LogicalKeyboardKey.keyP, KeyModifiers(meta: true));

/// A wipe of the wallet that clears [settings], as the real one does, and
/// notes what it found there to clear.
class _WipingLogout extends Fake implements LogoutService {
  _WipingLogout(this.settings);

  final FakeSettingsService settings;

  /// The saved texts as each wipe found them.
  final found = <Map<String, String>>[];

  /// Why the wipe fails, when set.
  Object? error;

  @override
  Future<void> logout() async {
    if (error case final error?) throw error;
    found.add(Map.of(settings.strings));
    settings.strings.clear();
    settings.bools.clear();
  }
}

/// Settings whose writes of plain text wait until they are let through.
class _HeldSettings extends FakeSettingsService {
  final _held = <Completer<void>>[];

  @override
  Future<void> setString(String key, String value) async {
    final gate = Completer<void>();
    _held.add(gate);
    await gate.future;
    return super.setString(key, value);
  }

  /// Lets the waiting writes through, the one asked for last first, until
  /// none waits: the order in which overlapping saves hurt each other most.
  Future<void> finishWrites() async {
    await pumpEventQueue();
    while (_held.isNotEmpty) {
      _held.removeLast().complete();
      await pumpEventQueue();
    }
  }
}

void main() {
  late FakeSettingsService settings;
  late _RecordingTelemetry telemetry;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    settings = FakeSettingsService();
    telemetry = _RecordingTelemetry();
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  ProviderContainer start() {
    final container = ProviderContainer(
      overrides: [settingsServiceProvider.overrideWithValue(settings), telemetryProvider.overrideWithValue(telemetry)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('with nothing saved, the shortcuts are the platform\'s defaults', () {
    final state = start().read(shortcutBindingsProvider);

    expect(state.bindings, const ShortcutBindings.defaults(isMac: true));
    expect(state.savedWereUnreadable, isFalse);
  });

  test('a change is saved, and is there again at the next start', () async {
    await start().read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.nextSidebarItem, _cmdJ);
    await start().read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.send, null);
    await start()
        .read(shortcutBindingsProvider.notifier)
        .setAccountModifiers(const KeyModifiers(meta: true, alt: true));

    final bindings = start().read(shortcutBindingsProvider).bindings;

    expect(bindings[AppCommand.nextSidebarItem], _cmdJ);
    expect(bindings[AppCommand.send], isNull);
    expect(bindings.accountModifiers, const KeyModifiers(meta: true, alt: true));
  });

  test('a shortcut on a key Flutter has no name for is there again at the next start, with the others', () async {
    const cmdOUmlaut = KeyCombo(LogicalKeyboardKey(0x00f6), KeyModifiers(meta: true));
    final notifier = start().read(shortcutBindingsProvider.notifier);
    await notifier.setShortcut(AppCommand.propose, _cmdJ);
    await notifier.setShortcut(AppCommand.send, cmdOUmlaut);

    final state = start().read(shortcutBindingsProvider);

    expect(state.savedWereUnreadable, isFalse);
    expect(state.bindings[AppCommand.send], cmdOUmlaut);
    expect(state.bindings[AppCommand.propose], _cmdJ);
  });

  test('a change that is refused throws and leaves the shortcuts and the saved ones as they were', () async {
    final container = start();

    await expectLater(
      container.read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.send, _cmdP),
      throwsArgumentError,
    );

    expect(container.read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
    expect(settings.strings, isEmpty);
  });

  test('a change that cannot be saved throws and leaves the shortcuts as they were', () async {
    final container = start();
    settings.failNextStringWrite = StateError('disk full');

    await expectLater(
      container.read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.send, _cmdJ),
      throwsStateError,
    );

    expect(container.read(shortcutBindingsProvider).bindings[AppCommand.send], isNot(_cmdJ));
  });

  test('Restore Defaults saves no changes, and the defaults are back', () async {
    final container = start();
    final notifier = container.read(shortcutBindingsProvider.notifier);
    await notifier.setShortcut(AppCommand.nextSidebarItem, _cmdJ);

    await notifier.restoreDefaults();

    expect(container.read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
    expect(start().read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
  });

  test('saved shortcuts that cannot be read give the defaults, say so and report it', () async {
    settings.strings[ShortcutBindingsNotifier.settingsKey] = 'not json';
    final container = start();

    final state = container.read(shortcutBindingsProvider);

    expect(state.bindings, const ShortcutBindings.defaults(isMac: true));
    expect(state.savedWereUnreadable, isTrue);
    expect(telemetry.errors, ['Reading the saved keyboard shortcuts failed']);

    // Saving over them ends the notice.
    await container.read(shortcutBindingsProvider.notifier).restoreDefaults();

    expect(container.read(shortcutBindingsProvider).savedWereUnreadable, isFalse);
  });

  test('something saved in their place that is not text gives the defaults, says so and reports it', () async {
    settings.strays[ShortcutBindingsNotifier.settingsKey] = 7;
    final container = start();

    final state = container.read(shortcutBindingsProvider);

    expect(state.bindings, const ShortcutBindings.defaults(isMac: true));
    expect(state.savedWereUnreadable, isTrue);
    expect(telemetry.errors, ['Reading the saved keyboard shortcuts failed']);

    // A change is saved over it, and read at the next start.
    await container.read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.send, _cmdJ);

    expect(container.read(shortcutBindingsProvider).savedWereUnreadable, isFalse);
    final next = start().read(shortcutBindingsProvider);
    expect(next.savedWereUnreadable, isFalse);
    expect(next.bindings[AppCommand.send], _cmdJ);
  });

  test('saved shortcuts that clash are unreadable too', () {
    settings.strings[ShortcutBindingsNotifier.settingsKey] = jsonEncode({
      'commands': {'propose': _cmdJ.toJson(), 'send': _cmdJ.toJson()},
    });

    expect(start().read(shortcutBindingsProvider).savedWereUnreadable, isTrue);
  });

  test('shortcuts saved while Receive was a command are kept, Receive\'s left out', () {
    settings.strings[ShortcutBindingsNotifier.settingsKey] = jsonEncode({
      'commands': {'receive': _cmdJ.toJson(), 'send': _cmdK.toJson()},
    });

    final state = start().read(shortcutBindingsProvider);

    expect(state.savedWereUnreadable, isFalse);
    expect(state.bindings, const ShortcutBindings.defaults(isMac: true).withShortcut(AppCommand.send, _cmdK));
  });

  test('shortcuts saved before a command shipped with the same keys are kept, and that command has none', () {
    const cmdP = KeyCombo(LogicalKeyboardKey.keyP, KeyModifiers(meta: true));
    settings.strings[ShortcutBindingsNotifier.settingsKey] = jsonEncode({
      'commands': {'send': cmdP.toJson(), 'toggleSidebar': null},
    });

    final state = start().read(shortcutBindingsProvider);

    expect(state.savedWereUnreadable, isFalse);
    expect(telemetry.errors, isEmpty);
    expect(state.bindings[AppCommand.send], cmdP);
    expect(state.bindings[AppCommand.propose], isNull);
    expect(state.bindings[AppCommand.toggleSidebar], isNull);
  });

  test('on Windows and Linux the shortcuts are theirs', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;

    expect(start().read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: false));
  });

  group('changes whose saves overlap', () {
    late _HeldSettings held;

    setUp(() => settings = held = _HeldSettings());

    test('are both kept, in use and saved', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);

      final first = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final second = notifier.setShortcut(AppCommand.send, _cmdK);
      await held.finishWrites();
      await Future.wait([first, second]);

      for (final bindings in [
        container.read(shortcutBindingsProvider).bindings,
        start().read(shortcutBindingsProvider).bindings,
      ]) {
        expect(bindings[AppCommand.propose], _cmdJ);
        expect(bindings[AppCommand.send], _cmdK);
      }
    });

    test('the second may take the keys the first gave up', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);

      final first = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final second = notifier.setShortcut(AppCommand.send, _cmdP);
      await held.finishWrites();
      await Future.wait([first, second]);

      final bindings = start().read(shortcutBindingsProvider).bindings;
      expect(bindings[AppCommand.propose], _cmdJ);
      expect(bindings[AppCommand.send], _cmdP);
    });

    test('the second is refused when the first took its keys, and the first is kept', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);

      final first = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final second = notifier.setShortcut(AppCommand.send, _cmdJ);
      final refused = expectLater(second, throwsArgumentError);
      await held.finishWrites();
      await first;
      await refused;

      for (final bindings in [
        container.read(shortcutBindingsProvider).bindings,
        start().read(shortcutBindingsProvider).bindings,
      ]) {
        expect(bindings[AppCommand.propose], _cmdJ);
        expect(bindings[AppCommand.send], const ShortcutBindings.defaults(isMac: true)[AppCommand.send]);
      }
    });

    test('Restore Defaults asked for after a change ends on the defaults', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);

      final change = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final restore = notifier.restoreDefaults();
      await held.finishWrites();
      await Future.wait([change, restore]);

      expect(container.read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
      expect(start().read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
    });

    test('the account keys and a shortcut changed together are both kept', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);

      final keys = notifier.setAccountModifiers(const KeyModifiers(control: true));
      final shortcut = notifier.setShortcut(AppCommand.send, _cmdK);
      await held.finishWrites();
      await Future.wait([keys, shortcut]);

      final bindings = start().read(shortcutBindingsProvider).bindings;
      expect(bindings.accountModifiers, const KeyModifiers(control: true));
      expect(bindings[AppCommand.send], _cmdK);
    });

    test('a change whose save fails does not stop the one after it', () async {
      final container = start();
      final notifier = container.read(shortcutBindingsProvider.notifier);
      held.failNextStringWrite = StateError('disk full');

      final first = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final second = notifier.setShortcut(AppCommand.send, _cmdK);
      final failed = expectLater(first, throwsStateError);
      await held.finishWrites();
      await failed;
      await second;

      final bindings = container.read(shortcutBindingsProvider).bindings;
      expect(bindings[AppCommand.propose], const ShortcutBindings.defaults(isMac: true)[AppCommand.propose]);
      expect(bindings[AppCommand.send], _cmdK);
    });
  });

  group('a wipe of the wallet', () {
    late _HeldSettings held;
    late _WipingLogout logout;

    setUp(() {
      settings = held = _HeldSettings();
      logout = _WipingLogout(held);
    });

    ProviderContainer startWithWipe() {
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(settings),
          telemetryProvider.overrideWithValue(telemetry),
          logoutServiceProvider.overrideWithValue(logout),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('waits for the change being saved, drops the one behind it, and neither is there afterwards', () async {
      final container = startWithWipe();
      final notifier = container.read(shortcutBindingsProvider.notifier);
      final saving = notifier.setShortcut(AppCommand.propose, _cmdJ);
      final waiting = notifier.setShortcut(AppCommand.send, _cmdK);
      final dropped = expectLater(waiting, throwsStateError);
      // The first is handed to the settings; the second waits behind it.
      await pumpEventQueue();

      final wipe = container.read(walletPresenceProvider.notifier).wipeWallet();
      await pumpEventQueue();
      expect(logout.found, isEmpty, reason: 'the wipe waits for the save under way');
      await held.finishWrites();
      await Future.wait([saving, wipe]);
      await dropped;

      // The one save that was under way landed before the wipe, which cleared it.
      expect(logout.found.single.keys, [ShortcutBindingsNotifier.settingsKey]);
      expect(held.strings, isEmpty);
      expect(container.read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
      expect(start().read(shortcutBindingsProvider).bindings, const ShortcutBindings.defaults(isMac: true));
    });

    test('a change asked for while it runs is refused, and nothing of it is saved', () async {
      final container = startWithWipe();
      final notifier = container.read(shortcutBindingsProvider.notifier);
      final saving = notifier.setShortcut(AppCommand.propose, _cmdJ);
      await pumpEventQueue();

      final wipe = container.read(walletPresenceProvider.notifier).wipeWallet();
      await pumpEventQueue();
      await expectLater(notifier.setShortcut(AppCommand.send, _cmdK), throwsStateError);
      await held.finishWrites();
      await Future.wait([saving, wipe]);

      expect(held.strings, isEmpty);
    });

    test('once it is over, changes are saved again', () async {
      final container = startWithWipe();
      await container.read(walletPresenceProvider.notifier).wipeWallet();

      final change = container.read(shortcutBindingsProvider.notifier).setShortcut(AppCommand.send, _cmdK);
      await held.finishWrites();
      await change;

      expect(container.read(shortcutBindingsProvider).bindings[AppCommand.send], _cmdK);
      expect(start().read(shortcutBindingsProvider).bindings[AppCommand.send], _cmdK);
    });

    test('when it fails, the shortcuts are as they were and can be changed again', () async {
      final container = startWithWipe();
      final notifier = container.read(shortcutBindingsProvider.notifier);
      final first = notifier.setShortcut(AppCommand.propose, _cmdJ);
      await held.finishWrites();
      await first;
      logout.error = StateError('keychain locked');

      await expectLater(container.read(walletPresenceProvider.notifier).wipeWallet(), throwsStateError);
      final change = notifier.setShortcut(AppCommand.send, _cmdK);
      await held.finishWrites();
      await change;

      final bindings = container.read(shortcutBindingsProvider).bindings;
      expect(bindings[AppCommand.propose], _cmdJ);
      expect(bindings[AppCommand.send], _cmdK);
    });
  });
}
