// How the Windows runner clears a copied secret as its window closes, while
// another program may have the clipboard open. The Win32 calls answer from the
// fake clipboard below, so it runs anywhere, under the sanitizers:
//
//   c++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=undefined \
//     -I test/native/fake_windows -I test/native/fake_flutter -I windows/runner \
//     test/native/sensitive_clipboard_test.cpp windows/runner/sensitive_clipboard.cpp \
//     -o /tmp/sensitive_clipboard_test && /tmp/sensitive_clipboard_test
#include <any>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <string>
#include <utility>

#include "sensitive_clipboard.h"

static int failures = 0;

#define CHECK(condition)                                          \
  do {                                                            \
    if (!(condition)) {                                           \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                 \
    }                                                             \
  } while (false)

namespace {

HWND__ app_window_storage;
HWND__ another_window_storage;
const HWND kAppWindow = &app_window_storage;
const HWND kAnotherWindow = &another_window_storage;

const DWORD kNever = std::numeric_limits<DWORD>::max();

// The clipboard as Windows keeps it, as far as SensitiveClipboard can tell,
// and what another program does with it meanwhile. One at a time.
class FakeClipboard {
 public:
  FakeClipboard() { current = this; }

  ~FakeClipboard() {
    FreeContents();
    current = nullptr;
  }

  FakeClipboard(const FakeClipboard&) = delete;
  FakeClipboard& operator=(const FakeClipboard&) = delete;

  // Another program opens the clipboard, and closes it once the app has
  // waited |milliseconds| (kNever: it never does). Just before closing it
  // does |before_letting_go|.
  void IsHeldByAnotherProgramFor(DWORD milliseconds, std::function<void()> before_letting_go = nullptr) {
    held_by_another_until_ms = milliseconds;
    before_another_lets_go = std::move(before_letting_go);
  }

  // Another program copies text of its own, as a program does: it empties the
  // clipboard, which makes it the owner, and puts its text there.
  void AnotherProgramCopies() {
    FreeContents();
    owner = kAnotherWindow;
    contents[CF_UNICODETEXT] = std::malloc(sizeof(wchar_t));
    sequence += 3;
  }

  bool HoldsTheAppsCopy() const { return owner == kAppWindow && contents.count(CF_UNICODETEXT) == 1; }
  bool HoldsAnotherProgramsCopy() const { return owner == kAnotherWindow && contents.count(CF_UNICODETEXT) == 1; }

  void FreeContents() {
    for (const auto& entry : contents) {
      std::free(entry.second);
    }
    contents.clear();
  }

  static FakeClipboard* current;

  bool is_open = false;
  HWND opened_by = nullptr;
  HWND owner = nullptr;
  DWORD sequence = 100;
  std::map<UINT, HANDLE> contents;
  bool text_was_put_since_opening = false;
  DWORD last_error = 0;

  DWORD held_by_another_until_ms = 0;
  std::function<void()> before_another_lets_go;
  int empties_to_fail = 0;

  int open_attempts = 0;
  int opens = 0;
  int closes = 0;
  DWORD waited_ms = 0;
};

FakeClipboard* FakeClipboard::current = nullptr;

struct Reply {
  bool succeeded = false;
  std::string error_code;
  std::string error_message;
};

class RecordingResult : public flutter::MethodResult<flutter::EncodableValue> {
 public:
  explicit RecordingResult(Reply* reply) : reply_(reply) {}

 protected:
  void SuccessInternal(const flutter::EncodableValue*) override { reply_->succeeded = true; }
  void ErrorInternal(const std::string& error_code, const std::string& error_message,
                     const flutter::EncodableValue*) override {
    reply_->error_code = error_code;
    reply_->error_message = error_message;
  }
  void NotImplementedInternal() override { reply_->error_code = "not implemented"; }

 private:
  Reply* reply_;
};

// The runner's side of the channel, and the app calling it.
class App {
 public:
  Reply Copy(const std::string& text) {
    flutter::EncodableMap arguments;
    arguments.emplace(flutter::EncodableValue("text"), flutter::EncodableValue(text));
    return Call("copy", std::make_unique<flutter::EncodableValue>(std::move(arguments)));
  }

