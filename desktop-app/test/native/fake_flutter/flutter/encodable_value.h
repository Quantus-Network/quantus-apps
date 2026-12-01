// See binary_messenger.h. Only the kinds of value the runner's channels read.
#ifndef FAKE_FLUTTER_ENCODABLE_VALUE_H
#define FAKE_FLUTTER_ENCODABLE_VALUE_H

#include <map>
#include <string>
#include <utility>
#include <variant>

namespace flutter {

class EncodableValue;
using EncodableMap = std::map<EncodableValue, EncodableValue>;

namespace internal {
using EncodableValueVariant = std::variant<std::monostate, std::string, EncodableMap>;
}  // namespace internal

class EncodableValue : public internal::EncodableValueVariant {
 public:
  EncodableValue() = default;
  explicit EncodableValue(const char* string) : internal::EncodableValueVariant(std::string(string)) {}
  explicit EncodableValue(std::string string) : internal::EncodableValueVariant(std::move(string)) {}
  explicit EncodableValue(EncodableMap map) : internal::EncodableValueVariant(std::move(map)) {}
};

}  // namespace flutter

#endif  // FAKE_FLUTTER_ENCODABLE_VALUE_H
