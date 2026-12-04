// How the Windows runner answers the app's Windows Hello calls. Windows Hello
// itself answers from the fake key store below, so this runs anywhere, under
// the sanitizers:
//
//   c++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=undefined \
//     -I test/native/fake_flutter -I windows/runner \
//     test/native/windows_hello_test.cpp windows/runner/windows_hello.cpp \
//     -o /tmp/windows_hello_test && /tmp/windows_hello_test
#include <any>
#include <cstdint>
#include <cstdio>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "windows_hello.h"

static int failures = 0;

#define CHECK(condition)                                                   \
  do {                                                                     \
    if (!(condition)) {                                                    \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      failures++;                                                          \
    }                                                                      \
  } while (false)

namespace {

using Bytes = std::vector<uint8_t>;

KeyCredentialAnswer AnswerOf(KeyCredentialStatus status) {
  KeyCredentialAnswer answer;
  answer.status = status;
  return answer;
}

// Windows Hello as the runner sees it: its keys by name, each signing a
// challenge the same way every time. Each call answers at once.
class FakeKeyStore : public KeyCredentialStore {
 public:
  bool is_supported = true;

  // The keys this PC holds, by name, as a number their signatures mix in.
  std::map<std::string, uint8_t> keys;

  // When set, the prompts (Create and Sign) answer this.
  std::optional<KeyCredentialAnswer> prompt_answer;

  // When set, every call answers this.
  std::optional<KeyCredentialAnswer> failure;

  // The calls made, in order, with the key's name.
  std::vector<std::string> calls;
  Bytes signed_challenge;

  void IsSupported(KeyCredentialReply reply) override {
    calls.push_back("IsSupported");
    if (failure) return reply(*failure);
    KeyCredentialAnswer answer = AnswerOf(KeyCredentialStatus::kSuccess);
    answer.is_supported = is_supported;
    reply(answer);
  }

  void Create(const std::string& name, KeyCredentialReply reply) override {
    calls.push_back("Create " + name);
    if (failure) return reply(*failure);
    if (prompt_answer) return reply(*prompt_answer);
    if (keys.count(name) != 0) return reply(AnswerOf(KeyCredentialStatus::kCredentialAlreadyExists));
    keys[name] = static_cast<uint8_t>(keys.size() + 1);
    reply(AnswerOf(KeyCredentialStatus::kSuccess));
  }

  void Open(const std::string& name, KeyCredentialReply reply) override {
    calls.push_back("Open " + name);
    if (failure) return reply(*failure);
    reply(AnswerOf(keys.count(name) != 0 ? KeyCredentialStatus::kSuccess : KeyCredentialStatus::kNotFound));
  }

  void Sign(const std::string& name, const Bytes& challenge, KeyCredentialReply reply) override {
    calls.push_back("Sign " + name);
    signed_challenge = challenge;
    if (failure) return reply(*failure);
    const auto key = keys.find(name);
    if (key == keys.end()) return reply(AnswerOf(KeyCredentialStatus::kNotFound));
    if (prompt_answer) return reply(*prompt_answer);
    KeyCredentialAnswer answer = AnswerOf(KeyCredentialStatus::kSuccess);
    answer.signature = SignatureOf(key->second, challenge);
    reply(answer);
  }

  void Delete(const std::string& name, KeyCredentialReply reply) override {
    calls.push_back("Delete " + name);
    if (failure) return reply(*failure);
    // Windows' own answer for a missing key is not relied on.
    if (keys.erase(name) == 0) {
      KeyCredentialAnswer answer = AnswerOf(KeyCredentialStatus::kError);
      answer.detail = "no such key";
      return reply(answer);
    }
    reply(AnswerOf(KeyCredentialStatus::kSuccess));
  }

  static Bytes SignatureOf(uint8_t key, const Bytes& challenge) {
    Bytes signature;
    for (const uint8_t byte : challenge) {
      signature.push_back(static_cast<uint8_t>(byte ^ key));
    }
    return signature;
  }
};

struct Reply {
  bool succeeded = false;
  std::optional<flutter::EncodableValue> value;
  std::string error_code;
  std::string error_message;
};

class RecordingResult : public flutter::MethodResult<flutter::EncodableValue> {
 public:
  explicit RecordingResult(Reply* reply) : reply_(reply) {}

