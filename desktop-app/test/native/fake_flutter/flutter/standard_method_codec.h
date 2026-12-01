// See binary_messenger.h.
#ifndef FAKE_FLUTTER_STANDARD_METHOD_CODEC_H
#define FAKE_FLUTTER_STANDARD_METHOD_CODEC_H

#include "encodable_value.h"
#include "method_channel.h"

namespace flutter {

class StandardMethodCodec : public MethodCodec<EncodableValue> {
 public:
  static const StandardMethodCodec& GetInstance() {
    static const StandardMethodCodec instance;
    return instance;
  }
};

}  // namespace flutter

#endif  // FAKE_FLUTTER_STANDARD_METHOD_CODEC_H
