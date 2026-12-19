import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _rowHeight = 50.0;

/// A list [rows] rows long in a box 200 tall: four rows fit.
Widget _list({required int rows, ScrollController? controller, void Function(int)? onTap}) => ScrollEdgeFade(
  child: ListView(
    controller: controller,
    children: [
      for (var i = 0; i < rows; i++)
        SizedBox(
          height: _rowHeight,
          child: GestureDetector(onTap: () => onTap?.call(i), child: Text('Row $i')),
        ),
    ],
  ),
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 300, height: 200, child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

({bool top, bool bottom}) _edges(WidgetTester tester) {
  final fade = tester.widget<EdgeFade>(find.byType(EdgeFade));
  return (top: fade.top, bottom: fade.bottom);
}

void main() {
  testWidgets('a list that fits fades neither edge', (tester) async {
    await _pump(tester, _list(rows: 3));

    expect(_edges(tester), (top: false, bottom: false));
  });

  testWidgets('a list with more below fades only its bottom edge', (tester) async {
    await _pump(tester, _list(rows: 10));

    expect(_edges(tester), (top: false, bottom: true));
  });

  testWidgets('scrolled partway, both edges fade', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await _pump(tester, _list(rows: 10, controller: controller));

    controller.jumpTo(100);
    await tester.pump();

    expect(_edges(tester), (top: true, bottom: true));
  });

  testWidgets('scrolled to the end, only the top edge fades', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await _pump(tester, _list(rows: 10, controller: controller));

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    expect(_edges(tester), (top: true, bottom: false));
  });

  testWidgets('the edges follow scrolling by hand, back to the top as well', (tester) async {
    await _pump(tester, _list(rows: 10));

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(_edges(tester), (top: true, bottom: true));

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(_edges(tester), (top: false, bottom: true));
  });

  testWidgets('the edges follow the content: a row arriving makes it overflow, rows leaving make it fit', (
    tester,
  ) async {
    await _pump(tester, _list(rows: 4));
    expect(_edges(tester), (top: false, bottom: false));

    await _pump(tester, _list(rows: 5));
    expect(_edges(tester), (top: false, bottom: true));

    await _pump(tester, _list(rows: 2));
    expect(_edges(tester), (top: false, bottom: false));
  });

  testWidgets('a row under the fade can still be tapped and is still read out', (tester) async {
    final semantics = tester.ensureSemantics();
    final tapped = <int>[];
    await _pump(tester, _list(rows: 10, onTap: tapped.add));

    // Row 3 sits in the last 50 points, under the bottom fade.
    await tester.tap(find.text('Row 3'));
    expect(tapped, [3]);
    expect(find.bySemanticsLabel('Row 3'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the list keeps its place when an edge starts or stops fading', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await _pump(tester, _list(rows: 10, controller: controller));
    final list = tester.state(find.byType(Scrollable));

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    await _pump(tester, _list(rows: 4, controller: controller));

    expect(_edges(tester), (top: false, bottom: false));
    expect(tester.state(find.byType(Scrollable)), same(list));
  });

  test('the fade reaches 24 points in from an edge', () {
    expect(EdgeFade.extent, 24);
  });
}
