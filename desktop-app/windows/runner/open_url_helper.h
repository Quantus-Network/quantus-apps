#ifndef RUNNER_OPEN_URL_HELPER_H_
#define RUNNER_OPEN_URL_HELPER_H_

#include <windows.h>

#include <string>

// The app opens a link by starting itself as `<exe> --open-url <url>` with
// the usual rules (StartProgramWithUsualRules), so that the browser Windows
// starts for the link gets them too. That instance opens the link and ends:
// it never protects itself, holds no secret and shows no window.

// Whether |command_line|, as GetCommandLineW gives it, asks for exactly that;
// sets |url| when it does.
bool IsOpenUrlRequest(const wchar_t* command_line, std::wstring* url);

// The command line that starts |exe| to open |url|. False when |url| has a
// quote, which a command line cannot carry as part of one argument.
bool OpenUrlCommandLine(const std::wstring& exe, const std::wstring& url, std::wstring* command_line);

// Has Windows open |url| with the program set for it. Returns what the
// instance exits with: 0 when a program opened it, else the Windows error.
DWORD OpenUrlWithTheShell(const std::wstring& url);

#endif  // RUNNER_OPEN_URL_HELPER_H_
