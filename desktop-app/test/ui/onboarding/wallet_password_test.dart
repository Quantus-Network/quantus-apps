import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/app_exit.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/choose_password_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/import_wallet_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/welcome_page.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_desktop_wallet/ui/shell/wallet_password_locked_page.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import '../../fakes.dart';

const _twelveWords = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

const _root = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'qzRoot');
const _encrypted = Account(
  walletIndex: 0,
  index: AppConstants.encryptedAccountIndex,
  name: 'Encrypted Account',
  accountId: 'qzEncrypted0',
  accountType: AccountType.encrypted,
);

const _x11Notice =
    'This desktop session uses X11, where any app can see what you type. '
    'Log in with a Wayland session to keep your typing to this app.';
const _suggestion = 'Use at least 8 characters.';
const _mismatch = 'The two passwords are not the same.';
const _wrong = 'That is not the wallet password.';
const _unlockBody = 'Type the wallet password to open your recovery phrase.';
const _lostNotice = 'Unable to read your recovery phrase from this device.';

Finder _button(String label) => find.widgetWithText(QuantusButton, label);

bool _isEnabled(WidgetTester tester, String label) => !tester.widget<QuantusButton>(_button(label)).isDisabled;

Finder _inSidebar(String text) => find.descendant(of: find.byType(Sidebar), matching: find.text(text));

String _fieldText(WidgetTester tester, Key key) => tester
    .widget<EditableText>(find.descendant(of: find.byKey(key), matching: find.byType(EditableText)))
    .controller
    .text;

