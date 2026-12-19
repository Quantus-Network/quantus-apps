import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _buttonKey = Key('button');

Future<void> _pump(WidgetTester tester, Widget button, {bool asWideAsLabel = true}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: Size(375, 667)),
      child: Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context),
          // As a screen holds its buttons: in a column, one as wide as its
          // label in a row.
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [if (asWideAsLabel) button]),
                if (!asWideAsLabel) button,
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Rect _rect(WidgetTester tester) => tester.getRect(find.byKey(_buttonKey));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a busy button keeps its size', () {
    for (final (name, button) in <(String, QuantusButton Function({required bool isLoading}))>[
      (
        'as wide as its label',
        ({required isLoading}) => QuantusButton.simple(
          key: _buttonKey,
          label: 'Submit Proposal',
          onTap: () {},
          width: null,
          isLoading: isLoading,
        ),
      ),
      (
        'the full width',
        ({required isLoading}) =>
            QuantusButton.simple(key: _buttonKey, label: 'Continue', onTap: () {}, isLoading: isLoading),
      ),
      (
        'with a child for its label',
        ({required isLoading}) => QuantusButton(
          key: _buttonKey,
          onTap: () {},
          width: null,
          isLoading: isLoading,
          child: const Text('Continue'),
        ),
      ),
    ]) {
      testWidgets(name, (tester) async {
        final asWideAsLabel = button(isLoading: false).width == null;
        await _pump(tester, button(isLoading: false), asWideAsLabel: asWideAsLabel);
        final idle = _rect(tester);

        await _pump(tester, button(isLoading: true), asWideAsLabel: asWideAsLabel);

        expect(_rect(tester), idle);
      });
    }
  });

  testWidgets('a busy button hides its label and shows a spinner at its centre', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, QuantusButton.simple(key: _buttonKey, label: 'Submit Proposal', onTap: () {}, width: null));
    expect(find.bySemanticsLabel('Submit Proposal'), findsOneWidget);

    await _pump(
      tester,
      QuantusButton.simple(key: _buttonKey, label: 'Submit Proposal', onTap: () {}, width: null, isLoading: true),
    );

    expect(find.bySemanticsLabel('Submit Proposal'), findsNothing);
    final label = find.text('Submit Proposal');
    if (label.evaluate().isNotEmpty) {
      expect(
        find.ancestor(of: label, matching: find.byWidgetPredicate((w) => w is Visibility && !w.visible)),
        findsOne,
      );
    }
    final loader = find.descendant(of: find.byKey(_buttonKey), matching: find.byType(Loader));
    expect(loader, findsOneWidget);
    expect(tester.getCenter(loader), tester.getCenter(find.byKey(_buttonKey)));
    semantics.dispose();
  });
}
