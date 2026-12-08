#ifndef RUNNER_UTF16_FROM_UTF8_H_
#define RUNNER_UTF16_FROM_UTF8_H_

#include <windows.h>

#include <optional>
#include <string>

// The UTF-16 text of |utf8|, as Windows calls take it; nullopt when |utf8| is
// not valid UTF-8. Header-only, so the native tests can build it with their
// fake windows.h.
inline std::optional<std::wstring> Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int length =
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (length <= 0) {
    return std::nullopt;
  }
  std::wstring utf16(length, L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()), utf16.data(),
                          length) != length) {
    return std::nullopt;
  }
  return utf16;
}

#endif  // RUNNER_UTF16_FROM_UTF8_H_
