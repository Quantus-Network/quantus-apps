#include "single_instance.h"

GApplicationFlags SingleInstanceFlags() {
#if GLIB_CHECK_VERSION(2, 74, 0)
  return G_APPLICATION_DEFAULT_FLAGS;
#else
  // The same value, by its name before GLib 2.74 (Ubuntu 22.04 has 2.72).
  return G_APPLICATION_FLAGS_NONE;
#endif
}

bool PresentExistingWindow(GtkApplication* application) {
  GList* windows = gtk_application_get_windows(application);
  if (windows == nullptr) return false;
  // Restores a minimized window too. The window manager may only mark it as
  // wanting attention instead of raising it.
  gtk_window_present(GTK_WINDOW(windows->data));
  return true;
}
