import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';

/// Checks that every scrolling area under [area] fades its edges: each list
/// that scrolls up and down is the one a [ScrollEdgeFade] reads, with no other
/// list between them. A text field's own scrolling and a list that never
/// scrolls are left out. Fails when [area] holds no scrolling area at all.
void expectScrollingFades(WidgetTester tester, Finder area) {
  final scrollables = find.descendant(of: area, matching: find.byType(Scrollable)).evaluate();
  var checked = 0;
  for (final element in scrollables) {
    final scrollable = element.widget as Scrollable;
    if (axisDirectionToAxis(scrollable.axisDirection) != Axis.vertical) continue;
    if (scrollable.physics is NeverScrollableScrollPhysics) continue;
    if (_hasAncestor(element, (widget) => widget is EditableText)) continue;

    Widget? nearest;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is ScrollEdgeFade || ancestor.widget is Scrollable) {
        nearest = ancestor.widget;
        return false;
      }
      return true;
    });
    expect(
      nearest,
      isA<ScrollEdgeFade>(),
      reason: 'a scrolling area under $area does not fade its edges: ${element.toStringShort()}',
    );
    checked++;
  }
  expect(checked, greaterThan(0), reason: 'no scrolling area under $area');
}

bool _hasAncestor(Element element, bool Function(Widget widget) test) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    found = test(ancestor.widget);
    return !found;
  });
  return found;
}
