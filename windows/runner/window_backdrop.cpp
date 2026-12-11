#include "window_backdrop.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

namespace {

// Undocumented, but stable since Windows 10 1803 and what every app that
// draws Aero or Acrylic behind its own content uses. Loaded at run time so a
// Windows that lacks it simply gets no blur rather than failing to start.
enum AccentState {
  ACCENT_DISABLED = 0,
  ACCENT_ENABLE_TRANSPARENTGRADIENT = 2,
  ACCENT_ENABLE_BLURBEHIND = 3,
  ACCENT_ENABLE_ACRYLICBLURBEHIND = 4,
};

struct AccentPolicy {
  AccentState state;
  DWORD flags;
  DWORD gradient_color;  // ABGR
  DWORD animation_id;
};

constexpr DWORD kWcaAccentPolicy = 19;

struct WindowCompositionAttribData {
  DWORD attribute;
  PVOID data;
  SIZE_T size;
};

using SetWindowCompositionAttributeFn =
    BOOL(WINAPI*)(HWND, WindowCompositionAttribData*);

// DWM attributes, defined here in case the SDK building this is older than
// Windows 11's.
constexpr DWORD kDwmUseImmersiveDarkMode = 20;
constexpr DWORD kDwmSystemBackdropType = 38;
// The pre-release Mica switch, honoured by Windows 11 builds before 22523.
constexpr DWORD kDwmMicaEffect = 1029;

// DWMWA_SYSTEMBACKDROP_TYPE values.
// Auto is the default every window starts with: no backdrop for a Win32 app.
constexpr int kBackdropAuto = 0;
constexpr int kBackdropAcrylic = 3;
// Mica Alt, made for tabbed windows. Takes more of the wallpaper's colour
// than plain Mica, which over most wallpapers is close to a flat grey and
// reads as an opaque window rather than a material.
constexpr int kBackdropMicaAlt = 4;

// The builds that matter: Windows 11, and the Windows 11 build that made
// system backdrops a documented attribute.
constexpr DWORD kWindows11 = 22000;
constexpr DWORD kSystemBackdropBuild = 22523;

DWORD WindowsBuild() {
  using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  static DWORD build = [] {
    HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
    if (!ntdll) return DWORD{0};
    auto get_version = reinterpret_cast<RtlGetVersionFn>(
        ::GetProcAddress(ntdll, "RtlGetVersion"));
    if (!get_version) return DWORD{0};
    RTL_OSVERSIONINFOW info = {};
    info.dwOSVersionInfoSize = sizeof(info);
    return get_version(&info) == 0 ? info.dwBuildNumber : DWORD{0};
  }();
  return build;
}

// Flag 2 draws the gradient colour over the whole window rather than only its
// border.
constexpr DWORD kAccentTintWholeWindow = 2;

void SetAccent(HWND window, AccentState state, DWORD gradient_color,
               DWORD flags = kAccentTintWholeWindow) {
  static auto set_attribute = reinterpret_cast<SetWindowCompositionAttributeFn>(
      ::GetProcAddress(::GetModuleHandleW(L"user32.dll"),
                       "SetWindowCompositionAttribute"));
  if (!set_attribute) return;
  AccentPolicy policy = {state, flags, gradient_color, 0};
  WindowCompositionAttribData data = {kWcaAccentPolicy, &policy,
                                      sizeof(policy)};
  set_attribute(window, &data);
}

void SetDark(HWND window, bool dark) {
  BOOL value = dark ? TRUE : FALSE;
  ::DwmSetWindowAttribute(window, kDwmUseImmersiveDarkMode, &value,
                          sizeof(value));
}

// The system's own preference, which the window follows when it is opaque.
bool SystemPrefersDark() {
  DWORD light = 1;
  DWORD size = sizeof(light);
  ::RegGetValueW(HKEY_CURRENT_USER,
                 L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\"
                 L"Personalize",
                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light,
                 &size);
  return light == 0;
}

}  // namespace

