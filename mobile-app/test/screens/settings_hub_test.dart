import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonance_network_wallet/v2/screens/settings/scanner_debug_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_tappable_row.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_debug_screen.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/ui/components/backup_debug_panel.dart';

import '../extensions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('the Settings hub lists Wallet, Preferences, Add account, Help and About, then the debug rows, '
      'with no Mining Rewards', (tester) async {
    // Tall enough that the hub's list builds every row.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpApp(const SettingsScreenV2(), overrides: [l10nProvider.overrideWithValue(l10n)]);
    await tester.pump();

    final titles = tester.widgetList<SettingsTappableRow>(find.byType(SettingsTappableRow)).map((r) => r.title);

    expect(titles, [
      l10n.settingsWalletTitle,
      l10n.settingsPreferencesTitle,
      l10n.settingsAccountTypeTitle,
      l10n.settingsHelpTitle,
      l10n.settingsAboutTitle,
      BackupDebugPanel.title,
      SwapDebugScreen.title,
      ScannerDebugScreen.title,
    ]);
  });
}
