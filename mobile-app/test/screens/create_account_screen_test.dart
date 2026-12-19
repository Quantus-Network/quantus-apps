import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/components/name_field.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/create_account_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/providers/account_providers.dart';

import '../extensions.dart';

void main() {
  const first = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'qzFirst');
  const encrypted = Account(
    walletIndex: 0,
    index: AppConstants.encryptedAccountIndex,
    name: 'Encrypted Account',
    accountId: 'qzEncrypted',
    accountType: AccountType.encrypted,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'selected_app_locale': 'en'});
    await SettingsService().initialize();
  });

  testWidgets('the name offered skips no number: the Encrypted Account takes none', (tester) async {
    final settings = SettingsService();
    await settings.saveAccounts([first, encrypted]);
    await settings.setActiveAccount(const RegularAccount(first));
    await tester.pumpApp(
      Consumer(
        builder: (context, ref, _) {
          // The screen reads these once when it opens.
          ref.watch(accountsProvider);
          ref.watch(activeAccountProvider);
          return TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreateAccountScreen())),
            child: const Text('open'),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.widget<NameField>(find.byType(NameField)).controller.text, 'Account 2');
  });
}
