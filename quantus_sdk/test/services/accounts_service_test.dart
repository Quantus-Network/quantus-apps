import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Preferences that count the writes they are asked for.
class _CountingStore extends InMemorySharedPreferencesStore {
  _CountingStore() : super.empty();

  int writes = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes++;
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('renameEncryptedAccounts', () {
    const main = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'id_main');
    const encrypted = Account(
      walletIndex: 0,
      index: AppConstants.encryptedAccountIndex,
      name: 'Encrypted Account',
      accountId: 'id_encrypted',
      accountType: AccountType.encrypted,
    );
    const second = Account(walletIndex: 1, index: 0, name: 'Account 2', accountId: 'id_second');
    const secondEncrypted = Account(
      walletIndex: 1,
      index: AppConstants.encryptedAccountIndex,
      name: 'Encrypted Account',
      accountId: 'id_second_encrypted',
      accountType: AccountType.encrypted,
    );
    const keystone = Account(
      walletIndex: 2,
      index: 0,
      name: 'Keystone',
      accountId: 'id_keystone',
      accountType: AccountType.keystone,
    );
    const external = Account(
      walletIndex: 3,
      index: 0,
      name: 'Watched',
      accountId: 'id_external',
      accountType: AccountType.external,
    );
    final multisig = MultisigAccount(
      name: 'Msig',
      accountId: 'id_multisig',
      signers: [main.accountId],
      threshold: 1,
      nonce: BigInt.zero,
      myMemberAccountId: main.accountId,
    );

    late _CountingStore store;
    late SettingsService settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = _CountingStore();
      SharedPreferencesStorePlatform.instance = store;
      SettingsService().resetForTest();
      settings = SettingsService();
      await settings.initialize();
      await settings.saveAccounts([main, encrypted, second, secondEncrypted, keystone, external]);
      await settings.addMultisigAccount(multisig);
      await settings.setActiveAccount(const RegularAccount(main));
    });

    test('names every Encrypted account, in every wallet, and no other account', () async {
      final changed = await AccountsService().renameEncryptedAccounts(name: 'Akun Terenkripsi');

      expect(changed, isTrue);
      expect(
        {for (final a in await settings.getAccounts()) a.accountId: a.name},
        {
          'id_main': 'Account 1',
          'id_encrypted': 'Akun Terenkripsi',
          'id_second': 'Account 2',
          'id_second_encrypted': 'Akun Terenkripsi',
          'id_keystone': 'Keystone',
          'id_external': 'Watched',
        },
      );
      expect((await settings.getMultisigAccounts()).single.name, 'Msig');
    });

    test('writes nothing when every Encrypted account already has the name', () async {
      final writesBefore = store.writes;

      final changed = await AccountsService().renameEncryptedAccounts(name: 'Encrypted Account');

      expect(changed, isFalse);
      expect(store.writes, writesBefore);
    });

    test('an active Encrypted account is saved active under its new name', () async {
      await settings.setActiveAccount(const RegularAccount(secondEncrypted));

      await AccountsService().renameEncryptedAccounts(name: 'Akun Terenkripsi');

      final active = (await settings.getActiveAccount())!;
      expect(active.account.accountId, secondEncrypted.accountId);
      expect(active.account.name, 'Akun Terenkripsi');
    });
  });
}
