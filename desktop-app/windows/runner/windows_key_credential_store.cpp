#include "windows_key_credential_store.h"

#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.h>
#include <winrt/Windows.Security.Cryptography.h>
#include <winrt/Windows.Storage.Streams.h>

#include <cstdio>
#include <string>
#include <utility>
#include <vector>

namespace {

using winrt::Windows::Security::Credentials::KeyCredentialCreationOption;
using winrt::Windows::Security::Credentials::KeyCredentialManager;
using winrt::Windows::Security::Cryptography::CryptographicBuffer;
using WindowsStatus = winrt::Windows::Security::Credentials::KeyCredentialStatus;

// The window class of the Windows Hello prompt.
constexpr wchar_t kPromptWindowClass[] = L"Credential Dialog Xaml Host";

// How long after a request the prompt is brought to the front.
constexpr UINT kPromptFocusDelayMs = 500;

KeyCredentialAnswer AnswerOf(WindowsStatus status) {
  KeyCredentialAnswer answer;
  switch (status) {
    case WindowsStatus::Success:
      answer.status = KeyCredentialStatus::kSuccess;
      break;
    case WindowsStatus::NotFound:
      answer.status = KeyCredentialStatus::kNotFound;
      break;
    case WindowsStatus::UserCanceled:
      answer.status = KeyCredentialStatus::kUserCanceled;
      break;
    case WindowsStatus::UserPrefersPassword:
      answer.status = KeyCredentialStatus::kUserPrefersPassword;
      break;
    case WindowsStatus::CredentialAlreadyExists:
      answer.status = KeyCredentialStatus::kCredentialAlreadyExists;
      break;
    case WindowsStatus::SecurityDeviceLocked:
      answer.status = KeyCredentialStatus::kSecurityDeviceLocked;
      break;
    default:
      answer.status = KeyCredentialStatus::kUnknownError;
  }
  return answer;
}

KeyCredentialAnswer AnswerOf(const winrt::hresult_error& error) {
  char code[16];
  std::snprintf(code, sizeof(code), "0x%08X", static_cast<unsigned int>(error.code().value));
  KeyCredentialAnswer answer;
  answer.status = KeyCredentialStatus::kError;
  answer.detail = winrt::to_string(error.message()) + " (HRESULT " + code + ")";
  return answer;
}

// The Windows Hello prompt of a desktop app can open behind its window, as
// KeePassXC and Bitwarden found; a moment after a request this brings it to
// the front. The timer belongs to the window's thread, whose message loop
// runs it once.
void CALLBACK FocusPrompt(HWND, UINT, UINT_PTR timer, DWORD) {
  KillTimer(nullptr, timer);
  if (HWND prompt = FindWindowW(kPromptWindowClass, nullptr)) {
    SetForegroundWindow(prompt);
  }
}

void FocusPromptSoon() { SetTimer(nullptr, 0, kPromptFocusDelayMs, FocusPrompt); }

// Each request below runs as a coroutine started on the window's thread, and
// resumes there after each co_await, as C++/WinRT does in a single-threaded
// apartment, so |reply| answers the app on that thread.

winrt::fire_and_forget AskIsSupported(KeyCredentialReply reply) {
  KeyCredentialAnswer answer;
  try {
    answer.is_supported = co_await KeyCredentialManager::IsSupportedAsync();
    answer.status = KeyCredentialStatus::kSuccess;
  } catch (const winrt::hresult_error& error) {
    answer = AnswerOf(error);
  }
  reply(std::move(answer));
}

winrt::fire_and_forget CreateKey(std::string name, KeyCredentialReply reply) {
  KeyCredentialAnswer answer;
  try {
    FocusPromptSoon();
    const auto created =
        co_await KeyCredentialManager::RequestCreateAsync(winrt::to_hstring(name), KeyCredentialCreationOption::FailIfExists);
    answer = AnswerOf(created.Status());
  } catch (const winrt::hresult_error& error) {
    answer = AnswerOf(error);
  }
  reply(std::move(answer));
}

winrt::fire_and_forget OpenKey(std::string name, KeyCredentialReply reply) {
  KeyCredentialAnswer answer;
  try {
    const auto opened = co_await KeyCredentialManager::OpenAsync(winrt::to_hstring(name));
    answer = AnswerOf(opened.Status());
  } catch (const winrt::hresult_error& error) {
    answer = AnswerOf(error);
  }
  reply(std::move(answer));
}

winrt::fire_and_forget SignWithKey(std::string name, std::vector<uint8_t> challenge, KeyCredentialReply reply) {
  KeyCredentialAnswer answer;
  try {
    const auto opened = co_await KeyCredentialManager::OpenAsync(winrt::to_hstring(name));
    if (opened.Status() != WindowsStatus::Success) {
      answer = AnswerOf(opened.Status());
    } else {
      FocusPromptSoon();
      const auto signed_challenge =
          co_await opened.Credential().RequestSignAsync(CryptographicBuffer::CreateFromByteArray(challenge));
      answer = AnswerOf(signed_challenge.Status());
      if (signed_challenge.Status() == WindowsStatus::Success) {
        winrt::com_array<uint8_t> signature;
        CryptographicBuffer::CopyToByteArray(signed_challenge.Result(), signature);
        answer.signature.assign(signature.begin(), signature.end());
      }
    }
  } catch (const winrt::hresult_error& error) {
    answer = AnswerOf(error);
  }
  reply(std::move(answer));
}

winrt::fire_and_forget DeleteKey(std::string name, KeyCredentialReply reply) {
  KeyCredentialAnswer answer;
  try {
    co_await KeyCredentialManager::DeleteAsync(winrt::to_hstring(name));
    answer.status = KeyCredentialStatus::kSuccess;
  } catch (const winrt::hresult_error& error) {
    answer = AnswerOf(error);
  }
  reply(std::move(answer));
}

class WindowsKeyCredentialStore : public KeyCredentialStore {
 public:
  void IsSupported(KeyCredentialReply reply) override { AskIsSupported(std::move(reply)); }

  void Create(const std::string& name, KeyCredentialReply reply) override { CreateKey(name, std::move(reply)); }

  void Open(const std::string& name, KeyCredentialReply reply) override { OpenKey(name, std::move(reply)); }

  void Sign(const std::string& name, const std::vector<uint8_t>& challenge, KeyCredentialReply reply) override {
    SignWithKey(name, challenge, std::move(reply));
  }

  void Delete(const std::string& name, KeyCredentialReply reply) override { DeleteKey(name, std::move(reply)); }
};

}  // namespace

std::unique_ptr<KeyCredentialStore> MakeWindowsKeyCredentialStore() {
  return std::make_unique<WindowsKeyCredentialStore>();
}
