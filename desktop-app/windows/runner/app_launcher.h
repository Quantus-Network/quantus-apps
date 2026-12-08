#ifndef RUNNER_APP_LAUNCHER_H_
#define RUNNER_APP_LAUNCHER_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <utility>

// Starts programs for the app with the usual rules (StartProgramWithUsualRules
// in process_protection.h): "relaunch" starts a new instance of the app,
// "openUrl" an instance that opens a link (open_url_helper.h). WindowsLauncher
// in lib/services/windows_launcher.dart is the app's side.
class AppLauncher {
 public:
  // What a link-opening instance that ended is reported to the window with,
  // its id in wparam; FlutterWindow hands it to OnOpenUrlEnded.
  static constexpr UINT kOpenUrlEndedMessage = WM_APP + 1;

  // Answers the app on |messenger| for the top-level |window|.
  AppLauncher(flutter::BinaryMessenger* messenger, HWND window);
  // Stops waiting for the link-opening instances still running; their
  // results are never sent.
  ~AppLauncher();

  AppLauncher(const AppLauncher&) = delete;
  AppLauncher& operator=(const AppLauncher&) = delete;

  // Tells the app whether the link-opening instance |id| opened its link.
  void OnOpenUrlEnded(WPARAM id);

 private:
  // A link-opening instance still running.
  struct PendingOpen {
    // What the wait callback posts, and where.
    std::pair<HWND, uint64_t> window_and_id;
    HANDLE process = nullptr;
    HANDLE wait = nullptr;
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  };

  void Relaunch(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void OpenUrl(const std::wstring& url, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND window_;
  uint64_t next_id_ = 1;
  std::map<uint64_t, std::unique_ptr<PendingOpen>> pending_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_APP_LAUNCHER_H_
