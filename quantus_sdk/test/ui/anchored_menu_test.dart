import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const gap = 8.0;
  const margin = 24.0;
  const screen = Size(390, 844);
  const anchorKey = Key('anchor');

  String? tapped;

  List<AnchoredMenuItem> rows(int count) => [
    for (var i = 1; i <= count; i++) AnchoredMenuItem(label: 'Row $i', onTap: () => tapped = 'Row $i'),
  ];

  Future<void> pumpMenu(
    WidgetTester tester, {
    required double anchorTop,
    int count = 4,
    double topInset = 0,
    Size size = screen,
  }) async {
    tapped = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = FakeViewPadding(top: topInset);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: anchorTop,
                  right: 24,
                  child: Builder(
                    builder: (anchor) => GestureDetector(
                      onTap: () => showAnchoredMenu(anchor, anchor: anchor, groups: [rows(count)]),
                      child: const SizedBox(key: anchorKey, width: 40, height: 40, child: Text('open')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final scrollView = find.byType(SingleChildScrollView);
  Rect panelOf(WidgetTester tester) =>
      tester.getRect(find.ancestor(of: scrollView, matching: find.byType(Container)).first);
  Rect anchorOf(WidgetTester tester) => tester.getRect(find.byKey(anchorKey));
  double scrollExtentOf(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: scrollView, matching: find.byType(Scrollable)))
      .position
      .maxScrollExtent;

  testWidgets('a menu that fits below opens under the anchor', (tester) async {
    await pumpMenu(tester, anchorTop: 60);

    final anchor = anchorOf(tester);
    final panel = panelOf(tester);
    expect(panel.top, anchor.bottom + gap);
    expect(panel.right, anchor.right);
    expect(scrollExtentOf(tester), 0);
  });

  testWidgets('a menu that does not fit below opens above the anchor with every row visible', (tester) async {
    await pumpMenu(tester, anchorTop: 700);

    final anchor = anchorOf(tester);
    final panel = panelOf(tester);
    expect(panel.bottom, anchor.top - gap);
    expect(panel.top, greaterThanOrEqualTo(margin));
    expect(panel.right, anchor.right);
    expect(scrollExtentOf(tester), 0);
    for (var i = 1; i <= 4; i++) {
      final row = tester.getRect(find.text('Row $i'));
      expect(row.top, greaterThan(panel.top));
      expect(row.bottom, lessThan(panel.bottom));
    }

    await tester.tap(find.text('Row 4'));
    await tester.pumpAndSettle();
    expect(tapped, 'Row 4');
  });

  testWidgets('a menu that exactly fits below stays under the anchor', (tester) async {
    await pumpMenu(tester, anchorTop: 60);
    final height = panelOf(tester).height;
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    final anchorTop = screen.height - margin - gap - height - 40;
    await pumpMenu(tester, anchorTop: anchorTop);
    expect(panelOf(tester).top, anchorOf(tester).bottom + gap);
    expect(scrollExtentOf(tester), 0);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await pumpMenu(tester, anchorTop: anchorTop + 1);
    expect(panelOf(tester).bottom, anchorOf(tester).top - gap);
    expect(scrollExtentOf(tester), 0);
  });

  testWidgets('a menu too long for either side scrolls below when there is more room below', (tester) async {
    await pumpMenu(tester, anchorTop: 300, count: 20);

    final anchor = anchorOf(tester);
    final panel = panelOf(tester);
    expect(panel.top, anchor.bottom + gap);
    expect(panel.bottom, screen.height - margin);
    expect(scrollExtentOf(tester), greaterThan(0));
  });

  testWidgets('a menu too long for either side scrolls above when there is more room above', (tester) async {
    await pumpMenu(tester, anchorTop: 500, count: 20);

    final anchor = anchorOf(tester);
    final panel = panelOf(tester);
    expect(panel.top, margin);
    expect(panel.bottom, anchor.top - gap);
    expect(scrollExtentOf(tester), greaterThan(0));
  });

  testWidgets('a menu above the anchor stays below the status bar', (tester) async {
    await pumpMenu(tester, anchorTop: 700, count: 20, topInset: 59);

    final anchor = anchorOf(tester);
    final panel = panelOf(tester);
    expect(panel.top, 59 + margin);
    expect(panel.bottom, anchor.top - gap);
  });

  testWidgets('an anchor with no room on either side keeps the menu under it', (tester) async {
    await pumpMenu(tester, anchorTop: 0, size: const Size(390, 60));

    expect(tester.takeException(), isNull);
    expect(panelOf(tester).top, anchorOf(tester).bottom + gap);
  });
}
