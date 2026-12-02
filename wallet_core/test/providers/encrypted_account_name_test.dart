import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/models/app_locale.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/remote_config_service.dart';

import '../fakes.dart';

const _main = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'id_main');
const _encrypted = Account(
  walletIndex: 0,
  index: AppConstants.encryptedAccountIndex,
  name: 'Encrypted Account',
  accountId: 'id_encrypted',
  accountType: AccountType.encrypted,
);

/// The remote config with the Encrypted account feature off.
class _EncryptedAccountsOff extends RemoteConfigService {
  @override
  RemoteConfigModel readLocalConfig() => const RemoteConfigModel(
    enableTestButtons: false,
    enableKeystoneHardwareWallet: true,
    enableHighSecurity: false,
    enableRemoteNotifications: true,
    enableEncryptedAccount: false,
    enableMultisig: true,
    enableOneClickNearWarning: true,
    geoNearAllowed: true,
  );

  @override
  Future<RemoteConfigModel?> readRemoteConfig() async => null;

  @override
  Future<void> cacheConfig(Object json) async {}
}

void main() {
  final settings = SettingsService();

  /// A device whose Encrypted account was saved in English, with
  /// [languageCode] chosen and [active] the active account.
  Future<void> storeAccounts({required String languageCode, Account active = _main}) async {
    SharedPreferences.setMockInitialValues({'selected_app_locale': languageCode});
    settings.resetForTest();
    await settings.initialize();
    await settings.saveAccounts([_main, _encrypted]);
    await settings.setActiveAccount(RegularAccount(active));
  }

  Future<String> storedName(String accountId) async =>
      (await settings.getAccounts()).singleWhere((a) => a.accountId == accountId).name;

  testWidgets('with Indonesian chosen, an Encrypted account saved as "Encrypted Account" is renamed', (tester) async {
    await storeAccounts(languageCode: 'id');
    final ref = await pumpRef(tester, overrides: []);

    final renamed = await renameEncryptedAccounts(ref);

    expect(renamed, isTrue);
    expect(await storedName(_encrypted.accountId), 'Akun Terenkripsi');
    expect(await storedName(_main.accountId), 'Account 1');
  });

  testWidgets('the Encrypted account is renamed even with the Encrypted account feature off', (tester) async {
    await storeAccounts(languageCode: 'id');
    final ref = await pumpRef(
      tester,
      overrides: [remoteConfigProvider.overrideWith((ref) => RemoteConfigNotifier(_EncryptedAccountsOff()))],
    );
    expect(ref.read(remoteConfigProvider).enableEncryptedAccount, isFalse);

    expect(await renameEncryptedAccounts(ref), isTrue);
    expect(await storedName(_encrypted.accountId), 'Akun Terenkripsi');
  });

  testWidgets('choosing a language renames the Encrypted account in the account list and as the active account', (
    tester,
  ) async {
    await storeAccounts(languageCode: 'en', active: _encrypted);
    final ref = await pumpRef(tester, overrides: []);
    ref.read(accountsProvider);
    ref.read(activeAccountProvider);
    await tester.pump();
    expect(ref.read(activeAccountProvider).value!.account.name, 'Encrypted Account');

    await selectAppLocale(ref, AppLocale.id);
    ref.read(accountsProvider);
    ref.read(activeAccountProvider);
    await tester.pump();

    expect(ref.read(selectedAppLocaleProvider), AppLocale.id);
    expect(await storedName(_encrypted.accountId), 'Akun Terenkripsi');
    expect(
      ref.read(accountsProvider).value!.singleWhere((a) => a.accountId == _encrypted.accountId).name,
      'Akun Terenkripsi',
    );
    expect(ref.read(activeAccountProvider).value!.account.name, 'Akun Terenkripsi');
  });
}
