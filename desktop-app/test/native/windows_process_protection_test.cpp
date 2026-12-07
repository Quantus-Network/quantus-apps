// Whether other programs of the same user can still open the app's process
// once it protects itself. It needs the real Windows, so only CI's Windows
// job runs it, in a Visual Studio developer prompt:
//
//   cl /nologo /std:c++17 /W4 /WX /EHsc /DNOMINMAX /DUNICODE /D_UNICODE /I windows\runner ^
//     test\native\windows_process_protection_test.cpp windows\runner\process_protection.cpp ^
//     advapi32.lib /Fe:%TEMP%\windows_process_protection_test.exe
//   %TEMP%\windows_process_protection_test.exe
//
// Each check starts a copy of this program as a probe: another program of
// the same user, which opens this process with the rights it is given.
#include <aclapi.h>
#include <windows.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <string>
#include <vector>

#include "process_protection.h"

static int failures = 0;

#define CHECK(condition)                                                   \
  do {                                                                     \
    if (!(condition)) {                                                    \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                          \
    }                                                                      \
  } while (false)

namespace {

// What a probe exits with besides a Windows error code from OpenProcess
// (ERROR_ACCESS_DENIED when it is refused).
constexpr DWORD kProbeOpened = 0;
constexpr DWORD kProbeReadFailed = 0x10001;
constexpr DWORD kProbeSetupFailed = 0x10002;

// What a probe that may read memory looks for in this process.
const char kMarker[] = "quantus-process-protection-marker";

// A probe stands for an ordinary program, so it drops the privileges that let
// administrators open any process (debug) or take it over (take ownership).
// CI runs as an administrator.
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

// probe <pid> <access> [<marker address>]
int RunProbe(int argc, wchar_t** argv) {
  if (argc != 4 && argc != 5) {
    return static_cast<int>(kProbeSetupFailed);
  }
  if (!DropPrivilege(L"SeDebugPrivilege") || !DropPrivilege(L"SeTakeOwnershipPrivilege")) {
    return static_cast<int>(kProbeSetupFailed);
  }
  DWORD pid = static_cast<DWORD>(std::wcstoul(argv[2], nullptr, 16));
  DWORD access = static_cast<DWORD>(std::wcstoul(argv[3], nullptr, 16));
  HANDLE process = ::OpenProcess(access, FALSE, pid);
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

// Starts a probe against this process and returns what it exited with.
DWORD Probe(DWORD access, bool read_marker = false) {
  wchar_t path[MAX_PATH];
  DWORD path_length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (path_length == 0 || path_length == MAX_PATH) {
    std::printf("Could not find this program's path (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  wchar_t arguments[200];
  if (read_marker) {
    std::swprintf(arguments, 200, L" probe %lx %lx %llx", ::GetCurrentProcessId(), access,
                  static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(kMarker)));
  } else {
    std::swprintf(arguments, 200, L" probe %lx %lx", ::GetCurrentProcessId(), access);
  }
  std::wstring command_line = std::wstring(L"\"") + path + L"\"" + arguments;

  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION probe = {};
  if (!::CreateProcessW(path, command_line.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup, &probe)) {
    std::printf("Could not start a probe (error %lu)\n", ::GetLastError());
    std::exit(1);
  }
  ::WaitForSingleObject(probe.hProcess, INFINITE);
  DWORD exit_code = kProbeSetupFailed;
  ::GetExitCodeProcess(probe.hProcess, &exit_code);
  ::CloseHandle(probe.hThread);
  ::CloseHandle(probe.hProcess);
  if (exit_code == kProbeSetupFailed) {
    std::printf("A probe could not set itself up\n");
    std::exit(1);
  }
  return exit_code;
}

void TestUnprotectedProcessMemoryIsReadable() {
  CHECK(Probe(PROCESS_VM_READ, /*read_marker=*/true) == kProbeOpened);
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

void TestSystemKeepsFullAccess() {
  std::vector<BYTE> user_sid = CurrentUserSid();
  std::vector<BYTE> system_sid = WellKnownSid(WinLocalSystemSid);
  std::vector<BYTE> owner_sid = WellKnownSid(WinCreatorOwnerRightsSid);
  CHECK(!user_sid.empty() && !system_sid.empty() && !owner_sid.empty());
  if (user_sid.empty() || system_sid.empty() || owner_sid.empty()) {
    return;
  }

  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  DWORD error = ::GetSecurityInfo(::GetCurrentProcess(), SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr,
                                  &dacl, nullptr, &descriptor);
  CHECK(error == ERROR_SUCCESS);
  if (error != ERROR_SUCCESS) {
    return;
  }

  // Not inherited from anything that could add entries later.
  SECURITY_DESCRIPTOR_CONTROL control = 0;
  DWORD revision = 0;
  CHECK(::GetSecurityDescriptorControl(descriptor, &control, &revision));
  CHECK((control & SE_DACL_PROTECTED) != 0);

  CHECK(dacl != nullptr && dacl->AceCount == 3);
  int user_entries = 0;
  int system_entries = 0;
  int owner_entries = 0;
  for (WORD i = 0; dacl != nullptr && i < dacl->AceCount; i++) {
    void* entry = nullptr;
    CHECK(::GetAce(dacl, i, &entry));
    if (entry == nullptr) {
      continue;
    }
    auto allowed = static_cast<ACCESS_ALLOWED_ACE*>(entry);
    CHECK(allowed->Header.AceType == ACCESS_ALLOWED_ACE_TYPE);
    PSID sid = &allowed->SidStart;
    if (::EqualSid(sid, user_sid.data())) {
      user_entries++;
      CHECK(allowed->Mask == kSameUserProcessRights);
    } else if (::EqualSid(sid, system_sid.data())) {
      system_entries++;
      CHECK(allowed->Mask == PROCESS_ALL_ACCESS);
    } else if (::EqualSid(sid, owner_sid.data())) {
      owner_entries++;
      CHECK(allowed->Mask == kOwnerProcessRights);
    } else {
      std::printf("FAILED %s:%d: an entry for another account\n", __FILE__, __LINE__);
      failures++;
    }
  }
  CHECK(user_entries == 1 && system_entries == 1 && owner_entries == 1);
  ::LocalFree(descriptor);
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

}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc >= 2 && std::wcscmp(argv[1], L"probe") == 0) {
    return RunProbe(argc, argv);
  }

  TestUnprotectedProcessMemoryIsReadable();
  TestFailureNamesTheCallAndItsError();

  ProcessProtectionFailure failure;
  if (!ProtectProcessFromSameUser(&failure)) {
    std::printf("FAILED: the process could not be protected: %ls (error %lu)\n", failure.step, failure.error);
    return 1;
  }

  TestMemoryReadRefused();
  TestMemoryWriteAndThreadInjectionRefused();
  TestRewritingTheRulesRefused();
  TestCloseAndQueryStillAllowed();
  TestSystemKeepsFullAccess();

  if (failures > 0) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All checks passed\n");
  return 0;
}
