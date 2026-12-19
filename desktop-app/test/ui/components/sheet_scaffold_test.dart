import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _headerKey = Key('header');
const _bodyKey = Key('body');

/// A sheet's content in a box [height] tall and 600 wide.
Future<void> _pump(WidgetTester tester, Widget child, {double height = 600}) async {
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 600, maxHeight: height),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

const _header = SizedBox(key: _headerKey, height: 28);

Widget _body({double height = 100}) => SizedBox(key: _bodyKey, height: height);

SheetFooter _footer({List<Widget> leading = const [], Widget? note}) => SheetFooter(
  leading: leading,
  note: note,
  buttons: [
    SheetButton(key: const Key('cancel'), label: 'Cancel', kind: SheetButtonKind.secondary, onTap: () {}),
    SheetButton(key: const Key('ok'), label: 'OK', onTap: () {}),
  ],
);

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

void main() {
  testWidgets('the header has a hairline 20 under it, across the content\'s width; the body starts 28 under it', (
    tester,
  ) async {
    await _pump(tester, SheetScaffold(header: _header, body: _body()));

    final header = _rect(tester, find.byKey(_headerKey));
    final rule = _rect(tester, find.byKey(SheetScaffold.headerRuleKey));
    expect(rule.top - header.bottom, 20);
    expect(rule.height, 1);
    expect(rule.left, 0);
    expect(rule.width, 600);
    expect(_rect(tester, find.byKey(_bodyKey)).top - rule.bottom, 28);
  });

  testWidgets('with a footer: a hairline 24 under the body, then the buttons 24 under it, ending at the right', (
    tester,
  ) async {
    await _pump(tester, SheetScaffold(header: _header, body: _body(), footer: _footer()));

    final body = _rect(tester, find.byKey(_bodyKey));
    final rule = _rect(tester, find.byKey(SheetScaffold.footerRuleKey));
    final ok = _rect(tester, find.byKey(const Key('ok')));
    final cancel = _rect(tester, find.byKey(const Key('cancel')));
    expect(rule.top - body.bottom, 24);
    expect(rule.height, 1);
    expect(rule.width, 600);
    expect(ok.top - rule.bottom, 24);
    expect(ok.right, 600);
    expect(ok.left - cancel.right, 10);
  });

  testWidgets('without a footer there is no hairline at the foot', (tester) async {
    await _pump(tester, SheetScaffold(header: _header, body: _body()));

    expect(find.byKey(SheetScaffold.footerRuleKey), findsNothing);
  });

  testWidgets('without a header (a step under its parent\'s) there is no hairline at the top', (tester) async {
    await _pump(tester, SheetScaffold(body: _body(), footer: _footer()));

    expect(find.byKey(SheetScaffold.headerRuleKey), findsNothing);
    expect(_rect(tester, find.byKey(_bodyKey)).top, 0);
  });

  testWidgets('a body taller than its room scrolls between the header and the footer, which stay in place', (
    tester,
  ) async {
    await _pump(tester, SheetScaffold(header: _header, body: _body(height: 2000), footer: _footer()), height: 400);
    final headerRule = _rect(tester, find.byKey(SheetScaffold.headerRuleKey));
    final footerRule = _rect(tester, find.byKey(SheetScaffold.footerRuleKey));
    final ok = _rect(tester, find.byKey(const Key('ok')));
    expect(ok.bottom, 400);

    // From a point of the body in view: its middle is far below.
    await tester.dragFrom(Offset(300, headerRule.bottom + 60), const Offset(0, -300));
    await tester.pump();

    expect(_rect(tester, find.byKey(SheetScaffold.headerRuleKey)), headerRule);
    expect(_rect(tester, find.byKey(SheetScaffold.footerRuleKey)), footerRule);
    expect(_rect(tester, find.byKey(const Key('ok'))), ok);
    expect(_rect(tester, find.byKey(_bodyKey)).top, lessThan(headerRule.bottom + 28));
  });

  testWidgets('the body fades its edges where there is more to scroll to', (tester) async {
    await _pump(tester, SheetScaffold(header: _header, body: _body(height: 2000), footer: _footer()), height: 400);

    final fade = find.ancestor(of: find.byKey(_bodyKey), matching: find.byType(ScrollEdgeFade));
    expect(fade, findsOneWidget);
    expect(find.descendant(of: fade, matching: find.byKey(SheetScaffold.footerRuleKey)), findsNothing);
    expect(tester.widget<EdgeFade>(find.descendant(of: fade, matching: find.byType(EdgeFade))).bottom, isTrue);
  });

  testWidgets('with bodyScrolls false the body takes its room as given, with no scroll view of the scaffold\'s', (
    tester,
  ) async {
    await _pump(
      tester,
      SheetScaffold(
        header: _header,
        bodyScrolls: false,
        body: Column(
          key: _bodyKey,
          children: [
            Flexible(child: ListView(children: const [SizedBox(height: 2000)])),
          ],
        ),
        footer: _footer(),
      ),
      height: 400,
    );

    expect(find.ancestor(of: find.byKey(_bodyKey), matching: find.byType(Scrollable)), findsNothing);
    final rule = _rect(tester, find.byKey(SheetScaffold.footerRuleKey));
    expect(rule.top - _rect(tester, find.byKey(_bodyKey)).bottom, 24);
    expect(_rect(tester, find.byKey(const Key('ok'))).bottom, 400);
  });

  testWidgets('the footer\'s own controls come first, then its note, then the buttons at the right', (tester) async {
    await _pump(
      tester,
      SheetScaffold(
        header: _header,
        body: _body(),
        footer: _footer(
          leading: [const SizedBox(key: Key('own'), width: 40, height: 20)],
          note: const Text('A note', key: Key('note')),
        ),
      ),
    );

    final own = _rect(tester, find.byKey(const Key('own')));
    final note = _rect(tester, find.byKey(const Key('note')));
    final cancel = _rect(tester, find.byKey(const Key('cancel')));
    expect(own.left, 0);
    expect(note.left, own.right + 12);
    expect(cancel.left, greaterThan(note.right));
  });

  testWidgets('a note too long for one line wraps, and the buttons stay whole', (tester) async {
    await _pump(
      tester,
      SheetScaffold(
        header: _header,
        body: _body(),
        footer: _footer(note: Text('A long note. ' * 20, key: const Key('note'))),
      ),
    );

    final note = _rect(tester, find.byKey(const Key('note')));
    final cancel = _rect(tester, find.byKey(const Key('cancel')));
    expect(note.height, greaterThan(30));
    expect(note.right, lessThanOrEqualTo(cancel.left - 16));
    expect(_rect(tester, find.byKey(const Key('ok'))).right, 600);
    expect(tester.takeException(), isNull);
  });
}
