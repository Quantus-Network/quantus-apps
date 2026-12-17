// Throwaway experiment.
#include <windows.h>
#include <winternl.h>
#include <cstdio>
#include <map>
#include <string>
extern "C" NTSTATUS NTAPI NtSetSecurityObject(HANDLE, SECURITY_INFORMATION, PSECURITY_DESCRIPTOR);
extern "C" NTSTATUS NTAPI RtlGetLastNtStatus();

static void Diagnose(HANDLE thread, PACL acl, DWORD error) {
  NTSTATUS last = RtlGetLastNtStatus();
  DWORD exit_code = 0;
  BOOL got = ::GetExitCodeThread(thread, &exit_code);
  DWORD wait_now = ::WaitForSingleObject(thread, 0);
  SECURITY_DESCRIPTOR sd;
  ::InitializeSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION);
  ::SetSecurityDescriptorDacl(&sd, TRUE, acl, FALSE);
  NTSTATUS direct = NtSetSecurityObject(thread, DACL_SECURITY_INFORMATION, &sd);
  DWORD wait_later = ::WaitForSingleObject(thread, 1000);
  NTSTATUS after = NtSetSecurityObject(thread, DACL_SECURITY_INFORMATION, &sd);
  std::printf("DIAG error %lu last-status %08lx exit(%d) %lu wait0 %lu direct %08lx wait1000 %lu after %08lx\n", error,
              (unsigned long)last, got, exit_code, wait_now, (unsigned long)direct, wait_later, (unsigned long)after);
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
  for (int i = 0; i < 100000; i++) {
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
  for (; runs < 3000 && ::GetTickCount64() - start < 120000; runs++) plain[RunSelf(L"protect", false)]++;
  for (const auto& [code, count] : plain) std::printf("plain: exit %lu: %d\n", code, count);
  if (!ProtectProcessFromSameUser(&failure)) {
    std::printf("SELF %ls error %lu\n", failure.step, failure.error);
    return 1;
  }
  start = ::GetTickCount64();
  for (runs = 0; runs < 3000 && ::GetTickCount64() - start < 120000; runs++) usual[RunSelf(L"protect", true)]++;
  for (const auto& [code, count] : usual) std::printf("usual: exit %lu: %d\n", code, count);
  return 0;
}
