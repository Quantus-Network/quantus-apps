#include "open_url_helper.h"

#include <objbase.h>
#include <shellapi.h>

#include <cwchar>

namespace {

constexpr wchar_t kOpenUrlFlag[] = L"--open-url";

}  // namespace

bool IsOpenUrlRequest(const wchar_t* command_line, std::wstring* url) {
  int count = 0;
  wchar_t** arguments = ::CommandLineToArgvW(command_line, &count);
  if (arguments == nullptr) {
    return false;
  }
  bool request = count == 3 && std::wcscmp(arguments[1], kOpenUrlFlag) == 0;
  if (request) {
    *url = arguments[2];
  }
  ::LocalFree(arguments);
  return request;
}

bool OpenUrlCommandLine(const std::wstring& exe, const std::wstring& url, std::wstring* command_line) {
  if (exe.find(L'"') != std::wstring::npos || url.find(L'"') != std::wstring::npos) {
    return false;
  }
  // Backslashes right before the closing quote would make it part of the
  // argument; doubled, they stand for themselves. Any other backslash already
  // does.
  std::wstring argument = url;
  size_t last_other = argument.find_last_not_of(L'\\');
  size_t trailing = last_other == std::wstring::npos ? argument.size() : argument.size() - last_other - 1;
  argument.append(trailing, L'\\');
  *command_line = L"\"" + exe + L"\" " + kOpenUrlFlag + L" \"" + argument + L"\"";
  return true;
}

DWORD OpenUrlWithTheShell(const std::wstring& url) {
  // The shell may hand the link to COM objects.
  HRESULT com = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  if (FAILED(com)) {
    return static_cast<DWORD>(com);
  }
  SHELLEXECUTEINFOW info = {};
  info.cbSize = sizeof(info);
  // This instance ends right after, so the shell must be done by then.
  info.fMask = SEE_MASK_NOASYNC;
  info.lpVerb = L"open";
  info.lpFile = url.c_str();
  info.nShow = SW_SHOWNORMAL;
  DWORD result = ERROR_SUCCESS;
  if (!::ShellExecuteExW(&info)) {
    result = ::GetLastError();
    // It failed without saying why; still a failure.
    if (result == ERROR_SUCCESS) {
      result = ERROR_GEN_FAILURE;
    }
  }
  ::CoUninitialize();
  return result;
}
