// Whether other programs of the same user can still open the app's process,
// its threads or its token once it protects itself. It needs the real
// Windows, so only CI's Windows job runs it, in a Visual Studio developer
// prompt:
//
//   cl /nologo /std:c++17 /W4 /WX /EHsc /DNOMINMAX /DUNICODE /D_UNICODE /I windows\runner ^
//     test\native\windows_process_protection_test.cpp windows\runner\process_protection.cpp ^
//     windows\runner\open_url_helper.cpp advapi32.lib shell32.lib ole32.lib user32.lib ^
//     /Fe:%TEMP%\windows_process_protection_test.exe
//   %TEMP%\windows_process_protection_test.exe
//
// windows_hook_target.exe and windows_hook_probe.dll (see their sources) must
// be built next to it, and windows_hook_probe.dll a second time as
// windows_unsigned_copy.dll: a DLL nobody signed, which this program has not
// loaded before it protects itself.
//
// Each check starts a copy of this program as a probe: another program of
// the same user, which opens this process, one of its threads or its token
// with the rights it is given, or hooks a window. Once this program is
// protected it starts programs as the app does, with the usual rules, so a
// probe is an ordinary program of the user. Lines starting with NOTE record
// what the protection changes for the app itself and for the programs it
// starts.
#include <windows.h>

#include <aclapi.h>
#include <sddl.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <string>
#include <vector>

#include "open_url_helper.h"
#include "process_protection.h"

static int failures = 0;

// Set once this program has protected itself.
static bool app_protected = false;

#define CHECK(condition)                                                   \
  do {                                                                     \
    if (!(condition)) {                                                    \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                          \
    }                                                                      \
  } while (false)

namespace {

// What a probe exits with besides a Windows error code from OpenProcess,
// OpenThread or OpenProcessToken (ERROR_ACCESS_DENIED when it is refused).
constexpr DWORD kProbeOpened = 0;
constexpr DWORD kProbeReadFailed = 0x10001;
constexpr DWORD kProbeSetupFailed = 0x10002;
// What RunProgram returns for a program that did not end in time.
constexpr DWORD kProgramTimedOut = 0x10003;
constexpr DWORD kProgramTimeoutMs = 60000;

// What a test thread ends with.
constexpr DWORD kWorkerExitCode = 7;

// What windows_hook_target.exe exits with.
constexpr DWORD kTargetHookLoaded = 0x20001;
constexpr DWORD kTargetHookNotLoaded = 0x20002;
constexpr DWORD kTargetSetupFailed = 0x20003;
// What a hook probe exits with when Windows refused the hook itself;
// otherwise it exits with the count of events it was sent.
constexpr DWORD kHookCallFailed = 0x20004;
constexpr DWORD kHookWaitMs = 30000;

// What a probe that may read memory looks for in this process.
const char kMarker[] = "quantus-process-protection-marker";

// Each lets a program pause one of the app's threads, read or change its
// registers (and so run the app's code its own way), run it as someone else,
// or rewrite its rules.
const DWORD kThreadTakeoverRights[] = {
    THREAD_SUSPEND_RESUME,
    THREAD_GET_CONTEXT,
    THREAD_SET_CONTEXT,
    THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_SET_CONTEXT,
    THREAD_QUERY_INFORMATION,
    THREAD_SET_INFORMATION,
    THREAD_SET_LIMITED_INFORMATION,
    THREAD_SET_THREAD_TOKEN,
    THREAD_IMPERSONATE,
    THREAD_DIRECT_IMPERSONATION,
    THREAD_ALL_ACCESS,
    WRITE_DAC,
    WRITE_OWNER,
};

// A probe stands for an ordinary program, so it drops the privileges that let
// administrators open any process or thread (debug) or take it over (take
// ownership). CI runs as an administrator.
bool DropPrivilege(const wchar_t* name) {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_PRIVILEGES privileges = {};
  privileges.PrivilegeCount = 1;
  privileges.Privileges[0].Attributes = SE_PRIVILEGE_REMOVED;
  bool dropped = ::LookupPrivilegeValueW(nullptr, name, &privileges.Privileges[0].Luid) &&
                 ::AdjustTokenPrivileges(token, FALSE, &privileges, 0, nullptr, nullptr);
  // ERROR_NOT_ALL_ASSIGNED: the token never held it.
  DWORD error = ::GetLastError();
  ::CloseHandle(token);
  return dropped && (error == ERROR_SUCCESS || error == ERROR_NOT_ALL_ASSIGNED);
}

// probe <pid> <access> [<marker address>]: opens the process.
// probe-thread <tid> <access>: opens the thread.
// probe-token <pid> <access>: opens the process's token.
int RunProbe(int argc, wchar_t** argv) {
  if (argc != 4 && argc != 5) {
    return static_cast<int>(kProbeSetupFailed);
  }
  if (!DropPrivilege(L"SeDebugPrivilege") || !DropPrivilege(L"SeTakeOwnershipPrivilege")) {
    return static_cast<int>(kProbeSetupFailed);
  }
  DWORD id = static_cast<DWORD>(std::wcstoul(argv[2], nullptr, 16));
  DWORD access = static_cast<DWORD>(std::wcstoul(argv[3], nullptr, 16));

  if (std::wcscmp(argv[1], L"probe-thread") == 0) {
    HANDLE thread = ::OpenThread(access, FALSE, id);
    if (thread == nullptr) {
      return static_cast<int>(::GetLastError());
    }
    ::CloseHandle(thread);
    return static_cast<int>(kProbeOpened);
  }

  if (std::wcscmp(argv[1], L"probe-token") == 0) {
    HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id);
    if (process == nullptr) {
      return static_cast<int>(kProbeSetupFailed);
    }
    HANDLE token = nullptr;
    BOOL opened = ::OpenProcessToken(process, access, &token);
    DWORD error = ::GetLastError();
    ::CloseHandle(process);
    if (!opened) {
      return static_cast<int>(error);
    }
    ::CloseHandle(token);
    return static_cast<int>(kProbeOpened);
  }

  HANDLE process = ::OpenProcess(access, FALSE, id);
  if (process == nullptr) {
    return static_cast<int>(::GetLastError());
  }
  DWORD result = kProbeOpened;
  if (argc == 5) {
    auto address = reinterpret_cast<const void*>(static_cast<uintptr_t>(std::wcstoull(argv[4], nullptr, 16)));
    char copied[sizeof(kMarker)] = {};
    SIZE_T length = 0;
    if (!::ReadProcessMemory(process, address, copied, sizeof(copied), &length) || length != sizeof(copied) ||
        std::memcmp(copied, kMarker, sizeof(copied)) != 0) {
      result = kProbeReadFailed;
    }
  }
  ::CloseHandle(process);
  return static_cast<int>(result);
}