  Reply Clear() { return Call("clear", nullptr); }

  SensitiveClipboard& clipboard() { return clipboard_; }

 private:
  Reply Call(const std::string& method, std::unique_ptr<flutter::EncodableValue> arguments) {
    const auto handler = std::any_cast<flutter::MethodCallHandler<flutter::EncodableValue>>(
        messenger_.method_call_handlers.at("app.quantus/sensitive_clipboard"));
    Reply reply;
    handler(flutter::MethodCall<flutter::EncodableValue>(method, std::move(arguments)),
            std::make_unique<RecordingResult>(&reply));
    return reply;
  }

  flutter::BinaryMessenger messenger_;
  SensitiveClipboard clipboard_{&messenger_, kAppWindow};
};

void TestClosingClearsTheCopyOnceAnotherProgramLetsGoOfTheClipboard() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  CHECK(clipboard.HoldsTheAppsCopy());
  clipboard.IsHeldByAnotherProgramFor(120);

  std::string error;
  CHECK(app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(clipboard.contents.empty());
  CHECK(clipboard.waited_ms >= 120);
  CHECK(clipboard.opens == clipboard.closes);
}

void TestClosingLeavesAloneWhatAnotherProgramCopiedWhileItHadTheClipboard() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  clipboard.IsHeldByAnotherProgramFor(120, [&clipboard] { clipboard.AnotherProgramCopies(); });

  std::string error;
  CHECK(app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(clipboard.HoldsAnotherProgramsCopy());
  CHECK(clipboard.opens == clipboard.closes);
}

void TestClosingTriesAgainWhenEmptyingTheClipboardFails() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  clipboard.empties_to_fail = 1;

  std::string error;
  CHECK(app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(clipboard.contents.empty());
  CHECK(clipboard.opens == clipboard.closes);
}

void TestClosingGivesUpAtItsLimitAndSaysWhy() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  const int attempts_before = clipboard.open_attempts;
  clipboard.IsHeldByAnotherProgramFor(kNever);

  std::string error;
  CHECK(!app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(error == "OpenClipboard failed (error 5)");
  CHECK(clipboard.open_attempts - attempts_before == SensitiveClipboard::kClosingClearAttempts);
  CHECK(clipboard.waited_ms ==
        (SensitiveClipboard::kClosingClearAttempts - 1) * SensitiveClipboard::kClosingClearRetryDelayMs);
  CHECK(clipboard.waited_ms <= 1000);
}

void TestClosingWithNothingCopiedNeitherOpensTheClipboardNorWaits() {
  FakeClipboard clipboard;
  App app;
  clipboard.IsHeldByAnotherProgramFor(kNever);

  std::string error;
  CHECK(app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(clipboard.open_attempts == 0);
  CHECK(clipboard.waited_ms == 0);
}

void TestClosingAfterTheCopyWasClearedDoesNotWait() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  CHECK(app.Clear().succeeded);
  CHECK(clipboard.contents.empty());
  clipboard.IsHeldByAnotherProgramFor(kNever);

  std::string error;
  CHECK(app.clipboard().ClearIfUnchangedBeforeClosing(&error));

  CHECK(clipboard.waited_ms == 0);
}

// The app's own clear stays one try: the app tries again later by itself, and
// the copy stays tracked for it.
void TestAClearFromTheAppFailsAtOnceAndASecondOneStillClearsTheCopy() {
  FakeClipboard clipboard;
  App app;
  CHECK(app.Copy("secret words").succeeded);
  clipboard.IsHeldByAnotherProgramFor(kNever);

  const Reply held = app.Clear();
  CHECK(!held.succeeded);
  CHECK(held.error_code == "clipboard");
  CHECK(held.error_message == "OpenClipboard failed (error 5)");
  CHECK(clipboard.waited_ms == 0);
  CHECK(clipboard.HoldsTheAppsCopy());

  clipboard.IsHeldByAnotherProgramFor(0);
  CHECK(app.Clear().succeeded);
  CHECK(clipboard.contents.empty());
}

}  // namespace

