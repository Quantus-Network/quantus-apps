#include "process_protection.h"

#include <aclapi.h>
#include <tlhelp32.h>

#include <vector>

namespace {

// The copy of the app's token from before the protection, which programs the
// app starts get; kept for as long as the app runs.
HANDLE usual_rules_token = nullptr;

bool Fail(ProcessProtectionFailure* failure, const wchar_t* step, DWORD error) {
  failure->step = step;
  failure->error = error;
  return false;
}

// Closes the handle when it goes out of scope.
class ScopedHandle {
 public:
  explicit ScopedHandle(HANDLE handle = nullptr) : handle_(handle) {}
  ~ScopedHandle() {
    if (handle_ != nullptr && handle_ != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle_);
    }
  }
  ScopedHandle(const ScopedHandle&) = delete;
  ScopedHandle& operator=(const ScopedHandle&) = delete;

  HANDLE get() const { return handle_; }
  HANDLE* put() { return &handle_; }

 private:
  HANDLE handle_;
};

struct Entry {
  PSID sid;
  DWORD rights;
};

// An ACL that allows exactly its entries, in order.
class Acl {
 public:
  bool Build(const std::vector<Entry>& entries, ProcessProtectionFailure* failure) {
    entries_ = entries;
    DWORD size = static_cast<DWORD>(sizeof(ACL));
    for (const Entry& entry : entries) {
      size += static_cast<DWORD>(sizeof(ACCESS_ALLOWED_ACE) - sizeof(DWORD)) + ::GetLengthSid(entry.sid);
    }
    // InitializeAcl wants the size, and the ACL, DWORD-aligned.
    size = (size + 3) & ~static_cast<DWORD>(3);
    buffer_.assign(size / sizeof(DWORD), 0);
    if (!::InitializeAcl(get(), size, ACL_REVISION)) {
      return Fail(failure, L"InitializeAcl", ::GetLastError());
    }
    for (const Entry& entry : entries) {
      if (!::AddAccessAllowedAce(get(), ACL_REVISION, entry.rights, entry.sid)) {
        return Fail(failure, L"AddAccessAllowedAce", ::GetLastError());
      }
    }
    return true;
  }

  PACL get() { return reinterpret_cast<PACL>(buffer_.data()); }

  // Whether |other| allows exactly the same entries, in the same order.
  bool Matches(PACL other) const {
    if (other == nullptr || static_cast<size_t>(other->AceCount) != entries_.size()) {
      return false;
    }
    for (WORD i = 0; i < other->AceCount; i++) {
      void* ace = nullptr;
      if (!::GetAce(other, i, &ace)) {
        return false;
      }
      auto allowed = static_cast<ACCESS_ALLOWED_ACE*>(ace);
      if (allowed->Header.AceType != ACCESS_ALLOWED_ACE_TYPE || allowed->Mask != entries_[i].rights ||
          !::EqualSid(&allowed->SidStart, entries_[i].sid)) {
        return false;
      }
    }
    return true;
  }

 private:
  std::vector<Entry> entries_;
  std::vector<DWORD> buffer_;
};

DWORD Protect(HANDLE object, Acl* acl) {
  // Protected: nothing is inherited into it.
  return ::SetSecurityInfo(object, SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
                           nullptr, nullptr, acl->get(), nullptr);
}