Future<void> _type(WidgetTester tester, Key key, String text) async {
  await tester.enterText(find.descendant(of: find.byKey(key), matching: find.byType(EditableText)), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Types [password] into both fields of the password page.
Future<void> _choose(WidgetTester tester, String password, {String? repeat}) async {
  await _type(tester, ChoosePasswordPage.passwordKey, password);
  await _type(tester, ChoosePasswordPage.repeatKey, repeat ?? password);
}

void main() {
  group('Create New Wallet, on Linux', () {
    Future<FakeWalletDevice> toPasswordPage(WidgetTester tester, {bool x11Session = false}) async {
      final device = FakeWalletDevice()..useWalletPassword();
      await pumpShell(tester, overrides: device.overrides, x11Session: x11Session);
      await _tap(tester, _button('Create New Wallet'));
      return device;
    }

    testOnLinux('opens the wallet password page, as the design has it; no wallet is made yet', (tester) async {
      final device = await toPasswordPage(tester);

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(find.text('WALLET PASSWORD'), findsOneWidget);
      expect(find.text('Seal your recovery phrase.'), findsOneWidget);
      expect(
        find.text(
          'On Linux other apps can read what the wallet keeps in the keyring. '
          'This password seals the recovery phrase, so only you can open it.',
        ),
        findsOneWidget,
      );
      expect(find.text('ASKED ONCE EACH TIME THE WALLET OPENS, AND FOR EVERY SEND'), findsOneWidget);
      expect(find.text('IT CANNOT BE RECOVERED'), findsOneWidget);
      expect(find.text('FORGOT IT? REMOVE THE WALLET, THEN IMPORT ITS RECOVERY PHRASE'), findsOneWidget);
      expect(find.text('PASSWORD'), findsOneWidget);
      expect(find.text('TYPE IT AGAIN'), findsOneWidget);
      expect(_button('Create Wallet'), findsOneWidget);
      expect(device.storage.accounts, isEmpty);
      expect(device.storage.mnemonics, isEmpty);

      // The words on the left, the fields and the button on the right.
      final field = tester.getRect(find.byKey(ChoosePasswordPage.passwordKey));
      expect(tester.getRect(find.text('Seal your recovery phrase.')).right, lessThan(field.left));
      expect(tester.getRect(_button('Create Wallet')).right, moreOrLessEquals(field.right));
    });

    testOnLinux('the fields hide what is typed, and the first takes the typing', (tester) async {
      await toPasswordPage(tester);

      for (final key in [ChoosePasswordPage.passwordKey, ChoosePasswordPage.repeatKey]) {
        expect(
          tester
              .widget<EditableText>(find.descendant(of: find.byKey(key), matching: find.byType(EditableText)))
              .obscureText,
          isTrue,
        );
      }
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: find.byKey(ChoosePasswordPage.passwordKey), matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
    });

    testOnLinux('Create Wallet is unavailable while a field is empty or the two differ; the mismatch line shows '
        'only once the second field holds something different', (tester) async {
      await toPasswordPage(tester);

      expect(_isEnabled(tester, 'Create Wallet'), isFalse);
      expect(find.text(_mismatch), findsNothing);

      await _type(tester, ChoosePasswordPage.passwordKey, 'correct horse');
      expect(_isEnabled(tester, 'Create Wallet'), isFalse);
      expect(find.text(_mismatch), findsNothing, reason: 'nothing typed again yet');

      await _type(tester, ChoosePasswordPage.repeatKey, 'correct');
      expect(_isEnabled(tester, 'Create Wallet'), isFalse);
      expect(find.text(_mismatch), findsOneWidget);

      await _type(tester, ChoosePasswordPage.repeatKey, 'correct horse');
      expect(_isEnabled(tester, 'Create Wallet'), isTrue);
      expect(find.text(_mismatch), findsNothing);
    });

    testOnLinux('matching passwords: Create Wallet seals the new phrase with the password, then opens '
        'the wallet', (tester) async {
      final device = await toPasswordPage(tester);
      await _choose(tester, 'correct horse');

      await _tap(tester, _button('Create Wallet'));

      expect(_inSidebar('Account 1'), findsOneWidget);

      expect(device.storage.mnemonics[0], startsWith('qwp1:'));
      expect(await device.storage.getMnemonic(0), 'created wallet recovery phrase');
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(device.storage.accounts.map((a) => a.accountId), contains('qz(created)'));
    });

    testOnLinux('Enter in the second field creates the wallet once the two match', (tester) async {
      final device = await toPasswordPage(tester);
      await _choose(tester, 'correct horse');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(_inSidebar('Account 1'), findsOneWidget);
      expect(device.storage.mnemonics[0], startsWith('qwp1:'));
    });

    testOnLinux('a wallet that cannot be saved says why on the password page, which stays', (tester) async {
      final device = await toPasswordPage(tester);
      device.storage.mnemonicWriteError = Exception('the keyring is locked');
      await _choose(tester, 'correct horse');

      await _tap(tester, _button('Create Wallet'));

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(find.text('Error saving wallet: Exception: the keyring is locked'), findsOneWidget);
      expect(_isEnabled(tester, 'Create Wallet'), isTrue);
      expect(device.storage.mnemonics, isEmpty);
    });

    testOnLinux('Back returns to Welcome, and the passwords typed are gone', (tester) async {
      final device = await toPasswordPage(tester);
      await _choose(tester, 'correct horse');

      await _tap(tester, find.byTooltip('Back'));

      expect(find.byType(WelcomePage), findsOneWidget);
      await expectLater(device.walletPassword.verify('correct horse'), throwsStateError);

      await _tap(tester, _button('Create New Wallet'));
      expect(_fieldText(tester, ChoosePasswordPage.passwordKey), isEmpty);
      expect(_fieldText(tester, ChoosePasswordPage.repeatKey), isEmpty);
    });

    testOnLinux('the page suggests at least 8 characters, and still takes a password of one', (tester) async {
      final device = await toPasswordPage(tester);

      expect(find.text(_suggestion), findsOneWidget);

      await _choose(tester, 'x');
      await _tap(tester, _button('Create Wallet'));

      expect(_inSidebar('Account 1'), findsOneWidget);

      expect(await device.walletPassword.verify('x'), isTrue);
    });

    testOnLinux('in an X11 session the page says other apps can see what is typed, above the fields', (tester) async {
      await toPasswordPage(tester, x11Session: true);

      expect(find.text(_x11Notice), findsOneWidget);
      expect(
        tester.getRect(find.text(_x11Notice)).bottom,
        lessThan(tester.getRect(find.byKey(ChoosePasswordPage.passwordKey)).top),
      );
    });

    testOnLinux('in a Wayland session it says nothing of the kind', (tester) async {
      await toPasswordPage(tester);

      expect(find.text(_x11Notice), findsNothing);
    });
  });

  testWidgets('macOS and Windows make the wallet at once, with no password page', (tester) async {
    final device = FakeWalletDevice();
    await pumpShell(tester, overrides: device.overrides);

    await _tap(tester, _button('Create New Wallet'));

    expect(_inSidebar('Account 1'), findsOneWidget);

    expect(find.byType(ChoosePasswordPage), findsNothing);
    expect(device.storage.mnemonics[0], 'created wallet recovery phrase');
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows}));

  group('Import Wallet, on Linux', () {
    Future<FakeWalletDevice> toImport(WidgetTester tester) async {
      final device = FakeWalletDevice()..useWalletPassword();
      await pumpShell(tester, overrides: device.overrides);
      await _tap(tester, _button('Import Wallet'));
      return device;
    }

    Future<void> typePhrase(WidgetTester tester, String phrase) async {
      await tester.enterText(find.byType(EditableText), phrase);
      await tester.pump();
    }

    testOnLinux('the phrase page goes on with Continue, not Import Wallet', (tester) async {
      await toImport(tester);

      expect(_button('Continue'), findsOneWidget);
      expect(_button('Import Wallet'), findsNothing);
      expect(_isEnabled(tester, 'Continue'), isFalse);
    });

    testOnLinux('a phrase of the wrong length stays on the phrase page, which says why', (tester) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords.substring(0, _twelveWords.lastIndexOf(' ')));

      await _tap(tester, _button('Continue'));

      expect(find.byType(ImportWalletPage), findsOneWidget);
      expect(find.byType(ChoosePasswordPage), findsNothing);
      expect(find.text('Recovery phrase must be 12 or 24 words'), findsOneWidget);
      expect(device.storage.mnemonics, isEmpty);
    });

    testOnLinux('a phrase that makes no keys stays on the phrase page, which says why', (tester) async {
      final device = await toImport(tester);
      device.keyError = FakeHdLatticeError();
      await typePhrase(tester, _twelveWords);

      await _tap(tester, _button('Continue'));

      expect(find.byType(ImportWalletPage), findsOneWidget);
      expect(find.byType(ChoosePasswordPage), findsNothing);
      expect(find.text('This recovery phrase is not valid. Check the words and their order.'), findsOneWidget);
      expect(device.storage.mnemonics, isEmpty);
    });

    testOnLinux('a 12-word phrase goes on to the password page, whose Import Wallet imports it sealed with '
        'the password', (tester) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords);

      await _tap(tester, _button('Continue'));

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(_button('Import Wallet'), findsOneWidget);
      expect(_button('Create Wallet'), findsNothing);
      expect(device.storage.mnemonics, isEmpty, reason: 'nothing is saved before the password');

      await _choose(tester, 'correct horse');
      await _tap(tester, _button('Import Wallet'));

      expect(device.storage.mnemonics[0], startsWith('qwp1:'));
      expect(await device.storage.getMnemonic(0), _twelveWords);
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(_inSidebar('Account 1'), findsOneWidget);
    });

    testOnLinux('Back on the password page returns to the phrase, as it was typed', (tester) async {
      await toImport(tester);
      await typePhrase(tester, _twelveWords);
      await _tap(tester, _button('Continue'));

      await _tap(tester, find.byTooltip('Back'));

      expect(find.byType(ImportWalletPage), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, _twelveWords);
    });

    testOnLinux('an import that fails once the password is chosen says why on the password page', (tester) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords);
      await _tap(tester, _button('Continue'));
      device.storage.mnemonicWriteError = Exception('the keyring is locked');

      await _choose(tester, 'correct horse');
      await _tap(tester, _button('Import Wallet'));

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(find.text('Exception: the keyring is locked'), findsOneWidget);
      expect(_isEnabled(tester, 'Import Wallet'), isTrue);
    });

    /// Imports [_twelveWords] with [password], failing after the wallet is
    /// saved: the last step of the import throws.
    Future<FakeWalletDevice> failAfterSaving(WidgetTester tester, String password) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords);
      await _tap(tester, _button('Continue'));
      device.storage.mainnetMigrationError = Exception('the settings are read-only');
      await _choose(tester, password);
      await _tap(tester, _button('Import Wallet'));
      return device;
    }

    testOnLinux('an import that fails after the wallet is saved says why, keeps the password, and offers no way '
        'back', (tester) async {
      final device = await failAfterSaving(tester, 'correct horse');

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(find.text('Exception: the settings are read-only'), findsOneWidget);
      expect(device.storage.accounts.map((a) => a.walletIndex).toSet(), {0}, reason: 'the wallet is saved');

      await _tap(tester, find.byTooltip('Back'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ChoosePasswordPage), findsOneWidget, reason: 'Back would forget the key of a saved wallet');
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(await device.storage.getMnemonic(0), _twelveWords);
    });

    testOnLinux('after an import fails with the wallet saved, Import Wallet with the same password opens that '
        'wallet, under the same key, and saves no other', (tester) async {
      final device = await failAfterSaving(tester, 'correct horse');
      final sealed = device.storage.mnemonics[0];
      device.storage.mainnetMigrationError = null;

      await _tap(tester, _button('Import Wallet'));

      expect(_inSidebar('Account 1'), findsOneWidget);
      expect(device.storage.mnemonics.keys, [0]);
      expect(device.storage.mnemonics[0], sealed, reason: 'the saved phrase is not sealed again');
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(await device.storage.getMnemonic(0), _twelveWords);
    });

    testOnLinux('after an import fails with the wallet saved, another password is refused and the key kept', (
      tester,
    ) async {
      final device = await failAfterSaving(tester, 'correct horse');
      device.storage.mainnetMigrationError = null;

      await _choose(tester, 'battery staple');
      await _tap(tester, _button('Import Wallet'));

      expect(find.byType(ChoosePasswordPage), findsOneWidget);
      expect(find.text(_wrong), findsOneWidget);
      expect(await device.walletPassword.verify('correct horse'), isTrue);
      expect(await device.storage.getMnemonic(0), _twelveWords);
    });

    testOnLinux('an import that fails before saving lets another password be chosen on the retry', (tester) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords);
      await _tap(tester, _button('Continue'));
      device.storage.mnemonicWriteError = Exception('the keyring is locked');
      await _choose(tester, 'correct horse');
      await _tap(tester, _button('Import Wallet'));
      device.storage.mnemonicWriteError = null;

      await _choose(tester, 'battery staple');
      await _tap(tester, _button('Import Wallet'));

      expect(_inSidebar('Account 1'), findsOneWidget);
      expect(await device.walletPassword.verify('battery staple'), isTrue);
      expect(await device.storage.getMnemonic(0), _twelveWords);
    });

    testOnLinux('after an import fails before saving, Back returns to the phrase', (tester) async {
      final device = await toImport(tester);
      await typePhrase(tester, _twelveWords);
      await _tap(tester, _button('Continue'));
      device.storage.mnemonicWriteError = Exception('the keyring is locked');
      await _choose(tester, 'correct horse');
      await _tap(tester, _button('Import Wallet'));

      await _tap(tester, find.byTooltip('Back'));

      expect(find.byType(ImportWalletPage), findsOneWidget);
    });
  });

  group('a wallet whose recovery phrase the wallet password keeps sealed, on Linux', () {
    Future<FakeWalletDevice> pumpLocked(
      WidgetTester tester, {
      List<Object>? exits,
      RecordingTelemetry? telemetry,
      bool x11Session = false,
      List<Account> accounts = const [_root, _encrypted],
    }) async {
      final device = FakeWalletDevice()..store(accounts, mnemonic: _twelveWords);
      await device.lockWithPassword('correct horse');
      await pumpShell(
        tester,
        overrides: [
          ...device.overrides,
          if (exits != null) forceAppExitProvider.overrideWithValue(() => exits.add('exit')),
        ],
        telemetry: telemetry,
        x11Session: x11Session,
      );
      return device;
    }

    Finder field() => find.byKey(WalletPasswordLockedPage.fieldKey);

    testOnLinux('starts locked: the page asks for the wallet password, with Quit, Unlock and the Forgot link', (
      tester,
    ) async {
      final telemetry = RecordingTelemetry();
      final device = await pumpLocked(tester, telemetry: telemetry);

      expect(find.byType(WalletPasswordLockedPage), findsOneWidget);
      expect(find.text('WALLET LOCKED'), findsOneWidget);
      expect(find.text('Unlock your wallet.'), findsOneWidget);
      expect(find.text(_unlockBody), findsOneWidget);
      expect(field(), findsOneWidget);
      expect(_button('Quit'), findsOneWidget);
      expect(_button('Unlock'), findsOneWidget);
      expect(find.text('Forgot the password?'), findsOneWidget);
      expect(find.byType(Sidebar), findsNothing);
      expect(find.text(_lostNotice), findsNothing);
      expect(telemetry.eventNames, isNot(contains('user_lost_mnemonic')));
      expect(telemetry.errors, isEmpty);
      expect(device.logouts, 0);

      // The field, then Quit beside Unlock, then the link.
      expect(tester.getRect(field()).bottom, lessThan(tester.getRect(_button('Unlock')).top));
      expect(tester.getRect(_button('Quit')).right, lessThan(tester.getRect(_button('Unlock')).left));
      expect(tester.getRect(_button('Unlock')).bottom, lessThan(tester.getRect(find.text('Forgot the password?')).top));
    });

    testOnLinux('the field hides what is typed and takes the typing; Unlock waits for something typed', (tester) async {
      await pumpLocked(tester);
      final editable = find.descendant(of: field(), matching: find.byType(EditableText));

      expect(tester.widget<EditableText>(editable).obscureText, isTrue);
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      expect(_isEnabled(tester, 'Unlock'), isFalse);

      await _type(tester, WalletPasswordLockedPage.fieldKey, 'x');
      expect(_isEnabled(tester, 'Unlock'), isTrue);
    });

    testOnLinux('a wrong password says so, empties the field for another try, and stays locked', (tester) async {
      final device = await pumpLocked(tester);

      await _type(tester, WalletPasswordLockedPage.fieldKey, 'wrong horse');
      await _tap(tester, _button('Unlock'));

      expect(find.text(_wrong), findsOneWidget);
      expect(_fieldText(tester, WalletPasswordLockedPage.fieldKey), isEmpty);
      expect(
        tester
            .widget<EditableText>(find.descendant(of: field(), matching: find.byType(EditableText)))
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.byType(WalletPasswordLockedPage), findsOneWidget);
      expect(find.byType(Sidebar), findsNothing);
      expect(device.logouts, 0);
    });

    testOnLinux('the right password opens the wallet, and sets it up as a start does', (tester) async {
      // Without its Encrypted account, which opening the wallet adds.
      await pumpLocked(tester, accounts: const [_root]);

      await _type(tester, WalletPasswordLockedPage.fieldKey, 'wrong horse');
      await _tap(tester, _button('Unlock'));
      await _type(tester, WalletPasswordLockedPage.fieldKey, 'correct horse');
      await _tap(tester, _button('Unlock'));

      expect(find.byType(WalletPasswordLockedPage), findsNothing);
      expect(_inSidebar('Account 1'), findsOneWidget);
      expect(_inSidebar('Encrypted Account'), findsOneWidget);
    });

    testOnLinux('Enter in the field unlocks', (tester) async {
      await pumpLocked(tester);

      await _type(tester, WalletPasswordLockedPage.fieldKey, 'correct horse');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(_inSidebar('Account 1'), findsOneWidget);
    });

    testOnLinux('Quit quits the app and wipes nothing', (tester) async {
      final exits = <Object>[];
      final device = await pumpLocked(tester, exits: exits);

      await _tap(tester, _button('Quit'));

      expect(exits, ['exit']);
      expect(device.logouts, 0);
    });

    testOnLinux('Forgot the password? asks to remove the wallet; Cancel keeps it, locked', (tester) async {
      final device = await pumpLocked(tester);

      await _tap(tester, find.text('Forgot the password?'));

      expect(find.text('Remove This Wallet?'), findsOneWidget);
      final frame = tester.widget<DialogFrame>(
        find.ancestor(of: find.text('Remove This Wallet?'), matching: find.byType(DialogFrame)),
      );
      expect(frame.buttons.map((button) => ((button as SheetButton).label, button.kind)), [
        ('Cancel', SheetButtonKind.secondary),
        ('Remove Wallet', SheetButtonKind.destructive),
      ]);
      expect(
        find.text(
          'The wallet password cannot be recovered. Remove the wallet from this computer, then import it again '
          'with its recovery phrase and choose a new password. Without the recovery phrase, its funds are lost.',
        ),
        findsOneWidget,
      );

      await _tap(tester, _button('Cancel'));

      expect(find.text('Remove This Wallet?'), findsNothing);
      expect(find.byType(WalletPasswordLockedPage), findsOneWidget);
      expect(device.logouts, 0);
    });

    testOnLinux('Forgot, then Remove Wallet, wipes the wallet and shows Welcome', (tester) async {
      final device = await pumpLocked(tester);

      await _tap(tester, find.text('Forgot the password?'));
      await _tap(tester, _button('Remove Wallet'));

      expect(device.logouts, 1);
      expect(find.byType(WelcomePage), findsOneWidget);
      await expectLater(device.walletPassword.verify('correct horse'), throwsStateError);
    });

    testOnLinux('in an X11 session the page says other apps can see what is typed, above the field', (tester) async {
      await pumpLocked(tester, x11Session: true);

      expect(find.text(_x11Notice), findsOneWidget);
      expect(tester.getRect(find.text(_x11Notice)).bottom, lessThan(tester.getRect(field()).top));
    });

    testOnLinux('in a Wayland session it says nothing of the kind', (tester) async {
      await pumpLocked(tester);

      expect(find.text(_x11Notice), findsNothing);
    });
  });
}
