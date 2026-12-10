import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsAction, SemanticsActionEvent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/checkphrase_info.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../../fakes.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

const _phrase = 'Stand-Envelope-Topic-Term-Help';
const _body = 'Five words generated from your address.';
const _advice = 'Read them to whoever is paying you.';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [settingsServiceProvider.overrideWithValue(FakeSettingsService())],
      child: Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
          home: const Scaffold(
            body: Center(
              child: CheckphraseInfoButton(phrase: _phrase, body: _body, advice: _advice),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester) async {
  await _pump(tester);
  await tester.tap(find.byType(CheckphraseInfoButton));
  await tester.pumpAndSettle();
  expect(_dialog, findsOne);
}

final _dialog = find.byType(CheckphraseInfoDialog);

Finder _inDialog(Finder finder) => find.descendant(of: _dialog, matching: finder);

BuildContext _context(WidgetTester tester) => tester.element(_dialog);

void main() {
  testOnMac('its icon opens the explainer: the title, the body and advice given, the phrase, and Got it', (
    tester,
  ) async {
    await _open(tester);

    expect(_inDialog(find.text(_l10n.desktopCheckphraseInfoTitle)), findsOne);
    expect(_inDialog(find.text(_body)), findsOne);
    expect(_inDialog(find.text(_advice)), findsOne);
    expect(_inDialog(find.widgetWithText(SheetButton, _l10n.desktopCheckphraseInfoDone)), findsOne);

    final phrase = tester.widget<Text>(_inDialog(find.text(_phrase)));
    expect(phrase.style!.color, _context(tester).colorsV3.semanticLilac);
    expect(phrase.style!.fontFamily, _context(tester).themeTextV3.dataAddressLarge.fontFamily);
  });

  group('the explainer closes', () {
    testOnMac('on Got it', (tester) async {
      await _open(tester);
      await tester.tap(_inDialog(find.text(_l10n.desktopCheckphraseInfoDone)));
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
    });

    testOnMac('on its close cross', (tester) async {
      await _open(tester);
      await tester.tap(_inDialog(find.byKey(DialogFrame.closeKey)));
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
    });

    testOnMac('on Esc', (tester) async {
      await _open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
    });

    testOnMac('on a click outside it', (tester) async {
      await _open(tester);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
    });
  });

  testOnMac('the explainer is drawn as the Figma draws it: the title left, the cross right, Got it at the right', (
    tester,
  ) async {
    await _open(tester);
    final context = _context(tester);
    final box = tester.getRect(_dialog);
    expect(box.width, CheckphraseInfoDialog.width);

    // On the shared frame of a centred dialog.
    expect(_inDialog(find.byType(DialogFrame)), findsOne);
    final frame = tester.widget<Container>(
      find.descendant(of: find.byType(DialogFrame), matching: find.byType(Container)).first,
    );
    final decoration = frame.decoration! as BoxDecoration;
    expect(decoration.color, context.colorsV3.bgSurface);
    expect(decoration.border, Border.all(color: context.colorsV3.borderEmphasis));
    expect(decoration.borderRadius, context.radiusV3.smBorder);

    const inset = DialogFrame.padding;
    final title = tester.getRect(_inDialog(find.text(_l10n.desktopCheckphraseInfoTitle)));
    final close = tester.getRect(_inDialog(find.byKey(DialogFrame.closeKey)));
    final done = tester.getRect(_inDialog(find.byType(SheetButton)));
    final cross = tester.getRect(
      find.descendant(of: _inDialog(find.byKey(DialogFrame.closeKey)), matching: find.byType(Icon)),
    );
    expect(title.left, box.left + inset);
    // As in the Figma: the title 26 from the top, the cross level with it.
    expect(title.top, moreOrLessEquals(box.top + 26, epsilon: 0.5));
    expect(cross.right, box.right - inset);
    expect(close.center.dy, moreOrLessEquals(title.center.dy, epsilon: 0.5));
    expect(done.right, box.right - inset);
    // As wide as its label, as in the Figma, not the explainer's width.
    expect(done.width, lessThan(120));
    expect(done.bottom, box.bottom - inset);
  });

  testOnMac('its icon is named for a screen reader and in its tooltip, and a screen reader can press it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);

    final icon = find.byType(CheckphraseInfoButton);
    final node = tester.getSemantics(find.descendant(of: icon, matching: find.byType(ToolbarAction)));
    expect(node, isSemantics(label: _l10n.desktopCheckphraseInfoTitle, isButton: true, hasTapAction: true));
    expect(
      tester.widget<Tooltip>(find.descendant(of: icon, matching: find.byType(Tooltip))).message,
      _l10n.desktopCheckphraseInfoTitle,
    );

    tester.binding.performSemanticsAction(
      SemanticsActionEvent(type: SemanticsAction.tap, viewId: tester.view.viewId, nodeId: node.id),
    );
    await tester.pumpAndSettle();
    expect(_dialog, findsOne);
    semantics.dispose();
  });
}
