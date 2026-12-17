// Throwaway experiment.
#include <windows.h>
#include <winternl.h>
#include <aclapi.h>
#include <sddl.h>
#include <tlhelp32.h>
#include <cstdio>
#include <map>
#include <string>
extern "C" NTSTATUS NTAPI NtSetSecurityObject(HANDLE, SECURITY_INFORMATION, PSECURITY_DESCRIPTOR);
extern "C" NTSTATUS NTAPI NtQueryObject(HANDLE, OBJECT_INFORMATION_CLASS, PVOID, ULONG, PULONG);
extern "C" NTSTATUS NTAPI NtQueryInformationThread(HANDLE, THREADINFOCLASS, PVOID, ULONG, PULONG);

static ACCESS_MASK Granted(HANDLE handle) {
  PUBLIC_OBJECT_BASIC_INFORMATION info = {};
  NtQueryObject(handle, ObjectBasicInformation, &info, sizeof(info), nullptr);
  return info.GrantedAccess;
}

static void Rules(const char* what, HANDLE thread) {
  PSECURITY_DESCRIPTOR sd = nullptr;
  LPWSTR text = nullptr;
  DWORD error = ::GetSecurityInfo(thread, SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION | OWNER_SECURITY_INFORMATION | LABEL_SECURITY_INFORMATION, nullptr, nullptr, nullptr, nullptr, &sd);
  if (error == 0) ::ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, SDDL_REVISION_1, DACL_SECURITY_INFORMATION | OWNER_SECURITY_INFORMATION | LABEL_SECURITY_INFORMATION, &text, nullptr);
  std::printf("DIAG %s rules: error %lu %ls\n", what, error, text ? text : L"-");
}

static void Where(const char* what, DWORD id) {
  HANDLE thread = ::OpenThread(THREAD_QUERY_INFORMATION, FALSE, id);
  DWORD error = thread ? 0 : ::GetLastError();
  PVOID start = nullptr;
  if (thread) NtQueryInformationThread(thread, (THREADINFOCLASS)9, &start, sizeof(start), nullptr);
  HMODULE module = nullptr;
  wchar_t name[MAX_PATH] = L"?";
  if (start && ::GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)start, &module)) ::GetModuleFileNameW(module, name, MAX_PATH);
  FILETIME created = {}, e, k, u;
  if (thread) ::GetThreadTimes(thread, &created, &e, &k, &u);
  std::printf("DIAG %s: thread %lu%s open error %lu start %ls+%llx created %lu.%lu\n", what, id, id == ::GetCurrentThreadId() ? " (current)" : "", error, name,
              (unsigned long long)((char*)start - (char*)module), created.dwHighDateTime, created.dwLowDateTime);
  if (thread) ::CloseHandle(thread);
}

static void Diagnose(HANDLE thread, PACL acl, DWORD error) {
  constexpr DWORD rights = READ_CONTROL | WRITE_DAC | THREAD_QUERY_LIMITED_INFORMATION | SYNCHRONIZE;
  DWORD id = ::GetThreadId(thread);
  SECURITY_DESCRIPTOR sd;
  ::InitializeSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION);
  ::SetSecurityDescriptorDacl(&sd, TRUE, acl, FALSE);
  std::printf("DIAG ---- error %lu granted %08lx asked %08lx ended %d direct %08lx\n", error, Granted(thread), rights,
              ::WaitForSingleObject(thread, 0) == WAIT_OBJECT_0, (unsigned long)NtSetSecurityObject(thread, DACL_SECURITY_INFORMATION, &sd));
  Rules("failing handle", thread);
  Where("failing thread", id);
  FILETIME created = {}, e, k, u, now;
  ::GetProcessTimes(::GetCurrentProcess(), &created, &e, &k, &u);
  ::GetSystemTimePreciseAsFileTime(&now);
  std::printf("DIAG process created %lu.%lu now %lu.%lu\n", created.dwHighDateTime, created.dwLowDateTime, now.dwHighDateTime, now.dwLowDateTime);
  for (int i = 0; i < 3; i++) {
    HANDLE again = ::OpenThread(rights, FALSE, id);
    DWORD open_error = again ? 0 : ::GetLastError();
    std::printf("DIAG reopen %d: error %lu granted %08lx\n", i, open_error, again ? Granted(again) : 0);
    if (again) {
      Rules("reopened", again);
      std::printf("DIAG reopen %d: direct %08lx\n", i, (unsigned long)NtSetSecurityObject(again, DACL_SECURITY_INFORMATION, &sd));
      ::CloseHandle(again);
    }
    ::Sleep(50);
  }
  HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  THREADENTRY32 entry = {};
  entry.dwSize = sizeof(entry);
  for (BOOL more = ::Thread32First(snapshot, &entry); more; more = ::Thread32Next(snapshot, &entry)) {
    if (entry.th32OwnerProcessID == ::GetCurrentProcessId()) Where("all threads", entry.th32ThreadID);
  }
  ::CloseHandle(snapshot);
}
#define EXPERIMENT_DIAGNOSE(thread, acl, error) Diagnose(thread, acl, error)
#include "../../windows/runner/process_protection.cpp"

static std::wstring Self() {
  wchar_t path[MAX_PATH];
  ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  return path;
}

