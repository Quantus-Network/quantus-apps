#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "app_launcher.h"
#include "sensitive_clipboard.h"
#include "win32_window.h"
#include "window_focus.h"
#include "windows_hello.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Copies secrets for the app, kept out of clipboard history.
  std::unique_ptr<SensitiveClipboard> sensitive_clipboard_;

  // Brings the window to the front for the app.
  std::unique_ptr<WindowFocus> window_focus_;

  // The Windows Hello keys that seal the recovery phrase, for the app.
  std::unique_ptr<WindowsHello> windows_hello_;

  // Starts programs for the app with the usual rules.
  std::unique_ptr<AppLauncher> app_launcher_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
