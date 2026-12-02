import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/settings/language_picker_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../extensions.dart';

void main() {
  const root = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'qzRoot');
  const encrypted = Account(
    walletIndex: 0,
    index: AppConstants.encryptedAccountIndex,
    name: 'Encrypted Account',
    accountId: 'qzEncrypted',
    accountType: AccountType.encrypted,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'selected_app_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsService();
    await settings.initialize();
    await settings.saveAccounts([root, encrypted]);
    await settings.setActiveAccount(const RegularAccount(root));
  });

  testWidgets('choosing Bahasa Indonesia renames the Encrypted account, and closes the picker', (tester) async {
    await tester.pumpApp(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LanguagePickerScreenV2())),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bahasa Indonesia'));
    await tester.pumpAndSettle();

    expect(find.byType(LanguagePickerScreenV2), findsNothing);
    expect(SettingsService().getSelectedAppLocale(), 'id');
    final stored = await SettingsService().getAccounts();
    expect(stored.singleWhere((a) => a.accountId == encrypted.accountId).name, 'Akun Terenkripsi');
    expect(stored.singleWhere((a) => a.accountId == root.accountId).name, 'Account 1');
  });
}
