import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/providers/encrypted_account_renames_provider.dart';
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

  Future<void> openPicker(WidgetTester tester) async {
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
  }

  Future<String> storedName(String accountId) async =>
      (await SettingsService().getAccounts()).singleWhere((a) => a.accountId == accountId).name;

  testWidgets('choosing Bahasa Indonesia renames the Encrypted account, and closes the picker', (tester) async {
    await openPicker(tester);

    await tester.tap(find.text('Bahasa Indonesia'));
    await tester.pumpAndSettle();

    expect(find.byType(LanguagePickerScreenV2), findsNothing);
    expect(SettingsService().getSelectedAppLocale(), 'id');
    expect(await storedName(encrypted.accountId), 'Akun Terenkripsi');
    expect(await storedName(root.accountId), 'Account 1');
  });

  testWidgets('the rename waits until the rename before it has finished, then the picker closes', (tester) async {
    await openPicker(tester);
    final renames = ProviderScope.containerOf(
      tester.element(find.byType(LanguagePickerScreenV2)),
    ).read(encryptedAccountRenamesProvider);
    final earlier = Completer<bool>();
    unawaited(renames.run(() => earlier.future));

    await tester.tap(find.text('Bahasa Indonesia'));
    await tester.pump();
    await tester.pump();

    expect(SettingsService().getSelectedAppLocale(), 'id');
    expect(await storedName(encrypted.accountId), 'Encrypted Account');
    expect(find.byType(LanguagePickerScreenV2), findsOneWidget);

    earlier.complete(false);
    await tester.pumpAndSettle();

    expect(await storedName(encrypted.accountId), 'Akun Terenkripsi');
    expect(find.byType(LanguagePickerScreenV2), findsNothing);
  });
}
