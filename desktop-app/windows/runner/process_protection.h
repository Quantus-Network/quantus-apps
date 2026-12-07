#ifndef RUNNER_PROCESS_PROTECTION_H_
#define RUNNER_PROCESS_PROTECTION_H_

#include <windows.h>

#include <string>

// By default any program of the same user may open the app's process with
// every right: read its memory, where the Windows Hello key and a recovery
// phrase in use are, write it, or start a thread in it.
//
// What the user's other programs keep once the process is protected: seeing
// it, waiting for it to end and ending it (Task Manager's End task, the
// installer closing the app before an update).
constexpr DWORD kSameUserProcessRights = PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE;

// What the process's owner keeps: reading the rules. Without this entry
// Windows lets the owner rewrite them, and then open the process anyway.
constexpr DWORD kOwnerProcessRights = READ_CONTROL;

// Which Windows call failed, and its error code.
struct ProcessProtectionFailure {
  const wchar_t* step = L"";
  DWORD error = ERROR_SUCCESS;
};

// Replaces the access rules of the app's own process: the user gets
// kSameUserProcessRights, the owner kOwnerProcessRights, SYSTEM everything.
// Administrators with the debug privilege are not stopped. Returns false and
// fills |failure| when the rules could not be set; the app must not start
// then.
bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure);

// What the app shows before quitting when the rules could not be set.
std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure);

#endif  // RUNNER_PROCESS_PROTECTION_H_