BOOL OpenClipboard(HWND new_owner) {
  FakeClipboard* clipboard = FakeClipboard::current;
  clipboard->open_attempts++;
  if (clipboard->held_by_another_until_ms != 0 || clipboard->is_open) {
    clipboard->last_error = ERROR_ACCESS_DENIED;
    return 0;
  }
  clipboard->is_open = true;
  clipboard->opened_by = new_owner;
  clipboard->text_was_put_since_opening = false;
  clipboard->opens++;
  return 1;
}

BOOL CloseClipboard() {
  FakeClipboard* clipboard = FakeClipboard::current;
  CHECK(clipboard->is_open);
  clipboard->is_open = false;
  clipboard->closes++;
  if (clipboard->text_was_put_since_opening) {
    // Windows adds the text formats it derives from CF_UNICODETEXT.
    clipboard->sequence++;
  }
  return 1;
}

BOOL EmptyClipboard() {
  FakeClipboard* clipboard = FakeClipboard::current;
  CHECK(clipboard->is_open);
  if (clipboard->empties_to_fail > 0) {
    clipboard->empties_to_fail--;
    clipboard->last_error = ERROR_ACCESS_DENIED;
    return 0;
  }
  clipboard->FreeContents();
  clipboard->owner = clipboard->opened_by;
  clipboard->sequence++;
  return 1;
}

HANDLE SetClipboardData(UINT format, HANDLE memory) {
  FakeClipboard* clipboard = FakeClipboard::current;
  CHECK(clipboard->is_open);
  CHECK(clipboard->contents.count(format) == 0);
  clipboard->contents[format] = memory;
  clipboard->sequence++;
  if (format == CF_UNICODETEXT) {
    clipboard->text_was_put_since_opening = true;
  }
  return memory;
}

DWORD GetClipboardSequenceNumber() { return FakeClipboard::current->sequence; }

HWND GetClipboardOwner() { return FakeClipboard::current->owner; }

UINT RegisterClipboardFormatW(const wchar_t* name) {
  static std::map<std::wstring, UINT> formats;
  const auto found = formats.find(name);
  if (found != formats.end()) {
    return found->second;
  }
  const UINT format = 0xC000 + static_cast<UINT>(formats.size());
  formats[name] = format;
  return format;
}

HGLOBAL GlobalAlloc(UINT, SIZE_T bytes) { return std::malloc(bytes); }

void* GlobalLock(HGLOBAL memory) { return memory; }

BOOL GlobalUnlock(HGLOBAL) { return 1; }

HGLOBAL GlobalFree(HGLOBAL memory) {
  std::free(memory);
  return nullptr;
}

DWORD GetLastError() { return FakeClipboard::current->last_error; }

// Enough for the plain text these tests copy: one wide character a byte.
int MultiByteToWideChar(UINT, DWORD, const char* text, int text_length, wchar_t* wide, int wide_length) {
  if (wide_length == 0) {
    return text_length;
  }
  for (int i = 0; i < text_length; i++) {
    wide[i] = static_cast<unsigned char>(text[i]);
  }
  return text_length;
}

void Sleep(DWORD milliseconds) {
  FakeClipboard* clipboard = FakeClipboard::current;
  clipboard->waited_ms += milliseconds;
  if (clipboard->held_by_another_until_ms != 0 && clipboard->waited_ms >= clipboard->held_by_another_until_ms) {
    if (clipboard->before_another_lets_go) {
      clipboard->before_another_lets_go();
      clipboard->before_another_lets_go = nullptr;
    }
    clipboard->held_by_another_until_ms = 0;
  }
}

int main() {
  TestClosingClearsTheCopyOnceAnotherProgramLetsGoOfTheClipboard();
  TestClosingLeavesAloneWhatAnotherProgramCopiedWhileItHadTheClipboard();
  TestClosingTriesAgainWhenEmptyingTheClipboardFails();
  TestClosingGivesUpAtItsLimitAndSaysWhy();
  TestClosingWithNothingCopiedNeitherOpensTheClipboardNorWaits();
  TestClosingAfterTheCopyWasClearedDoesNotWait();
  TestAClearFromTheAppFailsAtOnceAndASecondOneStillClearsTheCopy();
  if (failures > 0) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All sensitive clipboard checks passed\n");
  return 0;
}