 protected:
  void SuccessInternal(const flutter::EncodableValue* result) override {
    reply_->succeeded = true;
    if (result) reply_->value = *result;
  }
  void ErrorInternal(const std::string& error_code, const std::string& error_message,
                     const flutter::EncodableValue*) override {
    reply_->error_code = error_code;
    reply_->error_message = error_message;
  }
  void NotImplementedInternal() override { reply_->error_code = "not implemented"; }

 private:
  Reply* reply_;
};

// The runner's side of the channel over a fake key store, and the app calling it.
class App {
 public:
  App() {
    auto store = std::make_unique<FakeKeyStore>();
    store_ = store.get();
    hello_ = std::make_unique<WindowsHello>(&messenger_, std::move(store));
  }

  FakeKeyStore& store() { return *store_; }

  Reply Call(const std::string& method, std::unique_ptr<flutter::EncodableValue> arguments) {
    const auto handler = std::any_cast<flutter::MethodCallHandler<flutter::EncodableValue>>(
        messenger_.method_call_handlers.at("app.quantus/windows_hello"));
    Reply reply;
    handler(flutter::MethodCall<flutter::EncodableValue>(method, std::move(arguments)),
            std::make_unique<RecordingResult>(&reply));
    return reply;
  }

  Reply Call(const std::string& method, flutter::EncodableMap arguments) {
    return Call(method, std::make_unique<flutter::EncodableValue>(std::move(arguments)));
  }

  Reply IsSupported() { return Call("isSupported", flutter::EncodableMap{}); }
  Reply Create(const std::string& name) { return Call("create", Named(name)); }
  Reply Delete(const std::string& name) { return Call("delete", Named(name)); }
  Reply Sign(const std::string& name, const Bytes& challenge) {
    flutter::EncodableMap arguments = Named(name);
    arguments.emplace(flutter::EncodableValue("challenge"), flutter::EncodableValue(challenge));
    return Call("sign", std::move(arguments));
  }

  static flutter::EncodableMap Named(const std::string& name) {
    flutter::EncodableMap arguments;
    arguments.emplace(flutter::EncodableValue("name"), flutter::EncodableValue(name));
    return arguments;
  }

