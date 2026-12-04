#include "sensitive_clipboard.h"

namespace {

// What GTK passes to Serve() for each kind of target.
constexpr guint kTextInfo = 1;
constexpr guint kPasswordHintInfo = 2;

// The target and value password managers use so that clipboard managers do
// not keep the copy, as KeePassXC does; KDE's Klipper honours it.
constexpr char kPasswordHintTarget[] = "x-kde-passwordManagerHint";
constexpr char kPasswordHint[] = "secret";

}  // namespace

SensitiveClipboard::SensitiveClipboard(GtkClipboard* clipboard) : clipboard_(clipboard) {}

SensitiveClipboard::~SensitiveClipboard() { ClearIfUnchanged(); }

bool SensitiveClipboard::Copy(const std::string& utf8_text, std::string* error) {
  GtkTargetList* list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_text_targets(list, kTextInfo);
  gtk_target_list_add(list, gdk_atom_intern_static_string(kPasswordHintTarget), 0, kPasswordHintInfo);
  gint count = 0;
  GtkTargetEntry* targets = gtk_target_table_new_from_list(list, &count);
  gtk_target_list_unref(list);
  // Replacing the last copy calls Forget() for it first, so what is set
  // below is the new copy's. A refused set calls nothing, and the last copy
  // stays tracked.
  const gboolean taken =
      gtk_clipboard_set_with_data(clipboard_, targets, static_cast<guint>(count), Serve, Forget, this);
  gtk_target_table_free(targets, count);
  if (!taken) {
    *error = "GTK could not take the clipboard";
    return false;
  }
  text_ = utf8_text;
  holds_copy_ = true;
  return true;
}

void SensitiveClipboard::ClearIfUnchanged() {
  // Once anything else is copied, GTK has called Forget().
  if (holds_copy_) {
    gtk_clipboard_clear(clipboard_);
  }
}

void SensitiveClipboard::Serve(GtkClipboard*, GtkSelectionData* data, guint info, gpointer self) {
  const SensitiveClipboard* clipboard = static_cast<SensitiveClipboard*>(self);
  if (info == kPasswordHintInfo) {
    gtk_selection_data_set(data, gtk_selection_data_get_target(data), 8, reinterpret_cast<const guchar*>(kPasswordHint),
                           static_cast<gint>(sizeof(kPasswordHint) - 1));
  } else {
    gtk_selection_data_set_text(data, clipboard->text_.c_str(), static_cast<gint>(clipboard->text_.size()));
  }
}

void SensitiveClipboard::Forget(GtkClipboard*, gpointer self) {
  SensitiveClipboard* clipboard = static_cast<SensitiveClipboard*>(self);
  clipboard->holds_copy_ = false;
  clipboard->text_.clear();
}
