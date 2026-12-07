#ifndef RUNNER_PROCESS_PROTECTION_H_
#define RUNNER_PROCESS_PROTECTION_H_

#include <windows.h>

#include <string>

// By default any program of the same user may open the app's process with
// every right: read its memory, where the Windows Hello key and a recovery
// phrase in use are, write it, or start a thread in it. It may also open each
// of the app's threads, which have rules of their own, and take one over.
//
// What the user's other programs keep once the process is protected: seeing
// it, waiting for it to end and ending it (Task Manager's End task, the
// installer closing the app before an update).
constexpr DWORD kSameUserProcessRights = PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE;

// The rules Windows gives what the app creates without rules of its own: its
// threads, and the processes it starts (the token's default rules). Windows
// uses the same mask for every kind of object, so it is the process mask; on
// a thread it means ending it, resuming it and waiting for it, never pausing
// it, reading or changing its registers.
constexpr DWORD kSameUserDefaultRights = kSameUserProcessRights;
static_assert(kSameUserDefaultRights == (THREAD_TERMINATE | THREAD_RESUME | SYNCHRONIZE),
              "on a thread, the default rules allow only ending, resuming and waiting");

// What the user's programs keep on the app's token: everything but changing
// the default rules above or the token's own rules.
constexpr DWORD kSameUserTokenRights =
    TOKEN_ALL_ACCESS & ~static_cast<DWORD>(TOKEN_ADJUST_DEFAULT | WRITE_DAC | WRITE_OWNER);

// What SYSTEM keeps under the default rules: every right, on every kind of
// object.
constexpr DWORD kSystemDefaultRights = STANDARD_RIGHTS_ALL | SPECIFIC_RIGHTS_ALL;

// What the owner keeps on the process, its threads and its token: reading the
// rules. Without this entry Windows lets the owner rewrite them, and then open
// the object anyway.
constexpr DWORD kOwnerRights = READ_CONTROL;

// Which Windows call failed, and its error code.
struct ProcessProtectionFailure {
  const wchar_t* step = L"";
  DWORD error = ERROR_SUCCESS;
};

// Replaces the access rules of the app's own process, of its threads, of the
// threads it will start and of its token: the user gets kSameUserProcessRights,
// kSameUserDefaultRights and kSameUserTokenRights, the owner kOwnerRights,
// SYSTEM everything. Administrators with the debug privilege are not stopped.
// Returns false and fills |failure| when the rules could not be set; the app
// must not start then.
bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure);

// What the app shows before quitting when the rules could not be set.
std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure);

#endif  // RUNNER_PROCESS_PROTECTION_H_
