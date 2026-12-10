import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _rowKey = Key('row');
const _labelKey = Key('label');
const _valueKey = Key('value');
const _underKey = Key('under');

Future<void> _pump(WidgetTester tester, {required Widget value, Widget? under}) async {
  await tester.pumpWidget(
    Builder(
      builder: (context) => MaterialApp(
        theme: AppTheme.darkTheme(context, text: const AppTextThemeV3.desktop()),
        home: Scaffold(
          body: Column(
            children: [
              SummaryRow(
                key: _rowKey,
                label: const Text('Network fee', key: _labelKey),
                value: value,
                under: under,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

double _middle(WidgetTester tester, Key key) => tester.getCenter(find.byKey(key)).dy;

const _worth = Text(r'< $0.01', key: _underKey, style: TextStyle(fontSize: 11));

void main() {
  group('the label stands level with the value\'s first line', () {
    for (final (name, value) in [
      ('a line of text', const Text('0.0012 QTC', key: _valueKey)),
      ('an account\'s badge', const SizedBox.square(key: _valueKey, dimension: 24)),
    ]) {
      testWidgets(name, (tester) async {
        await _pump(tester, value: value);

        expect(_middle(tester, _labelKey), _middle(tester, _valueKey));
      });
    }

    testWidgets('with a line under the value, not halfway down both', (tester) async {
      await _pump(
        tester,
        value: const Text('0.0012 QTC', key: _valueKey),
        under: _worth,
      );

      expect(_middle(tester, _labelKey), _middle(tester, _valueKey));
    });
  });

  testWidgets('the line under the value hangs under it, at the same end', (tester) async {
    await _pump(
      tester,
      value: const Text('0.0012 QTC', key: _valueKey),
      under: _worth,
    );

    final value = tester.getRect(find.byKey(_valueKey));
    final under = tester.getRect(find.byKey(_underKey));
    expect(under.top, greaterThanOrEqualTo(value.bottom));
    expect(under.right, value.right);
  });

  testWidgets('a row of one line steps down by its height; a line under the value adds only its own', (tester) async {
    await _pump(tester, value: const Text('0.0012 QTC', key: _valueKey));
    expect(tester.getSize(find.byKey(_rowKey)).height, SummaryRow.height);

    await _pump(
      tester,
      value: const Text('0.0012 QTC', key: _valueKey),
      under: _worth,
    );
    expect(
      tester.getSize(find.byKey(_rowKey)).height,
      SummaryRow.height + tester.getSize(find.byKey(_underKey)).height,
    );
  });
}
