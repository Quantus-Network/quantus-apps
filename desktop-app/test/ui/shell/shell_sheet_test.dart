import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/ui/accounts/account_info_sheet.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/panel_widths.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';

import '../../fakes.dart';

Finder _toolbarButton(String label) =>
    find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, label));

Future<void> _pumpWallet(WidgetTester tester, {bool reduceMotion = true}) => pumpShell(
  tester,
  reduceMotion: reduceMotion,
  overrides: shellOverrides(
    accounts: const [mainAccount],
    settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
    balances: oneTokenEach,
  ),
);

/// Where the top bar ends, which sheets hang from.
double _paneTop(WidgetTester tester) => tester.getRect(find.byKey(DesktopShell.topBarKey)).bottom;

/// The middle of the panels beside the sidebar, or of all the panels with it
/// hidden: what a sheet is centred on.
double _panelsCentre(WidgetTester tester) {
  final sidebar = find.byType(Sidebar);
  final left = sidebar.evaluate().isEmpty
      ? Panel.paneInsets.left
      : tester.getRect(sidebar).right + sidebarEdge + Panel.paneInsets.left;
  return (left + 1200 - Panel.paneInsets.right) / 2;
}

Rect _sheet(WidgetTester tester) => tester.getRect(find.byType(ShellSheetView));

Future<void> _openSend(WidgetTester tester) async {
  await tester.tap(_toolbarButton('Send'));
  await tester.pumpAndSettle();
}

