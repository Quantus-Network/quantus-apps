// How the Linux runner keeps to one instance per session: a second launch
// finds the first over D-Bus instead of running on its own, and activating
// the app again brings its window to the front instead of opening another.
// Real GTK and a real session bus, on a virtual display, as CI's Linux job
// runs it:
//
//   c++ -std=c++17 -Wall -Wextra -Werror $(pkg-config --cflags gtk+-3.0 | sed 's/-I/-isystem /g') \
//     -I linux/runner test/native/linux_single_instance_test.cpp linux/runner/single_instance.cc \
//     $(pkg-config --libs gtk+-3.0) -o /tmp/linux_single_instance_test \
//     && dbus-run-session -- xvfb-run -a /tmp/linux_single_instance_test
#include <gtk/gtk.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <string>

#include "single_instance.h"

static int failures = 0;

#define CHECK(condition)                                                  \
  do {                                                                    \
    if (!(condition)) {                                                   \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                         \
    }                                                                     \
  } while (false)

namespace {

// What the second launch exits with when it found the first.
constexpr int kFoundFirst = 0;
constexpr int kRanOnItsOwn = 3;
constexpr int kNotRegistered = 4;

// The second launch, in a process of its own: whether registering |id|
// finds an instance already running.
int SecondLaunch(const char* id) {
  g_autoptr(GApplication) application = g_application_new(id, SingleInstanceFlags());
  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    std::printf("The second launch could not register: %s\n", error->message);
    return kNotRegistered;
  }
  return g_application_get_is_remote(application) ? kFoundFirst : kRanOnItsOwn;
}

// How long the second launch may take before the check gives up on it.
constexpr guint kSecondLaunchSeconds = 20;

// The second launch's end, as the main loop learns of it.
struct SecondLaunchEnd {
  GMainLoop* loop;
  gint status;
  bool exited;
};

// Runs this program again as the second launch of |id|, and returns its exit
// status, or -1 if it could not start, was killed, or did not end in time.
// This process's main loop runs meanwhile: the second launch's registration
// asks the first, this one, for its actions over D-Bus, and waits for the
// answer.
int LaunchAgain(const std::string& id) {
  g_autofree gchar* self = g_file_read_link("/proc/self/exe", nullptr);
  const gchar* argv[] = {self, "--second", id.c_str(), nullptr};
  GPid pid = 0;
  g_autoptr(GError) error = nullptr;
  if (!g_spawn_async(nullptr, const_cast<gchar**>(argv), nullptr, G_SPAWN_DO_NOT_REAP_CHILD, nullptr, nullptr, &pid,
                     &error)) {
    std::printf("The second launch could not start: %s\n", error->message);
    return -1;
  }

  g_autoptr(GMainLoop) loop = g_main_loop_new(nullptr, FALSE);
  SecondLaunchEnd end = {loop, -1, false};
  guint watch = g_child_watch_add(
      pid,
      [](GPid, gint status, gpointer data) {
        auto* end = static_cast<SecondLaunchEnd*>(data);
        end->status = status;
        end->exited = true;
        g_main_loop_quit(end->loop);
      },
      &end);
  guint timeout = g_timeout_add_seconds(
      kSecondLaunchSeconds,
      [](gpointer data) {
        g_main_loop_quit(static_cast<SecondLaunchEnd*>(data)->loop);
        return G_SOURCE_REMOVE;
      },
      &end);
  g_main_loop_run(loop);

  if (!end.exited) {
    std::printf("The second launch did not end within %u seconds\n", kSecondLaunchSeconds);
    g_source_remove(watch);
    kill(pid, SIGKILL);
    waitpid(pid, nullptr, 0);
    g_spawn_close_pid(pid);
    return -1;
  }
  g_source_remove(timeout);
  g_spawn_close_pid(pid);
  return WIFEXITED(end.status) ? WEXITSTATUS(end.status) : -1;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc == 3 && std::string(argv[1]) == "--second") return SecondLaunch(argv[2]);

  gtk_init(&argc, &argv);
  // Of this run only, so another run on the same bus is not found.
  const std::string id = "com.quantus.test.single_instance_p" + std::to_string(getpid());
  g_autoptr(GtkApplication) application = gtk_application_new(id.c_str(), SingleInstanceFlags());
  g_autoptr(GError) error = nullptr;
  CHECK(g_application_register(G_APPLICATION(application), nullptr, &error));
  CHECK(!g_application_get_is_remote(G_APPLICATION(application)));

  // A second launch finds the first, so it does not run on its own.
  CHECK(LaunchAgain(id) == kFoundFirst);

  // Activated with no window yet: the app makes its window.
  CHECK(!PresentExistingWindow(application));

  // Activated again: the window there is brought to the front, and no other
  // is made.
  GtkWidget* window = gtk_application_window_new(application);
  CHECK(!gtk_widget_get_visible(window));
  CHECK(PresentExistingWindow(application));
  CHECK(gtk_widget_get_visible(window));
  CHECK(g_list_length(gtk_application_get_windows(application)) == 1);

  gtk_widget_destroy(window);
  if (failures == 0) std::printf("All single instance checks passed\n");
  return failures == 0 ? 0 : 1;
}
