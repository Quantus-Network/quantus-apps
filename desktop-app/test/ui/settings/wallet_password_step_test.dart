import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/services/login_password.dart';
import 'package:quantus_desktop_wallet/services/wallet_password_seal.dart';
import 'package:quantus_desktop_wallet/ui/approval/login_password_dialog.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_caution.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/settings/wallet_password_step.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../fakes.dart';

const _phrase = 'abandon ability able about above absent absorb abstract absurd abuse access accident';

const _x11Notice =
    'This desktop session uses X11, where any app can see what you type. '
    'Log in with a Wayland session to keep your typing to this app.';
const _suggestion = 'Use at least 8 characters.';
const _mismatch = 'The two passwords are not the same.';
const _wrong = 'That is not the wallet password.';
const _changed = 'Wallet password changed.';

Finder _inSheet(Finder matching) => find.descendant(of: find.byType(ShellSheetView), matching: matching);

Finder _field(Key key) => find.descendant(of: find.byKey(key), matching: find.byType(EditableText));

String _fieldText(WidgetTester tester, Key key) => tester.widget<EditableText>(_field(key)).controller.text;

bool _fieldEnabled(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.descendant(of: find.byKey(key), matching: find.byType(TextField))).enabled ?? true;

SheetButton _button(WidgetTester tester, Key key) => tester.widget<SheetButton>(find.byKey(key));

bool _canChange(WidgetTester tester) => !_button(tester, WalletPasswordStep.changeKey).isDisabled;

