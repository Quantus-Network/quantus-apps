import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';

/// Checks that the open sheet is built on the shared frame: its header with
/// one hairline under it, and, where it has buttons, a footer holding them
/// under one hairline; with no buttons, no hairline at its foot.
void expectSheetFrame(WidgetTester tester) {
  Finder inSheet(Finder finder) => find.descendant(of: find.byType(ShellSheetView), matching: finder);

  expect(inSheet(find.byType(ShellSheetHeader)), findsOneWidget, reason: 'the sheet has no header, or more than one');
  expect(
    inSheet(find.byKey(SheetScaffold.headerRuleKey)),
    findsOneWidget,
    reason: 'the sheet\'s header has no hairline under it, or more than one',
  );
  final hasButtons = inSheet(find.byType(SheetButton)).evaluate().isNotEmpty;
  if (!hasButtons) {
    expect(
      inSheet(find.byKey(SheetScaffold.footerRuleKey)),
      findsNothing,
      reason: 'a sheet with no buttons has a footer',
    );
    return;
  }
  expect(
    inSheet(find.byKey(SheetScaffold.footerRuleKey)),
    findsOneWidget,
    reason: 'the sheet has buttons but no footer hairline, or more than one',
  );
  expect(
    find.descendant(of: inSheet(find.byType(SheetFooter)), matching: find.byType(SheetButton)),
    findsWidgets,
    reason: 'the sheet\'s footer holds none of its buttons',
  );
}
