import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsAction, SemanticsActionEvent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/account_management_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/providers/wallet_slots_provider.dart';
import 'package:quantus_desktop_wallet/services/sensitive_clipboard.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_desktop_wallet/ui/approval/wallet_password_dialog.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_grid.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/boot_intro.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/welcome_page.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/settings/wallet_password_step.dart';
import 'package:quantus_desktop_wallet/ui/shell/backup_reminder.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/services/user_approval.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';

/// A stored phrase whose words say where they are: `w01` … `w24`.
final _words = [for (var i = 1; i <= 24; i++) 'w${i.toString().padLeft(2, '0')}'];

Finder _inSheet(Finder matching) => find.descendant(of: find.byType(ShellSheetView), matching: matching);

/// Puts a wallet with [_words] (or [mnemonic]) on the device, then opens
/// Settings. With a [walletPassword] the app's own approval is left in place,
/// to ask for that password as it does on Linux; otherwise approval is
/// [approval], or one that approves.
Future<FakeWalletDevice> _openSettings(
  WidgetTester tester, {
  FakeUserApproval? approval,
  FakeWalletPasswordCheck? walletPassword,
  FakeSensitiveClipboard? clipboard,
  String? mnemonic,
  bool storePhrase = true,
  bool x11Session = false,
}) async {
  final device = FakeWalletDevice()..store([mainAccount], mnemonic: mnemonic ?? _words.join(' '));
  await pumpShell(
    tester,
    walletPasswordCheck: walletPassword?.check,
    x11Session: x11Session,
    overrides: [
      ...device.overrides,
      if (walletPassword == null) systemApprovalProvider.overrideWithValue(approval ?? FakeUserApproval()),
      sensitiveClipboardProvider.overrideWithValue(clipboard ?? FakeSensitiveClipboard()),
    ],
  );
  // The stored phrase was read at start; one left out is gone only now, so
  // the shell does not wipe the wallet before the test begins.
  if (!storePhrase) device.storage.mnemonics.clear();
  ProviderScope.containerOf(
    tester.element(find.byType(DesktopShell)),
  ).read(shellSheetProvider.notifier).open(ShellSheet.settings);
  await tester.pumpAndSettle();
  return device;
}

/// Whether the Reset Wallet button can be pressed.
bool _resetEnabled(WidgetTester tester) {
  final button = tester.widget<QuantusButton>(
    find.descendant(of: find.byKey(SettingsSheet.resetButtonKey), matching: find.byType(QuantusButton)),
  );
  return button.onTap != null && !button.isDisabled && !button.isLoading;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _toPhraseWords(WidgetTester tester) async {
  await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
  await _tap(tester, find.byKey(SettingsSheet.continueKey));
}

/// What is written to the log by [body] and by what it starts.
Future<List<String>> _logged(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(body, zoneSpecification: ZoneSpecification(print: (_, _, _, line) => lines.add(line)));
  return lines;
}

/// Presses [finder] where what follows keeps a spinner turning, which never
/// settles: an approval that is waiting for the wallet password.
Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Opens Settings as Linux does, with [walletPassword] as the check, and
/// presses Continue on the Recovery Phrase caution, which asks for the wallet
/// password.
Future<FakeWalletDevice> _toPasswordPrompt(
  WidgetTester tester,
  FakeWalletPasswordCheck walletPassword, {
  bool x11Session = false,
}) async {
  final device = await _openSettings(tester, walletPassword: walletPassword, x11Session: x11Session);
  await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
  await _press(tester, find.byKey(SettingsSheet.continueKey));
  return device;
}

final _passwordField = find.descendant(
  of: find.byKey(WalletPasswordDialog.fieldKey),
  matching: find.byType(EditableText),
);

Future<void> _typePassword(WidgetTester tester, String password) async {
  await tester.enterText(_passwordField, password);
  await tester.pump();
}

/// Whether the dialog's Confirm can be pressed.
bool _confirmEnabled(WidgetTester tester) =>
    !tester.widget<SheetButton>(find.byKey(WalletPasswordDialog.confirmKey)).isDisabled;

/// Presses Tab until the keyboard's focus is inside [target].
Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 12; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && find.descendant(of: target, matching: find.byWidget(focused.widget)).evaluate().isNotEmpty) {
      return;
    }
    if (focused != null && target.evaluate().any((e) => e.widget == focused.widget)) return;
  }
  fail('Tab never reached $target');
}

/// A test run as the Windows app.
void _testOnWindows(String description, WidgetTesterCallback body) =>
    testWidgets(description, body, variant: TargetPlatformVariant.only(TargetPlatform.windows));

/// A test run as the Linux app.
void _testOnLinux(String description, WidgetTesterCallback body) =>
    testWidgets(description, body, variant: TargetPlatformVariant.only(TargetPlatform.linux));

