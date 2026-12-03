import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/src/utils/one_at_a_time.dart';

void main() {
  test('a step starts only once the step before it has finished', () async {
    final runner = OneAtATime();
    final firstMayFinish = Completer<void>();
    final steps = <String>[];

    final first = runner.run(() async {
      steps.add('first started');
      await firstMayFinish.future;
      steps.add('first finished');
    });
    final second = runner.run(() async => steps.add('second started'));
    await pumpEventQueue();
    expect(steps, ['first started']);

    firstMayFinish.complete();
    await Future.wait([first, second]);
    expect(steps, ['first started', 'first finished', 'second started']);
  });

  test('a step that throws lets the next one run, and its error reaches its caller', () async {
    final runner = OneAtATime();

    final failed = runner.run<void>(() async => throw StateError('refused'));
    final next = runner.run(() async => 'ran');

    await expectLater(failed, throwsA(isA<StateError>()));
    expect(await next, 'ran');
  });

  group('kept for good, as a service keeps it, across widget tests', () {
    final kept = OneAtATime();

    testWidgets('a step runs in one test', (tester) async {
      expect(await kept.run(() async => 'first test'), 'first test');
    });

    // Each widget test runs in its own zone, gone once it ends: nothing a
    // later test waits on may come from an earlier test's zone.
    testWidgets('a step still runs in the next test', (tester) async {
      expect(await kept.run(() async => 'next test'), 'next test');
    }, timeout: const Timeout(Duration(seconds: 10)));
  });
}