void main() {
  testOnMac('an open Get Info sheet stays on the account it opened on, its header too', (tester) async {
    await pumpShell(
      tester,
      overrides: shellOverrides(
        accounts: const [mainAccount, savingsAccount],
        settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balances: oneTokenEach,
      ),
    );
    // Get Info, ⌘I.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.byType(AccountInfoSheet), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));
    await container.read(activeAccountProvider.notifier).setActiveAccount(const RegularAccount(savingsAccount));
    await tester.pumpAndSettle();

    Finder inSheet(Finder finder) => find.descendant(of: find.byType(ShellSheetView), matching: finder);
    expect(find.descendant(of: find.byType(ShellSheetHeader), matching: find.text('Main')), findsOneWidget);
    expect(inSheet(find.text('Savings')), findsNothing);
    expect(inSheet(find.text('qzMain')), findsOneWidget);
  });

  testOnMac(
    'a sheet\'s header names its account at the right, before the close cross: the badge, the name 8 after it',
    (tester) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount, savingsAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balances: oneTokenEach,
        ),
      );
      await _openSend(tester);

      Finder inHeader(Finder finder) => find.descendant(of: find.byType(ShellSheetHeader), matching: finder);
      final title = tester.getRect(inHeader(find.text('Send')));
      final badge = tester.getRect(inHeader(find.byType(AccountBadge)));
      final name = tester.getRect(inHeader(find.text('Main')));
      final close = tester.getRect(inHeader(find.byTooltip('Close')));
      expect(badge.size, const Size.square(24));
      expect(badge.left, greaterThan(title.right + 14));
      expect(name.left, badge.right + 8);
      expect(close.left, greaterThan(name.right));
      expect(name.center.dy, moreOrLessEquals(badge.center.dy, epsilon: 1));
      expect(inHeader(find.byType(AccountLabel)), findsOneWidget);
    },
  );

  testOnMac('a sheet keeps 34 at its sides and 28 at its top and foot', (tester) async {
    await _pumpWallet(tester);
    await _openSend(tester);

    final sheet = _sheet(tester);
    final header = tester.getRect(find.byType(ShellSheetHeader));
    final footer = tester.getRect(find.byType(SheetFooter));
    expect(header.left - sheet.left, 34);
    expect(sheet.right - header.right, 34);
    expect(header.top - sheet.top, 28);
    expect(sheet.bottom - footer.bottom, 28);
  });

  testOnMac('a sheet has small corners and the stronger border', (tester) async {
    await _pumpWallet(tester);
    await _openSend(tester);

    final material = tester.widget<Material>(
      find.descendant(of: find.byType(ShellSheetView), matching: find.byType(Material)).first,
    );
    final shape = material.shape! as RoundedRectangleBorder;
    const colors = AppColorsV3.dark();
    const radius = AppRadiusV3.standard();
    expect(shape.borderRadius, BorderRadius.vertical(bottom: Radius.circular(radius.sm)));
    expect(shape.side.color, colors.borderEmphasis);
  });

  testOnMac('a sheet hangs from the bottom of the top bar, centred on the panels beside the sidebar', (tester) async {
    await _pumpWallet(tester);

    await _openSend(tester);

    expect(_sheet(tester).top, _paneTop(tester));
    expect(_sheet(tester).center.dx, moreOrLessEquals(_panelsCentre(tester)));
  });

  testOnMac('with the sidebar hidden, a sheet is centred on all the panels', (tester) async {
    await _pumpWallet(tester);
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell))).read(sidebarVisibleProvider.notifier).toggle();
    await tester.pumpAndSettle();

    await _openSend(tester);

    expect(_sheet(tester).top, _paneTop(tester));
    expect(_sheet(tester).center.dx, moreOrLessEquals(600));
  });

  testOnMac('a sheet follows the sidebar\'s width', (tester) async {
    await _pumpWallet(tester);
    ProviderScope.containerOf(
      tester.element(find.byType(DesktopShell)),
    ).read(sidebarWidthProvider.notifier).resizeTo(320);
    await tester.pumpAndSettle();

    await _openSend(tester);

    expect(tester.getRect(find.byType(Sidebar)).width, 320);
    expect(_sheet(tester).center.dx, moreOrLessEquals(_panelsCentre(tester)));
  });

  testOnWindowsAndLinux(
    'a sheet hangs from the bottom of the top bar, below the in-window menu bar, centred on the panels',
    (tester) async {
      await _pumpWallet(tester);

      await _openSend(tester);

      expect(_sheet(tester).top, _paneTop(tester));
      expect(_sheet(tester).center.dx, moreOrLessEquals(_panelsCentre(tester)));
    },
  );

  testOnWindowsAndLinux('with the sidebar hidden, a sheet hangs from the top bar, centred on all the panels', (
    tester,
  ) async {
    await _pumpWallet(tester);
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell))).read(sidebarVisibleProvider.notifier).toggle();
    await tester.pumpAndSettle();

    await _openSend(tester);

    expect(_sheet(tester).top, _paneTop(tester));
    expect(_sheet(tester).center.dx, moreOrLessEquals(600));
  });

  testOnMac('a click outside a sheet closes it', (tester) async {
    await _pumpWallet(tester);
    await _openSend(tester);

    await tester.tapAt(const Offset(100, 700));
    await tester.pumpAndSettle();

    expect(find.byType(ShellSheetView), findsNothing);
  });

  testOnMac('a sheet slides down from under the header', (tester) async {
    await _pumpWallet(tester, reduceMotion: false);

    await tester.tap(_toolbarButton('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(_sheet(tester).top, lessThan(_paneTop(tester)));

    await tester.pumpAndSettle();

    expect(_sheet(tester).top, _paneTop(tester));
  });

  testOnMac('with reduced motion a sheet is in place on its first frame', (tester) async {
    await _pumpWallet(tester);

    await tester.tap(_toolbarButton('Send'));
    await tester.pump();

    expect(_sheet(tester).top, _paneTop(tester));
  });

  for (final (sheet, kind) in [(ShellSheet.send, 'a sheet that names the account')]) {
    testOnMac('the close button sits at the right edge of $kind', (tester) async {
      await _pumpWallet(tester);

      ProviderScope.containerOf(
        tester.element(find.byType(DesktopShell)),
      ).read(shellSheetProvider.notifier).open(sheet);
      await tester.pumpAndSettle();

      final close = tester.getRect(find.descendant(of: find.byType(ShellSheetView), matching: find.byTooltip('Close')));
      expect(_sheet(tester).right - close.right, lessThan(32));
    });
  }
}
