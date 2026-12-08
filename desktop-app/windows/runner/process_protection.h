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

// A program the app starts gets a copy of the app's token, whose rules come
// from the default rules above: it could not open its own token, so a new
// instance of the app would refuse to start and a browser might not run.
// Programs the app starts therefore go through StartProgramWithUsualRules.

// Which Windows call failed, the file it was for if any, and its error code.
struct ProcessProtectionFailure {
  const wchar_t* step = L"";
  std::wstring subject;
  DWORD error = ERROR_SUCCESS;
};

// Loads every DLL in |folder| (ending in a backslash) except dartjni.dll, and
// keeps them loaded. Call it with the app's own folder before
// ProtectProcessFromSameUser: once the app is protected, Windows loads only
// code Microsoft signed, which the app's own DLLs are not. dartjni.dll (the
// jni plugin, which path_provider_android brings in) needs Java, and the app
// never uses it on Windows. Returns false and fills |failure|, naming the
// file, when one does not load; the app must not start then.
bool LoadAppLibraries(const std::wstring& folder, ProcessProtectionFailure* failure);

// LoadAppLibraries for the folder of the app's own .exe.
bool LoadLibrariesBesideTheApp(ProcessProtectionFailure* failure);

// Disables the extension points through which Windows loads other programs'
// code into the app (in-context event hooks on its window, AppInit DLLs,
// legacy input methods), and from then on lets Windows load only code
// Microsoft signed (which also keeps out the DLL of a message hook on one of
// the app's threads), so call it after LoadAppLibraries and before the app
// opens a window. Then replaces the access rules of the app's own process, of
// its threads, of the threads it will start and of its token: the user gets
// kSameUserProcessRights, kSameUserDefaultRights and kSameUserTokenRights, the
// owner kOwnerRights, SYSTEM everything. Administrators with the debug
// privilege are not stopped. Input methods, screen-reader helpers and other
// add-ins that load into the app and are not signed by Microsoft no longer
// load. Before the rules it keeps a copy of the token as it is, for
// StartProgramWithUsualRules.
// Returns false and fills |failure| when the rules could not be set; the app
// must not start then.
bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure);

// Starts the program at |path| with |command_line| (the program's own quoted
// path first), with the copy of the token ProtectProcessFromSameUser kept, so
// it gets the usual rules, not the app's. |startup| may be null. Fills
// |program|, whose handles the caller closes. Returns false and sets |error|
// when it could not start; ERROR_INVALID_STATE before the copy was kept.
bool StartProgramWithUsualRules(const std::wstring& path, std::wstring command_line, bool inherit_handles,
                                STARTUPINFOW* startup, PROCESS_INFORMATION* program, DWORD* error);

// What the app shows before quitting when the rules could not be set.
std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure);

#endif  // RUNNER_PROCESS_PROTECTION_H_
