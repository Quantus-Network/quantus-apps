// The part of GTK 3 that linux/runner/sensitive_clipboard.cc and its test
// use, so they can be tested on any platform. One clipboard, in this process,
// that behaves as GTK documents it: setting the contents again or clearing
// them calls the clear function of what was there first, and a refused set
// changes nothing. CI's Linux job also runs the same test against real GTK.
#ifndef FAKE_GTK_GTK_H
#define FAKE_GTK_GTK_H

// Lets the test check what only the fake can make happen.
#define FAKE_GTK 1

#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

typedef char gchar;
typedef unsigned char guchar;
typedef int gint;
typedef unsigned int guint;
typedef int gboolean;
typedef void* gpointer;

#define FALSE 0
#define TRUE 1

struct _GdkAtom {
  std::string name;
};
typedef _GdkAtom* GdkAtom;

inline GdkAtom gdk_atom_intern_static_string(const gchar* name) {
  static std::map<std::string, std::unique_ptr<_GdkAtom>> atoms;
  std::unique_ptr<_GdkAtom>& atom = atoms[name];
  if (!atom) {
    atom.reset(new _GdkAtom{name});
  }
  return atom.get();
}

#define GDK_SELECTION_CLIPBOARD gdk_atom_intern_static_string("CLIPBOARD")

inline void g_free(gpointer memory) { std::free(memory); }

inline gchar* g_strdup(const gchar* text) {
  const size_t size = std::strlen(text) + 1;
  gchar* copy = static_cast<gchar*>(std::malloc(size));
  std::memcpy(copy, text, size);
  return copy;
}

inline void gtk_init(int*, char***) {}

struct GtkTargetEntry {
  gchar* target;
  guint flags;
  guint info;
};

struct GtkTargetList {
  std::vector<GtkTargetEntry> entries;  // Targets owned by the list.
};

inline GtkTargetList* gtk_target_list_new(const GtkTargetEntry*, guint) { return new GtkTargetList(); }

inline void gtk_target_list_add(GtkTargetList* list, GdkAtom target, guint flags, guint info) {
  list->entries.push_back({g_strdup(target->name.c_str()), flags, info});
}

// The targets real GTK adds for text.
inline void gtk_target_list_add_text_targets(GtkTargetList* list, guint info) {
  for (const char* target : {"UTF8_STRING", "TEXT", "STRING", "text/plain;charset=utf-8", "text/plain"}) {
    gtk_target_list_add(list, gdk_atom_intern_static_string(target), 0, info);
  }
}

inline void gtk_target_list_unref(GtkTargetList* list) {
  for (GtkTargetEntry& entry : list->entries) {
    g_free(entry.target);
  }
  delete list;
}

inline GtkTargetEntry* gtk_target_table_new_from_list(GtkTargetList* list, gint* count) {
  *count = static_cast<gint>(list->entries.size());
  GtkTargetEntry* table = static_cast<GtkTargetEntry*>(std::calloc(list->entries.size(), sizeof(GtkTargetEntry)));
  for (size_t i = 0; i < list->entries.size(); ++i) {
    table[i] = {g_strdup(list->entries[i].target), list->entries[i].flags, list->entries[i].info};
  }
  return table;
}

inline void gtk_target_table_free(GtkTargetEntry* table, gint count) {
  for (gint i = 0; i < count; ++i) {
    g_free(table[i].target);
  }
  g_free(table);
}

struct GtkSelectionData {
  GdkAtom target;
  std::optional<std::string> data;
};

inline GdkAtom gtk_selection_data_get_target(const GtkSelectionData* data) { return data->target; }

inline void gtk_selection_data_set(GtkSelectionData* data, GdkAtom, gint, const guchar* bytes, gint length) {
  data->data = std::string(reinterpret_cast<const char*>(bytes), static_cast<size_t>(length));
}

inline gboolean gtk_selection_data_set_text(GtkSelectionData* data, const gchar* text, gint length) {
  data->data = length < 0 ? std::string(text) : std::string(text, static_cast<size_t>(length));
  return TRUE;
}