static DWORD RunSelf(const wchar_t* mode, bool usual) {
  std::fflush(stdout);
  std::wstring line = L"\"" + Self() + L"\" " + mode;
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES;
  startup.hStdOutput = startup.hStdError = ::GetStdHandle(STD_OUTPUT_HANDLE);
  ::SetHandleInformation(startup.hStdOutput, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  PROCESS_INFORMATION program = {};
  DWORD error = 0;
  if (usual) {
    if (!StartProgramWithUsualRules(Self(), line, true, &startup, &program, &error)) return 1000 + error;
  } else if (!::CreateProcessW(Self().c_str(), line.data(), nullptr, nullptr, TRUE, 0, nullptr, nullptr, &startup, &program)) {
    return 1000 + ::GetLastError();
  }
  ::WaitForSingleObject(program.hProcess, 30000);
  DWORD code = 999;
  ::GetExitCodeProcess(program.hProcess, &code);
  ::CloseHandle(program.hThread);
  ::CloseHandle(program.hProcess);
  return code;
}

static DWORD WINAPI Quick(void* event) {
  if (event != nullptr) ::WaitForSingleObject(event, INFINITE);
  return 7;
}

static Acl* UserAcl() {
  static BYTE buffer[256];
  DWORD size = sizeof(buffer);
  HANDLE token;
  ::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token);
  ::GetTokenInformation(token, TokenUser, buffer, size, &size);
  static Acl acl;
  ProcessProtectionFailure failure;
  acl.Build({{reinterpret_cast<TOKEN_USER*>(buffer)->User.Sid, kSameUserDefaultRights}}, &failure);
  return &acl;
}

constexpr DWORD kRights = READ_CONTROL | WRITE_DAC | THREAD_QUERY_LIMITED_INFORMATION | SYNCHRONIZE;

int wmain(int argc, wchar_t** argv) {
  ProcessProtectionFailure failure;
  if (argc == 2 && std::wcscmp(argv[1], L"protect") == 0) {
    if (ProtectProcessFromSameUser(&failure)) return 0;
    std::printf("CHILD %ls error %lu\n", failure.step, failure.error);
    return 1;
  }

  Acl* acl = UserAcl();
  // 1. A handle opened while the thread ran, used once it ended.
  HANDLE go = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  DWORD id = 0;
  HANDLE owned = ::CreateThread(nullptr, 0, Quick, go, 0, &id);
  HANDLE opened = ::OpenThread(kRights, FALSE, id);
  std::printf("running: SetSecurityInfo %lu\n", Protect(opened, acl));
  ::CloseHandle(opened);
  ::SetEvent(go);
  ::WaitForSingleObject(owned, INFINITE);
  ::CloseHandle(owned);
  ::ResetEvent(go);
  owned = ::CreateThread(nullptr, 0, Quick, go, 0, &id);
  opened = ::OpenThread(kRights, FALSE, id);
  ::SetEvent(go);
  ::WaitForSingleObject(owned, INFINITE);
  std::printf("ended, opened before: SetSecurityInfo %lu\n", Protect(opened, acl));
  HANDLE late = ::OpenThread(kRights, FALSE, id);
  std::printf("ended, opened after: OpenThread error %lu\n", late == nullptr ? ::GetLastError() : 0);
  std::printf("ended: GetProcessIdOfThread %lu\n", ::GetProcessIdOfThread(opened));

  // 2. Threads ending while their rules are set.
  std::map<std::string, int> seen;
  for (int i = 0; i < 1000; i++) {
    HANDLE thread = ::CreateThread(nullptr, 0, Quick, nullptr, 0, &id);
    HANDLE again = ::OpenThread(kRights, FALSE, id);
    if (again == nullptr) {
      seen["open " + std::to_string(::GetLastError())]++;
    } else {
      DWORD error = 0;
      DWORD ended = WAIT_TIMEOUT;
      while (error == 0 && ended == WAIT_TIMEOUT) {
        error = Protect(again, acl);
        ended = ::WaitForSingleObject(again, 0);
      }
      seen["set " + std::to_string(error) + " ended " + std::to_string(ended == WAIT_OBJECT_0)]++;
      ::CloseHandle(again);
    }
    ::WaitForSingleObject(thread, INFINITE);
    ::CloseHandle(thread);
  }
  for (const auto& [what, count] : seen) std::printf("racing: %s: %d\n", what.c_str(), count);

  // 3. The failing check itself, many times.
  ULONGLONG start = ::GetTickCount64();
  std::map<DWORD, int> plain, usual;
  int runs = 0;
  for (; runs < 20000 && ::GetTickCount64() - start < 200000; runs++) plain[RunSelf(L"protect", false)]++;
  for (const auto& [code, count] : plain) std::printf("plain: exit %lu: %d\n", code, count);
  if (!ProtectProcessFromSameUser(&failure)) {
    std::printf("SELF %ls error %lu\n", failure.step, failure.error);
    return 1;
  }
  start = ::GetTickCount64();
  for (runs = 0; runs < 20000 && ::GetTickCount64() - start < 200000; runs++) usual[RunSelf(L"protect", true)]++;
  for (const auto& [code, count] : usual) std::printf("usual: exit %lu: %d\n", code, count);
  return 0;
}
