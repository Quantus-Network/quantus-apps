import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/checkphrase_info.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:wallet_core/l10n/app_localizations.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

/// The info button beside the sheet's CHECKPHRASE label.
Finder sendCheckphraseInfo() =>
    find.descendant(of: find.byType(ShellSheetView), matching: find.byType(CheckphraseInfoButton));

/// Presses the info button beside the sheet's CHECKPHRASE label and expects
/// the explainer it opens to hold [phrase] in Send's wording, none of
/// Receive's.
Future<void> expectSendCheckphraseInfo(WidgetTester tester, String phrase) async {
  expect(sendCheckphraseInfo(), findsOne);
  await tester.tap(sendCheckphraseInfo());
  await tester.pumpAndSettle();

  Finder inDialog(Finder matching) => find.descendant(of: find.byType(CheckphraseInfoDialog), matching: matching);
  expect(inDialog(find.text(phrase)), findsOne);
  expect(inDialog(find.text(_l10n.desktopSendCheckphraseInfoBody)), findsOne);
  expect(inDialog(find.text(_l10n.desktopSendCheckphraseInfoAdvice)), findsOne);
  expect(inDialog(find.text(_l10n.desktopCheckphraseInfoBody)), findsNothing);
  expect(inDialog(find.text(_l10n.desktopCheckphraseInfoAdvice)), findsNothing);
}
