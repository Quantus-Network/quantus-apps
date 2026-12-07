#include "app_launcher.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <variant>
#include <vector>

#include "open_url_helper.h"
#include "process_protection.h"
#include "utf16_from_utf8.h"

namespace {

constexpr char kChannelName[] = "com.quantus.desktop-wallet/launcher";

std::string ErrorText(const char* what, DWORD error) {
  return std::string(what) + " failed (error " + std::to_string(error) + ")";
}

// The path of the app's executable.
std::optional<std::wstring> AppPath(DWORD* error) {
  std::vector<wchar_t> path(MAX_PATH);
  while (true) {
    DWORD length = ::GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (length == 0) {
      *error = ::GetLastError();
      return std::nullopt;
    }
    if (length < path.size()) {
      return std::wstring(path.data(), length);
    }
    // Cut off: try again with room for a longer path.
    path.resize(path.size() * 2);
  }
}

// Called on a thread pool thread when a link-opening instance ends.
void CALLBACK OnOpenUrlProcessEnded(void* context, BOOLEAN) {
  auto window_and_id = static_cast<const std::pair<HWND, uint64_t>*>(context);
  ::PostMessageW(window_and_id->first, AppLauncher::kOpenUrlEndedMessage, static_cast<WPARAM>(window_and_id->second),
                 0);
}

}  // namespace

AppLauncher::AppLauncher(flutter::BinaryMessenger* messenger, HWND window) : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "relaunch") {
          Relaunch(std::move(result));
        } else if (call.method_name() == "openUrl") {
          const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
          const std::string* url = nullptr;
          if (arguments) {
            const auto found = arguments->find(flutter::EncodableValue("url"));
            if (found != arguments->end()) {
              url = std::get_if<std::string>(&found->second);
            }
          }
          const std::optional<std::wstring> wide_url = url ? Utf16FromUtf8(*url) : std::nullopt;
          if (!wide_url) {
            result->Error("arguments", "openUrl needs the link to open, as UTF-8");
            return;
          }
          OpenUrl(*wide_url, std::move(result));
        } else {
          result->NotImplemented();
        }
      });
}

AppLauncher::~AppLauncher() {
  for (auto& entry : pending_) {
    // Waits for a callback under way, which reads the entry, to finish.
    ::UnregisterWaitEx(entry.second->wait, INVALID_HANDLE_VALUE);
    ::CloseHandle(entry.second->process);
  }
}

void AppLauncher::Relaunch(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  DWORD error = ERROR_SUCCESS;
  const std::optional<std::wstring> path = AppPath(&error);
  if (!path) {
    result->Error("relaunch", ErrorText("GetModuleFileNameW", error));
    return;
  }
  PROCESS_INFORMATION program = {};
  if (!StartProgramWithUsualRules(*path, L"\"" + *path + L"\"", false, nullptr, &program, &error)) {
    result->Error("relaunch", ErrorText("CreateProcessAsUserW", error));
    return;
  }
  ::CloseHandle(program.hThread);
  ::CloseHandle(program.hProcess);
  result->Success();
}

void AppLauncher::OpenUrl(const std::wstring& url,
                          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  DWORD error = ERROR_SUCCESS;
  const std::optional<std::wstring> path = AppPath(&error);
  if (!path) {
    result->Error("openUrl", ErrorText("GetModuleFileNameW", error));
    return;
  }
  std::wstring command_line;
  if (!OpenUrlCommandLine(*path, url, &command_line)) {
    result->Error("openUrl", "The link has a quote, which cannot be passed on");
    return;
  }
  PROCESS_INFORMATION program = {};
  if (!StartProgramWithUsualRules(*path, command_line, false, nullptr, &program, &error)) {
    result->Error("openUrl", ErrorText("CreateProcessAsUserW", error));
    return;
  }
  ::CloseHandle(program.hThread);

  const uint64_t id = next_id_++;
  auto pending = std::make_unique<PendingOpen>();
  pending->window_and_id = {window_, id};
  pending->process = program.hProcess;
  pending->result = std::move(result);
  if (!::RegisterWaitForSingleObject(&pending->wait, pending->process, OnOpenUrlProcessEnded,
                                     &pending->window_and_id, INFINITE, WT_EXECUTEONLYONCE)) {
    error = ::GetLastError();
    ::CloseHandle(pending->process);
    pending->result->Error("openUrl", ErrorText("RegisterWaitForSingleObject", error));
    return;
  }
  pending_[id] = std::move(pending);
}

void AppLauncher::OnOpenUrlEnded(WPARAM id) {
  const auto found = pending_.find(static_cast<uint64_t>(id));
  if (found == pending_.end()) {
    return;
  }
  std::unique_ptr<PendingOpen> pending = std::move(found->second);
  pending_.erase(found);
  // The callback has posted its message; this waits for it to return.
  ::UnregisterWaitEx(pending->wait, INVALID_HANDLE_VALUE);
  DWORD exit_code = 0;
  const bool read = ::GetExitCodeProcess(pending->process, &exit_code) != FALSE;
  const DWORD read_error = ::GetLastError();
  ::CloseHandle(pending->process);
  if (!read) {
    pending->result->Error("openUrl", ErrorText("GetExitCodeProcess", read_error));
  } else if (exit_code == ERROR_SUCCESS) {
    pending->result->Success(flutter::EncodableValue(true));
  } else if (exit_code == ERROR_NO_ASSOCIATION) {
    // No program is set for the link.
    pending->result->Success(flutter::EncodableValue(false));
  } else {
    pending->result->Error("openUrl", ErrorText("Opening the link", exit_code));
  }
}
