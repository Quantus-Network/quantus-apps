// The parts of Flutter's Windows client wrapper that the runner's own channels
// use, so they can be tested on any platform. CI's Windows build compiles the
// runner against the real headers.
#ifndef FAKE_FLUTTER_BINARY_MESSENGER_H
#define FAKE_FLUTTER_BINARY_MESSENGER_H

#include <any>
#include <map>
#include <string>

namespace flutter {

class BinaryMessenger {
 public:
  // The MethodCallHandler each channel on this messenger answers with, by the
  // channel's name. A test calls one as the app would.
  std::map<std::string, std::any> method_call_handlers;
};

}  // namespace flutter

#endif  // FAKE_FLUTTER_BINARY_MESSENGER_H
