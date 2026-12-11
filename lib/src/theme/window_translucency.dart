import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Which part of the window is see-through on Windows and Linux.
enum TranslucencyScope {
  /// Every surface is opaque, as before this setting existed.
  off,

  /// Only the navigation sidebar. It frosts the page beneath it; the window
  /// itself stays opaque, so this works on every desktop.
  sidebar,

  /// The whole window lets the desktop through, with the system blurring it
  /// where the platform can (Mica, Acrylic or Aero on Windows; KDE Plasma's
  /// blur effect on Linux). The sidebar frosts too.
  wholeApp;

  String get label => switch (this) {
        TranslucencyScope.off => 'Off',
        TranslucencyScope.sidebar => 'Sidebar',
        TranslucencyScope.wholeApp => 'Whole app',
      };

  static TranslucencyScope fromName(String? name) {
    return TranslucencyScope.values.firstWhere(
      (s) => s.name == name,
      orElse: () => TranslucencyScope.off,
    );
  }
}

/// The blur Windows can draw behind a whole window.
///
/// Windows does not take a blur radius. It offers a handful of fixed system
/// materials, so the blur slider snaps to these in whole-app mode. Ordered
/// from least to most blur.
enum WindowsBackdrop {
  /// No blur: the desktop shows through sharp.
  clear('None'),

  /// The Windows 7-style blur. Light, and the cheapest.
  aero('Light'),

  /// Acrylic: heavier blur with the system's grain.
  acrylic('Medium'),

  /// Mica Alt: the wallpaper only, blurred so far it reads as a tint of its
  /// colour, never the windows behind. Windows 11; falls back to Acrylic on
  /// Windows 10.
  mica('Strong');

  const WindowsBackdrop(this.label);
  final String label;

  /// The backdrop for a 0–1 blur value: the slider's four stops.
  static WindowsBackdrop forBlur(double blur) {
    final index = (blur.clamp(0.0, 1.0) * (values.length - 1)).round();
    return values[index];
  }
}

/// The user's translucency settings, resolved for the platform it runs on.
@immutable
class WindowTranslucency {
  final TranslucencyScope scope;

  /// 0 is opaque, 1 is fully see-through.
  final double transparency;

  /// 0 is no blur, 1 is the most there is.
  final double blur;

  const WindowTranslucency({
    required this.scope,
    required this.transparency,
    required this.blur,
  });

  static const off = WindowTranslucency(
    scope: TranslucencyScope.off,
    transparency: 0,
    blur: 0,
  );

  /// Whether this platform offers the setting at all.
  ///
  /// Windows and Linux only. Apple platforms use Liquid Glass, which is drawn
  /// to Apple's rules rather than to sliders, and Android has no window to see
  /// through.
  static bool get isOffered =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  /// The largest frosting the sidebar applies, as a blur sigma. Past this the
  /// page beneath stops reading as anything but colour.
  static const double maxSidebarSigma = 30;

  bool get sidebarIsTranslucent => scope != TranslucencyScope.off;
  bool get windowIsTranslucent => scope == TranslucencyScope.wholeApp;

  /// The opacity a translucent surface is painted at.
  double get surfaceOpacity => 1 - transparency.clamp(0.0, 1.0);

  /// The sidebar's blur, as a sigma for [ui.ImageFilter.blur].
  double get sidebarSigma => blur.clamp(0.0, 1.0) * maxSidebarSigma;

  /// The backdrop the window should ask Windows for.
  WindowsBackdrop get windowsBackdrop => WindowsBackdrop.forBlur(blur);

  /// The same settings with translucency turned off when the system asks for
  /// higher contrast. Flutter has no "reduce transparency" flag on Windows or
  /// Linux, so high contrast is the closest signal there is.
  WindowTranslucency honouring(MediaQueryData? media) {
    if (media != null && media.highContrast) return off;
    return this;
  }

  @override
  bool operator ==(Object other) =>
      other is WindowTranslucency &&
      other.scope == scope &&
      other.transparency == transparency &&
      other.blur == blur;

  @override
  int get hashCode => Object.hash(scope, transparency, blur);
}

/// Talks to the runner's native window code: `windows/runner/window_backdrop.cpp`
/// and `linux/runner/window_backdrop.cc`.
///
/// Only the window's backdrop goes through here. How opaque the page is painted
/// is Flutter's job, through the theme, so dragging the transparency slider
/// never crosses the channel.
class WindowBackdropChannel {
  WindowBackdropChannel._();

