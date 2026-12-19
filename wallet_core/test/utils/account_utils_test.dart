import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/utils/account_utils.dart';

Account _account(String name, {int walletIndex = 0, AccountType type = AccountType.local}) =>
    Account(walletIndex: walletIndex, index: 0, name: name, accountId: 'qz$walletIndex$name', accountType: type);

Account _encrypted({int walletIndex = 0}) =>
    _account('Encrypted Account', walletIndex: walletIndex, type: AccountType.encrypted);

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  group('firstFreeName', () {
    String name(int number) => 'Name $number';

    test('is the first name when none is taken', () {
      expect(firstFreeName({}, name), 'Name 1');
    });

    test('skips the taken names', () {
      expect(firstFreeName({'Name 1', 'Name 2', 'Name 4'}, name), 'Name 3');
    });

    test('every language numbers its default names, so a free one is always found', () {
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = lookupAppLocalizations(locale);
        expect(l10n.createAccountDefaultName(1), isNot(l10n.createAccountDefaultName(2)), reason: '$locale');
        expect(l10n.multisigCreateDefaultName(1), isNot(l10n.multisigCreateDefaultName(2)), reason: '$locale');
      }
    });

    test('starts at the number asked for', () {
      expect(firstFreeName({'Name 1', 'Name 3'}, name, from: 2), 'Name 2');
      expect(firstFreeName({'Name 2'}, name, from: 2), 'Name 3');
    });
  });

  group('nextDefaultAccountName', () {
    test('the first account is "Account 1"', () {
      expect(nextDefaultAccountName(l10n, []), 'Account 1');
    });

    test('the Encrypted Account takes no number: the second transparent account is "Account 2"', () {
      expect(nextDefaultAccountName(l10n, [_account('Account 1'), _encrypted()]), 'Account 2');
    });

    test('the first account of a second wallet follows the transparent accounts of the first', () {
      final accounts = [_account('Account 1'), _account('Account 2'), _encrypted()];
      expect(nextDefaultAccountName(l10n, accounts), 'Account 3');
    });

    test('an account found after a re-import gets the name it had when it was created', () {
      final created = [_account('Account 1'), _encrypted()];
      final reimported = [_account('Account 1')];
      expect(nextDefaultAccountName(l10n, created), 'Account 2');
      expect(nextDefaultAccountName(l10n, reimported), 'Account 2');
    });

    test('does not depend on the order of the accounts', () {
      final accounts = [_encrypted(walletIndex: 1), _account('Account 2', walletIndex: 1), _account('Account 1')];
      expect(nextDefaultAccountName(l10n, accounts), 'Account 3');
      expect(nextDefaultAccountName(l10n, accounts.reversed), 'Account 3');
    });

    test('cold wallet accounts take no number', () {
      final accounts = [_account('Account 1'), _account('Cold Wallet', walletIndex: 1, type: AccountType.keystone)];
      expect(nextDefaultAccountName(l10n, accounts), 'Account 2');
    });

    test('skips a name an account was given by hand', () {
      expect(nextDefaultAccountName(l10n, [_account('Account 2')]), 'Account 3');
      expect(nextDefaultAccountName(l10n, [_account('Savings'), _account('Account 2')]), 'Account 3');
    });

    test('skips a name any kind of account has', () {
      final accounts = [_account('Account 1'), _account('Account 2', walletIndex: 1, type: AccountType.keystone)];
      expect(nextDefaultAccountName(l10n, accounts), 'Account 3');
    });

    test('never repeats a name after an account was removed', () {
      expect(nextDefaultAccountName(l10n, [_account('Account 1'), _account('Account 3')]), 'Account 4');
      expect(nextDefaultAccountName(l10n, [_account('Account 2'), _account('Account 3')]), 'Account 4');
    });

    test('is in the chosen language and still counts accounts named in another', () {
      final indonesian = lookupAppLocalizations(const Locale('id'));
      expect(nextDefaultAccountName(indonesian, [_account('Account 1'), _account('Account 2')]), 'Akun 3');
    });
  });
}
