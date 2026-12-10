import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _buttonKey = Key('button');

Future<void> _pump(WidgetTester tester, Widget Function(Widget button) around) async {
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: around(SheetButton(key: _buttonKey, label: 'Remove Wallet…', onTap: () {})),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

double _width(WidgetTester tester) => tester.getSize(find.byKey(_buttonKey)).width;

void main() {
  testWidgets('is as wide as its label where it is given room to spare, as in a Wrap or a wide box', (tester) async {
    await _pump(tester, (button) => Row(mainAxisSize: MainAxisSize.min, children: [button]));
    final asWideAsLabel = _width(tester);

    await _pump(tester, (button) => SizedBox(width: 500, child: Wrap(children: [button])));
    expect(_width(tester), asWideAsLabel);

    await _pump(tester, (button) => ConstrainedBox(constraints: const BoxConstraints(maxWidth: 500), child: button));
    expect(_width(tester), asWideAsLabel);
  });

  testWidgets('fills a width it is given exactly', (tester) async {
    await _pump(tester, (button) => SizedBox(width: 400, child: button));

    expect(_width(tester), 400);
  });

  testWidgets('keeps its place and size while busy, and the button beside it does not move', (tester) async {
    const backKey = Key('back');
    Future<void> footer({required bool busy}) => tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SheetButton(key: backKey, label: 'Back', kind: SheetButtonKind.secondary, onTap: () {}),
                  const SizedBox(width: 12),
                  SheetButton(key: _buttonKey, label: 'Submit Proposal', onTap: () {}, isLoading: busy),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await footer(busy: false);
    final back = tester.getRect(find.byKey(backKey));
    final submit = tester.getRect(find.byKey(_buttonKey));

    await footer(busy: true);

    expect(tester.getRect(find.byKey(_buttonKey)), submit);
    expect(tester.getRect(find.byKey(backKey)), back);
  });
}