Future<void> _type(WidgetTester tester, Key key, String text) async {
  await tester.enterText(_field(key), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Presses [finder] where what follows keeps a spinner turning, which never
/// settles: an approval that is waiting for the wallet password.
Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Fills the step: [current], then [next] twice (or [repeat] the second time).
Future<void> _fill(
  WidgetTester tester, {
  String current = 'correct horse',
  String next = 'battery staple',
  String? repeat,
}) async {
  await _type(tester, WalletPasswordStep.currentKey, current);
  await _type(tester, WalletPasswordStep.newKey, next);
  await _type(tester, WalletPasswordStep.repeatKey, repeat ?? next);
}

/// A Linux wallet whose phrase is sealed with "correct horse", typed at this
/// start, with the app's own approval asking for the wallet password; opens
/// Settings › Wallet Password.
Future<FakeWalletDevice> _openStep(WidgetTester tester, {bool x11Session = false}) async {
  final device = FakeWalletDevice()..store([mainAccount], mnemonic: _phrase);
  await device.lockWithPassword('correct horse');
  await expectLater(device.walletPassword.open(device.storage.mnemonics[0]!), throwsA(isA<WalletPasswordNeeded>()));
  expect(await device.walletPassword.unlock('correct horse'), isTrue);
  await pumpShell(
    tester,
    loginPassword: WalletPasswordLogin(device.walletPassword),
    x11Session: x11Session,
    overrides: device.overrides,
  );
  ProviderScope.containerOf(
    tester.element(find.byType(DesktopShell)),
  ).read(shellSheetProvider.notifier).open(ShellSheet.settings);
  await tester.pumpAndSettle();
  await _tap(tester, find.byKey(SettingsSheet.walletPasswordRowKey));
  return device;
}

/// Whether the phrase stored for wallet 0 opens with [password] at the next
/// start.
Future<bool> _opensAtNextStart(FakeWalletDevice device, String password) async {
  final stored = device.storage.mnemonics[0]!;
  final launch = WalletPasswordSeal(derive: fakeWalletKey);
  await expectLater(launch.open(stored), throwsA(isA<WalletPasswordNeeded>()));
  if (!await launch.unlock(password)) return false;
  return await launch.open(stored) == _phrase;
}

void main() {
  testOnLinux('the step asks for the current password, the new one with a suggestion, and the new one again; '
      'the current one is ready to type in', (tester) async {
    await _openStep(tester);

    expect(_inSheet(find.text('CURRENT PASSWORD')), findsOneWidget);
    expect(_inSheet(find.text('NEW PASSWORD')), findsOneWidget);
    expect(_inSheet(find.text('TYPE IT AGAIN')), findsOneWidget);
    expect(_inSheet(find.text(_suggestion)), findsOneWidget);
    expect(
      tester.getRect(find.text(_suggestion)).top,
      greaterThan(tester.getRect(find.byKey(WalletPasswordStep.newKey)).bottom),
    );
    for (final key in [WalletPasswordStep.currentKey, WalletPasswordStep.newKey, WalletPasswordStep.repeatKey]) {
      expect(tester.widget<EditableText>(_field(key)).obscureText, isTrue);
    }
    expect(tester.widget<EditableText>(_field(WalletPasswordStep.currentKey)).focusNode.hasFocus, isTrue);
    expect(_button(tester, WalletPasswordStep.cancelKey).label, 'Cancel');
    expect(_button(tester, WalletPasswordStep.changeKey).label, 'Change Password');
  });

  testOnLinux('Change Password is ready only with a current password and the new one typed the same twice; '
      'a difference is said under the second', (tester) async {
    await _openStep(tester);
    expect(_canChange(tester), isFalse);

    await _type(tester, WalletPasswordStep.newKey, 'battery staple');
    await _type(tester, WalletPasswordStep.repeatKey, 'battery staple');
    expect(_canChange(tester), isFalse, reason: 'no current password');

    await _type(tester, WalletPasswordStep.currentKey, 'correct horse');
    expect(_canChange(tester), isTrue);
    expect(find.text(_mismatch), findsNothing);

    await _type(tester, WalletPasswordStep.repeatKey, 'battery stapl');
    expect(_canChange(tester), isFalse);
    expect(find.text(_mismatch), findsOneWidget);

    await _type(tester, WalletPasswordStep.newKey, '');
    await _type(tester, WalletPasswordStep.repeatKey, '');
    expect(_canChange(tester), isFalse, reason: 'an empty new password');
    expect(find.text(_mismatch), findsNothing);
  });

  testOnLinux('Enter moves from field to field, and in the last one changes the password', (tester) async {
    final device = await _openStep(tester);

    await _type(tester, WalletPasswordStep.currentKey, 'correct horse');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<EditableText>(_field(WalletPasswordStep.newKey)).focusNode.hasFocus, isTrue);

    await _type(tester, WalletPasswordStep.newKey, 'battery staple');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<EditableText>(_field(WalletPasswordStep.repeatKey)).focusNode.hasFocus, isTrue);

    await _type(tester, WalletPasswordStep.repeatKey, 'battery staple');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text(_changed), findsOneWidget);
    expect(await device.walletPassword.verify('battery staple'), isTrue);
  });

  testOnLinux('the right current password changes it: back to the list, which says so under the Wallet group; '
      'the phrase opens with the new password at the next start, and approvals take the new one', (tester) async {
    final device = await _openStep(tester);
    await _fill(tester);

    await _tap(tester, find.byKey(WalletPasswordStep.changeKey));

    expect(find.byType(WalletPasswordStep), findsNothing);
    expect(find.byKey(SettingsSheet.resetRowKey), findsOneWidget);
    expect(_inSheet(find.text(_changed)), findsOneWidget);
    final line = tester.getRect(find.text(_changed));
    expect(line.top, greaterThan(tester.getRect(find.byKey(SettingsSheet.resetRowKey)).bottom));
    expect(line.bottom, lessThan(tester.getRect(find.text('Language')).top));
    expect(await _opensAtNextStart(device, 'battery staple'), isTrue);
    expect(await _opensAtNextStart(device, 'correct horse'), isFalse);

    await _tap(tester, find.byKey(SettingsSheet.recoveryPhraseRowKey));
    await _press(tester, find.byKey(SettingsSheet.continueKey));
    await _type(tester, LoginPasswordDialog.fieldKey, 'correct horse');
    await _press(tester, find.byKey(LoginPasswordDialog.confirmKey));
    expect(find.text(_wrong), findsOneWidget, reason: 'the old password no longer approves');

    await _type(tester, LoginPasswordDialog.fieldKey, 'battery staple');
    await _tap(tester, find.byKey(LoginPasswordDialog.confirmKey));
    expect(find.byKey(SettingsSheet.phraseGridKey), findsOneWidget);
  });

  testOnLinux('a wrong current password changes nothing: that field is emptied and says so, the new password '
      'stays typed', (tester) async {
    final device = await _openStep(tester);
    final stored = device.storage.mnemonics[0];
    await _fill(tester, current: 'wrong horse');

    await _tap(tester, find.byKey(WalletPasswordStep.changeKey));

    expect(find.byType(WalletPasswordStep), findsOneWidget);
    expect(find.text(_wrong), findsOneWidget);
    expect(
      tester.getRect(find.text(_wrong)).top,
      greaterThan(tester.getRect(find.byKey(WalletPasswordStep.currentKey)).bottom),
    );
    expect(
      tester.getRect(find.text(_wrong)).bottom,
      lessThan(tester.getRect(find.byKey(WalletPasswordStep.newKey)).top),
    );
    expect(_fieldText(tester, WalletPasswordStep.currentKey), isEmpty);
    expect(tester.widget<EditableText>(_field(WalletPasswordStep.currentKey)).focusNode.hasFocus, isTrue);
    expect(_fieldText(tester, WalletPasswordStep.newKey), 'battery staple');
    expect(_fieldText(tester, WalletPasswordStep.repeatKey), 'battery staple');
    expect(device.storage.mnemonics[0], stored);
    expect(await device.walletPassword.verify('correct horse'), isTrue);

    await _type(tester, WalletPasswordStep.currentKey, 'c');
    expect(find.text(_wrong), findsNothing, reason: 'typing again clears it');
  });

  testOnLinux('while it changes, a spinner turns, the fields are off, and Cancel, Escape, the close cross and '
      'the path back to Settings do nothing', (tester) async {
    final device = await _openStep(tester);
    final gate = Completer<void>();
    device.storage.resealGate = gate.future;
    await _fill(tester);

    await tester.tap(find.byKey(WalletPasswordStep.changeKey));
    await tester.pump();

    expect(_button(tester, WalletPasswordStep.changeKey).isLoading, isTrue);
    for (final key in [WalletPasswordStep.currentKey, WalletPasswordStep.newKey, WalletPasswordStep.repeatKey]) {
      expect(_fieldEnabled(tester, key), isFalse);
    }

    await tester.tap(find.byKey(WalletPasswordStep.cancelKey));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.tap(find.byKey(ShellSheetHeader.closeGlyphKey), warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.byKey(ShellSheetHeader.backKey));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(WalletPasswordStep), findsOneWidget);
    expect(find.byType(ShellSheetView), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text(_changed), findsOneWidget);
  });

  testOnLinux(
    'a re-seal that fails says why in the footer, left of the buttons; the current password still works, and it can be '
    'tried again',
    (tester) async {
      final device = await _openStep(tester);
      device.storage.resealError = StateError('the keyring is locked');
      await _fill(tester);

      await _tap(tester, find.byKey(WalletPasswordStep.changeKey));

      expect(find.byType(WalletPasswordStep), findsOneWidget);
      final error = find.text(
        'The password was not changed: Bad state: the keyring is locked. The current one still works.',
      );
      expect(error, findsOneWidget);
      expect(find.descendant(of: find.byType(SettingsStepFooter), matching: error), findsOneWidget);
      expect(tester.getRect(error).right, lessThan(tester.getRect(find.byKey(WalletPasswordStep.cancelKey)).left));
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(await _opensAtNextStart(device, 'correct horse'), isTrue);

      device.storage.resealError = null;
      await _tap(tester, find.byKey(WalletPasswordStep.changeKey));
      expect(find.text(_changed), findsOneWidget);
    },
  );

  testOnLinux('when putting the phrases back failed too, it says they may be split between the two passwords', (
    tester,
  ) async {
    final device = await _openStep(tester);
    final split = RecoveryPhrasesSplit(StateError('write refused'), StateError('keyring locked'));
    device.storage.resealError = split;
    await _fill(tester);

    await _tap(tester, find.byKey(WalletPasswordStep.changeKey));

    expect(
      find.text(
        'The password was not changed, and putting the recovery phrases back failed too: $split. '
        'Some recovery phrases may now open only with the new password, the others with the current one.',
      ),
      findsOneWidget,
    );
    expect(await device.walletPassword.verify('correct horse'), isTrue);
  });

  testOnLinux('in an X11 session the step says other apps can see what is typed, above the fields', (tester) async {
    await _openStep(tester, x11Session: true);

    expect(find.text(_x11Notice), findsOneWidget);
    expect(
      tester.getRect(find.text(_x11Notice)).bottom,
      lessThan(tester.getRect(find.byKey(WalletPasswordStep.currentKey)).top),
    );
  });

  testOnLinux('Cancel goes back to the list and changes nothing', (tester) async {
    final device = await _openStep(tester);
    final stored = device.storage.mnemonics[0];
    await _fill(tester);

    await _tap(tester, find.byKey(WalletPasswordStep.cancelKey));

    expect(find.byType(WalletPasswordStep), findsNothing);
    expect(find.byKey(SettingsSheet.walletPasswordRowKey), findsOneWidget);
    expect(find.text(_changed), findsNothing);
    expect(device.storage.mnemonics[0], stored);
    expect(await device.walletPassword.verify('correct horse'), isTrue);
  });
}
