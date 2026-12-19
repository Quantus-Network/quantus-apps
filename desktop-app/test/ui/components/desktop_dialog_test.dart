import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_dialog.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';

const _openKey = Key('open');

/// The answers [showDesktopDialog] gave, in order.
typedef _Answers = List<bool>;

Future<_Answers> _open(
  WidgetTester tester, {
  String title = 'Title',
  String body = 'What it is about.',
  String actionLabel = 'Do It',
  String? cancelLabel = 'Cancel',
  bool isDestructive = false,
  bool barrierDismissible = false,
}) async {
  final answers = <bool>[];
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: _openKey,
              onPressed: () async => answers.add(
                await showDesktopDialog(
                  context,
                  title: title,
                  body: body,
                  actionLabel: actionLabel,
                  cancelLabel: cancelLabel,
                  isDestructive: isDestructive,
                  barrierDismissible: barrierDismissible,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(_openKey));
  await tester.pumpAndSettle();
  return answers;
}

SheetButton _button(WidgetTester tester, String label) =>
    tester.widget<SheetButton>(find.widgetWithText(SheetButton, label));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows its title and body on a DialogFrame 400 wide', (tester) async {
    await _open(tester);

    final frame = find.byType(DialogFrame);
    expect(frame, findsOneWidget);
    expect(tester.getSize(frame).width, 400);
    expect(find.descendant(of: frame, matching: find.text('Title')), findsOneWidget);
    expect(find.descendant(of: frame, matching: find.text('What it is about.')), findsOneWidget);
  });

  testWidgets('Cancel, then the action, at the bottom right, the action last on the content\'s right edge', (
    tester,
  ) async {
    await _open(tester);

    expect(_button(tester, 'Cancel').kind, SheetButtonKind.secondary);
    expect(_button(tester, 'Do It').kind, SheetButtonKind.primary);
    final body = tester.getRect(find.text('What it is about.'));
    final cancel = tester.getRect(find.widgetWithText(SheetButton, 'Cancel'));
    final action = tester.getRect(find.widgetWithText(SheetButton, 'Do It'));
    expect(cancel.top, greaterThan(body.bottom));
    expect(cancel.right, lessThan(action.left));
    expect(cancel.top, action.top);
    final frame = tester.getRect(find.byType(DialogFrame));
    expect(action.right, frame.right - DialogFrame.padding);
  });

  testWidgets('a destructive action is a destructive button', (tester) async {
    await _open(tester, isDestructive: true);

    expect(_button(tester, 'Do It').kind, SheetButtonKind.destructive);
    expect(_button(tester, 'Cancel').kind, SheetButtonKind.secondary);
  });

  testWidgets('a notice, with nothing to cancel, has one button, a secondary one', (tester) async {
    await _open(tester, cancelLabel: null);

    expect(find.byType(SheetButton), findsOneWidget);
    expect(_button(tester, 'Do It').kind, SheetButtonKind.secondary);
  });

  testWidgets('the action answers true, and closes it', (tester) async {
    final answers = await _open(tester);

    await _tap(tester, find.widgetWithText(SheetButton, 'Do It'));

    expect(answers, [true]);
    expect(find.byType(DialogFrame), findsNothing);
  });

  testWidgets('Cancel answers false, and closes it', (tester) async {
    final answers = await _open(tester);

    await _tap(tester, find.widgetWithText(SheetButton, 'Cancel'));

    expect(answers, [false]);
    expect(find.byType(DialogFrame), findsNothing);
  });

  testWidgets('unless dismissible, Escape and a click outside leave it open, unanswered', (tester) async {
    final answers = await _open(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.byType(DialogFrame), findsOneWidget);
    expect(answers, isEmpty);
  });

  testWidgets('when dismissible, Escape closes it and answers false', (tester) async {
    final answers = await _open(tester, barrierDismissible: true);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(DialogFrame), findsNothing);
    expect(answers, [false]);
  });

  testWidgets('when dismissible, a click outside closes it and answers false', (tester) async {
    final answers = await _open(tester, barrierDismissible: true);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.byType(DialogFrame), findsNothing);
    expect(answers, [false]);
  });

  testWidgets('taller than the smallest window with large text, it scrolls: its text and both buttons stay reachable', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(960, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2.25;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final l10n = lookupAppLocalizations(const Locale('en'));

    final answers = await _open(
      tester,
      title: l10n.desktopWalletPasswordRemoveTitle,
      body: l10n.desktopWalletPasswordRemoveBody,
      actionLabel: l10n.walletInitErrorRemoveWallet,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );

    // The case is real: the dialog is taller than the window.
    expect(tester.getSize(find.byType(DialogFrame)).height, greaterThan(640));
    final action = find.widgetWithText(SheetButton, l10n.walletInitErrorRemoveWallet);
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    expect(tester.getRect(action).bottom, lessThanOrEqualTo(640));
    await _tap(tester, action);

    expect(answers, [true]);
  });
}
