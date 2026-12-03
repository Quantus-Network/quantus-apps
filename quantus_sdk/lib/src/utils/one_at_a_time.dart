import 'dart:async';

/// Runs steps one at a time: a step starts once the one running has
/// finished, whether it worked or not.
///
/// It holds nothing while no step runs, so one kept for good, as a service
/// keeps it, never has a later step wait on a future of a zone that is gone,
/// as each widget test's is once it ends.
class OneAtATime {
  /// Completes when the running step has finished; null while none runs.
  Future<void>? _running;

  /// Runs [step] once no other step runs, and answers its result or error.
  Future<T> run<T>(Future<T> Function() step) async {
    while (_running != null) {
      await _running;
    }
    final finished = Completer<void>();
    _running = finished.future;
    try {
      return await step();
    } finally {
      _running = null;
      finished.complete();
    }
  }
}