WindowBackdrop::WindowBackdrop(flutter::BinaryMessenger* messenger,
                               HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "council/window_backdrop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "isSupported") {
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (call.method_name() == "apply") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("bad-arguments", "Expected a map.");
            return;
          }
          std::string kind = "none";
          bool dark = false;
          auto k = args->find(flutter::EncodableValue("kind"));
          if (k != args->end()) {
            if (const auto* s = std::get_if<std::string>(&k->second)) kind = *s;
          }
          auto d = args->find(flutter::EncodableValue("dark"));
          if (d != args->end()) {
            if (const auto* b = std::get_if<bool>(&d->second)) dark = *b;
          }
          Apply(kind, dark);
          result->Success();
          return;
        }
        result->NotImplemented();
      });
}

void WindowBackdrop::Reapply() {
  if (kind_ != "none") Apply(kind_, dark_);
}

// Undoes every kind of backdrop, so switching between them never leaves two
// stacked: an Aero accent under Mica draws both.
void WindowBackdrop::Reset() {
  SetAccent(window_, ACCENT_DISABLED, 0);
  const DWORD build = WindowsBuild();
  if (build >= kSystemBackdropBuild) {
    int automatic = kBackdropAuto;
    ::DwmSetWindowAttribute(window_, kDwmSystemBackdropType, &automatic,
                            sizeof(automatic));
  } else if (build >= kWindows11) {
    BOOL off = FALSE;
    ::DwmSetWindowAttribute(window_, kDwmMicaEffect, &off, sizeof(off));
  }
  MARGINS margins = {0, 0, 0, 0};
  ::DwmExtendFrameIntoClientArea(window_, &margins);
}

void WindowBackdrop::Apply(const std::string& kind, bool dark) {
  kind_ = kind;
  dark_ = dark;
  Reset();

  if (kind == "none") {
    SetDark(window_, SystemPrefersDark());
    return;
  }

  // Match the title bar, and the tint Windows gives Mica and Acrylic, to the
  // app's brightness rather than the system's.
  SetDark(window_, dark);

  const DWORD build = WindowsBuild();
  std::string effective = kind;
  // Mica is Windows 11 only. Acrylic is the nearest thing on Windows 10.
  if (effective == "mica" && build < kWindows11) effective = "acrylic";

  if (effective == "mica" || (effective == "acrylic" &&
                              build >= kSystemBackdropBuild)) {
    // System backdrops draw into the frame, so the frame is extended over
    // the whole client area: the "sheet of glass".
    MARGINS margins = {-1};
    ::DwmExtendFrameIntoClientArea(window_, &margins);
    if (build >= kSystemBackdropBuild) {
      int type = effective == "mica" ? kBackdropMicaAlt : kBackdropAcrylic;
      ::DwmSetWindowAttribute(window_, kDwmSystemBackdropType, &type,
                              sizeof(type));
    } else {
      BOOL on = TRUE;
      ::DwmSetWindowAttribute(window_, kDwmMicaEffect, &on, sizeof(on));
    }
    return;
  }

  // The accent-policy blurs take a tint as well. The app paints its own,
  // through the page's opacity, so this one is all but clear: an alpha of
  // zero makes Acrylic fall back to an opaque fill on some builds.
  const DWORD tint = dark ? 0x01202020 : 0x01F3F3F3;
  if (effective == "acrylic") {
    SetAccent(window_, ACCENT_ENABLE_ACRYLICBLURBEHIND, tint);
  } else if (effective == "aero") {
    // No tint at all. With the whole-window tint flag, Windows 11 drops the
    // blur and fills the window with a flat grey, and the app's translucent
    // text drops out with it. The page's own opacity is tint enough.
    SetAccent(window_, ACCENT_ENABLE_BLURBEHIND, 0, 0);
  } else {
    SetAccent(window_, ACCENT_ENABLE_TRANSPARENTGRADIENT, 0);
  }
}