  static const _channel = MethodChannel('council/window_backdrop');

  static bool? _supported;

  /// What the window last asked for. Starts at `none`, which is how every
  /// window opens, so a reader who never turns this on never touches the
  /// native code at all.
  static String _applied = 'none';

  /// Whether the window can be made see-through here.
  ///
  /// Always on Windows. On Linux only under a compositing window manager;
  /// without one, a see-through window shows black.
  static Future<bool> isSupported() async {
    if (!WindowTranslucency.isOffered) return false;
    if (_supported != null) return _supported!;
    try {
      _supported = await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      _supported = false;
    } on PlatformException {
      _supported = false;
    }
    return _supported!;
  }

  /// Ask the window for a backdrop. `none` returns it to an opaque window.
  ///
  /// Repeats of the last request are dropped, so this is cheap to call on
  /// every rebuild.
  static Future<void> apply({
    required WindowTranslucency translucency,
    required Brightness brightness,
  }) async {
    if (!WindowTranslucency.isOffered) return;
    final kind = translucency.windowIsTranslucent
        ? translucency.windowsBackdrop.name
        : 'none';
    final dark = brightness == Brightness.dark;
    // Brightness only tints a backdrop, so an opaque window ignores it.
    final key = kind == 'none' ? kind : '$kind/$dark';
    if (key == _applied) return;
    _applied = key;
    try {
      await _channel.invokeMethod<void>('apply', {'kind': kind, 'dark': dark});
    } on MissingPluginException {
      // A test, or a runner built before this existed: stay opaque.
    } on PlatformException catch (e) {
      debugPrint('Window backdrop unavailable: ${e.message}');
    }
  }
}

/// Keeps the native window backdrop in step with the settings and the theme.
///
/// Sits inside `MaterialApp` so it sees the brightness actually in effect:
/// Mica and Acrylic are tinted light or dark by Windows itself, and have to
/// match the app rather than the system when the two differ.
class WindowBackdropSync extends StatelessWidget {
  final WindowTranslucency translucency;
  final Widget child;

  const WindowBackdropSync({
    super.key,
    required this.translucency,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (WindowTranslucency.isOffered) {
      final brightness = Theme.of(context).brightness;
      final effective = translucency.honouring(MediaQuery.maybeOf(context));
      // After the frame, so a slider drag never waits on the platform.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WindowBackdropChannel.apply(
          translucency: effective,
          brightness: brightness,
        );
      });
    }
    return child;
  }
}

/// Paints the sidebar as frosted glass when the setting asks for it, and as
/// the plain [color] otherwise.
///
/// A `BackdropFilter` blurs what Flutter painted beneath the sidebar: the page
/// it slides over. In whole-app mode that page is itself see-through, so the
/// desktop's own blur shows through the frosting too.
class TranslucentPanel extends StatelessWidget {
  final WindowTranslucency translucency;
  final Color color;
  final Widget child;

  const TranslucentPanel({
    super.key,
    required this.translucency,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final effective = translucency.honouring(MediaQuery.maybeOf(context));
    if (!WindowTranslucency.isOffered || !effective.sidebarIsTranslucent) {
      return ColoredBox(color: color, child: child);
    }
    final tinted = ColoredBox(
      color: color.withValues(alpha: color.a * effective.surfaceOpacity),
      child: child,
    );
    final sigma = effective.sidebarSigma;
    if (sigma <= 0) return tinted;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: tinted,
      ),
    );
  }
}

/// [theme] with its page background painted at [opacity], so a see-through
/// window shows through the page.
///
/// Only the page goes translucent. Cards, sheets and dialogs keep their solid
/// surfaces, which is how Windows 11 itself layers content over Mica: the
/// backdrop shows around the content, never behind body text.
ThemeData seeThroughTheme(ThemeData theme, double opacity) {
  Color fade(Color c) => c.withValues(alpha: c.a * opacity);
  return theme.copyWith(
    scaffoldBackgroundColor: fade(theme.scaffoldBackgroundColor),
    appBarTheme: theme.appBarTheme.copyWith(
      backgroundColor: theme.appBarTheme.backgroundColor == null
          ? null
          : fade(theme.appBarTheme.backgroundColor!),
    ),
  );
}
