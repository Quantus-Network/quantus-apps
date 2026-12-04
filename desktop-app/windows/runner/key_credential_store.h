#ifndef RUNNER_KEY_CREDENTIAL_STORE_H_
#define RUNNER_KEY_CREDENTIAL_STORE_H_

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// How a request to Windows Hello ended: Windows.Security.Credentials'
// KeyCredentialStatus, and kError for a call that failed outright.
enum class KeyCredentialStatus {
  kSuccess,
  kUnknownError,
  kNotFound,
  kUserCanceled,
  kUserPrefersPassword,
  kCredentialAlreadyExists,
  kSecurityDeviceLocked,
  // The call itself failed; the answer's detail says how.
  kError,
};

struct KeyCredentialAnswer {
  KeyCredentialStatus status = KeyCredentialStatus::kError;
  // What Windows said, for kError.
  std::string detail;
  // IsSupported's answer.
  bool is_supported = false;
  // Sign's answer.
  std::vector<uint8_t> signature;
};

using KeyCredentialReply = std::function<void(KeyCredentialAnswer)>;

// The keys Windows Hello keeps for this app (KeyCredentialManager). Each call
// answers |reply| once, on the thread that made it.
class KeyCredentialStore {
 public:
  virtual ~KeyCredentialStore() = default;

  // Whether Windows Hello is set up.
  virtual void IsSupported(KeyCredentialReply reply) = 0;

  // Makes the key |name|; Windows Hello asks the person. A key of that name
  // is never replaced: it answers kCredentialAlreadyExists.
  virtual void Create(const std::string& name, KeyCredentialReply reply) = 0;

  // Finds the key |name|, without asking the person.
  virtual void Open(const std::string& name, KeyCredentialReply reply) = 0;

  // The key |name|'s signature of |challenge|; Windows Hello asks the person.
  virtual void Sign(const std::string& name, const std::vector<uint8_t>& challenge, KeyCredentialReply reply) = 0;

  // Deletes the key |name|.
  virtual void Delete(const std::string& name, KeyCredentialReply reply) = 0;
};

#endif  // RUNNER_KEY_CREDENTIAL_STORE_H_