std::wstring ThisProgram() {
  wchar_t path[MAX_PATH];
  DWORD path_length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (path_length == 0 || path_length == MAX_PATH) {
    std::printf("Could not find this program's path (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  return path;
}

std::wstring SystemProgram(const wchar_t* relative_path) {
  wchar_t directory[MAX_PATH];
  UINT length = ::GetSystemDirectoryW(directory, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    std::printf("Could not find the system folder (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  return std::wstring(directory) + L"\\" + relative_path;
}

// How a program is started: as the app starts programs (with the usual rules
// once it is protected), or with a plain CreateProcessW.
enum class Start { kAsTheApp, kPlain };

// Starts |path| with |arguments| as a program of the same user, without
// waiting for it. With |share_output| it writes into this program's output.
// The caller closes the handles in the result.
PROCESS_INFORMATION StartProgram(const std::wstring& path, const std::wstring& arguments, bool share_output,
                                 Start start) {
  std::wstring command_line = L"\"" + path + L"\" " + arguments;
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  if (share_output) {
    std::fflush(stdout);
    HANDLE output = ::GetStdHandle(STD_OUTPUT_HANDLE);
    if (!::SetHandleInformation(output, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)) {
      std::printf("Could not share the output (error %lu)\n", ::GetLastError());
      std::exit(1);
    }
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdOutput = output;
    startup.hStdError = output;
  }
  PROCESS_INFORMATION program = {};
  if (app_protected && start == Start::kAsTheApp) {
    DWORD error = ERROR_SUCCESS;
    if (!StartProgramWithUsualRules(path, command_line, share_output, &startup, &program, &error)) {
      std::printf("Could not start %ls with the usual rules (error %lu)\n", path.c_str(), error);
      std::exit(1);
    }
  } else if (!::CreateProcessW(path.c_str(), command_line.data(), nullptr, nullptr, share_output ? TRUE : FALSE, 0,
                               nullptr, nullptr, &startup, &program)) {
    std::printf("Could not start %ls (error %lu)\n", path.c_str(), ::GetLastError());
    std::exit(1);
  }
  return program;
}

// Starts |path| with |arguments| as a program of the same user and returns
// what it exited with. With |share_output| it writes into this program's
// output.
DWORD RunProgram(const std::wstring& path, const std::wstring& arguments, bool share_output = false,
                 Start start = Start::kAsTheApp) {
  PROCESS_INFORMATION program = StartProgram(path, arguments, share_output, start);
  DWORD exit_code = kProgramTimedOut;
  if (::WaitForSingleObject(program.hProcess, kProgramTimeoutMs) == WAIT_OBJECT_0) {
    ::GetExitCodeProcess(program.hProcess, &exit_code);
  } else {
    std::printf("%ls did not end within %lu ms\n", path.c_str(), kProgramTimeoutMs);
    ::TerminateProcess(program.hProcess, kProgramTimedOut);
  }
  ::CloseHandle(program.hThread);
  ::CloseHandle(program.hProcess);
  return exit_code;
}

DWORD StartProbe(const std::wstring& arguments) {
  DWORD exit_code = RunProgram(ThisProgram(), arguments);
  if (exit_code == kProbeSetupFailed || exit_code == kProgramTimedOut) {
    std::printf("A probe could not set itself up or did not end\n");
    std::exit(1);
  }
  return exit_code;
}

std::wstring Hex(unsigned long long value) {
  wchar_t text[32];
  std::swprintf(text, 32, L"%llx", value);
  return text;
}

// Starts a probe against this process and returns what it exited with.
DWORD Probe(DWORD access, bool read_marker = false) {
  std::wstring arguments = L"probe " + Hex(::GetCurrentProcessId()) + L" " + Hex(access);
  if (read_marker) {
    arguments += L" " + Hex(static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(kMarker)));
  }
  return StartProbe(arguments);
}

DWORD ProbeThread(DWORD thread_id, DWORD access) {
  return StartProbe(L"probe-thread " + Hex(thread_id) + L" " + Hex(access));
}

DWORD ProbeToken(DWORD access) {
  return StartProbe(L"probe-token " + Hex(::GetCurrentProcessId()) + L" " + Hex(access));
}

// A file CI builds next to this program.
std::wstring BesideThisProgram(const wchar_t* name) {
  std::wstring path = ThisProgram();
  return path.substr(0, path.find_last_of(L'\\') + 1) + name;
}

// How another program hooks the app's window: an in-context event hook
// (SetWinEventHook), which takes only the process's ID, or a message hook on
// its thread (SetWindowsHookEx). Either way Windows loads the hook's DLL into
// the app, unless the app stops it.
enum class Hook { kEvent, kMessage };

const char* HookName(Hook hook) {
  return hook == Hook::kEvent ? "an in-context event hook" : "a message hook";
}

// hook-probe <event|message> <pid> <tid> <hooked event> <stop event>: hooks
// the process's window (event) or its thread (message) with
// windows_hook_probe.dll, sets <hooked event>, then answers messages until
// <stop event>. Exits with the count of events Windows sent it here, or
// kHookCallFailed.
int RunHookProbe(int argc, wchar_t** argv) {
  if (argc != 7 || !DropPrivilege(L"SeDebugPrivilege") || !DropPrivilege(L"SeTakeOwnershipPrivilege")) {
    return static_cast<int>(kProbeSetupFailed);
  }
  const Hook hook = std::wcscmp(argv[2], L"event") == 0 ? Hook::kEvent : Hook::kMessage;
  const DWORD process_id = static_cast<DWORD>(std::wcstoul(argv[3], nullptr, 16));
  const DWORD thread_id = static_cast<DWORD>(std::wcstoul(argv[4], nullptr, 16));
  HANDLE hooked = ::OpenEventW(EVENT_MODIFY_STATE, FALSE, argv[5]);
  HANDLE stop = ::OpenEventW(SYNCHRONIZE, FALSE, argv[6]);
  HMODULE dll = ::LoadLibraryW(BesideThisProgram(L"windows_hook_probe.dll").c_str());
  if (hooked == nullptr || stop == nullptr || dll == nullptr) {
    return static_cast<int>(kProbeSetupFailed);
  }
  auto win_event = reinterpret_cast<WINEVENTPROC>(::GetProcAddress(dll, "ProbeWinEvent"));
  auto message_hook = reinterpret_cast<HOOKPROC>(::GetProcAddress(dll, "ProbeMessageHook"));
  auto events_seen = reinterpret_cast<LONG (*)()>(::GetProcAddress(dll, "ProbeEventsSeen"));
  if (win_event == nullptr || message_hook == nullptr || events_seen == nullptr) {
    return static_cast<int>(kProbeSetupFailed);
  }

  HWINEVENTHOOK event_hook = nullptr;
  HHOOK message_hook_handle = nullptr;
  if (hook == Hook::kEvent) {
    event_hook = ::SetWinEventHook(EVENT_MIN, EVENT_MAX, dll, win_event, process_id, 0, WINEVENT_INCONTEXT);
  } else {
    message_hook_handle = ::SetWindowsHookExW(WH_GETMESSAGE, message_hook, dll, thread_id);
  }
  if (event_hook == nullptr && message_hook_handle == nullptr) {
    std::printf("NOTE: Windows refused %s on the window (error %lu)\n", HookName(hook), ::GetLastError());
    std::fflush(stdout);
    return static_cast<int>(kHookCallFailed);
  }
  if (!::SetEvent(hooked)) {
    return static_cast<int>(kProbeSetupFailed);
  }
  for (;;) {
    DWORD result = ::MsgWaitForMultipleObjects(1, &stop, FALSE, kProgramTimeoutMs, QS_ALLINPUT);
    if (result != WAIT_OBJECT_0 + 1) {
      break;
    }
    MSG message;
    while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      ::TranslateMessage(&message);
      ::DispatchMessageW(&message);
    }
  }
  if (event_hook != nullptr) {
    ::UnhookWinEvent(event_hook);
  }
  if (message_hook_handle != nullptr) {
    ::UnhookWindowsHookEx(message_hook_handle);
  }
  LONG seen = events_seen();
  return seen > 0xFFFF ? 0xFFFF : static_cast<int>(seen);
}

HANDLE CreateNamedEvent(const std::wstring& name) {
  HANDLE event = ::CreateEventW(nullptr, TRUE, FALSE, name.c_str());
  if (event == nullptr) {
    std::printf("Could not create the event %ls (error %lu)\n", name.c_str(), ::GetLastError());
    std::exit(1);
  }
  return event;
}

// Waits for |event|, or for |program| to end first. Returns whether the event
// came.
bool WaitForEventOrEnd(HANDLE event, HANDLE program) {
  HANDLE handles[] = {event, program};
  return ::WaitForMultipleObjects(2, handles, FALSE, kHookWaitMs) == WAIT_OBJECT_0;
}

DWORD WaitForExit(const PROCESS_INFORMATION& program, const char* what) {
  DWORD exit_code = kProgramTimedOut;
  if (::WaitForSingleObject(program.hProcess, kHookWaitMs) == WAIT_OBJECT_0) {
    ::GetExitCodeProcess(program.hProcess, &exit_code);
  } else {
    std::printf("%s did not end within %lu ms\n", what, kHookWaitMs);
    ::TerminateProcess(program.hProcess, kProgramTimedOut);
  }
  ::CloseHandle(program.hThread);
  ::CloseHandle(program.hProcess);
  return exit_code;
}

struct HookOutcome {
  // What windows_hook_target.exe exited with.
  DWORD target = kTargetSetupFailed;
  // What the hook probe exited with: the events Windows sent it in its own
  // process, or kHookCallFailed.
  DWORD probe = kProbeSetupFailed;
};

// Starts windows_hook_target.exe, which protects itself first when
// |protect_target|; once its window exists, a hook probe hooks it; then the
// window sends events and reads messages, and says whether the hook's DLL got
// loaded into it. Runs before this program protects itself, so both start as
// ordinary programs of the user.
HookOutcome HookTheWindow(Hook hook, bool protect_target) {
  if (app_protected) {
    std::printf("The hook checks must run before this program protects itself\n");
    std::exit(1);
  }
  static int hook_count = 0;
  hook_count++;
  const std::wstring prefix =
      L"Local\\quantus-hook-" + Hex(::GetCurrentProcessId()) + L"-" + std::to_wstring(hook_count);
  const std::wstring ready_name = prefix + L"-ready";
  const std::wstring go_name = prefix + L"-go";
  const std::wstring hooked_name = prefix + L"-hooked";
  const std::wstring stop_name = prefix + L"-stop";
  HANDLE ready = CreateNamedEvent(ready_name);
  HANDLE go = CreateNamedEvent(go_name);
  HANDLE hooked = CreateNamedEvent(hooked_name);
  HANDLE stop = CreateNamedEvent(stop_name);

  HookOutcome outcome;
  PROCESS_INFORMATION target =
      StartProgram(BesideThisProgram(L"windows_hook_target.exe"),
                   std::wstring(protect_target ? L"protected " : L"plain ") + ready_name + L" " + go_name,
                   /*share_output=*/false, Start::kPlain);
  if (!WaitForEventOrEnd(ready, target.hProcess)) {
    std::printf("The hook target did not open its window (exit code 0x%lx)\n", WaitForExit(target, "The hook target"));
    std::exit(1);
  }
  PROCESS_INFORMATION probe =
      StartProgram(ThisProgram(),
                   std::wstring(L"hook-probe ") + (hook == Hook::kEvent ? L"event " : L"message ") +
                       Hex(target.dwProcessId) + L" " + Hex(target.dwThreadId) + L" " + hooked_name + L" " + stop_name,
                   /*share_output=*/true, Start::kPlain);
  if (!WaitForEventOrEnd(hooked, probe.hProcess)) {
    DWORD probe_exit = WaitForExit(probe, "The hook probe");
    if (probe_exit != kHookCallFailed) {
      std::printf("The hook probe could not set itself up (exit code 0x%lx)\n", probe_exit);
      std::exit(1);
    }
    // Windows refused the hook: the window still runs, and says whether
    // anything got loaded.
    ::SetEvent(go);
    outcome.target = WaitForExit(target, "The hook target");
    outcome.probe = kHookCallFailed;
  } else {
    ::SetEvent(go);
    outcome.target = WaitForExit(target, "The hook target");
    ::SetEvent(stop);
    outcome.probe = WaitForExit(probe, "The hook probe");
  }
  if (outcome.target == kTargetSetupFailed || outcome.target == kProgramTimedOut) {
    std::printf("The hook target could not set itself up or did not end (exit code 0x%lx)\n", outcome.target);
    std::exit(1);
  }
  ::CloseHandle(ready);
  ::CloseHandle(go);
  ::CloseHandle(hooked);
  ::CloseHandle(stop);
  return outcome;
}

const char* TargetOutcome(DWORD target) {
  return target == kTargetHookLoaded ? "loaded" : target == kTargetHookNotLoaded ? "not loaded" : "unknown";
}

// A thread of this process that waits until it is told to stop, as the app's
// engine and plugin threads do.
struct Worker {
  HANDLE handle = nullptr;
  DWORD id = 0;
  HANDLE ready = nullptr;
  HANDLE stop = nullptr;
  // What the thread could do to itself.
  bool set_own_priority = false;
  HRESULT set_own_description = E_FAIL;
};

DWORD WINAPI RunWorker(void* parameter) {
  auto worker = static_cast<Worker*>(parameter);
  HANDLE self = ::GetCurrentThread();
  worker->set_own_priority =
      ::SetThreadPriority(self, THREAD_PRIORITY_ABOVE_NORMAL) && ::SetThreadPriority(self, THREAD_PRIORITY_NORMAL);
  worker->set_own_description = ::SetThreadDescription(self, L"protection test worker");
  ::SetEvent(worker->ready);
  ::WaitForSingleObject(worker->stop, INFINITE);
  return kWorkerExitCode;
}

void StartWorker(Worker* worker) {
  worker->ready = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  worker->stop = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (worker->ready == nullptr || worker->stop == nullptr) {
    std::printf("Could not create a worker's events (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  worker->handle = ::CreateThread(nullptr, 0, RunWorker, worker, 0, &worker->id);
  if (worker->handle == nullptr || ::WaitForSingleObject(worker->ready, kProgramTimeoutMs) != WAIT_OBJECT_0) {
    std::printf("Could not start a worker (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
}

// Also checks that the app still has full use of the thread and events it
// created.
void StopWorker(Worker* worker) {
  CHECK(::SetEvent(worker->stop));
  CHECK(::WaitForSingleObject(worker->handle, kProgramTimeoutMs) == WAIT_OBJECT_0);
  DWORD exit_code = 0;
  CHECK(::GetExitCodeThread(worker->handle, &exit_code));
  CHECK(exit_code == kWorkerExitCode);
  ::CloseHandle(worker->handle);
  ::CloseHandle(worker->ready);
  ::CloseHandle(worker->stop);
}

std::vector<BYTE> CurrentUserSid() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return {};
  }
  DWORD size = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  std::vector<BYTE> user(size);
  bool found = size > 0 && ::GetTokenInformation(token, TokenUser, user.data(), size, &size);
  ::CloseHandle(token);
  if (!found) {
    return {};
  }
  PSID sid = reinterpret_cast<TOKEN_USER*>(user.data())->User.Sid;
  auto first = static_cast<BYTE*>(sid);
  return std::vector<BYTE>(first, first + ::GetLengthSid(sid));
}

std::vector<BYTE> WellKnownSid(WELL_KNOWN_SID_TYPE type) {
  std::vector<BYTE> sid(SECURITY_MAX_SID_SIZE);
  DWORD size = SECURITY_MAX_SID_SIZE;
  if (!::CreateWellKnownSid(type, nullptr, sid.data(), &size)) {
    return {};
  }
  sid.resize(size);
  return sid;
}

// Checks that |dacl| has exactly one entry each for the user, SYSTEM and the
// owner, with these rights, and nothing else.
void CheckRules(const char* what, PACL dacl, DWORD user_rights, DWORD system_rights) {
  static const std::vector<BYTE> user_sid = CurrentUserSid();
  static const std::vector<BYTE> system_sid = WellKnownSid(WinLocalSystemSid);
  static const std::vector<BYTE> owner_sid = WellKnownSid(WinCreatorOwnerRightsSid);
  CHECK(!user_sid.empty() && !system_sid.empty() && !owner_sid.empty());
  if (user_sid.empty() || system_sid.empty() || owner_sid.empty()) {
    return;
  }
  if (dacl == nullptr || dacl->AceCount != 3) {
    std::printf("FAILED %s:%d: %s: %u entries, expected 3\n", __FILE__, __LINE__, what,
                dacl == nullptr ? 0u : static_cast<unsigned>(dacl->AceCount));
    failures++;
    return;
  }

  struct Expected {
    const char* who;
    const std::vector<BYTE>* sid;
    DWORD rights;
    int found;
  };
  Expected expected[] = {
      {"the user", &user_sid, user_rights, 0},
      {"SYSTEM", &system_sid, system_rights, 0},
      {"the owner", &owner_sid, kOwnerRights, 0},
  };
  for (WORD i = 0; i < dacl->AceCount; i++) {
    void* entry = nullptr;
    CHECK(::GetAce(dacl, i, &entry));
    if (entry == nullptr) {
      continue;
    }
    auto allowed = static_cast<ACCESS_ALLOWED_ACE*>(entry);
    CHECK(allowed->Header.AceType == ACCESS_ALLOWED_ACE_TYPE);
    PSID sid = &allowed->SidStart;
    bool known = false;
    for (Expected& entry_expected : expected) {
      if (!::EqualSid(sid, const_cast<BYTE*>(entry_expected.sid->data()))) {
        continue;
      }
      known = true;
      entry_expected.found++;
      if (allowed->Mask != entry_expected.rights) {
        std::printf("FAILED %s:%d: %s: %s has 0x%08lx, expected 0x%08lx\n", __FILE__, __LINE__, what,
                    entry_expected.who, allowed->Mask, entry_expected.rights);
        failures++;
      }
    }
    if (!known) {
      std::printf("FAILED %s:%d: %s: an entry for another account\n", __FILE__, __LINE__, what);
      failures++;
    }
  }
  for (const Expected& entry_expected : expected) {
    if (entry_expected.found != 1) {
      std::printf("FAILED %s:%d: %s: %d entries for %s, expected 1\n", __FILE__, __LINE__, what, entry_expected.found,
                  entry_expected.who);
      failures++;
    }
  }
}

// Checks the rules of a kernel object of this process, which nothing may add
// to by inheritance.
void CheckObjectRules(const char* what, HANDLE object, DWORD user_rights, DWORD system_rights) {
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  DWORD error = ::GetSecurityInfo(object, SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, &dacl,
                                  nullptr, &descriptor);
  if (error != ERROR_SUCCESS) {
    std::printf("FAILED %s:%d: %s: GetSecurityInfo (error %lu)\n", __FILE__, __LINE__, what, error);
    failures++;
    return;
  }
  CheckRules(what, dacl, user_rights, system_rights);
  ::LocalFree(descriptor);
}

void CheckProtectedRules(const char* what, HANDLE object) {
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  DWORD error = ::GetSecurityInfo(object, SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, &dacl,
                                  nullptr, &descriptor);
  CHECK(error == ERROR_SUCCESS);
  if (error != ERROR_SUCCESS) {
    return;
  }
  SECURITY_DESCRIPTOR_CONTROL control = 0;
  DWORD revision = 0;
  CHECK(::GetSecurityDescriptorControl(descriptor, &control, &revision));
  if ((control & SE_DACL_PROTECTED) == 0) {
    std::printf("FAILED %s:%d: %s: the rules are not protected from inheritance\n", __FILE__, __LINE__, what);
    failures++;
  }
  ::LocalFree(descriptor);
}

std::wstring RulesText(PSECURITY_DESCRIPTOR descriptor) {
  wchar_t* text = nullptr;
  if (!::ConvertSecurityDescriptorToStringSecurityDescriptorW(descriptor, SDDL_REVISION_1, DACL_SECURITY_INFORMATION,
                                                              &text, nullptr)) {
    return L"(unreadable, error " + std::to_wstring(::GetLastError()) + L")";
  }
  std::wstring result = text;
  ::LocalFree(text);
  return result;
}

// child: a program this test starts after the protection. It reports the
// rules it was given and whether it can still reopen what it creates.
int RunChild() {
  int result = 0;

  PACL process_dacl = nullptr;
  PSECURITY_DESCRIPTOR process_descriptor = nullptr;
  DWORD error = ::GetSecurityInfo(::GetCurrentProcess(), SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr,
                                  nullptr, &process_dacl, nullptr, &process_descriptor);
  if (error == ERROR_SUCCESS) {
    std::printf("NOTE: a program the app starts gets these process rules: %ls\n",
                RulesText(process_descriptor).c_str());
    ::LocalFree(process_descriptor);
  } else {
    std::printf("child: GetSecurityInfo (error %lu)\n", error);
    result = 1;
  }

  HANDLE token = nullptr;
  std::vector<BYTE> default_dacl;
  DWORD size = 0;
  if (::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    ::GetTokenInformation(token, TokenDefaultDacl, nullptr, 0, &size);
    default_dacl.resize(size);
    if (size == 0 || !::GetTokenInformation(token, TokenDefaultDacl, default_dacl.data(), size, &size)) {
      std::printf("child: GetTokenInformation (error %lu)\n", ::GetLastError());
      result = 1;
      default_dacl.clear();
    }
    ::CloseHandle(token);
  } else {
    std::printf("child: OpenProcessToken (error %lu)\n", ::GetLastError());
    result = 1;
  }
  if (!default_dacl.empty()) {
    SECURITY_DESCRIPTOR descriptor;
    if (::InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION) &&
        ::SetSecurityDescriptorDacl(&descriptor, TRUE,
                                    reinterpret_cast<TOKEN_DEFAULT_DACL*>(default_dacl.data())->DefaultDacl, FALSE)) {
      std::printf("NOTE: and these default rules for what it creates: %ls\n", RulesText(&descriptor).c_str());
    } else {
      std::printf("child: InitializeSecurityDescriptor (error %lu)\n", ::GetLastError());
      result = 1;
    }
  }

  std::wstring name = L"Local\\quantus-process-protection-child-" + std::to_wstring(::GetCurrentProcessId());
  HANDLE event = ::CreateEventW(nullptr, TRUE, FALSE, name.c_str());
  if (event == nullptr) {
    std::printf("child: CreateEventW (error %lu)\n", ::GetLastError());
    result = 1;
  } else {
    HANDLE reopened = ::OpenEventW(EVENT_MODIFY_STATE | SYNCHRONIZE, FALSE, name.c_str());
    if (reopened != nullptr) {
      std::printf("NOTE: it can reopen a named event it created\n");
      ::CloseHandle(reopened);
    } else {
      std::printf("NOTE: it can NOT reopen a named event it created (error %lu)\n", ::GetLastError());
    }
    ::CloseHandle(event);
  }
  std::fflush(stdout);
  return result;
}

void TestUnprotectedProcessMemoryIsReadable() {
  CHECK(Probe(PROCESS_VM_READ, /*read_marker=*/true) == kProbeOpened);
}

void TestUnprotectedThreadCanBeTakenOver(DWORD thread_id) {
  CHECK(ProbeThread(thread_id, THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_SET_CONTEXT) == kProbeOpened);
}

void TestUnprotectedTokenDefaultRulesCanBeChanged() {
  CHECK(ProbeToken(TOKEN_ADJUST_DEFAULT) == kProbeOpened);
}

void TestMemoryReadRefused() {
  CHECK(Probe(PROCESS_VM_READ, /*read_marker=*/true) == ERROR_ACCESS_DENIED);
}

void TestMemoryWriteAndThreadInjectionRefused() {
  CHECK(Probe(PROCESS_VM_WRITE | PROCESS_VM_OPERATION) == ERROR_ACCESS_DENIED);
  CHECK(Probe(PROCESS_CREATE_THREAD) == ERROR_ACCESS_DENIED);
  // Would copy the process's own handle to itself, which has every right.
  CHECK(Probe(PROCESS_DUP_HANDLE) == ERROR_ACCESS_DENIED);
  CHECK(Probe(PROCESS_ALL_ACCESS) == ERROR_ACCESS_DENIED);
}

void TestRewritingTheRulesRefused() {
  CHECK(Probe(WRITE_DAC) == ERROR_ACCESS_DENIED);
  CHECK(Probe(WRITE_OWNER) == ERROR_ACCESS_DENIED);
}

void TestCloseAndQueryStillAllowed() {
  CHECK(Probe(PROCESS_QUERY_LIMITED_INFORMATION) == kProbeOpened);
  CHECK(Probe(PROCESS_TERMINATE) == kProbeOpened);
  CHECK(Probe(SYNCHRONIZE) == kProbeOpened);
}

void TestThreadTakeoverRefused(const char* which, DWORD thread_id) {
  for (DWORD access : kThreadTakeoverRights) {
    DWORD result = ProbeThread(thread_id, access);
    if (result != ERROR_ACCESS_DENIED) {
      std::printf("FAILED %s:%d: %s: opening it with 0x%08lx gave %lu, expected refused\n", __FILE__, __LINE__, which,
                  access, result);
      failures++;
    }
  }
}

void TestThreadEndResumeAndWaitStillAllowed(DWORD thread_id) {
  CHECK(ProbeThread(thread_id, THREAD_TERMINATE) == kProbeOpened);
  CHECK(ProbeThread(thread_id, THREAD_RESUME) == kProbeOpened);
  CHECK(ProbeThread(thread_id, SYNCHRONIZE) == kProbeOpened);
}

void TestTokenRulesCannotBeChanged() {
  CHECK(ProbeToken(TOKEN_ADJUST_DEFAULT) == ERROR_ACCESS_DENIED);
  CHECK(ProbeToken(WRITE_DAC) == ERROR_ACCESS_DENIED);
  CHECK(ProbeToken(WRITE_OWNER) == ERROR_ACCESS_DENIED);
}

void TestTokenStillReadable() {
  CHECK(ProbeToken(TOKEN_QUERY) == kProbeOpened);
  CHECK(ProbeToken(kSameUserTokenRights) == kProbeOpened);
}

void TestSystemKeepsFullAccess() {
  CheckProtectedRules("the process", ::GetCurrentProcess());
  CheckObjectRules("the process", ::GetCurrentProcess(), kSameUserProcessRights, PROCESS_ALL_ACCESS);
}

void TestThreadRules(const char* which, DWORD thread_id) {
  HANDLE thread = ::OpenThread(READ_CONTROL, FALSE, thread_id);
  if (thread == nullptr) {
    std::printf("FAILED %s:%d: %s: OpenThread (error %lu)\n", __FILE__, __LINE__, which, ::GetLastError());
    failures++;
    return;
  }
  CheckObjectRules(which, thread, kSameUserDefaultRights, kSystemDefaultRights);
  ::CloseHandle(thread);
}

void TestTokenRules() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY | READ_CONTROL, &token)) {
    std::printf("FAILED %s:%d: OpenProcessToken (error %lu)\n", __FILE__, __LINE__, ::GetLastError());
    failures++;
    return;
  }
  CheckProtectedRules("the token", token);
  CheckObjectRules("the token", token, kSameUserTokenRights, TOKEN_ALL_ACCESS);

  DWORD size = 0;
  ::GetTokenInformation(token, TokenDefaultDacl, nullptr, 0, &size);
  std::vector<BYTE> default_dacl(size);
  if (size > 0 && ::GetTokenInformation(token, TokenDefaultDacl, default_dacl.data(), size, &size)) {
    CheckRules("the token's default rules", reinterpret_cast<TOKEN_DEFAULT_DACL*>(default_dacl.data())->DefaultDacl,
               kSameUserDefaultRights, kSystemDefaultRights);
  } else {
    std::printf("FAILED %s:%d: GetTokenInformation (error %lu)\n", __FILE__, __LINE__, ::GetLastError());
    failures++;
  }
  ::CloseHandle(token);
}

