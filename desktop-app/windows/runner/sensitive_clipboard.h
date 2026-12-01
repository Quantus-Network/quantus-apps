#ifndef RUNNER_SENSITIVE_CLIPBOARD_H_
#define RUNNER_SENSITIVE_CLIPBOARD_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

// Puts a secret such as a recovery phrase on the clipboard for a short time,
// and asks clipboard history not to keep it. SensitiveClipboard in
// lib/services/sensitive_clipboard.dart is the app's side.
//
// The copy carries the formats Windows documents for this: it is excluded
// from clipboard monitors, from clipboard history (Win+V) and from cloud
// clipboard sync. Other clipboard managers may still ignore them: they are a
// request, not a guarantee.
//
// "clear", and closing the window, empty the clipboard only while it still
// holds that copy, so something the user copied since is left alone.
class SensitiveClipboard {
 public:
  // Answers the app on |messenger|. The clipboard is opened as |owner|.
  SensitiveClipboard(flutter::BinaryMessenger* messenger, HWND owner);

  SensitiveClipboard(const SensitiveClipboard&) = delete;
  SensitiveClipboard& operator=(const SensitiveClipboard&) = delete;

  // Empties the clipboard if it still holds the last copy. Returns false, and
  // says in |error| why, when the clipboard could not be emptied; the copy
  // then stays tracked, so a later call tries again.
  bool ClearIfUnchanged(std::string* error);

  // How long closing the window keeps trying to empty the clipboard:
  // kClosingClearAttempts tries, kClosingClearRetryDelayMs apart.
  static constexpr int kClosingClearAttempts = 20;
  static constexpr DWORD kClosingClearRetryDelayMs = 50;

  // ClearIfUnchanged for the closing window, after which nothing is left to
  // try again. So while the clipboard cannot be emptied, as when another
  // program has it open for a moment, this waits and tries again, for under a
  // second in all. Returns false, and says in |error| why, when that was not
  // enough; the copy is then left on the clipboard.
  bool ClearIfUnchangedBeforeClosing(std::string* error);

 private:
  // Copies |utf8_text|, or says in |error| why it could not.
  bool Copy(const std::string& utf8_text, std::string* error);

  HWND owner_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // The clipboard's sequence number just after the last copy, until that copy
  // is cleared or something else replaces it. A copy or clear that fails
  // before it empties the clipboard leaves this as it was.
  std::optional<DWORD> copied_sequence_;
};

#endif  // RUNNER_SENSITIVE_CLIPBOARD_H_
