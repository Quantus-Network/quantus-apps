// The part of the Win32 API that windows/runner/sensitive_clipboard.cpp uses,
// so it can be tested on any platform. The test defines the functions, and
// answers them from a clipboard of its own. CI's Windows build compiles the
// runner against the real header.
#ifndef FAKE_WINDOWS_WINDOWS_H
#define FAKE_WINDOWS_WINDOWS_H

#include <cstddef>
#include <cstdint>

typedef int BOOL;
typedef unsigned int UINT;
typedef uint32_t DWORD;
typedef size_t SIZE_T;
typedef void* HANDLE;
typedef HANDLE HGLOBAL;
struct HWND__ {
  int unused;
};
typedef HWND__* HWND;

#define CP_UTF8 65001
#define MB_ERR_INVALID_CHARS 0x00000008
#define GMEM_MOVEABLE 0x0002
#define CF_UNICODETEXT 13
#define ERROR_ACCESS_DENIED 5

BOOL OpenClipboard(HWND new_owner);
BOOL CloseClipboard();
BOOL EmptyClipboard();
HANDLE SetClipboardData(UINT format, HANDLE memory);
DWORD GetClipboardSequenceNumber();
HWND GetClipboardOwner();
UINT RegisterClipboardFormatW(const wchar_t* name);

HGLOBAL GlobalAlloc(UINT flags, SIZE_T bytes);
void* GlobalLock(HGLOBAL memory);
BOOL GlobalUnlock(HGLOBAL memory);
HGLOBAL GlobalFree(HGLOBAL memory);

DWORD GetLastError();
int MultiByteToWideChar(UINT code_page, DWORD flags, const char* text, int text_length, wchar_t* wide,
                        int wide_length);
void Sleep(DWORD milliseconds);

#endif  // FAKE_WINDOWS_WINDOWS_H