void TestAppKeepsUseOfItsThreads(const Worker& worker) {
  CHECK(worker.set_own_priority);
  CHECK(::SetThreadPriority(worker.handle, THREAD_PRIORITY_BELOW_NORMAL));
  CHECK(::SetThreadPriority(worker.handle, THREAD_PRIORITY_NORMAL));

  std::printf("NOTE: a thread started after the protection naming itself: %s (0x%08lx)\n",
              SUCCEEDED(worker.set_own_description) ? "allowed" : "refused",
              static_cast<unsigned long>(worker.set_own_description));
  // As Dart's profiler does in debug builds.
  HANDLE sampled =
      ::OpenThread(THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION | THREAD_SUSPEND_RESUME, FALSE, worker.id);
  if (sampled != nullptr) {
    std::printf("NOTE: the app opening its own thread to sample it: allowed\n");
    ::CloseHandle(sampled);
  } else {
    std::printf("NOTE: the app opening its own thread to sample it: refused (error %lu)\n", ::GetLastError());
  }
}

void TestProgramsTheAppStartsStillRun() {
  CHECK(RunProgram(ThisProgram(), L"child", /*share_output=*/true) == 0);
  CHECK(RunProgram(SystemProgram(L"cmd.exe"), L"/c exit 7") == 7);
  CHECK(RunProgram(SystemProgram(L"WindowsPowerShell\\v1.0\\powershell.exe"),
                   L"-NoProfile -NonInteractive -Command exit 7") == 7);
}

