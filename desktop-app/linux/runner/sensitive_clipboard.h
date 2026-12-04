#ifndef RUNNER_SENSITIVE_CLIPBOARD_H_
#define RUNNER_SENSITIVE_CLIPBOARD_H_

#include <gtk/gtk.h>

#include <string>

// Puts a secret such as a recovery phrase on the clipboard for a short time,
// and asks clipboard history not to keep it. SensitiveClipboard in
// lib/services/sensitive_clipboard.dart is the app's side; my_application.cc
// answers it.
//
// The copy carries the password hint (x-kde-passwordManagerHint: secret) that
// KDE's clipboard history and some other clipboard managers honour, as
// password managers do. Others may still keep it: it is a request, not a
// guarantee.
//
// ClearIfUnchanged, and destroying this, empty the clipboard only while it
// still holds that copy, so something the user copied since is left alone.
class SensitiveClipboard {
 public:
  explicit SensitiveClipboard(GtkClipboard* clipboard);
  // Clears the copy if the clipboard still holds it: GTK would otherwise go
  // on serving it from this object.
  ~SensitiveClipboard();

  SensitiveClipboard(const SensitiveClipboard&) = delete;
  SensitiveClipboard& operator=(const SensitiveClipboard&) = delete;

  // Copies |utf8_text|, or says in |error| why it could not. A copy that
  // fails leaves the clipboard, and the last copy, as they were.
  bool Copy(const std::string& utf8_text, std::string* error);

  // Empties the clipboard if it still holds the last copy.
  void ClearIfUnchanged();

 private:
  // GTK asks for the copy as |info| says: its text, or the password hint.
  static void Serve(GtkClipboard* clipboard, GtkSelectionData* data, guint info, gpointer self);
  // GTK says the copy is no longer on the clipboard: something else, or a
  // clear, replaced it.
  static void Forget(GtkClipboard* clipboard, gpointer self);

  GtkClipboard* clipboard_;

  // The last copy, while the clipboard still holds it.
  std::string text_;
  bool holds_copy_ = false;
};

#endif  // RUNNER_SENSITIVE_CLIPBOARD_H_
