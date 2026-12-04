import 'package:flutter/widgets.dart';

/// Calls [onReturn] each time the window comes back to the front after being
/// away: not at start, nor while it stays in front. The listener answered is
/// the caller's to dispose.
AppLifecycleListener listenForWindowReturn(VoidCallback onReturn) {
  var wasInFront = _inFront(WidgetsBinding.instance.lifecycleState);
  return AppLifecycleListener(
    onStateChange: (state) {
      final isInFront = _inFront(state);
      if (isInFront && !wasInFront) onReturn();
      wasInFront = isInFront;
    },
  );
}

/// Whether a window in [state] is the one being used. Before the system has
/// said, it is taken to be.
bool _inFront(AppLifecycleState? state) => state == null || state == AppLifecycleState.resumed;
