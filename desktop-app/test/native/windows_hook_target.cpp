// Stands for the app's window in windows_process_protection_test.cpp: a
// windowed program (Windows never loads an in-context hook into a console
// program) that protects itself as the app does, or not, then opens a window
// and makes it send events and read messages while another program of the
// user has hooked it. Its exit code says whether the hook's DLL ended up
// loaded in it. Built by CI as windows_hook_target.exe:
//
//   cl /nologo /std:c++17 /W4 /WX /EHsc /DNOMINMAX /DUNICODE /D_UNICODE /I windows\runner ^
//     test\native\windows_hook_target.cpp windows\runner\process_protection.cpp ^
//     advapi32.lib user32.lib shell32.lib /Fe:%TEMP%\windows_hook_target.exe /link /SUBSYSTEM:WINDOWS
//
// Usage: windows_hook_target.exe <plain|protected> <ready event> <go event>
// It sets <ready event> once its window exists, waits for <go event> (set
// once the hook is in place), then makes its window send events and read
// messages for up to kEventsMs.
#include <windows.h>

#include <cwchar>
#include <string>

#include "process_protection.h"

namespace {

// Its exit codes; windows_process_protection_test.cpp has the same.
constexpr int kTargetHookLoaded = 0x20001;
constexpr int kTargetHookNotLoaded = 0x20002;
constexpr int kTargetSetupFailed = 0x20003;

constexpr DWORD kWaitMs = 30000;
constexpr DWORD kEventsMs = 5000;

const wchar_t kHookDll[] = L"windows_hook_probe.dll";

void PumpMessages() {
  MSG message;
  while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
    ::TranslateMessage(&message);
    ::DispatchMessageW(&message);
  }
}

// Waits for |event| while answering the window's messages.
bool WaitPumping(HANDLE event, DWORD timeout_ms) {
  const ULONGLONG deadline = ::GetTickCount64() + timeout_ms;
  for (;;) {
    ULONGLONG now = ::GetTickCount64();
    if (now >= deadline) {
      return false;
    }
    DWORD result =
        ::MsgWaitForMultipleObjects(1, &event, FALSE, static_cast<DWORD>(deadline - now), QS_ALLINPUT);
    if (result == WAIT_OBJECT_0) {
      return true;
    }
    if (result != WAIT_OBJECT_0 + 1) {
      return false;
    }
    PumpMessages();
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE, _In_ wchar_t*, _In_ int) {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr || argc != 4) {
    return kTargetSetupFailed;
  }
  const bool protect = std::wcscmp(argv[1], L"protected") == 0;
  if (!protect && std::wcscmp(argv[1], L"plain") != 0) {
    return kTargetSetupFailed;
  }
  HANDLE ready = ::OpenEventW(EVENT_MODIFY_STATE, FALSE, argv[2]);
  HANDLE go = ::OpenEventW(SYNCHRONIZE, FALSE, argv[3]);
  if (ready == nullptr || go == nullptr) {
    return kTargetSetupFailed;
  }

  if (protect) {
    ProcessProtectionFailure failure;
    if (!ProtectProcessFromSameUser(&failure)) {
      return kTargetSetupFailed;
    }
  }

  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = ::DefWindowProcW;
  window_class.hInstance = instance;
  window_class.lpszClassName = L"QuantusHookTarget";
  if (::RegisterClassW(&window_class) == 0) {
    return kTargetSetupFailed;
  }
  HWND window = ::CreateWindowExW(0, window_class.lpszClassName, L"Hook target", WS_OVERLAPPEDWINDOW, 0, 0, 200, 100,
                                  nullptr, nullptr, instance, nullptr);
  if (window == nullptr) {
    return kTargetSetupFailed;
  }
  PumpMessages();

  if (!::SetEvent(ready) || !WaitPumping(go, kWaitMs)) {
    return kTargetSetupFailed;
  }

  // Each change sends events (shown, hidden, renamed), and each posted
  // message passes the message hook.
  const ULONGLONG deadline = ::GetTickCount64() + kEventsMs;
  for (int pass = 0; ::GetTickCount64() < deadline; pass++) {
    ::ShowWindow(window, SW_SHOWNOACTIVATE);
    ::SetWindowTextW(window, (L"Hook target " + std::to_wstring(pass)).c_str());
    ::ShowWindow(window, SW_HIDE);
    ::PostMessageW(window, WM_NULL, 0, 0);
    PumpMessages();
    if (::GetModuleHandleW(kHookDll) != nullptr) {
      return kTargetHookLoaded;
    }
    ::Sleep(50);
  }
  return ::GetModuleHandleW(kHookDll) != nullptr ? kTargetHookLoaded : kTargetHookNotLoaded;
}
