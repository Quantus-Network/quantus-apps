// The DLL another program of the user hands Windows when it hooks the app's
// window: with an in-context event hook (SetWinEventHook) or a message hook
// (SetWindowsHookEx), Windows loads it into the app, where its code could read
// the app's memory. windows_process_protection_test.cpp checks whether it
// ends up loaded in windows_hook_target.exe. Built by CI as
// windows_hook_probe.dll:
//
//   cl /nologo /W4 /WX /LD test\native\windows_hook_probe_dll.cpp user32.lib ^
//     /Fe:%TEMP%\windows_hook_probe.dll
#include <windows.h>

namespace {

// The events this copy of the DLL was called for: in the hooking program, the
// events Windows sent it there instead of loading the DLL into the app.
LONG events_seen = 0;

}  // namespace

extern "C" __declspec(dllexport) void CALLBACK ProbeWinEvent(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
  ::InterlockedIncrement(&events_seen);
}

extern "C" __declspec(dllexport) LRESULT CALLBACK ProbeMessageHook(int code, WPARAM w_param, LPARAM l_param) {
  return ::CallNextHookEx(nullptr, code, w_param, l_param);
}

extern "C" __declspec(dllexport) LONG ProbeEventsSeen() {
  return ::InterlockedCompareExchange(&events_seen, 0, 0);
}

BOOL WINAPI DllMain(HINSTANCE, DWORD, LPVOID) {
  return TRUE;
}
