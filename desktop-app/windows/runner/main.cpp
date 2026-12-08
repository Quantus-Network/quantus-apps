#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "open_url_helper.h"
#include "process_protection.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // The instance the app starts to open a link (open_url_helper.h): it opens
  // the link and ends, holding no secret.
  std::wstring url;
  if (IsOpenUrlRequest(::GetCommandLineW(), &url)) {
    return static_cast<int>(OpenUrlWithTheShell(url));
  }

  // Before anything secret is in memory: other programs of the user can no
  // longer read it. The wallet does not run unprotected. Its own DLLs are
  // loaded first: once protected, it loads only code Microsoft signed.
  ProcessProtectionFailure protection_failure;
  if (!LoadLibrariesBesideTheApp(&protection_failure) || !ProtectProcessFromSameUser(&protection_failure)) {
    ::MessageBoxW(nullptr, DescribeProcessProtectionFailure(protection_failure).c_str(), L"Quantus Wallet",
                  MB_OK | MB_ICONERROR);
    return EXIT_FAILURE;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // The app ID of the installer's shortcuts and of the app's notifications
  // (DesktopLocalNotifications.windowsAppUserModelId), so the taskbar groups
  // this window with a pinned shortcut. Only grouping is lost if it fails.
  ::SetCurrentProcessExplicitAppUserModelID(L"Quantus.DesktopWallet");

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1200, 800);
  if (!window.Create(L"Quantus Wallet", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
