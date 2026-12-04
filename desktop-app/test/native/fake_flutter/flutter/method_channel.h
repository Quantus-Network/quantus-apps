// See binary_messenger.h.
#ifndef FAKE_FLUTTER_METHOD_CHANNEL_H
#define FAKE_FLUTTER_METHOD_CHANNEL_H

#include <functional>
#include <memory>
#include <string>
#include <utility>

#include "binary_messenger.h"
#include "encodable_value.h"

namespace flutter {

template <typename T = EncodableValue>
class MethodCall {
 public:
  MethodCall(const std::string& method_name, std::unique_ptr<T> arguments)
      : method_name_(method_name), arguments_(std::move(arguments)) {}

  const std::string& method_name() const { return method_name_; }
  const T* arguments() const { return arguments_.get(); }

 private:
  std::string method_name_;
  std::unique_ptr<T> arguments_;
};

template <typename T = EncodableValue>
class MethodResult {
 public:
  virtual ~MethodResult() = default;

  void Success() { SuccessInternal(nullptr); }
  void Success(const T& result) { SuccessInternal(&result); }
  void Error(const std::string& error_code, const std::string& error_message = "") {
    ErrorInternal(error_code, error_message, nullptr);
  }
  void NotImplemented() { NotImplementedInternal(); }

 protected:
  virtual void SuccessInternal(const T* result) = 0;
  virtual void ErrorInternal(const std::string& error_code, const std::string& error_message,
                             const T* error_details) = 0;
  virtual void NotImplementedInternal() = 0;
};

template <typename T>
using MethodCallHandler = std::function<void(const MethodCall<T>& call, std::unique_ptr<MethodResult<T>> result)>;

template <typename T>
class MethodCodec {};

template <typename T = EncodableValue>
class MethodChannel {
 public:
  MethodChannel(BinaryMessenger* messenger, const std::string& name, const MethodCodec<T>*)
      : messenger_(messenger), name_(name) {}

  void SetMethodCallHandler(MethodCallHandler<T> handler) const {
    messenger_->method_call_handlers[name_] = std::move(handler);
  }

 private:
  BinaryMessenger* messenger_;
  std::string name_;
};

}  // namespace flutter

#endif  // FAKE_FLUTTER_METHOD_CHANNEL_H
