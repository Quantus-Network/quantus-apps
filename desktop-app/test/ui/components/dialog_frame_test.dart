import 'package:flutter/material.dart';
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

DialogFrame _frame({Widget? leading}) => DialogFrame(
  title: 'Title',
  width: 400,
  leading: leading,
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
}
