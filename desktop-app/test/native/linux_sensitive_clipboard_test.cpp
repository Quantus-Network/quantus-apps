// How the Linux runner copies a secret and clears it. The same checks run
// against the fake GTK in test/native/fake_gtk, anywhere, under the
// sanitizers:
//
//   c++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=undefined \
//     -I test/native/fake_gtk -I linux/runner \
//     test/native/linux_sensitive_clipboard_test.cpp linux/runner/sensitive_clipboard.cc \
//     -o /tmp/linux_sensitive_clipboard_test && /tmp/linux_sensitive_clipboard_test
//
// and against real GTK on an X display, as CI's Linux job does under Xvfb
// (the fake's own check, a refused copy, is then left out):
//
//   c++ -std=c++17 -Wall -Wextra -Werror $(pkg-config --cflags gtk+-3.0 | sed 's/-I/-isystem /g') \
//     -I linux/runner test/native/linux_sensitive_clipboard_test.cpp linux/runner/sensitive_clipboard.cc \
//     $(pkg-config --libs gtk+-3.0) -o /tmp/linux_sensitive_clipboard_test && xvfb-run -a /tmp/linux_sensitive_clipboard_test
#include <gtk/gtk.h>

#include <cstdio>
#include <optional>
#include <string>

#include "sensitive_clipboard.h"

static int failures = 0;

#define CHECK(condition)                                                  \
  do {                                                                    \
    if (!(condition)) {                                                   \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                         \
    }                                                                     \
  } while (false)

namespace {

GtkClipboard* Clipboard() { return gtk_clipboard_get(GDK_SELECTION_CLIPBOARD); }

// The text another program pasting would get, if any.
std::optional<std::string> PastedText() {
  gchar* text = gtk_clipboard_wait_for_text(Clipboard());
  if (!text) {
    return std::nullopt;
  }
  std::string pasted(text);
  g_free(text);
  return pasted;
}

// The password hint a clipboard manager would read, if any.
std::optional<std::string> PasswordHint() {
  GtkSelectionData* data =
      gtk_clipboard_wait_for_contents(Clipboard(), gdk_atom_intern_static_string("x-kde-passwordManagerHint"));
  if (!data) {
    return std::nullopt;
  }
  std::optional<std::string> hint;
  const gint length = gtk_selection_data_get_length(data);
  if (length >= 0) {
    hint = std::string(reinterpret_cast<const char*>(gtk_selection_data_get_data(data)), static_cast<size_t>(length));
  }
  gtk_selection_data_free(data);
  return hint;
}

// A copy the app did not make: another program's, or the user's own.
void AnotherCopy(const char* text) { gtk_clipboard_set_text(Clipboard(), text, -1); }

void TestACopyOffersTheTextAndAsksClipboardHistoryNotToKeepIt() {
  AnotherCopy("the user's own");
  SensitiveClipboard clipboard(Clipboard());
  std::string error;

  CHECK(clipboard.Copy("secret words", &error));

  CHECK(PastedText() == std::optional<std::string>("secret words"));
  CHECK(PasswordHint() == std::optional<std::string>("secret"));
}

void TestAClearWhileTheClipboardStillHoldsTheCopyEmptiesIt() {
  AnotherCopy("the user's own");
  SensitiveClipboard clipboard(Clipboard());
  std::string error;
  CHECK(clipboard.Copy("secret words", &error));

  clipboard.ClearIfUnchanged();

  CHECK(PastedText() == std::nullopt);
}

void TestAClearLeavesAloneWhatWasCopiedOverTheCopy() {
  {
    SensitiveClipboard clipboard(Clipboard());
    std::string error;
    CHECK(clipboard.Copy("secret words", &error));
    AnotherCopy("copied since");

    clipboard.ClearIfUnchanged();

    CHECK(PastedText() == std::optional<std::string>("copied since"));
  }
  // Nor does quitting take it.
  CHECK(PastedText() == std::optional<std::string>("copied since"));
}

void TestASecondCopyReplacesTheFirstAndIsStillCleared() {
  SensitiveClipboard clipboard(Clipboard());
  std::string error;
  CHECK(clipboard.Copy("first words", &error));

  CHECK(clipboard.Copy("second words", &error));
  CHECK(PastedText() == std::optional<std::string>("second words"));

  clipboard.ClearIfUnchanged();

  CHECK(PastedText() == std::nullopt);
}

void TestAClearWithNothingCopiedLeavesTheClipboardAlone() {
  AnotherCopy("the user's own");
  {
    SensitiveClipboard clipboard(Clipboard());

    clipboard.ClearIfUnchanged();

    CHECK(PastedText() == std::optional<std::string>("the user's own"));
  }
  CHECK(PastedText() == std::optional<std::string>("the user's own"));
}

void TestQuittingClearsTheCopyTheClipboardStillHolds() {
  AnotherCopy("the user's own");
  {
    SensitiveClipboard clipboard(Clipboard());
    std::string error;
    CHECK(clipboard.Copy("secret words", &error));
  }

  CHECK(PastedText() == std::nullopt);
}

#ifdef FAKE_GTK
void TestARefusedCopySaysWhyAndTheEarlierCopyIsStillCleared() {
  SensitiveClipboard clipboard(Clipboard());
  std::string error;
  CHECK(clipboard.Copy("first words", &error));
  fake_gtk_refuse_next_set_with_data = true;

  CHECK(!clipboard.Copy("second words", &error));
  CHECK(!error.empty());
  CHECK(PastedText() == std::optional<std::string>("first words"));

  clipboard.ClearIfUnchanged();

  CHECK(PastedText() == std::nullopt);
}
#endif

}  // namespace

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  TestACopyOffersTheTextAndAsksClipboardHistoryNotToKeepIt();
  TestAClearWhileTheClipboardStillHoldsTheCopyEmptiesIt();
  TestAClearLeavesAloneWhatWasCopiedOverTheCopy();
  TestASecondCopyReplacesTheFirstAndIsStillCleared();
  TestAClearWithNothingCopiedLeavesTheClipboardAlone();
  TestQuittingClearsTheCopyTheClipboardStillHolds();
#ifdef FAKE_GTK
  TestARefusedCopySaysWhyAndTheEarlierCopyIsStillCleared();
#endif
  if (failures > 0) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All Linux sensitive clipboard checks passed\n");
  return 0;
}
