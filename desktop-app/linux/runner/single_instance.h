#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <gtk/gtk.h>

// The flags the app is made with: one instance per session. A second launch
// hands its activation to the first over D-Bus and quits, so one process
// alone holds the wallet password's key: a second would go on sealing
// recovery phrases with the old key after the first changed the password.
GApplicationFlags SingleInstanceFlags();

// Brings |application|'s window to the front when it has one, as when the
// app is launched again, and returns true; then activation makes no second
// window, and with it no second Flutter engine.
bool PresentExistingWindow(GtkApplication* application);

#endif  // RUNNER_SINGLE_INSTANCE_H_
