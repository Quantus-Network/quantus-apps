// See binary_messenger.h. Only the kinds of value the runner's channels read.
#ifndef FAKE_FLUTTER_ENCODABLE_VALUE_H
#define FAKE_FLUTTER_ENCODABLE_VALUE_H

#include <cstdint>
#include <map>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace flutter {

class EncodableValue;
using EncodableMap = std::map<EncodableValue, EncodableValue>;

namespace internal {
using EncodableValueVariant = std::variant<std::monostate, bool, std::string, std::vector<uint8_t>, EncodableMap>;
}  // namespace internal

class EncodableValue : public internal::EncodableValueVariant {
 public:
  EncodableValue() = default;
  explicit EncodableValue(const char* string) : internal::EncodableValueVariant(std::string(string)) {}
  explicit EncodableValue(std::string string) : internal::EncodableValueVariant(std::move(string)) {}
  explicit EncodableValue(bool value) : internal::EncodableValueVariant(value) {}
  explicit EncodableValue(std::vector<uint8_t> bytes) : internal::EncodableValueVariant(std::move(bytes)) {}
  explicit EncodableValue(EncodableMap map) : internal::EncodableValueVariant(std::move(map)) {}
};

}  // namespace flutter

#endif  // FAKE_FLUTTER_ENCODABLE_VALUE_H
