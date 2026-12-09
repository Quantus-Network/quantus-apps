#include "flutter_window.h"

#include <iostream>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "windows_key_credential_store.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  sensitive_clipboard_ =
      std::make_unique<SensitiveClipboard>(flutter_controller_->engine()->messenger(), GetHandle());
  window_focus_ = std::make_unique<WindowFocus>(flutter_controller_->engine()->messenger(), GetHandle());
  windows_hello_ =
      std::make_unique<WindowsHello>(flutter_controller_->engine()->messenger(), MakeWindowsKeyCredentialStore());
  app_launcher_ = std::make_unique<AppLauncher>(flutter_controller_->engine()->messenger(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // A secret the app copied leaves with the app, unless something else has
  // been copied over it since. Done while the window, which opens the
  // clipboard, is still there, and tried for a moment more when the clipboard
  // is busy, as nothing can try again after this.
  if (sensitive_clipboard_) {
    std::string error;
    if (!sensitive_clipboard_->ClearIfUnchangedBeforeClosing(&error)) {
      std::cerr << "Clearing the copied secret from the clipboard failed: " << error << std::endl;
    }
    sensitive_clipboard_ = nullptr;
  }
  // Their channels answer on the engine's messenger, which goes with the engine.
  window_focus_ = nullptr;
  windows_hello_ = nullptr;
  app_launcher_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // The runner's own message, before a plugin could take it for one of its.
  if (message == AppLauncher::kOpenUrlEndedMessage) {
    if (app_launcher_) {
      app_launcher_->OnOpenUrlEnded(wparam);
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
