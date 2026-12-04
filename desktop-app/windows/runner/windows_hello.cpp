#include "windows_hello.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace {

constexpr char kChannelName[] = "app.quantus/windows_hello";

using Result = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

const char* StatusName(KeyCredentialStatus status) {
  switch (status) {
    case KeyCredentialStatus::kSuccess:
      return "Success";
    case KeyCredentialStatus::kUnknownError:
      return "UnknownError";
    case KeyCredentialStatus::kNotFound:
      return "NotFound";
    case KeyCredentialStatus::kUserCanceled:
      return "UserCanceled";
    case KeyCredentialStatus::kUserPrefersPassword:
      return "UserPrefersPassword";
    case KeyCredentialStatus::kCredentialAlreadyExists:
      return "CredentialAlreadyExists";
    case KeyCredentialStatus::kSecurityDeviceLocked:
      return "SecurityDeviceLocked";
    case KeyCredentialStatus::kError:
      return "Error";
  }
  return "an unknown status";
}

// Answers |result| with the failure |answer| holds.
void Fail(const Result& result, const KeyCredentialAnswer& answer) {
  switch (answer.status) {
    case KeyCredentialStatus::kUserCanceled:
    case KeyCredentialStatus::kUserPrefersPassword:
      result->Error("cancelled", StatusName(answer.status));
      return;
    case KeyCredentialStatus::kNotFound:
      result->Error("keyGone", StatusName(answer.status));
      return;
    case KeyCredentialStatus::kError:
      result->Error("failed", answer.detail);
      return;
    default:
      result->Error("failed", StatusName(answer.status));
  }
}

// Succeeds with no value when |answer| does, and fails as it says otherwise.
KeyCredentialReply SucceedOrFail(Result result) {
  return [result](KeyCredentialAnswer answer) {
    if (answer.status == KeyCredentialStatus::kSuccess) {
      result->Success();
    } else {
      Fail(result, answer);
    }
  };
}

// The argument |key| of |arguments| when it is a |T|, or null.
template <typename T>
const T* Argument(const flutter::EncodableMap* arguments, const char* key) {
  if (!arguments) {
    return nullptr;
  }
  const auto found = arguments->find(flutter::EncodableValue(key));
  return found == arguments->end() ? nullptr : std::get_if<T>(&found->second);
}

}  // namespace

WindowsHello::WindowsHello(flutter::BinaryMessenger* messenger, std::unique_ptr<KeyCredentialStore> store)
    : store_(std::move(store)) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        Handle(call, std::move(result));
      });
}

void WindowsHello::Handle(const flutter::MethodCall<flutter::EncodableValue>& call, Result result) {
  const std::string& method = call.method_name();
  if (method == "isSupported") {
    store_->IsSupported([result](KeyCredentialAnswer answer) {
      if (answer.status == KeyCredentialStatus::kSuccess) {
        result->Success(flutter::EncodableValue(answer.is_supported));
      } else {
        Fail(result, answer);
      }
    });
    return;
  }
  if (method != "create" && method != "sign" && method != "delete") {
    result->NotImplemented();
    return;
  }

  const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
  const std::string* name = Argument<std::string>(arguments, "name");
  if (!name || name->empty()) {
    result->Error("badArguments", method + " needs the key's name");
    return;
  }

  if (method == "create") {
    store_->Create(*name, SucceedOrFail(result));
  } else if (method == "sign") {
    const auto* challenge = Argument<std::vector<uint8_t>>(arguments, "challenge");
    if (!challenge || challenge->empty()) {
      result->Error("badArguments", "sign needs the challenge to sign");
      return;
    }
    store_->Sign(*name, *challenge, [result](KeyCredentialAnswer answer) {
      if (answer.status == KeyCredentialStatus::kSuccess) {
        result->Success(flutter::EncodableValue(std::move(answer.signature)));
      } else {
        Fail(result, answer);
      }
    });
  } else {
    // A key that is not there is already deleted. Opening it tells, without
    // relying on what deleting a missing key answers.
    store_->Open(*name, [store = store_, key = *name, result](KeyCredentialAnswer opened) {
      if (opened.status == KeyCredentialStatus::kNotFound) {
        result->Success();
      } else if (opened.status != KeyCredentialStatus::kSuccess) {
        Fail(result, opened);
      } else {
        store->Delete(key, SucceedOrFail(result));
      }
    });
  }
}