void main() {
  group('the list', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openSettings(tester);

      expectSheetFrame(tester);
    });
    testOnMac('has the wallet group and the preferences group, with the current language', (tester) async {
      await _openSettings(tester);

      expect(_inSheet(find.text('Settings')), findsOneWidget);
      expect(_inSheet(find.text('WALLET')), findsOneWidget);
      expect(_inSheet(find.text('Recovery Phrase')), findsOneWidget);
      expect(_inSheet(find.text('View your 24-word Backup Password')), findsOneWidget);
      expect(_inSheet(find.text('Reset Wallet')), findsOneWidget);
      expect(_inSheet(find.text('Removes all data from this device')), findsOneWidget);
      expect(_inSheet(find.text('PREFERENCES')), findsOneWidget);
      expect(_inSheet(find.text('Language')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(SettingsSheet.languageKey), matching: find.text('English')),
        findsOneWidget,
      );
    });

    testOnMac('choosing Bahasa Indonesia changes the app\'s language and keeps it, with the sheet left open', (
      tester,
    ) async {
      final device = await _openSettings(tester);

      await _tap(tester, find.byKey(SettingsSheet.languageKey));
      await _tap(tester, find.text('Bahasa Indonesia').last);

      expect(device.storage.locale, 'id');
      expect(_inSheet(find.text('Pengaturan')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(SettingsSheet.languageKey), matching: find.text('Bahasa Indonesia')),
        findsOneWidget,
      );
    });

    testOnMac('choosing Bahasa Indonesia renames the Encrypted account, once no wallet is being added or removed', (
      tester,
    ) async {
      final device = await _openSettings(tester);
      String encryptedName() => device.storage.accounts.singleWhere((a) => a.accountType == AccountType.encrypted).name;
      expect(encryptedName(), 'Encrypted Account');
      final walletChange = Completer<void>();
      unawaited(
        ProviderScope.containerOf(
          tester.element(find.byType(DesktopShell)),
        ).read(walletSlotsProvider).run(() => walletChange.future),
      );

      await _tap(tester, find.byKey(SettingsSheet.languageKey));
      await _tap(tester, find.text('Bahasa Indonesia').last);

      expect(_inSheet(find.text('Pengaturan')), findsOneWidget);
      expect(encryptedName(), 'Encrypted Account');

      walletChange.complete();
      await tester.pumpAndSettle();

      expect(encryptedName(), 'Akun Terenkripsi');
      expect(find.descendant(of: find.byType(Sidebar), matching: find.text('Akun Terenkripsi')), findsOneWidget);
    });

    testOnMac('a language that cannot be saved says so and is logged, and the language stays', (tester) async {
      final device = await _openSettings(tester);
      device.storage.localeError = PlatformException(code: 'storage-unavailable');

      final log = await _logged(() async {
        await _tap(tester, find.byKey(SettingsSheet.languageKey));
        await _tap(tester, find.text('Bahasa Indonesia').last);
      });

      expect(_inSheet(find.textContaining('Error selecting language:')), findsOneWidget);
      expect(_inSheet(find.textContaining('storage-unavailable')), findsOneWidget);
      expect(log, contains(contains('Saving the chosen language failed')));
      expect(device.storage.locale, 'en');
      expect(
        find.descendant(of: find.byKey(SettingsSheet.languageKey), matching: find.text('English')),
        findsOneWidget,
      );
    });

    testOnMac('a language save that fails after Settings has closed is logged, and does not reach the closed sheet', (
      tester,
    ) async {
      final device = await _openSettings(tester);
      device.storage
        ..localeHeld = Completer<void>()
        ..localeError = PlatformException(code: 'storage-unavailable');

      final log = await _logged(() async {
        await _tap(tester, find.byKey(SettingsSheet.languageKey));
        await _tap(tester, find.text('Bahasa Indonesia').last);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(ShellSheetView), findsNothing);

        device.storage.localeHeld!.complete();
        await tester.pumpAndSettle();
      });

      expect(find.byType(ShellSheetView), findsNothing);
      expect(log, contains(contains('Saving the chosen language failed')));
      expect(device.storage.locale, 'en');
    });

    testOnMac(
      'a language save that fails after Recovery Phrase was opened is logged, and does not reach the list that was left',
      (tester) async {
        final device = await _openSettings(tester);
        device.storage
          ..localeHeld = Completer<void>()
          ..localeError = PlatformException(code: 'storage-unavailable');

        final log = await _logged(() async {
          await _tap(tester, find.byKey(SettingsSheet.languageKey));
          await _tap(tester, find.text('Bahasa Indonesia').last);
          await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
          expect(find.byKey(SettingsSheet.continueKey), findsOneWidget);

          device.storage.localeHeld!.complete();
          await tester.pumpAndSettle();
        });

        expect(find.byKey(SettingsSheet.continueKey), findsOneWidget);
        expect(log, contains(contains('Saving the chosen language failed')));
        expect(device.storage.locale, 'en');
      },
    );

    testOnMac('on a Mac with no login password the wallet rows cannot be used and say what to set up', (tester) async {
      await _openSettings(tester, approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp);

      expect(_inSheet(find.text('Set up a login password for this Mac to use this.')), findsNWidgets(2));

      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expect(_inSheet(find.text('WALLET')), findsOneWidget);
    });

    _testOnWindows('on Windows without Windows Hello the wallet rows say to set it up', (tester) async {
      await _openSettings(tester, approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp);

      expect(_inSheet(find.text('Set up Windows Hello to use this.')), findsNWidgets(2));
    });

    testOnMac('Tab reaches a row and Space opens it', (tester) async {
      await _openSettings(tester);

      await _tabTo(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
    });

    testOnMac('a screen reader can open an available row, and not an unavailable one', (tester) async {
      final semantics = tester.ensureSemantics();
      await _openSettings(tester);

      final node = tester.getSemantics(find.byKey(SettingsSheet.recoveryPhraseRowKey));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      tester.binding.performSemanticsAction(
        SemanticsActionEvent(type: SemanticsAction.tap, viewId: tester.view.viewId, nodeId: node.id),
      );
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      semantics.dispose();
    });

    _testOnLinux('on Linux the wallet rows can be used: the wallet password is always set up', (tester) async {
      await _openSettings(tester, walletPassword: FakeWalletPasswordCheck());

      expect(_inSheet(find.text('View your 24-word Backup Password')), findsOneWidget);

      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
    });

    testOnMac('a screen reader finds an unavailable row disabled, with nothing to press', (tester) async {
      final semantics = tester.ensureSemantics();
      await _openSettings(tester, approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp);

      final data = tester.getSemantics(find.byKey(SettingsSheet.recoveryPhraseRowKey)).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      expect(data.flagsCollection.isEnabled, isNot(true));
      semantics.dispose();
    });
  });

  group('Recovery Phrase', () {
    testOnMac('the caution is built on the shared sheet frame', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expectSheetFrame(tester);
    });

    testOnMac('the words are built on the shared sheet frame', (tester) async {
      await _openSettings(tester);
      await _toPhraseWords(tester);

      expectSheetFrame(tester);
    });
    testOnMac('opens on the caution; the Settings path and Cancel both return to the list', (tester) async {
      await _openSettings(tester);

      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expect(_inSheet(find.text('Recovery Phrase')), findsOneWidget);
      expect(_inSheet(find.text('BEFORE YOU LOOK')), findsOneWidget);
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      for (final line in [
        'If you lose this device, your recovery phrase is the only way back',
        'Anyone who gets hold of it has complete control over your funds, permanently',
        'Write it down and keep it somewhere safe. Do not save it digitally',
      ]) {
        expect(_inSheet(find.text(line)), findsOneWidget);
      }

      await _tap(tester, find.byKey(ShellSheetHeader.backKey));

      expect(_inSheet(find.text('WALLET')), findsOneWidget);

      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      await _tap(tester, find.byKey(SettingsSheet.cancelKey));

      expect(_inSheet(find.text('WALLET')), findsOneWidget);
    });

    testOnMac(
      'Continue asks for approval, then shows the words masked, with Show ready, and records nothing seen yet',
      (tester) async {
        final approval = FakeUserApproval();
        final device = await _openSettings(tester, approval: approval);

        await _toPhraseWords(tester);

        expect(approval.reasons, ['Authenticate to see recovery phrase']);
        for (final word in _words) {
          expect(find.text(word), findsNothing);
        }
        expect(
          _inSheet(find.text(RecoveryPhraseGrid.maskedWord)),
          findsNWidgets(24),
          reason: 'one placeholder for every word, so no word\'s length shows',
        );
        expect(tester.widget<ToolbarAction>(find.byKey(SettingsSheet.hideKey)).label, 'Show');
        expect(device.storage.confirmedWallets, isEmpty);
      },
    );

    testOnMac('a declined approval stays on the caution, says approval is needed, and shows no word', (tester) async {
      final approval = FakeUserApproval()..answer = () async => ApprovalResult.declined;
      final device = await _openSettings(tester, approval: approval);

      await _toPhraseWords(tester);

      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      expect(_inSheet(find.text('Authentication required to see recovery phrase')), findsOneWidget);
      expect(find.text('w01'), findsNothing);
      expect(device.storage.confirmedWallets, isEmpty);
    });

    testOnMac('an approval that finds nothing set up says what to set up', (tester) async {
      await _openSettings(tester, approval: FakeUserApproval()..answer = () async => ApprovalResult.notSetUp);

      await _toPhraseWords(tester);

      expect(_inSheet(find.text('Set up a login password for this Mac to use this.')), findsOneWidget);
      expect(find.text('w01'), findsNothing);
    });

    testOnMac('an approval prompt that fails says why', (tester) async {
      await _openSettings(tester, approval: FakeUserApproval()..answer = () async => throw Exception('no prompt'));

      await _toPhraseWords(tester);

      expect(_inSheet(find.text('Couldn’t ask for approval: Exception: no prompt')), findsOneWidget);
      expect(find.text('w01'), findsNothing);
    });

    testOnMac('Show reveals the words read down each column, records them seen, and Hide masks them again unasked', (
      tester,
    ) async {
      final approval = FakeUserApproval();
      final words = ['a', ..._words.skip(1)];
      final device = await _openSettings(tester, approval: approval, mnemonic: words.join(' '));
      await _toPhraseWords(tester);

      await _tap(tester, find.byKey(SettingsSheet.hideKey));

      for (final word in words) {
        expect(_inSheet(find.text(word)), findsOneWidget);
      }
      final first = tester.getCenter(find.text('a'));
      expect(tester.getCenter(find.text('w02')).dx, first.dx);
      expect(tester.getCenter(find.text('w02')).dy, greaterThan(first.dy));
      expect(tester.getCenter(find.text('w07')).dy, first.dy);
      expect(tester.getCenter(find.text('w07')).dx, greaterThan(first.dx));
      expect(device.storage.confirmedWallets, {0});
      expect(tester.widget<ToolbarAction>(find.byKey(SettingsSheet.hideKey)).label, 'Hide');

      await _tap(tester, find.byKey(SettingsSheet.hideKey));

      for (final word in words) {
        expect(find.text(word), findsNothing);
      }
      expect(_inSheet(find.text(RecoveryPhraseGrid.maskedWord)), findsNWidgets(24));
      expect(approval.reasons, hasLength(1));
    });

    testOnMac('Copy copies the phrase kept out of clipboard history, says Copied, and records it seen', (tester) async {
      final clipboard = FakeSensitiveClipboard();
      final device = await _openSettings(tester, clipboard: clipboard);
      await _toPhraseWords(tester);
      expect(device.storage.confirmedWallets, isEmpty);

      await tester.tap(find.byKey(SettingsSheet.copyKey));
      await tester.pump();

      expect(clipboard.copied, [_words.join(' ')]);
      expect(tester.widget<ToolbarAction>(find.byKey(SettingsSheet.copyKey)).label, 'Copied');
      expect(device.storage.confirmedWallets, {0});
      await tester.pumpAndSettle(const Duration(seconds: 2));
    });

    testOnMac('a copy that cannot be kept out of clipboard history says so, and is never made plainly', (tester) async {
      final systemClipboard = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method.startsWith('Clipboard.')) systemClipboard.add(call);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _openSettings(tester, clipboard: FakeSensitiveClipboard()..error = PlatformException(code: 'pasteboard'));
      await _toPhraseWords(tester);

      await _tap(tester, find.byKey(SettingsSheet.copyKey));

      expect(_inSheet(find.text('Couldn’t copy the recovery phrase.')), findsOneWidget);
      expect(tester.widget<ToolbarAction>(find.byKey(SettingsSheet.copyKey)).label, 'Copy');
      expect(systemClipboard, isEmpty);
    });

    testOnMac('a copy that is made after the sheet has closed still records the phrase seen', (tester) async {
      final clipboard = FakeSensitiveClipboard()..held = Completer<void>();
      final device = await _openSettings(tester, clipboard: clipboard);
      await _toPhraseWords(tester);

      await tester.tap(find.byKey(SettingsSheet.copyKey));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
      expect(device.storage.confirmedWallets, isEmpty);

      clipboard.held!.complete();
      await tester.pumpAndSettle();

      expect(clipboard.copied, [_words.join(' ')]);
      expect(device.storage.confirmedWallets, {0});
    });

    testOnMac('a copy that fails after the sheet has closed records nothing, and does not reach the closed sheet', (
      tester,
    ) async {
      final clipboard = FakeSensitiveClipboard()
        ..held = Completer<void>()
        ..error = PlatformException(code: 'pasteboard');
      final device = await _openSettings(tester, clipboard: clipboard);
      await _toPhraseWords(tester);

      await tester.tap(find.byKey(SettingsSheet.copyKey));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      clipboard.held!.complete();
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
      expect(clipboard.copied, isEmpty);
      expect(device.storage.confirmedWallets, isEmpty);
    });

    testOnMac('Done closes the sheet', (tester) async {
      await _openSettings(tester);
      await _toPhraseWords(tester);

      await _tap(tester, find.byKey(SettingsSheet.doneKey));

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('a phrase that cannot be read says so and shows no words', (tester) async {
      await _openSettings(tester, storePhrase: false);

      await _toPhraseWords(tester);

      expect(_inSheet(find.text('This wallet’s recovery phrase could not be read.')), findsOneWidget);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsNothing);
    });
  });

  testOnMac('on the words step, Hide starts on the content\'s left edge', (tester) async {
    await _openSettings(tester);
    await _toPhraseWords(tester);

    final sheet = tester.getRect(find.byType(ShellSheetView));
    final icon = find.descendant(of: find.byKey(SettingsSheet.hideKey), matching: find.byType(Icon));
    expect(tester.getRect(icon).left, moreOrLessEquals(sheet.left + ShellSheetView.padding, epsilon: 0.5));
  });

  testOnMac('the debug preview leaves the real reminder, phrase and clipboard alone', (tester) async {
    final clipboard = FakeSensitiveClipboard();
    final approval = FakeUserApproval();
    final device = await _openSettings(tester, clipboard: clipboard, approval: approval);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));
    final before = Map.of(device.storage.strings);
    final reads = device.storage.mnemonicReads;
    for (final label in ['Nudge Testing', 'Balance exceeds 50 QTC for the first time']) {
      await tester.ensureVisible(_inSheet(find.text(label)));
      await _tap(tester, _inSheet(find.text(label)));
    }
    expect(_inSheet(find.text('No reminder')), findsOneWidget);
    expect(_inSheet(find.byType(BackupReminder)), findsNothing);
    final hundred = _inSheet(find.text('Balance exceeds 100 QTC for the first time'));
    await tester.ensureVisible(hundred);
    await _tap(tester, hundred);
    expect(_inSheet(find.text('Is your recovery phrase backed up?')), findsOneWidget);
    await _tap(tester, _inSheet(find.text('Review…')));
    expect(_inSheet(find.text('Recovery Phrase')), findsOneWidget);
    await _tap(tester, find.byKey(SettingsSheet.continueKey));
    expect(find.textContaining('cameras'), findsOneWidget);
    await _tap(tester, find.byKey(SettingsSheet.copyKey));
    expect(container.read(backupHarnessProvider)?.history.hasPending, isFalse);
    await _tap(tester, find.byKey(SettingsSheet.doneKey));
    expect(_inSheet(find.text('No reminder')), findsOneWidget);
    await _tap(tester, _inSheet(find.text('Balance exceeds 0 QTC for the first time')));
    expect(_inSheet(find.text('Back up your recovery phrase')), findsOneWidget);
    await _tap(tester, _inSheet(find.text('Back Up…')));
    await _tap(tester, find.byKey(SettingsSheet.remindLaterKey));
    expect(_inSheet(find.text('No reminder')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.exists(backupHarnessProvider), isFalse);
    expect(clipboard.copied, isEmpty);
    expect(approval.reasons, isEmpty);
    expect(device.storage.mnemonicReads, reads);
    expect(device.storage.strings, before);
    expect(find.text('Back up your recovery phrase'), findsOneWidget);
  });

  group('from the backup reminder', () {
    Future<FakeWalletDevice> openFromReminder(
      WidgetTester tester, {
      FakeUserApproval? approval,
      bool followUp = false,
    }) async {
      final device = FakeWalletDevice()..store([mainAccount], mnemonic: _words.join(' '));
      if (followUp) {
        device.storage.viewedPhrases.add(0);
        device.balance = oneToken * BigInt.from(101);
      }
      await pumpShell(
        tester,
        overrides: [
          ...device.overrides,
          systemApprovalProvider.overrideWithValue(approval ?? FakeUserApproval()),
          sensitiveClipboardProvider.overrideWithValue(FakeSensitiveClipboard()),
        ],
      );
      await _tap(tester, find.byKey(BackupReminder.backUpKey));
      return device;
    }

    testOnMac('the first reminder offers a snooze and no acknowledgement shortcut', (tester) async {
      final device = await openFromReminder(tester);
      expect(_inSheet(find.text('With great power comes great responsibility')), findsOneWidget);
      expect(_inSheet(find.byKey(SettingsSheet.alreadyBackedUpKey)), findsNothing);
      await _tap(tester, find.byKey(SettingsSheet.remindLaterKey));
      expect(find.byType(BackupReminder), findsNothing);
      expect(device.storage.confirmedWallets, isEmpty);
      await tester.pump(const Duration(hours: 24));
      await tester.pumpAndSettle();
      expect(find.text('Is your recovery phrase backed up?'), findsOneWidget);
      expect(find.text('Review…'), findsOneWidget);
      await _tap(tester, find.byKey(BackupReminder.backUpKey));
      expect(_inSheet(find.byKey(SettingsSheet.alreadyBackedUpKey)), findsOneWidget);
    });

    testOnMac('a funded imported wallet never shows a reminder', (tester) async {
      final device = FakeWalletDevice()
        ..store([mainAccount])
        ..balance = oneToken * BigInt.from(10001);
      device.storage.origins[0] = WalletOrigin.imported;
      await pumpShell(tester, overrides: device.overrides);
      expect(find.byType(BackupReminder), findsNothing);
      expect(device.storage.strings, isNot(contains(SettingsService.backupHistoryKey(0))));
    });

    testOnMac('opened from the Settings list or the account menu, the caution does not offer it', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      expect(find.byKey(SettingsSheet.alreadyBackedUpKey), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));
      await container.read(accountManagerProvider).openRecoveryPhrase(0);
      await tester.pumpAndSettle();
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      expect(find.byKey(SettingsSheet.alreadyBackedUpKey), findsNothing);
    });

    testOnMac('Already Backed Up records the phrase seen and closes Settings and the reminder, asking nothing', (
      tester,
    ) async {
      final approval = FakeUserApproval();
      final device = await openFromReminder(tester, approval: approval, followUp: true);
      expect(_inSheet(find.text('Already Backed Up')), findsOneWidget);
      final reads = device.storage.mnemonicReads;

      await _tap(tester, find.byKey(SettingsSheet.alreadyBackedUpKey));

      expect(device.storage.confirmedWallets, {0});
      expect(approval.reasons, isEmpty);
      expect(device.storage.mnemonicReads, reads, reason: 'the phrase is not read');
      expect(find.byType(ShellSheetView), findsNothing);
      expect(find.byType(BackupReminder), findsNothing);
    });

    testOnMac('the reminder goes once the phrase has been shown', (tester) async {
      final device = await openFromReminder(tester);

      await _tap(tester, find.byKey(SettingsSheet.continueKey));
      await _tap(tester, find.byKey(SettingsSheet.hideKey));
      await _tap(tester, find.byKey(SettingsSheet.doneKey));

      expect(device.storage.confirmedWallets, {0});
      expect(find.byType(ShellSheetView), findsNothing);
      expect(find.byType(BackupReminder), findsNothing);
    });
  });

  group('keys', () {
    testOnMac('Command-[ on a step goes back to the list', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsSheet.recoveryPhraseRowKey), findsOneWidget);
    });

    testOnWindowsAndLinux('Alt-Left on a step goes back to the list', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsSheet.recoveryPhraseRowKey), findsOneWidget);
    });

    testOnMac('Command-[ on the list does nothing, and the sheet stays open', (tester) async {
      await _openSettings(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsOneWidget);
      expect(find.byKey(SettingsSheet.recoveryPhraseRowKey), findsOneWidget);
    });

    testOnMac('Escape on a step closes the whole sheet', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
    });
  });

  group('the wallet password prompt, on Linux', () {
    _testOnLinux('Continue asks for the wallet password in a dialog, saying why, with the field ready to type in', (
      tester,
    ) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);

      final dialog = find.byType(WalletPasswordDialog);
      expect(dialog, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('Wallet Password')), findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('Authenticate to see recovery phrase')), findsOneWidget);
      expect(tester.widget<EditableText>(_passwordField).focusNode.hasFocus, isTrue);
      expect(tester.widget<EditableText>(_passwordField).obscureText, isTrue);
      expect(walletPassword.checked, isEmpty);
      // The sheet is still there underneath, on its caution.
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
    });

    _testOnLinux('the dialog is on the shared dialog frame, Cancel then Confirm on one line at its bottom right', (
      tester,
    ) async {
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck());

      expect(
        find.descendant(of: find.byType(WalletPasswordDialog), matching: find.byType(DialogFrame)),
        findsOneWidget,
      );
      final field = tester.getRect(find.byKey(WalletPasswordDialog.fieldKey));
      final cancel = tester.getRect(find.byKey(WalletPasswordDialog.cancelKey));
      final confirm = tester.getRect(find.byKey(WalletPasswordDialog.confirmKey));
      expect(confirm.right, field.right);
      expect(cancel.top, confirm.top);
      expect(cancel.right, lessThan(confirm.left));
      expect(cancel.top, greaterThan(field.bottom));
    });

    _testOnLinux('in an X11 session the dialog says other apps can see what is typed, in a box above the field', (
      tester,
    ) async {
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck(), x11Session: true);
      const notice =
          'This desktop session uses X11, where any app can see what you type. '
          'Log in with a Wayland session to keep your typing to this app.';

      final dialog = find.byType(WalletPasswordDialog);
      expect(find.descendant(of: dialog, matching: find.text(notice)), findsOneWidget);
      expect(find.ancestor(of: find.text(notice), matching: find.byType(NoticeBox)), findsOneWidget);
      expect(tester.getRect(find.text(notice)).bottom, lessThan(tester.getRect(_passwordField).top));
    });

    _testOnLinux('in a Wayland session the dialog says nothing of the kind', (tester) async {
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck());

      expect(find.descendant(of: find.byType(WalletPasswordDialog), matching: find.byType(NoticeBox)), findsNothing);
    });

    _testOnLinux('the right password closes the dialog and shows the words, masked', (tester) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);

      await _typePassword(tester, 'correct horse');
      await _tap(tester, find.byKey(WalletPasswordDialog.confirmKey));

      expect(walletPassword.checked, ['correct horse']);
      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsOneWidget);
      expect(_inSheet(find.text(RecoveryPhraseGrid.maskedWord)), findsNWidgets(24));
    });

    _testOnLinux('a wrong password keeps the dialog open, says so, and empties the field for another try', (
      tester,
    ) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);

      await _typePassword(tester, 'wrong');
      await _press(tester, find.byKey(WalletPasswordDialog.confirmKey));

      final dialog = find.byType(WalletPasswordDialog);
      expect(dialog, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('That is not the wallet password.')), findsOneWidget);
      expect(tester.widget<EditableText>(_passwordField).controller.text, isEmpty);
      expect(tester.widget<EditableText>(_passwordField).focusNode.hasFocus, isTrue);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsNothing);

      await _typePassword(tester, 'correct horse');
      expect(find.text('That is not the wallet password.'), findsOneWidget, reason: 'stays while retyping');
      await _tap(tester, find.byKey(WalletPasswordDialog.confirmKey));

      expect(walletPassword.checked, ['wrong', 'correct horse']);
      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsOneWidget);
    });

    _testOnLinux('Cancel closes the dialog; the step says approval is needed, and the sheet stays', (tester) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);
      await _typePassword(tester, 'correct horse');

      await _tap(tester, find.byKey(WalletPasswordDialog.cancelKey));

      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(walletPassword.checked, isEmpty);
      expect(_inSheet(find.text('Authentication required to see recovery phrase')), findsOneWidget);
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsNothing);
    });

    _testOnLinux('Escape closes the dialog only, not the sheet under it', (tester) async {
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck());

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(_inSheet(find.text('Authentication required to see recovery phrase')), findsOneWidget);
      expect(_inSheet(find.text('Keep your Recovery Phrase Secret')), findsOneWidget);
    });

    _testOnLinux('a click outside the dialog does not throw away what was typed', (tester) async {
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck());
      await _typePassword(tester, 'correct');

      await tester.tapAt(const Offset(600, 780));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(WalletPasswordDialog), findsOneWidget);
      expect(tester.widget<EditableText>(_passwordField).controller.text, 'correct');
    });

    _testOnLinux('while the password is checked nothing closes the dialog', (tester) async {
      final walletPassword = FakeWalletPasswordCheck()..held = Completer<void>();
      await _toPasswordPrompt(tester, walletPassword);
      await _typePassword(tester, 'correct horse');

      await _press(tester, find.byKey(WalletPasswordDialog.confirmKey));

      final dialog = find.byType(WalletPasswordDialog);
      expect(tester.widget<SheetButton>(find.byKey(WalletPasswordDialog.cancelKey)).isDisabled, isTrue);
      expect(tester.widget<SheetButton>(find.byKey(WalletPasswordDialog.confirmKey)).isLoading, isTrue);
      expect(tester.widget<EditableText>(_passwordField).readOnly, isTrue);

      await _press(tester, find.byKey(WalletPasswordDialog.cancelKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _press(tester, find.byKey(WalletPasswordDialog.confirmKey));
      await tester.tapAt(const Offset(600, 780));
      await tester.pump(const Duration(milliseconds: 300));

      expect(dialog, findsOneWidget);
      expect(walletPassword.checked, ['correct horse'], reason: 'one check, however often Confirm is pressed');

      walletPassword.held!.complete();
      await tester.pumpAndSettle();

      expect(dialog, findsNothing);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsOneWidget);
    });

    _testOnLinux('a check that could not be made closes the dialog, and the step says what failed', (tester) async {
      final walletPassword = FakeWalletPasswordCheck()
        ..error = StateError('The wallet password has not been typed in this run.');
      await _toPasswordPrompt(tester, walletPassword);
      await _typePassword(tester, 'correct horse');

      await _tap(tester, find.byKey(WalletPasswordDialog.confirmKey));

      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(
        _inSheet(
          find.text('Couldn’t ask for approval: Bad state: The wallet password has not been typed in this run.'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(SettingsSheet.phraseGridKey), findsNothing);
    });

    _testOnLinux('an empty password cannot be submitted, by the button or by Enter', (tester) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);

      expect(_confirmEnabled(tester), isFalse);

      await _press(tester, find.byKey(WalletPasswordDialog.confirmKey));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 300));

      expect(walletPassword.checked, isEmpty);
      expect(find.byType(WalletPasswordDialog), findsOneWidget);

      await _typePassword(tester, 'c');

      expect(_confirmEnabled(tester), isTrue);
    });

    _testOnLinux('Enter submits the password', (tester) async {
      final walletPassword = FakeWalletPasswordCheck();
      await _toPasswordPrompt(tester, walletPassword);
      await _typePassword(tester, 'correct horse');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(walletPassword.checked, ['correct horse']);
      expect(find.byKey(SettingsSheet.phraseGridKey), findsOneWidget);
    });

    _testOnLinux('a screen reader finds the password field by name, as a hidden text field', (tester) async {
      final semantics = tester.ensureSemantics();
      await _toPasswordPrompt(tester, FakeWalletPasswordCheck());

      final data = tester.getSemantics(_passwordField).getSemanticsData();
      expect(data.flagsCollection.isTextField, isTrue);
      expect(data.flagsCollection.isObscured, isTrue);
      expect(data.label, 'Wallet password');

      await _typePassword(tester, 'correct horse');

      final typed = tester.getSemantics(_passwordField).getSemanticsData();
      expect(typed.label, 'Wallet password', reason: 'still named once the placeholder is gone');
      expect(typed.value, isNot(contains('correct horse')));
      semantics.dispose();
    });

    _testOnLinux('Reset Wallet asks for the wallet password too, and the right one wipes the wallet', (tester) async {
      final walletPassword = FakeWalletPasswordCheck();
      final device = await _openSettings(tester, walletPassword: walletPassword);
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));
      await _tap(tester, find.text("I've backed up my recovery phrase"));

      await _press(tester, find.byKey(SettingsSheet.resetButtonKey));

      expect(
        find.descendant(of: find.byType(WalletPasswordDialog), matching: find.text('Authenticate to reset wallet')),
        findsOneWidget,
      );
      expect(device.logouts, 0);

      await _typePassword(tester, 'correct horse');
      await _tap(tester, find.byKey(WalletPasswordDialog.confirmKey));

      expect(device.logouts, 1);
      expect(find.byType(WalletPasswordDialog), findsNothing);
      expect(find.byType(ShellSheetView), findsNothing);
      expect(find.byType(WelcomePage), findsOneWidget);
    });
  });

  group('the Wallet Password row', () {
    _testOnLinux('on Linux it sits between Recovery Phrase and Reset Wallet, and says what it changes', (tester) async {
      await _openSettings(tester);

      final row = find.byKey(SettingsSheet.walletPasswordRowKey);
      expect(find.descendant(of: row, matching: find.text('Wallet Password')), findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Change the password that seals the recovery phrase')),
        findsOneWidget,
      );
      final top = tester.getRect(row).top;
      expect(top, greaterThan(tester.getRect(find.byKey(SettingsSheet.recoveryPhraseRowKey)).top));
      expect(top, lessThan(tester.getRect(find.byKey(SettingsSheet.resetRowKey)).top));
    });

    testWidgets('macOS and Windows have none', (tester) async {
      await _openSettings(tester);

      expect(find.byKey(SettingsSheet.walletPasswordRowKey), findsNothing);
      expect(_inSheet(find.text('Wallet Password')), findsNothing);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows}));

    _testOnLinux('it opens the Wallet Password step, named in the header under Settings', (tester) async {
      await _openSettings(tester);

      await _tap(tester, find.byKey(SettingsSheet.walletPasswordRowKey));

      expect(find.byType(WalletPasswordStep), findsOneWidget);
      final header = find.byType(ShellSheetHeader);
      expect(find.descendant(of: header, matching: find.text('Wallet Password')), findsOneWidget);
      expect(find.descendant(of: header, matching: find.text('Settings')), findsOneWidget);
    });
  });

  group('Reset Wallet', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));

      expectSheetFrame(tester);
    });
    testOnMac('shows the caution, and Reset Wallet is unavailable until the backup box is ticked', (tester) async {
      await _openSettings(tester);

      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));

      expect(_inSheet(find.text('CANNOT BE UNDONE')), findsOneWidget);
      expect(_inSheet(find.text('This will erase your wallet')), findsOneWidget);
      for (final line in [
        'All wallet data will be permanently removed from this device',
        'Your funds stay on the blockchain but only your recovery phrase can restore access',
        'Without it, your funds are gone forever',
      ]) {
        expect(_inSheet(find.text(line)), findsOneWidget);
      }
      expect(_resetEnabled(tester), isFalse);

      await _tap(tester, find.text("I've backed up my recovery phrase"));

      expect(_resetEnabled(tester), isTrue);
    });

    testOnMac('Space ticks the backup box once Tab reaches it', (tester) async {
      await _openSettings(tester);
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));

      await _tabTo(tester, find.byKey(SettingsSheet.backupCheckboxKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(_resetEnabled(tester), isTrue);
    });

    testOnMac('once approved it wipes the wallet, closes the sheet and shows Welcome, without the boot intro', (
      tester,
    ) async {
      final approval = FakeUserApproval();
      final device = await _openSettings(tester, approval: approval);
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));
      await _tap(tester, find.text("I've backed up my recovery phrase"));

      await _tap(tester, find.byKey(SettingsSheet.resetButtonKey));

      expect(approval.reasons, ['Authenticate to reset wallet']);
      expect(device.logouts, 1);
      expect(device.storage.accounts, isEmpty);
      expect(find.byType(ShellSheetView), findsNothing);
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.byType(BootIntro), findsNothing);
    });

    testOnMac('a declined approval wipes nothing and says approval is needed', (tester) async {
      final device = await _openSettings(
        tester,
        approval: FakeUserApproval()..answer = () async => ApprovalResult.declined,
      );
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));
      await _tap(tester, find.text("I've backed up my recovery phrase"));

      await _tap(tester, find.byKey(SettingsSheet.resetButtonKey));

      expect(device.logouts, 0);
      expect(_inSheet(find.text('Authentication required to reset wallet')), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
    });

    testOnMac('a wipe that fails says why and stays on the reset step', (tester) async {
      final device = await _openSettings(tester)
        ..logoutError = Exception('keychain locked');
      await _tap(tester, find.byKey(SettingsSheet.resetRowKey));
      await _tap(tester, find.text("I've backed up my recovery phrase"));

      await _tap(tester, find.byKey(SettingsSheet.resetButtonKey));

      expect(device.storage.accounts, isNotEmpty);
      expect(_inSheet(find.text('Failed to reset wallet: Exception: keychain locked')), findsOneWidget);
      expect(_inSheet(find.text('This will erase your wallet')), findsOneWidget);
    });
  });

  group('Recovery Phrase with several wallets', () {
    /// The words of wallet 3 (the second software wallet), `t01` … `t24`.
    final tradingWords = [for (var i = 1; i <= 24; i++) 't${i.toString().padLeft(2, '0')}'];

    /// Main in wallet 0, a Keystone account in wallet 1, Trading alone in wallet 3.
    Future<FakeWalletDevice> openWithWallets(WidgetTester tester, {List<Account> more = const []}) async {
      final device = FakeWalletDevice()..store([mainAccount], mnemonic: _words.join(' '));
      device.storage.accounts.addAll([
        vaultAccount,
        const Account(walletIndex: 3, index: 0, name: 'Trading', accountId: 'qzTrading3'),
        ...more,
      ]);
      device.storage.mnemonics[3] = tradingWords.join(' ');
      await pumpShell(
        tester,
        overrides: [
          ...device.overrides,
          systemApprovalProvider.overrideWithValue(FakeUserApproval()),
          sensitiveClipboardProvider.overrideWithValue(FakeSensitiveClipboard()),
        ],
      );
      ProviderScope.containerOf(
        tester.element(find.byType(DesktopShell)),
      ).read(shellSheetProvider.notifier).open(ShellSheet.settings);
      await tester.pumpAndSettle();
      return device;
    }

    testOnMac('the list of wallets fades its edges', (tester) async {
      await openWithWallets(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expectScrollingFades(tester, find.byType(ShellSheetView));
    });

    testOnMac('the list of wallets is built on the shared sheet frame', (tester) async {
      await openWithWallets(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expectSheetFrame(tester);
    });

    testOnMac('the row says how many wallets there are, and opens a list of them, Keystone wallets left out', (
      tester,
    ) async {
      await openWithWallets(tester);

      expect(_inSheet(find.text('View the 24 words of each of your 2 wallets')), findsOneWidget);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));

      expect(_inSheet(find.text('CHOOSE A WALLET')), findsOneWidget);
      expect(find.byKey(SettingsSheet.phraseWalletKey(0)), findsOneWidget);
      expect(find.byKey(SettingsSheet.phraseWalletKey(3)), findsOneWidget);
      expect(find.byKey(SettingsSheet.phraseWalletKey(1)), findsNothing);
      expect(
        find.descendant(of: find.byKey(SettingsSheet.phraseWalletKey(3)), matching: find.text('Wallet 2')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(SettingsSheet.phraseWalletKey(3)),
          matching: find.text('Trading, Encrypted Account'),
        ),
        findsOneWidget,
      );
    });

    testOnMac('a wallet\'s row opens its caution, then its own words, and only it is recorded seen', (tester) async {
      final device = await openWithWallets(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      await _tap(tester, find.byKey(SettingsSheet.phraseWalletKey(3)));
      await _tap(tester, find.byKey(SettingsSheet.continueKey));
      await _tap(tester, find.byKey(SettingsSheet.hideKey));

      expect(_inSheet(find.text('t01')), findsOneWidget);
      expect(_inSheet(find.text('w01')), findsNothing);
      expect(device.storage.confirmedWallets, {3});
    });

    testOnMac('from a wallet\'s caution, back goes to the list of wallets', (tester) async {
      await openWithWallets(tester);
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      await _tap(tester, find.byKey(SettingsSheet.phraseWalletKey(3)));
      await _tap(tester, find.byKey(SettingsSheet.cancelKey));

      expect(find.byKey(SettingsSheet.phraseWalletKey(3)), findsOneWidget);
    });

    testOnMac('many wallets in the smallest window scroll inside the sheet, under a header that stays', (tester) async {
      await openWithWallets(
        tester,
        more: [
          for (var i = 4; i < 12; i++) Account(walletIndex: i, index: 0, name: 'Spare $i', accountId: 'qzSpare$i'),
        ],
      );
      tester.view.physicalSize = const Size(960, 640);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
      final header = tester.getTopLeft(find.byType(ShellSheetHeader));

      await tester.scrollUntilVisible(
        find.byKey(SettingsSheet.phraseWalletKey(11)),
        100,
        scrollable: find.descendant(of: find.byType(SettingsSheet), matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();

      expect(tester.getRect(find.byKey(SettingsSheet.phraseWalletKey(11))).bottom, lessThanOrEqualTo(640));
      expect(tester.getTopLeft(find.byType(ShellSheetHeader)), header);
    });
  });
}