 private:
  flutter::BinaryMessenger messenger_;
  FakeKeyStore* store_;
  std::unique_ptr<WindowsHello> hello_;
};

const Bytes kChallenge = {1, 2, 3, 250};

bool IsBool(const Reply& reply, bool expected) {
  const bool* value = reply.value ? std::get_if<bool>(&*reply.value) : nullptr;
  return value && *value == expected;
}

bool IsBytes(const Reply& reply, const Bytes& expected) {
  const Bytes* value = reply.value ? std::get_if<Bytes>(&*reply.value) : nullptr;
  return value && *value == expected;
}

bool Contains(const std::string& text, const std::string& part) { return text.find(part) != std::string::npos; }

void TestAskingWhetherWindowsHelloIsSetUpAnswersWhatItSays() {
  App app;
  CHECK(IsBool(app.IsSupported(), true));

  app.store().is_supported = false;
  CHECK(IsBool(app.IsSupported(), false));
}

void TestSigningAnswersTheKeysSignatureOfTheChallenge() {
  App app;
  app.store().keys["key"] = 9;

  const Reply reply = app.Sign("key", kChallenge);

  CHECK(reply.succeeded);
  CHECK(IsBytes(reply, FakeKeyStore::SignatureOf(9, kChallenge)));
  CHECK(app.store().signed_challenge == kChallenge);
}

void TestFailuresComeAsTheCodesTheAppTellsApart() {
  App app;
  app.store().keys["key"] = 9;

  app.store().prompt_answer = AnswerOf(KeyCredentialStatus::kUserCanceled);
  CHECK(app.Sign("key", kChallenge).error_code == "cancelled");
  CHECK(app.Create("another").error_code == "cancelled");

  // The person chose their password over Windows Hello: no key for the app.
  app.store().prompt_answer = AnswerOf(KeyCredentialStatus::kUserPrefersPassword);
  CHECK(app.Sign("key", kChallenge).error_code == "cancelled");

  app.store().prompt_answer = AnswerOf(KeyCredentialStatus::kSecurityDeviceLocked);
  const Reply locked = app.Sign("key", kChallenge);
  CHECK(locked.error_code == "failed");
  CHECK(Contains(locked.error_message, "SecurityDeviceLocked"));

  app.store().prompt_answer = AnswerOf(KeyCredentialStatus::kUnknownError);
  const Reply unknown = app.Sign("key", kChallenge);
  CHECK(unknown.error_code == "failed");
  CHECK(Contains(unknown.error_message, "UnknownError"));
  app.store().prompt_answer.reset();

  CHECK(app.Sign("missing", kChallenge).error_code == "keyGone");

  KeyCredentialAnswer thrown = AnswerOf(KeyCredentialStatus::kError);
  thrown.detail = "Access is denied. (HRESULT 0x80070005)";
  app.store().failure = thrown;
  const Reply denied = app.IsSupported();
  CHECK(denied.error_code == "failed");
  CHECK(denied.error_message == thrown.detail);
  CHECK(!denied.succeeded);
}

void TestCreatingAKeyThatExistsIsAnErrorAndNeverReplacesIt() {
  App app;
  CHECK(app.Create("key").succeeded);
  const uint8_t made = app.store().keys.at("key");

  const Reply again = app.Create("key");

  CHECK(again.error_code == "failed");
  CHECK(Contains(again.error_message, "CredentialAlreadyExists"));
  CHECK(app.store().keys.at("key") == made);
  for (const std::string& call : app.store().calls) {
    CHECK(!Contains(call, "Delete"));
  }
}

void TestDeletingAMissingKeySucceedsWithoutAskingWindowsToDeleteIt() {
  App app;

  const Reply missing = app.Delete("key");

  CHECK(missing.succeeded);
  CHECK(app.store().calls == std::vector<std::string>{"Open key"});

  app.store().keys["key"] = 9;
  CHECK(app.Delete("key").succeeded);
  CHECK(app.store().keys.empty());
  CHECK(app.store().calls.back() == "Delete key");

  KeyCredentialAnswer thrown = AnswerOf(KeyCredentialStatus::kError);
  thrown.detail = "The device is not ready.";
  app.store().failure = thrown;
  CHECK(app.Delete("key").error_code == "failed");
}

void TestUnknownMethodsAreNotImplementedAndWrongArgumentsAreRefused() {
  App app;

  CHECK(app.Call("frobnicate", flutter::EncodableMap{}).error_code == "not implemented");

  CHECK(app.Call("create", nullptr).error_code == "badArguments");
  CHECK(app.Call("create", flutter::EncodableMap{}).error_code == "badArguments");
  CHECK(app.Create("").error_code == "badArguments");
  flutter::EncodableMap not_text;
  not_text.emplace(flutter::EncodableValue("name"), flutter::EncodableValue(true));
  CHECK(app.Call("delete", std::move(not_text)).error_code == "badArguments");

  CHECK(app.Call("sign", App::Named("key")).error_code == "badArguments");
  CHECK(app.Sign("key", Bytes{}).error_code == "badArguments");
  flutter::EncodableMap text_challenge = App::Named("key");
  text_challenge.emplace(flutter::EncodableValue("challenge"), flutter::EncodableValue("bytes"));
  CHECK(app.Call("sign", std::move(text_challenge)).error_code == "badArguments");

  CHECK(app.store().calls.empty());
}

}  // namespace

int main() {
  TestAskingWhetherWindowsHelloIsSetUpAnswersWhatItSays();
  TestSigningAnswersTheKeysSignatureOfTheChallenge();
  TestFailuresComeAsTheCodesTheAppTellsApart();
  TestCreatingAKeyThatExistsIsAnErrorAndNeverReplacesIt();
  TestDeletingAMissingKeySucceedsWithoutAskingWindowsToDeleteIt();
  TestUnknownMethodsAreNotImplementedAndWrongArgumentsAreRefused();
  if (failures != 0) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All Windows Hello checks passed\n");
  return 0;
}
