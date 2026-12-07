#include "open_url_helper.h"

bool IsOpenUrlRequest(const wchar_t*, std::wstring*) {
  return false;
}

bool OpenUrlCommandLine(const std::wstring&, const std::wstring&, std::wstring*) {
  return false;
}

DWORD OpenUrlWithTheShell(const std::wstring&) {
  return ERROR_CALL_NOT_IMPLEMENTED;
}