// Gives one thread of this process |thread_rules|. A thread started after the
// token's default rules changed already has them, and refuses this process
// the right to change them; its rules are checked instead.
bool ProtectThread(DWORD thread_id, Acl* thread_rules, ProcessProtectionFailure* failure) {
  ScopedHandle thread(::OpenThread(READ_CONTROL | WRITE_DAC | THREAD_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, thread_id));
  if (thread.get() != nullptr) {
    // The thread may have ended since the snapshot, and its id gone to a
    // thread of another program.
    DWORD process_id = ::GetProcessIdOfThread(thread.get());
    if (process_id == 0) {
      return Fail(failure, L"GetProcessIdOfThread", ::GetLastError());
    }
    if (process_id != ::GetCurrentProcessId()) {
      return true;
    }
    DWORD error = Protect(thread.get(), thread_rules);
    if (error != ERROR_SUCCESS) {
      EXPERIMENT_DIAGNOSE(thread.get(), thread_rules->get(), error);
      return Fail(failure, L"SetSecurityInfo (thread)", error);
    }
    return true;
  }
  DWORD error = ::GetLastError();
  // Ended since the snapshot.
  if (error == ERROR_INVALID_PARAMETER) {
    return true;
  }
  if (error != ERROR_ACCESS_DENIED) {
    return Fail(failure, L"OpenThread", error);
  }

  ScopedHandle readable(::OpenThread(READ_CONTROL, FALSE, thread_id));
  if (readable.get() == nullptr) {
    error = ::GetLastError();
    // Every thread of the app lets its owner read its rules, so one that does
    // not belongs to another program now.
    if (error == ERROR_INVALID_PARAMETER || error == ERROR_ACCESS_DENIED) {
      return true;
    }
    return Fail(failure, L"OpenThread", error);
  }
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  error = ::GetSecurityInfo(readable.get(), SE_KERNEL_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, &dacl,
                            nullptr, &descriptor);
  if (error != ERROR_SUCCESS) {
    return Fail(failure, L"GetSecurityInfo (thread)", error);
  }
  bool protected_already = thread_rules->Matches(dacl);
  ::LocalFree(descriptor);
  if (!protected_already) {
    return Fail(failure, L"Protecting a thread", ERROR_ACCESS_DENIED);
  }
  return true;
}

// Gives every thread of this process |thread_rules|. Call it after the token's
// default rules are |thread_rules|, so no thread is started without them.
bool ProtectThreads(Acl* thread_rules, ProcessProtectionFailure* failure) {
  ScopedHandle snapshot(::CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0));
  if (snapshot.get() == INVALID_HANDLE_VALUE) {
    return Fail(failure, L"CreateToolhelp32Snapshot", ::GetLastError());
  }
  const DWORD process_id = ::GetCurrentProcessId();
  bool found_current_thread = false;
  THREADENTRY32 entry = {};
  entry.dwSize = sizeof(entry);
  for (BOOL more = ::Thread32First(snapshot.get(), &entry); more;
       entry.dwSize = sizeof(entry), more = ::Thread32Next(snapshot.get(), &entry)) {
    if (entry.th32OwnerProcessID != process_id) {
      continue;
    }
    if (entry.th32ThreadID == ::GetCurrentThreadId()) {
      found_current_thread = true;
    }
    if (!ProtectThread(entry.th32ThreadID, thread_rules, failure)) {
      return false;
    }
  }
  DWORD error = ::GetLastError();
  if (error != ERROR_NO_MORE_FILES) {
    return Fail(failure, L"Thread32Next", error);
  }
  // The snapshot must at least list the thread that took it.
  if (!found_current_thread) {
    return Fail(failure, L"Listing the app's threads", ERROR_NOT_FOUND);
  }
  return true;
}

// Keeps a copy of the token while its rules and default rules are still the
// usual ones. A restricted version of the app's own token, restricted in
// nothing: Windows lets a program start others with that without the
// privilege to assign tokens, which an ordinary user lacks.
bool KeepUsualRulesToken(ProcessProtectionFailure* failure) {
  if (usual_rules_token != nullptr) {
    return true;
  }
  ScopedHandle own;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_DUPLICATE | TOKEN_QUERY | TOKEN_ASSIGN_PRIMARY, own.put())) {
    return Fail(failure, L"OpenProcessToken (copy)", ::GetLastError());
  }
  HANDLE copy = nullptr;
  if (!::CreateRestrictedToken(own.get(), 0, 0, nullptr, 0, nullptr, 0, nullptr, &copy)) {
    return Fail(failure, L"CreateRestrictedToken", ::GetLastError());
  }
  usual_rules_token = copy;
  return true;
}

}  // namespace

bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure) {
  // Another program hooking the app's window with an in-context event hook
  // names only the process, so the rules below do not stop it, and Windows
  // would load the hook's code into the app. With extension points disabled,
  // Windows sends such a hook to the hooking program instead, and loads no
  // AppInit DLL or legacy input method either.
  PROCESS_MITIGATION_EXTENSION_POINT_DISABLE_POLICY extension_points = {};
  extension_points.DisableExtensionPoints = 1;
  if (!::SetProcessMitigationPolicy(ProcessExtensionPointDisablePolicy, &extension_points,
                                    sizeof(extension_points))) {
    return Fail(failure, L"SetProcessMitigationPolicy", ::GetLastError());
  }

  // A message hook on one of the app's threads (SetWindowsHookEx) names only
  // the thread, so neither the rules below nor the step above stop it, and
  // Windows would load the hook's DLL into the app. From here on Windows loads
  // only code Microsoft signed, so it refuses that DLL and any other; the app
  // has loaded its own before (LoadAppLibraries).
  PROCESS_MITIGATION_BINARY_SIGNATURE_POLICY signatures = {};
  signatures.MicrosoftSignedOnly = 1;
  if (!::SetProcessMitigationPolicy(ProcessSignaturePolicy, &signatures, sizeof(signatures))) {
    return Fail(failure, L"SetProcessMitigationPolicy (Microsoft-signed code only)", ::GetLastError());
  }

  if (!KeepUsualRulesToken(failure)) {
    return false;
  }

  ScopedHandle token;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY | TOKEN_ADJUST_DEFAULT | WRITE_DAC, token.put())) {
    return Fail(failure, L"OpenProcessToken", ::GetLastError());
  }
  DWORD user_size = 0;
  ::GetTokenInformation(token.get(), TokenUser, nullptr, 0, &user_size);
  DWORD size_error = ::GetLastError();
  if (size_error != ERROR_INSUFFICIENT_BUFFER) {
    return Fail(failure, L"GetTokenInformation", size_error);
  }
  std::vector<BYTE> user(user_size);
  if (!::GetTokenInformation(token.get(), TokenUser, user.data(), user_size, &user_size)) {
    return Fail(failure, L"GetTokenInformation", ::GetLastError());
  }
  PSID user_sid = reinterpret_cast<TOKEN_USER*>(user.data())->User.Sid;

  BYTE system_sid[SECURITY_MAX_SID_SIZE];
  DWORD system_size = static_cast<DWORD>(sizeof(system_sid));
  if (!::CreateWellKnownSid(WinLocalSystemSid, nullptr, system_sid, &system_size)) {
    return Fail(failure, L"CreateWellKnownSid", ::GetLastError());
  }
  BYTE owner_sid[SECURITY_MAX_SID_SIZE];
  DWORD owner_size = static_cast<DWORD>(sizeof(owner_sid));
  if (!::CreateWellKnownSid(WinCreatorOwnerRightsSid, nullptr, owner_sid, &owner_size)) {
    return Fail(failure, L"CreateWellKnownSid", ::GetLastError());
  }

  Acl process_rules;
  Acl default_rules;
  Acl token_rules;
  if (!process_rules.Build({{user_sid, kSameUserProcessRights},
                            {system_sid, PROCESS_ALL_ACCESS},
                            {owner_sid, kOwnerRights}},
                           failure) ||
      !default_rules.Build({{user_sid, kSameUserDefaultRights},
                            {system_sid, kSystemDefaultRights},
                            {owner_sid, kOwnerRights}},
                           failure) ||
      !token_rules.Build({{user_sid, kSameUserTokenRights}, {system_sid, TOKEN_ALL_ACCESS}, {owner_sid, kOwnerRights}},
                         failure)) {
    return false;
  }

  DWORD error = Protect(::GetCurrentProcess(), &process_rules);
  if (error != ERROR_SUCCESS) {
    return Fail(failure, L"SetSecurityInfo", error);
  }

  // Threads started from now on, and programs the app starts, get these.
  TOKEN_DEFAULT_DACL default_dacl = {default_rules.get()};
  if (!::SetTokenInformation(token.get(), TokenDefaultDacl, &default_dacl, static_cast<DWORD>(sizeof(default_dacl)))) {
    return Fail(failure, L"SetTokenInformation", ::GetLastError());
  }
  // Otherwise another program could put the default rules back.
  error = Protect(token.get(), &token_rules);
  if (error != ERROR_SUCCESS) {
    return Fail(failure, L"SetSecurityInfo (token)", error);
  }

  // The threads started before.
  return ProtectThreads(&default_rules, failure);
}