void TestFailureNamesTheFile() {
  ProcessProtectionFailure failure;
  failure.step = L"LoadLibrary";
  failure.subject = L"C:\\Quantus Wallet\\broken.dll";
  failure.error = ERROR_BAD_EXE_FORMAT;
  std::wstring text = DescribeProcessProtectionFailure(failure);
  CHECK(text.find(L"LoadLibrary") != std::wstring::npos);
  CHECK(text.find(L"C:\\Quantus Wallet\\broken.dll") != std::wstring::npos);
  CHECK(text.find(L"(error 193)") != std::wstring::npos);
}

void TestFailureNamesTheCallAndItsError() {
  ProcessProtectionFailure failure;
  failure.step = L"SetSecurityInfo";
  failure.error = ERROR_ACCESS_DENIED;
  std::wstring text = DescribeProcessProtectionFailure(failure);
  CHECK(text.find(L"will not start") != std::wstring::npos);
  CHECK(text.find(L"SetSecurityInfo") != std::wstring::npos);
  CHECK(text.find(L"(error 5)") != std::wstring::npos);
}

void CheckHookDll(Hook hook, bool protect_target, DWORD expected) {
  HookOutcome outcome = HookTheWindow(hook, protect_target);
  if (outcome.target != expected) {
    std::printf("FAILED %s:%d: %s on %s window: its DLL was %s, expected %s\n", __FILE__, __LINE__, HookName(hook),
                protect_target ? "a protected" : "an unprotected", TargetOutcome(outcome.target),
                TargetOutcome(expected));
    failures++;
  }
  if (protect_target && hook == Hook::kEvent && outcome.probe != kHookCallFailed) {
    // Windows sends a hook it keeps out of the app to the hooking program
    // instead, as screen readers expect.
    std::printf("NOTE: %s on a protected window: the hooking program got %lu events in its own process\n",
                HookName(hook), outcome.probe);
  }
}

