import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/segmented_control.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _segments = [(1, 'Mainnet'), (2, 'Testnet'), (3, 'Custom')];

/// Pumps a control that follows itself, starting on [initial], or with
/// [available] false one that cannot be used. Returns the values it reported.
Future<List<int>> _pump(WidgetTester tester, {int initial = 1, bool available = true}) async {
  final reported = <int>[];
  var value = initial;
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 420,
              child: StatefulBuilder(
                builder: (context, setState) => SegmentedControl<int>(
                  label: 'Network',
                  segments: _segments,
                  value: value,
                  onChanged: available
                      ? (chosen) {
                          reported.add(chosen);
                          setState(() => value = chosen);
                        }
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return reported;
}

void _testOnDesktop(String description, WidgetTesterCallback body) {
  testWidgets(description, body, variant: TargetPlatformVariant.desktop());
}

bool _hasFocusRing(WidgetTester tester) {
  final ring = tester.widget<DecoratedBox>(find.byKey(SegmentedControl.focusRingKey));
  return (ring.decoration as BoxDecoration).border != null;
}

void main() {
  _testOnDesktop('it shows every segment, side by side and equally wide', (tester) async {
    await _pump(tester);

    final widths = [for (final (_, label) in _segments) tester.getSize(find.byKey(ValueKey('segment-$label'))).width];
    expect(widths.toSet(), hasLength(1));
    expect(tester.getTopLeft(find.text('Mainnet')).dx, lessThan(tester.getTopLeft(find.text('Testnet')).dx));
    expect(tester.getTopLeft(find.text('Testnet')).dx, lessThan(tester.getTopLeft(find.text('Custom')).dx));
  });

  _testOnDesktop('a click on a segment chooses it', (tester) async {
    final reported = await _pump(tester);

    await tester.tap(find.text('Custom'));
    await tester.pump();
    await tester.tap(find.text('Testnet'));
    await tester.pump();

    expect(reported, [3, 2]);
  });

  _testOnDesktop('a click on the segment already chosen reports nothing', (tester) async {
    final reported = await _pump(tester);

    await tester.tap(find.text('Mainnet'));
    await tester.pump();

    expect(reported, isEmpty);
  });

  _testOnDesktop('Tab reaches it as one stop, with a focus ring, and the arrows move the choice', (tester) async {
    final reported = await _pump(tester);
    expect(_hasFocusRing(tester), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_hasFocusRing(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();

    expect(reported, [2, 3, 2]);
  });

  _testOnDesktop('the arrows stop at the ends', (tester) async {
    final reported = await _pump(tester, initial: 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(reported, isEmpty);

    for (var press = 0; press < 3; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    expect(reported, [2, 1]);
  });

  _testOnDesktop('a screen reader hears each segment by name, which one is chosen, and can choose another', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final reported = await _pump(tester, initial: 2);

    for (final (value, label) in _segments) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isInMutuallyExclusiveGroup, isTrue, reason: label);
      expect(data.flagsCollection.isSelected.toBoolOrNull(), value == 2, reason: label);
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
    }

    tester.semantics.tap(find.semantics.byLabel('Custom'));
    await tester.pump();
    expect(reported, [3]);
    handle.dispose();
  });

  _testOnDesktop('with nothing to report to, it is dimmed and neither a click, Tab nor a screen reader uses it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final reported = await _pump(tester, available: false);

    await tester.tap(find.text('Custom'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(reported, isEmpty);
    expect(_hasFocusRing(tester), isFalse);
    expect(tester.widget<Opacity>(find.byKey(SegmentedControl.dimKey)).opacity, lessThan(1));
    final data = tester.getSemantics(find.bySemanticsLabel('Custom')).getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    handle.dispose();
  });
}
