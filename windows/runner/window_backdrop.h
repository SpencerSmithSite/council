#ifndef RUNNER_WINDOW_BACKDROP_H_
#define RUNNER_WINDOW_BACKDROP_H_

#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <windows.h>

#include <memory>
#include <string>

// Lets the app make its window see-through, with one of the blurs Windows
// offers behind it. Answers the `council/window_backdrop` channel; the Dart
// side is lib/src/theme/window_translucency.dart.
//
// Windows takes no blur radius. It has a few fixed materials, so the app's
// blur slider snaps to them: clear (no blur), aero, acrylic and mica, in
// increasing order of blur.
class WindowBackdrop {
 public:
  WindowBackdrop(flutter::BinaryMessenger* messenger, HWND window);

  // Re-applies the last backdrop. Windows drops DWM attributes in a few cases
  // (a theme change, for one), so the window calls this when that happens.
  void Reapply();

 private:
  void Apply(const std::string& kind, bool dark);
  void Reset();

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::string kind_ = "none";
  bool dark_ = false;
};

#endif  // RUNNER_WINDOW_BACKDROP_H_