// Shows the gap is real, and that this Windows sends window events at all.
void TestUnprotectedWindowLoadsEventHookDll() {
  CheckHookDll(Hook::kEvent, /*protect_target=*/false, kTargetHookLoaded);
}

void TestUnprotectedWindowLoadsMessageHookDll() {
  CheckHookDll(Hook::kMessage, /*protect_target=*/false, kTargetHookLoaded);
}

void TestProtectedWindowRefusesEventHookDll() {
  CheckHookDll(Hook::kEvent, /*protect_target=*/true, kTargetHookNotLoaded);
}

// A message hook names only the app's thread, and disabling extension points
// does not cover it; the hook's DLL is not signed by Microsoft.
void TestProtectedWindowRefusesMessageHookDll() {
  CheckHookDll(Hook::kMessage, /*protect_target=*/true, kTargetHookNotLoaded);
}

void TestOnlyCodeMicrosoftSignedLoads() {
  PROCESS_MITIGATION_BINARY_SIGNATURE_POLICY policy = {};
  CHECK(::GetProcessMitigationPolicy(::GetCurrentProcess(), ProcessSignaturePolicy, &policy, sizeof(policy)));
  CHECK(policy.MicrosoftSignedOnly == 1);
}

// Stands for the app's own DLLs, which LoadAppLibraries loads before the
// protection.
HMODULE LoadUnsignedDllBeforeProtection() {
  HMODULE module = ::LoadLibraryW(BesideThisProgram(L"windows_hook_probe.dll").c_str());
  if (module == nullptr) {
    std::printf("Could not load windows_hook_probe.dll (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  return module;
}

// As Dart does when it opens the app's Rust library.
void TestLibraryLoadedBeforeProtectionStillLoads() {
  HMODULE again = ::LoadLibraryW(BesideThisProgram(L"windows_hook_probe.dll").c_str());
  CHECK(again != nullptr);
  if (again == nullptr) {
    return;
  }
  auto events_seen = reinterpret_cast<LONG (*)()>(::GetProcAddress(again, "ProbeEventsSeen"));
  CHECK(events_seen != nullptr && events_seen() == 0);
  ::FreeLibrary(again);
}

void TestNewUnsignedLibraryRefused() {
  HMODULE fresh = ::LoadLibraryW(BesideThisProgram(L"windows_unsigned_copy.dll").c_str());
  DWORD error = ::GetLastError();
  CHECK(fresh == nullptr);
  CHECK(error == ERROR_INVALID_IMAGE_HASH);
  if (fresh != nullptr) {
    ::FreeLibrary(fresh);
  }
}

// report-signature-policy: exits with 1 when this program may load only code
// Microsoft signed, 0 when it may load any, 2 when it cannot tell.
int RunReportSignaturePolicy() {
  PROCESS_MITIGATION_BINARY_SIGNATURE_POLICY policy = {};
  if (!::GetProcessMitigationPolicy(::GetCurrentProcess(), ProcessSignaturePolicy, &policy, sizeof(policy))) {
    return 2;
  }
  return policy.MicrosoftSignedOnly == 1 ? 1 : 0;
}

// A new instance of the app, or the program opened for a link, starts as
// usual and sets its own rules.
void TestProgramsTheAppStartsMayLoadAnyCode() {
  CHECK(RunProgram(ThisProgram(), L"report-signature-policy") == 0);
}

void TestExtensionPointsDisabled() {
  PROCESS_MITIGATION_EXTENSION_POINT_DISABLE_POLICY policy = {};
  CHECK(::GetProcessMitigationPolicy(::GetCurrentProcess(), ProcessExtensionPointDisablePolicy, &policy,
                                     sizeof(policy)));
  CHECK(policy.DisableExtensionPoints == 1);
}

// An ordinary user does not hold these; CI's administrator does. Without them
// this program can start programs only as an ordinary user's app can.
void RemovePrivilegeAnOrdinaryUserLacks(const wchar_t* name) {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    std::printf("Could not open this program's token (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  TOKEN_PRIVILEGES privileges = {};
  privileges.PrivilegeCount = 1;
  privileges.Privileges[0].Attributes = SE_PRIVILEGE_REMOVED;
  if (!::LookupPrivilegeValueW(nullptr, name, &privileges.Privileges[0].Luid) ||
      !::AdjustTokenPrivileges(token, FALSE, &privileges, 0, nullptr, nullptr)) {
    std::printf("Could not remove %ls (error %lu)\n", name, ::GetLastError());
    std::exit(1);
  }
  // ERROR_NOT_ALL_ASSIGNED: it was not held.
  DWORD error = ::GetLastError();
  ::CloseHandle(token);
  if (error != ERROR_SUCCESS && error != ERROR_NOT_ALL_ASSIGNED) {
    std::printf("Could not remove %ls (error %lu)\n", name, error);
    std::exit(1);
  }
}

std::wstring Outcome(bool allowed, DWORD error) {
  return allowed ? L"allowed" : L"refused (error " + std::to_wstring(error) + L")";
}

std::wstring ObjectRulesText(HANDLE object) {
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  DWORD error = ::GetSecurityInfo(object, SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, nullptr,
                                  nullptr, &descriptor);
  if (error != ERROR_SUCCESS) {
    return L"(unreadable, error " + std::to_wstring(error) + L")";
  }
  std::wstring text = RulesText(descriptor);
  ::LocalFree(descriptor);
  return text;
}

std::wstring DefaultRulesText(HANDLE token) {
  DWORD size = 0;
  ::GetTokenInformation(token, TokenDefaultDacl, nullptr, 0, &size);
  std::vector<BYTE> default_dacl(size);
  if (size == 0 || !::GetTokenInformation(token, TokenDefaultDacl, default_dacl.data(), size, &size)) {
    return L"(unreadable, error " + std::to_wstring(::GetLastError()) + L")";
  }
  SECURITY_DESCRIPTOR descriptor;
  if (!::InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION) ||
      !::SetSecurityDescriptorDacl(&descriptor, TRUE,
                                   reinterpret_cast<TOKEN_DEFAULT_DACL*>(default_dacl.data())->DefaultDacl, FALSE)) {
    return L"(unreadable, error " + std::to_wstring(::GetLastError()) + L")";
  }
  return RulesText(&descriptor);
}

// What a program can do with itself, and the rules it got: one line, the same
// for every program started with the usual rules.
std::wstring RulesReport() {
  HANDLE token = nullptr;
  BOOL token_opened = ::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY | TOKEN_ADJUST_PRIVILEGES, &token);
  std::wstring report = L"opening its own token: " + Outcome(token_opened != FALSE, ::GetLastError());
  if (token_opened) {
    ::CloseHandle(token);
  }
  HANDLE process = ::OpenProcess(PROCESS_ALL_ACCESS, FALSE, ::GetCurrentProcessId());
  report += L"; its own process: " + Outcome(process != nullptr, ::GetLastError());
  if (process != nullptr) {
    ::CloseHandle(process);
  }
  HANDLE thread = ::OpenThread(THREAD_ALL_ACCESS, FALSE, ::GetCurrentThreadId());
  report += L"; its own thread: " + Outcome(thread != nullptr, ::GetLastError());
  if (thread != nullptr) {
    ::CloseHandle(thread);
  }
  HANDLE readable_token = nullptr;
  if (::OpenProcessToken(::GetCurrentProcess(), READ_CONTROL, &readable_token)) {
    report += L"; token rules " + ObjectRulesText(readable_token);
    ::CloseHandle(readable_token);
  } else {
    report += L"; token rules (unreadable, error " + std::to_wstring(::GetLastError()) + L")";
  }
  report += L"; process rules " + ObjectRulesText(::GetCurrentProcess());
  report += L"; thread rules " + ObjectRulesText(::GetCurrentThread());
  report += L"; default rules " + DefaultRulesText(::GetCurrentProcessToken());
  return report;
}

// report-rules <file>: writes RulesReport() to |file|, whole or not at all.
int RunReportRules(const wchar_t* file) {
  std::wstring report = RulesReport();
  std::wstring partial = std::wstring(file) + L".partial";
  HANDLE output = ::CreateFileW(partial.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                                nullptr);
  if (output == INVALID_HANDLE_VALUE) {
    return 1;
  }
  DWORD bytes = static_cast<DWORD>(report.size() * sizeof(wchar_t));
  DWORD written = 0;
  BOOL wrote = ::WriteFile(output, report.data(), bytes, &written, nullptr);
  ::CloseHandle(output);
  if (!wrote || written != bytes || !::MoveFileExW(partial.c_str(), file, MOVEFILE_REPLACE_EXISTING)) {
    return 1;
  }
  return 0;
}

// protect-self: protects itself as a new instance of the app does.
int RunProtectSelf() {
  ProcessProtectionFailure failure;
  if (!ProtectProcessFromSameUser(&failure)) {
    std::printf("A program the app started could not protect itself: %ls (error %lu)\n", failure.step,
                failure.error);
    return 1;
  }
  return 0;
}

std::wstring TempFile(const wchar_t* name) {
  wchar_t directory[MAX_PATH + 1];
  DWORD length = ::GetTempPathW(MAX_PATH + 1, directory);
  if (length == 0 || length > MAX_PATH) {
    std::printf("Could not find the temporary folder (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  return std::wstring(directory) + L"quantus-protection-" + std::to_wstring(::GetCurrentProcessId()) + L"-" + name;
}

// Waits for a report-rules file, which another program may still be writing,
// and returns it; empty when none came in time.
std::wstring WaitForReport(const std::wstring& file) {
  for (DWORD waited = 0; waited < kProgramTimeoutMs; waited += 100) {
    HANDLE input = ::CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                 FILE_ATTRIBUTE_NORMAL, nullptr);
    if (input != INVALID_HANDLE_VALUE) {
      std::wstring report(::GetFileSize(input, nullptr) / sizeof(wchar_t), L'\0');
      DWORD bytes = static_cast<DWORD>(report.size() * sizeof(wchar_t));
      DWORD read = 0;
      BOOL ok = ::ReadFile(input, report.data(), bytes, &read, nullptr);
      ::CloseHandle(input);
      ::DeleteFileW(file.c_str());
      return ok && read == bytes ? report : std::wstring();
    }
    ::Sleep(100);
  }
  return std::wstring();
}

// The report of a program started now with |start|.
std::wstring ReportOfAProgram(const wchar_t* name, Start start) {
  std::wstring file = TempFile(name);
  DWORD exit_code = RunProgram(ThisProgram(), L"report-rules \"" + file + L"\"", /*share_output=*/false, start);
  if (exit_code != 0) {
    std::printf("FAILED %s:%d: %ls: report-rules exited with %lu\n", __FILE__, __LINE__, name, exit_code);
    failures++;
    return std::wstring();
  }
  return WaitForReport(file);
}

void CheckSameReport(const char* what, const std::wstring& report, const std::wstring& expected) {
  if (report != expected) {
    std::printf("FAILED %s:%d: %s:\n  got      %ls\n  expected %ls\n", __FILE__, __LINE__, what, report.c_str(),
                expected.c_str());
    failures++;
  }
}

void TestStartingWithUsualRulesRefusedBeforeTheCopyIsKept() {
  std::wstring path = SystemProgram(L"cmd.exe");
  PROCESS_INFORMATION program = {};
  DWORD error = ERROR_SUCCESS;
  CHECK(!StartProgramWithUsualRules(path, L"\"" + path + L"\" /c exit 7", false, nullptr, &program, &error));
  CHECK(error == ERROR_INVALID_STATE);
}

void TestOpenUrlRequestIsExact() {
  std::wstring url;
  CHECK(IsOpenUrlRequest(L"\"C:\\Program Files\\Quantus Wallet\\w.exe\" --open-url https://www.quantus.com/", &url));
  CHECK(url == L"https://www.quantus.com/");
  CHECK(IsOpenUrlRequest(L"w.exe --open-url \"https://x.example/?a=1&b=2 c\"", &url));
  CHECK(url == L"https://x.example/?a=1&b=2 c");

  CHECK(!IsOpenUrlRequest(L"\"C:\\Program Files\\Quantus Wallet\\w.exe\"", &url));
  CHECK(!IsOpenUrlRequest(L"w.exe --open-url", &url));
  CHECK(!IsOpenUrlRequest(L"w.exe --open-url https://a.example/ https://b.example/", &url));
  CHECK(!IsOpenUrlRequest(L"w.exe https://www.quantus.com/", &url));
  CHECK(!IsOpenUrlRequest(L"w.exe --OPEN-URL https://www.quantus.com/", &url));
}

void TestOpenUrlCommandLineCarriesTheUrlWhole() {
  const std::wstring exe = L"C:\\Program Files\\Quantus Wallet\\w.exe";
  for (const wchar_t* sent : {L"https://www.quantus.com/", L"https://x.example/?a=1&b=2 c", L"C:\\a folder\\",
                              L"C:\\a\\\\b", L"mailto:a@b.example"}) {
    std::wstring command_line;
    CHECK(OpenUrlCommandLine(exe, sent, &command_line));
    std::wstring received;
    if (!IsOpenUrlRequest(command_line.c_str(), &received) || received != sent) {
      std::printf("FAILED %s:%d: %ls came back as %ls from %ls\n", __FILE__, __LINE__, sent, received.c_str(),
                  command_line.c_str());
      failures++;
    }
  }
  std::wstring command_line;
  CHECK(!OpenUrlCommandLine(exe, L"https://x.example/\" --other", &command_line));
}

void TestProgramsStartedWithUsualRulesGetThem(const std::wstring& before_protection) {
  CHECK(before_protection.find(L"opening its own token: allowed; its own process: allowed; its own thread: allowed") ==
        0);
  CheckSameReport("a program the app starts", ReportOfAProgram(L"started", Start::kAsTheApp), before_protection);
}

void TestNewInstanceOfTheAppProtectsItself() {
  CHECK(RunProgram(ThisProgram(), L"protect-self", /*share_output=*/true) == 0);
}

// The app opens a link by starting itself with --open-url; Windows then starts
// the program set for the link. A script stands for the link, as CI has no
// browser.
void TestProgramsOpenedForALinkGetUsualRules(const std::wstring& before_protection) {
  std::wstring report = TempFile(L"link");
  std::wstring script = TempFile(L"link.cmd");
  std::string script_text = "@\"";
  for (wchar_t c : ThisProgram() + L"\" report-rules \"" + report + L"\"\r\n") {
    script_text += static_cast<char>(c);
  }
  HANDLE output =
      ::CreateFileW(script.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  DWORD written = 0;
  CHECK(output != INVALID_HANDLE_VALUE);
  if (output == INVALID_HANDLE_VALUE) {
    return;
  }
  CHECK(::WriteFile(output, script_text.data(), static_cast<DWORD>(script_text.size()), &written, nullptr));
  ::CloseHandle(output);

  std::wstring command_line;
  size_t flag = std::wstring::npos;
  if (OpenUrlCommandLine(ThisProgram(), script, &command_line)) {
    flag = command_line.find(L" --open-url ");
  }
  if (flag == std::wstring::npos) {
    std::printf("FAILED %s:%d: no --open-url command line for %ls: %ls\n", __FILE__, __LINE__, script.c_str(),
                command_line.c_str());
    failures++;
    ::DeleteFileW(script.c_str());
    return;
  }
  CHECK(RunProgram(ThisProgram(), command_line.substr(flag + 1)) == 0);
  CheckSameReport("a program opened for a link", WaitForReport(report), before_protection);
  ::DeleteFileW(script.c_str());
}

// A new folder under the temporary folder, ending in a backslash.
std::wstring NewFolder(const wchar_t* name) {
  std::wstring folder = TempFile(name);
  if (!::CreateDirectoryW(folder.c_str(), nullptr)) {
    std::printf("Could not create %ls (error %lu)\n", folder.c_str(), ::GetLastError());
    std::exit(1);
  }
  return folder + L"\\";
}

void WriteText(const std::wstring& path, const char* text) {
  HANDLE output =
      ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  DWORD written = 0;
  const DWORD bytes = static_cast<DWORD>(std::strlen(text));
  if (output == INVALID_HANDLE_VALUE || !::WriteFile(output, text, bytes, &written, nullptr) || written != bytes) {
    std::printf("Could not write %ls (error %lu)\n", path.c_str(), ::GetLastError());
    std::exit(1);
  }
  ::CloseHandle(output);
}

void CopyUnsignedDll(const std::wstring& to) {
  if (!::CopyFileW(BesideThisProgram(L"windows_unsigned_copy.dll").c_str(), to.c_str(), TRUE)) {
    std::printf("Could not copy windows_unsigned_copy.dll to %ls (error %lu)\n", to.c_str(), ::GetLastError());
    std::exit(1);
  }
}

void TestLoadAppLibrariesLoadsEveryDllButDartJni() {
  const std::wstring folder = NewFolder(L"libraries");
  CopyUnsignedDll(folder + L"one.dll");
  CopyUnsignedDll(folder + L"two.dll");
  WriteText(folder + L"dartjni.dll", "not a DLL, as dartjni.dll cannot load without Java");
  WriteText(folder + L"notes.txt", "not a DLL");
  ProcessProtectionFailure failure;
  CHECK(LoadAppLibraries(folder, &failure));
  CHECK(::GetModuleHandleW((folder + L"one.dll").c_str()) != nullptr);
  CHECK(::GetModuleHandleW((folder + L"two.dll").c_str()) != nullptr);
  CHECK(::GetModuleHandleW((folder + L"dartjni.dll").c_str()) == nullptr);
}

void TestLoadAppLibrariesNamesTheDllThatDidNotLoad() {
  const std::wstring folder = NewFolder(L"broken-libraries");
  WriteText(folder + L"broken.dll", "not a DLL");
  ProcessProtectionFailure failure;
  CHECK(!LoadAppLibraries(folder, &failure));
  CHECK(std::wcscmp(failure.step, L"LoadLibrary") == 0);
  CHECK(failure.subject == folder + L"broken.dll");
  CHECK(failure.error != ERROR_SUCCESS);
}

// Only recorded: what any program started some other way would meet.
void NoteProgramsStartedThePlainWay() {
  std::wstring file = TempFile(L"plain");
  DWORD exit_code = RunProgram(ThisProgram(), L"report-rules \"" + file + L"\"", /*share_output=*/false, Start::kPlain);
  std::wstring report = exit_code == 0 ? WaitForReport(file) : L"(no report, exit code " + std::to_wstring(exit_code) + L")";
  std::printf("NOTE: a program started without StartProgramWithUsualRules: %ls\n", report.c_str());
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  std::wstring url;
  if (IsOpenUrlRequest(::GetCommandLineW(), &url)) {
    return static_cast<int>(OpenUrlWithTheShell(url));
  }
  if (argc == 3 && std::wcscmp(argv[1], L"report-rules") == 0) {
    return RunReportRules(argv[2]);
  }
  if (argc == 2 && std::wcscmp(argv[1], L"protect-self") == 0) {
    return RunProtectSelf();
  }
  if (argc >= 2 && (std::wcscmp(argv[1], L"probe") == 0 || std::wcscmp(argv[1], L"probe-thread") == 0 ||
                    std::wcscmp(argv[1], L"probe-token") == 0)) {
    return RunProbe(argc, argv);
  }
  if (argc >= 2 && std::wcscmp(argv[1], L"hook-probe") == 0) {
    return RunHookProbe(argc, argv);
  }
  if (argc == 2 && std::wcscmp(argv[1], L"child") == 0) {
    return RunChild();
  }
  if (argc == 2 && std::wcscmp(argv[1], L"report-signature-policy") == 0) {
    return RunReportSignaturePolicy();
  }

  RemovePrivilegeAnOrdinaryUserLacks(L"SeAssignPrimaryTokenPrivilege");
  RemovePrivilegeAnOrdinaryUserLacks(L"SeIncreaseQuotaPrivilege");
  RemovePrivilegeAnOrdinaryUserLacks(L"SeTcbPrivilege");

  const DWORD main_thread = ::GetCurrentThreadId();
  // Stands for the threads that exist before the app protects itself.
  Worker before;
  StartWorker(&before);

  TestUnprotectedProcessMemoryIsReadable();
  TestUnprotectedThreadCanBeTakenOver(main_thread);
  TestUnprotectedThreadCanBeTakenOver(before.id);
  TestUnprotectedTokenDefaultRulesCanBeChanged();
  TestFailureNamesTheCallAndItsError();
  TestFailureNamesTheFile();
  TestStartingWithUsualRulesRefusedBeforeTheCopyIsKept();
  TestOpenUrlRequestIsExact();
  TestOpenUrlCommandLineCarriesTheUrlWhole();
  // Other programs hooking the app's window, in a windowed program that
  // stands for the app.
  TestUnprotectedWindowLoadsEventHookDll();
  TestUnprotectedWindowLoadsMessageHookDll();
  TestProtectedWindowRefusesEventHookDll();
  TestProtectedWindowRefusesMessageHookDll();
  // The app's own DLLs, loaded before it protects itself.
  TestLoadAppLibrariesLoadsEveryDllButDartJni();
  TestLoadAppLibrariesNamesTheDllThatDidNotLoad();
  HMODULE loaded_before_protection = LoadUnsignedDllBeforeProtection();
  // What the usual rules are.
  const std::wstring before_protection = ReportOfAProgram(L"before", Start::kPlain);

  ProcessProtectionFailure failure;
  if (!ProtectProcessFromSameUser(&failure)) {
    std::printf("FAILED: the process could not be protected: %ls (error %lu)\n", failure.step, failure.error);
    return 1;
  }
  app_protected = true;

  TestProgramsStartedWithUsualRulesGetThem(before_protection);
  TestNewInstanceOfTheAppProtectsItself();
  TestProgramsOpenedForALinkGetUsualRules(before_protection);
  NoteProgramsStartedThePlainWay();

  // Stands for the engine and plugin threads started later.
  Worker after;
  StartWorker(&after);

  TestExtensionPointsDisabled();
  TestOnlyCodeMicrosoftSignedLoads();
  TestLibraryLoadedBeforeProtectionStillLoads();
  TestNewUnsignedLibraryRefused();
  TestProgramsTheAppStartsMayLoadAnyCode();
  TestMemoryReadRefused();
  TestMemoryWriteAndThreadInjectionRefused();
  TestRewritingTheRulesRefused();
  TestCloseAndQueryStillAllowed();
  TestSystemKeepsFullAccess();

  TestThreadTakeoverRefused("the main thread", main_thread);
  TestThreadTakeoverRefused("a thread started before the protection", before.id);
  TestThreadTakeoverRefused("a thread started after the protection", after.id);
  TestThreadEndResumeAndWaitStillAllowed(main_thread);
  TestThreadEndResumeAndWaitStillAllowed(before.id);
  TestThreadEndResumeAndWaitStillAllowed(after.id);
  TestThreadRules("the main thread", main_thread);
  TestThreadRules("a thread started before the protection", before.id);
  TestThreadRules("a thread started after the protection", after.id);

  TestTokenRulesCannotBeChanged();
  TestTokenStillReadable();
  TestTokenRules();

  TestAppKeepsUseOfItsThreads(after);
  TestProgramsTheAppStartsStillRun();

  StopWorker(&after);
  StopWorker(&before);
  ::FreeLibrary(loaded_before_protection);

  if (failures > 0) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All checks passed\n");
  return 0;
}
