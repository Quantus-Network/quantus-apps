import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_tappable_row.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_debug_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/swap/swap_support.dart';

import '../extensions.dart';
import '../fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final l10n = lookupAppLocalizations(const Locale('en'));
  const account = Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'qzMainAccount');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (flow, swapOut) in [('in', false), ('out', true)]) {
    for (final row in ['Refunded', 'Failed', 'Incomplete deposit', 'Support form']) {
      testWidgets('swap $flow: "$row" leads to the support form, marked as a test', (tester) async {
        tester.view.physicalSize = const Size(800, 4000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final opened = recordOpenedUrls();
        final senoti = FakeSenoti();
        await tester.pumpApp(
          const SwapDebugScreen(),
          overrides: [
            settingsServiceProvider.overrideWithValue(
              FakeSettingsService(activeAccount: const RegularAccount(account)),
            ),
            l10nProvider.overrideWithValue(l10n),
          ],
          walletCore: testWalletCoreOverrides(senoti: senoti.client),
        );
        await settle(tester);

        final rows = find.widgetWithText(SettingsTappableRow, row);
        expect(rows, findsNWidgets(2));
        await tester.tap(swapOut ? rows.last : rows.first);
        await settle(tester);
        if (row != 'Support form') {
          await tester.tap(find.text(l10n.swapSupportButton));
          await settle(tester);
        }
        await tester.tap(find.text(l10n.swapSupportContinue));
        await settle(tester);

        final description = Uri.parse(opened.single).queryParameters['description']!;
        expect(description, startsWith(swapSupportTestNotice));
        expect(description, contains(swapOut ? '- From: 250 QTC' : '- From: 25 USDC'));
        expect(senoti.requests, isEmpty);
      });
    }
  }
}
