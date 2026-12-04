#ifndef RUNNER_WINDOWS_KEY_CREDENTIAL_STORE_H_
#define RUNNER_WINDOWS_KEY_CREDENTIAL_STORE_H_

#include <memory>

#include "key_credential_store.h"

// Windows Hello's own key store (Windows.Security.Credentials'
// KeyCredentialManager). Made, and called, on the window's thread, a COM
// single-threaded apartment: each call answers there.
std::unique_ptr<KeyCredentialStore> MakeWindowsKeyCredentialStore();

#endif  // RUNNER_WINDOWS_KEY_CREDENTIAL_STORE_H_
