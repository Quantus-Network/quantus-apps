#ifndef RUNNER_WINDOWS_HELLO_H_
#define RUNNER_WINDOWS_HELLO_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

#include "key_credential_store.h"

// The Windows Hello keys that seal the recovery phrase (finding 19), for the
// app: WindowsHelloKeys in lib/services/windows_hello.dart is its side.
//
// A failure comes as a code the app tells apart: "cancelled" when the person
// cancelled the prompt or chose their password, "keyGone" when there is no
// key of that name, "badArguments" for a call the app should never make, and
// "failed", with what Windows said, for anything else.
class WindowsHello {
 public:
  // Answers the app on |messenger| from |store|.
  WindowsHello(flutter::BinaryMessenger* messenger, std::unique_ptr<KeyCredentialStore> store);

  WindowsHello(const WindowsHello&) = delete;
  WindowsHello& operator=(const WindowsHello&) = delete;

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Shared with the requests still under way, which may answer after this
  // is gone.
  std::shared_ptr<KeyCredentialStore> store_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_WINDOWS_HELLO_H_