inline const guchar* gtk_selection_data_get_data(const GtkSelectionData* data) {
  return data->data ? reinterpret_cast<const guchar*>(data->data->data()) : nullptr;
}

inline gint gtk_selection_data_get_length(const GtkSelectionData* data) {
  return data->data ? static_cast<gint>(data->data->size()) : -1;
}

inline void gtk_selection_data_free(GtkSelectionData* data) { delete data; }

struct GtkClipboard;
typedef void (*GtkClipboardGetFunc)(GtkClipboard*, GtkSelectionData*, guint, gpointer);
typedef void (*GtkClipboardClearFunc)(GtkClipboard*, gpointer);

struct GtkClipboard {
  // Set with data: what to call, and the targets offered.
  GtkClipboardGetFunc get = nullptr;
  GtkClipboardClearFunc clear = nullptr;
  gpointer user_data = nullptr;
  std::vector<std::pair<std::string, guint>> targets;
  // Set with gtk_clipboard_set_text.
  std::optional<std::string> text;
};

// Makes the next gtk_clipboard_set_with_data fail, as when GTK cannot take
// the clipboard.
inline bool fake_gtk_refuse_next_set_with_data = false;

inline GtkClipboard* gtk_clipboard_get(GdkAtom) {
  static GtkClipboard clipboard;
  return &clipboard;
}

// What was there is dropped, and its clear function told.
inline void fake_gtk_unset(GtkClipboard* clipboard) {
  const GtkClipboardClearFunc clear = clipboard->clear;
  const gpointer user_data = clipboard->user_data;
  clipboard->get = nullptr;
  clipboard->clear = nullptr;
  clipboard->user_data = nullptr;
  clipboard->targets.clear();
  clipboard->text.reset();
  if (clear) {
    clear(clipboard, user_data);
  }
}

inline gboolean gtk_clipboard_set_with_data(GtkClipboard* clipboard, const GtkTargetEntry* targets, guint count,
                                            GtkClipboardGetFunc get, GtkClipboardClearFunc clear,
                                            gpointer user_data) {
  if (fake_gtk_refuse_next_set_with_data) {
    fake_gtk_refuse_next_set_with_data = false;
    return FALSE;
  }
  fake_gtk_unset(clipboard);
  clipboard->get = get;
  clipboard->clear = clear;
  clipboard->user_data = user_data;
  for (guint i = 0; i < count; ++i) {
    clipboard->targets.emplace_back(targets[i].target, targets[i].info);
  }
  return TRUE;
}

inline void gtk_clipboard_set_text(GtkClipboard* clipboard, const gchar* text, gint length) {
  fake_gtk_unset(clipboard);
  clipboard->text = length < 0 ? std::string(text) : std::string(text, static_cast<size_t>(length));
}

inline void gtk_clipboard_clear(GtkClipboard* clipboard) { fake_gtk_unset(clipboard); }

// Asks the owner for |target|, as another program pasting does.
inline GtkSelectionData* gtk_clipboard_wait_for_contents(GtkClipboard* clipboard, GdkAtom target) {
  for (const auto& [name, info] : clipboard->targets) {
    if (name == target->name) {
      GtkSelectionData* data = new GtkSelectionData{target, std::nullopt};
      clipboard->get(clipboard, data, info, clipboard->user_data);
      if (!data->data) {
        delete data;
        return nullptr;
      }
      return data;
    }
  }
  return nullptr;
}

inline gchar* gtk_clipboard_wait_for_text(GtkClipboard* clipboard) {
  if (clipboard->text) {
    return g_strdup(clipboard->text->c_str());
  }
  GtkSelectionData* data = gtk_clipboard_wait_for_contents(clipboard, gdk_atom_intern_static_string("UTF8_STRING"));
  if (!data) {
    return nullptr;
  }
  gchar* text = g_strdup(data->data->c_str());
  gtk_selection_data_free(data);
  return text;
}

#endif  // FAKE_GTK_GTK_H