bool StartProgramWithUsualRules(const std::wstring& path, std::wstring command_line, bool inherit_handles,
                                STARTUPINFOW* startup, PROCESS_INFORMATION* program, DWORD* error) {
  if (usual_rules_token == nullptr) {
    *error = ERROR_INVALID_STATE;
    return false;
  }
  STARTUPINFOW defaults = {};
  defaults.cb = sizeof(defaults);
  if (!::CreateProcessAsUserW(usual_rules_token, path.c_str(), command_line.data(), nullptr, nullptr,
                              inherit_handles ? TRUE : FALSE, 0, nullptr, nullptr,
                              startup != nullptr ? startup : &defaults, program)) {
    *error = ::GetLastError();
    return false;
  }
  return true;
}

bool LoadAppLibraries(const std::wstring& folder, ProcessProtectionFailure* failure) {
  WIN32_FIND_DATAW found = {};
  HANDLE search = ::FindFirstFileW((folder + L"*.dll").c_str(), &found);
  if (search == INVALID_HANDLE_VALUE) {
    return Fail(failure, L"FindFirstFileW", ::GetLastError());
  }
  for (;;) {
    const bool skipped = (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
                         ::CompareStringOrdinal(found.cFileName, -1, L"dartjni.dll", -1, TRUE) == CSTR_EQUAL;
    if (!skipped) {
      const std::wstring path = folder + found.cFileName;
      // Kept loaded for as long as the app runs.
      if (::LoadLibraryW(path.c_str()) == nullptr) {
        DWORD error = ::GetLastError();
        ::FindClose(search);
        failure->subject = path;
        return Fail(failure, L"LoadLibrary", error);
      }
    }
    if (!::FindNextFileW(search, &found)) {
      DWORD error = ::GetLastError();
      ::FindClose(search);
      if (error != ERROR_NO_MORE_FILES) {
        return Fail(failure, L"FindNextFileW", error);
      }
      return true;
    }
  }
}

bool LoadLibrariesBesideTheApp(ProcessProtectionFailure* failure) {
  std::vector<wchar_t> path(32768);
  const DWORD size = static_cast<DWORD>(path.size());
  DWORD length = ::GetModuleFileNameW(nullptr, path.data(), size);
  if (length == 0 || length >= size) {
    return Fail(failure, L"GetModuleFileNameW", length == 0 ? ::GetLastError() : ERROR_INSUFFICIENT_BUFFER);
  }
  std::wstring exe(path.data(), length);
  size_t separator = exe.find_last_of(L'\\');
  if (separator == std::wstring::npos) {
    return Fail(failure, L"GetModuleFileNameW", ERROR_BAD_PATHNAME);
  }
  return LoadAppLibraries(exe.substr(0, separator + 1), failure);
}

std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure) {
  std::wstring text =
      L"Quantus Wallet could not stop other programs from reading its memory, so it will not start.\n\n";
  text += failure.step;
  if (!failure.subject.empty()) {
    text += L" (" + failure.subject + L")";
  }
  text += L" failed";
  wchar_t* message = nullptr;
  DWORD length = ::FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                                      FORMAT_MESSAGE_IGNORE_INSERTS,
                                  nullptr, failure.error, 0, reinterpret_cast<wchar_t*>(&message), 0, nullptr);
  if (length > 0) {
    // The system's text ends with a line break.
    while (length > 0 && (message[length - 1] == L'\r' || message[length - 1] == L'\n')) {
      length--;
    }
    text += L": ";
    text.append(message, length);
  }
  if (message != nullptr) {
    ::LocalFree(message);
  }
  text += L" (error " + std::to_wstring(failure.error) + L").";
  return text;
}
