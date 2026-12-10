import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _contentKey = Key('content');
const _cancelKey = Key('cancel');
const _okKey = Key('ok');
const _apartKey = Key('apart');

Future<void> _pump(WidgetTester tester, DialogFrame frame) async {
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(body: Center(child: frame)),
      ),
    ),
  );
  await tester.pump();
}

DialogFrame _frame({Widget? leading, VoidCallback? onClose}) => DialogFrame(
  title: 'Title',
  width: 400,
  leading: leading,
  onClose: onClose,
  closeLabel: onClose == null ? null : 'Close',
  buttons: [
    SheetButton(key: _cancelKey, label: 'Cancel', kind: SheetButtonKind.secondary, onTap: () {}),
    SheetButton(key: _okKey, label: 'OK', onTap: () {}),
  ],
  children: const [SizedBox(key: _contentKey, height: 40)],
);

void main() {
  testWidgets('draws its title, then its content, then its buttons at the bottom right, on the content\'s edge', (
    tester,
  ) async {
    await _pump(tester, _frame());

    final title = tester.getRect(find.text('Title'));
    final content = tester.getRect(find.byKey(_contentKey));
    final cancel = tester.getRect(find.byKey(_cancelKey));
    final ok = tester.getRect(find.byKey(_okKey));
    expect(title.bottom, lessThanOrEqualTo(content.top));
    expect(content.bottom, lessThanOrEqualTo(cancel.top));
    expect(ok.right, content.right);
    expect(cancel.right, lessThan(ok.left));
    expect(cancel.top, ok.top);
  });

  testWidgets('has the small radius of the Figma dialog, an emphasis border, on the surface colour', (tester) async {
    await _pump(tester, _frame());

    final context = tester.element(find.byType(DialogFrame));
    final box = tester.widget<Container>(
      find.descendant(of: find.byType(DialogFrame), matching: find.byType(Container)).first,
    );
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.borderRadius, context.radiusV3.smBorder);
    expect(decoration.color, context.colorsV3.bgSurface);
    expect((decoration.border! as Border).top.color, context.colorsV3.borderEmphasis);
  });

  testWidgets('a leading button sits apart at the content\'s left edge, on the buttons\' line', (tester) async {
    await _pump(
      tester,
      _frame(
        leading: SheetButton(key: _apartKey, label: 'Apart', kind: SheetButtonKind.destructive, onTap: () {}),
      ),
    );

    final content = tester.getRect(find.byKey(_contentKey));
    final apart = tester.getRect(find.byKey(_apartKey));
    final cancel = tester.getRect(find.byKey(_cancelKey));
    expect(apart.left, content.left);
    expect(apart.top, cancel.top);
    expect(apart.right, lessThan(cancel.left));
    expect(tester.getRect(find.byKey(_okKey)).right, content.right);
  });

  testWidgets('buttons too wide for one line: the leading one stays at the left, the others go under it at the right', (
    tester,
  ) async {
    await _pump(
      tester,
      DialogFrame(
        title: 'Title',
        width: 400,
        leading: SheetButton(key: _apartKey, label: 'Remove Wallet', kind: SheetButtonKind.destructive, onTap: () {}),
        buttons: [
          SheetButton(key: _cancelKey, label: 'Quit', kind: SheetButtonKind.secondary, onTap: () {}),
          SheetButton(key: _okKey, label: 'Try Again', onTap: () {}),
        ],
        children: const [SizedBox(key: _contentKey, height: 40)],
      ),
    );

    final frame = tester.getRect(find.byType(DialogFrame));
    final content = tester.getRect(find.byKey(_contentKey));
    final apart = tester.getRect(find.byKey(_apartKey));
    final cancel = tester.getRect(find.byKey(_cancelKey));
    final ok = tester.getRect(find.byKey(_okKey));
    // The precondition: all three side by side would not fit.
    expect(apart.width + 10 + (ok.right - cancel.left), greaterThan(content.width));
    expect(apart.left, content.left);
    expect(apart.top, greaterThanOrEqualTo(content.bottom));
    expect(cancel.top, greaterThan(apart.bottom));
    expect(ok.top, cancel.top);
    expect(cancel.right, lessThan(ok.left));
    expect(ok.right, content.right);
    expect(ok.bottom, lessThan(frame.bottom));
  });

  testWidgets('with onClose, a close cross sits at the right, level with the title, its glyph on the content\'s edge', (
    tester,
  ) async {
    var closed = 0;
    await _pump(tester, _frame(onClose: () => closed++));

    final frame = tester.getRect(find.byType(DialogFrame));
    final title = tester.getRect(find.text('Title'));
    final close = find.byKey(DialogFrame.closeKey);
    final glyph = tester.getRect(find.descendant(of: close, matching: find.byType(Icon)));
    expect(glyph.right, frame.right - DialogFrame.padding);
    expect(tester.getRect(close).center.dy, moreOrLessEquals(title.center.dy, epsilon: 0.5));
    // As the Figma draws a dialog with a cross: the title 26 from the top.
    expect(title.top, moreOrLessEquals(frame.top + 26, epsilon: 0.5));
    expect(title.left, frame.left + DialogFrame.padding);

    await tester.tap(close);
    expect(closed, 1);
  });

  testWidgets('without onClose there is no close cross, and the title is the frame\'s padding from the top', (
    tester,
  ) async {
    await _pump(tester, _frame());

    expect(find.byKey(DialogFrame.closeKey), findsNothing);
    final frame = tester.getRect(find.byType(DialogFrame));
    expect(tester.getRect(find.text('Title')).top, frame.top + DialogFrame.padding);
  });

  testWidgets('the close cross is named by closeLabel for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _frame(onClose: () {}));

    expect(find.descendant(of: find.byKey(DialogFrame.closeKey), matching: find.bySemanticsLabel('Close')), findsOne);
    semantics.dispose();
  });

  testWidgets(
    'buttons too wide for one line stack at the right, in order, the action under Cancel, nothing overflowing',
    (tester) async {
      const cancel = Key('long-cancel');
      const action = Key('long-action');
      await _pump(
        tester,
        DialogFrame(
          title: 'Title',
          width: 400,
          buttons: [
            SheetButton(key: cancel, label: 'Cancel this and go back', kind: SheetButtonKind.secondary, onTap: () {}),
            SheetButton(key: action, label: 'Finish everything, then quit', onTap: () {}),
          ],
          children: const [SizedBox(key: _contentKey, height: 40)],
        ),
      );

      expect(tester.takeException(), isNull);
      final content = tester.getRect(find.byKey(_contentKey));
      final cancelRect = tester.getRect(find.byKey(cancel));
      final actionRect = tester.getRect(find.byKey(action));
      expect(cancelRect.right, content.right);
      expect(actionRect.right, content.right);
      expect(actionRect.top, cancelRect.bottom + 10);
      expect(tester.getRect(find.byType(DialogFrame)).bottom, greaterThan(actionRect.bottom));
    },
  );
}
