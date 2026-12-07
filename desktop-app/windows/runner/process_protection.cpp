#include "process_protection.h"

#include <aclapi.h>

#include <vector>

namespace {

bool Fail(ProcessProtectionFailure* failure, const wchar_t* step, DWORD error) {
  failure->step = step;
  failure->error = error;
  return false;
}

}  // namespace

bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure) {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return Fail(failure, L"OpenProcessToken", ::GetLastError());
  }
  DWORD user_size = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &user_size);
  DWORD size_error = ::GetLastError();
  if (size_error != ERROR_INSUFFICIENT_BUFFER) {
    ::CloseHandle(token);
    return Fail(failure, L"GetTokenInformation", size_error);
  }
  std::vector<BYTE> user(user_size);
  if (!::GetTokenInformation(token, TokenUser, user.data(), user_size, &user_size)) {
    DWORD error = ::GetLastError();
    ::CloseHandle(token);
    return Fail(failure, L"GetTokenInformation", error);
  }
  ::CloseHandle(token);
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

  struct Entry {
    PSID sid;
    DWORD rights;
  };
  const Entry entries[] = {
      {user_sid, kSameUserProcessRights},
      {system_sid, PROCESS_ALL_ACCESS},
      {owner_sid, kOwnerProcessRights},
  };
  DWORD acl_size = static_cast<DWORD>(sizeof(ACL));
  for (const Entry& entry : entries) {
    acl_size += static_cast<DWORD>(sizeof(ACCESS_ALLOWED_ACE) - sizeof(DWORD)) + ::GetLengthSid(entry.sid);
  }
  // InitializeAcl wants the size, and the ACL, DWORD-aligned.
  acl_size = (acl_size + 3) & ~static_cast<DWORD>(3);
  std::vector<DWORD> acl_buffer(acl_size / sizeof(DWORD));
  auto acl = reinterpret_cast<PACL>(acl_buffer.data());
  if (!::InitializeAcl(acl, acl_size, ACL_REVISION)) {
    return Fail(failure, L"InitializeAcl", ::GetLastError());
  }
  for (const Entry& entry : entries) {
    if (!::AddAccessAllowedAce(acl, ACL_REVISION, entry.rights, entry.sid)) {
      return Fail(failure, L"AddAccessAllowedAce", ::GetLastError());
    }
  }

  // Protected: nothing is inherited into it.
  DWORD error = ::SetSecurityInfo(::GetCurrentProcess(), SE_KERNEL_OBJECT,
                                  DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION, nullptr, nullptr,
                                  acl, nullptr);
  if (error != ERROR_SUCCESS) {
    return Fail(failure, L"SetSecurityInfo", error);
  }
  return true;
}

std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure) {
  std::wstring text =
      L"Quantus Wallet could not stop other programs from reading its memory, so it will not start.\n\n";
  text += failure.step;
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
