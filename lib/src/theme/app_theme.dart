import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'palette.dart';
import 'quiet.dart';
import 'themes.dart';

/// Titles: large screen titles, the day's verse, the work being read.
const String kDisplayFontFamily = 'InstrumentSerif';

/// Scripture and every other text read at length.
const String kReadingFontFamily = 'Literata';

/// The brightness axis of the theme system — one of two the user controls.
///
/// This decides light vs dark (or follow the device); the *named theme*
/// (`themeId`, see [resolveThemes]) decides which light and which dark. Keeping
/// them separate is what lets every theme, including "Default", honour a single
/// Light/Dark/System switch.
enum AppThemeMode {
  system,
  light,
  dark;

  String get label => switch (this) {
        AppThemeMode.system => 'System',
        AppThemeMode.light => 'Light',
        AppThemeMode.dark => 'Dark',
      };

  ThemeMode get themeMode => switch (this) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      };

  static AppThemeMode fromName(String? name) {
    return AppThemeMode.values.firstWhere(
      (m) => m.name == name,
      orElse: () => AppThemeMode.system,
    );
  }
}

/// The light and dark [ThemeData] to hand `MaterialApp` for a chosen theme.
///
/// `MaterialApp` always wants both a `theme` and a `darkTheme` and switches
/// between them by `themeMode`. Every theme fills both: "Default" with the
/// platform's own light and dark looks, a named theme with its two palettes.
class ResolvedThemes {
  final ThemeData light;
  final ThemeData dark;
  const ResolvedThemes(this.light, this.dark);
}

/// Build the light and dark [ThemeData] for a theme id.
///
/// Any id this build does not know (a retired theme, the old platform
/// "Default", or one from a newer build) resolves to Quiet, the house theme.
/// The platform *shapes* (Apple's grouped glass, etc) are kept via [_build];
/// only the colours come from the theme.
ResolvedThemes resolveThemes(String themeId,
    {QuietAccent accent = QuietAccent.slate}) {
  final family = PlatformFamily.current();
  final theme =
      namedThemeById(themeId, accent: accent) ?? quietTheme(accent);
  return ResolvedThemes(
    _build(theme.light, family),
    _build(theme.dark, family),
  );
}

/// The raw [AppPalette] a theme would use at a given brightness — the colours
/// only, without building a whole [ThemeData]. The theme picker uses it to paint
/// a live preview swatch of each option in the mode currently in effect.
AppPalette previewPalette(String themeId, Brightness brightness,
    {QuietAccent accent = QuietAccent.slate}) {
  final theme =
      namedThemeById(themeId, accent: accent) ?? quietTheme(accent);
  return brightness == Brightness.dark ? theme.dark : theme.light;
}

/// Turns a palette into a fully-themed [ThemeData].
///
/// The platform-specific styling lives here rather than in each screen, so a
/// screen can keep using `Card`, `ListTile` and `Scaffold` and still read as
/// native. Two families are treated specially:
///
/// * **Apple** gets the grouped-table look — a page a shade behind its cells,
///   hairline separators, square-cornered edge-to-edge sections rather than
///   floating rounded cards, and no Material selection pill in the tab bar.
/// * Everything else keeps Material's own conventions, which *are* native on
///   Android and close enough on Fluent.
ThemeData _build(AppPalette palette, PlatformFamily family) {
  final scheme = palette.scheme;
  final apple = family.isApple;

  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: palette.groupedBackground,
    // SF on Apple, Roboto on Android, Segoe-ish on Windows — resolved from the
    // target platform rather than shipped uniformly.
    typography: Typography.material2021(platform: defaultTargetPlatform),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: ZoomPageTransitionsBuilder(),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(),
        TargetPlatform.linux: ZoomPageTransitionsBuilder(),
      },
    ),
    // Without this, a determinate progress bar shows no progress at all.
    //
    // Material 3 paints the unfilled part of a `LinearProgressIndicator` in
    // `colorScheme.secondaryContainer`, and `ColorScheme`'s constructor falls
    // that back to `secondary` when it is not given. The hand-built palettes
    // set `secondary` to the same accent as `primary` — reasonably, since these
    // are one-accent designs — so the track came out identical to the fill and
    // every bar rendered as a solid accent line whatever its value. A 500 MB
    // download looked the same at 14% as at 99%.
    //
    // Fixed here rather than per palette so it holds for every theme and every
    // bar, and stated explicitly rather than relying on which colour role
    // Material happens to reach for next.
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: Colors.transparent,
    ),
    dividerTheme: DividerThemeData(
      color: palette.separator,
      // A hairline. Material's default 1.0 reads as a rule; Apple's separators
      // are the thinnest the screen can draw.
      thickness: 0.5,
      space: 0.5,
    ),
  );

  // Titles are set in Instrument Serif and reading text in Literata, in every
  // theme: the type is the design, the theme only colours it. Controls and
  // labels keep the platform's own face, so menus, buttons and settings rows
  // still read as native. Instrument Serif has one weight, so the title styles
  // are pinned to regular; a synthesised bold of a display serif looks smeared.
  TextStyle? display(TextStyle? style, {double? size}) => style?.copyWith(
        fontFamily: kDisplayFontFamily,
        fontWeight: FontWeight.w400,
        fontSize: size,
        letterSpacing: 0,
        height: 1.05,
      );
  final textTheme = base.textTheme.copyWith(
    displayLarge: display(base.textTheme.displayLarge),
    displayMedium: display(base.textTheme.displayMedium),
    displaySmall: display(base.textTheme.displaySmall),
    headlineLarge: display(base.textTheme.headlineLarge, size: 40),
    headlineMedium: display(base.textTheme.headlineMedium, size: 36),
    headlineSmall: display(base.textTheme.headlineSmall, size: 28),
  );

  return base.copyWith(
    textTheme: textTheme,
    // Chrome carries the glass on Apple, so nothing underneath may paint an
    // opaque background over it. On other platforms the app bar is a normal
    // surface.
    appBarTheme: AppBarTheme(
      backgroundColor: apple ? Colors.transparent : palette.groupedBackground,
      surfaceTintColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: apple ? 0 : 2,
      centerTitle: apple,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: apple ? Colors.transparent : null,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      // The Material selection pill is the loudest "this is Android" tell on an
      // iOS tab bar, which tints the selected item and draws no highlight.
      indicatorColor: apple ? Colors.transparent : null,
      labelTextStyle: apple
          ? WidgetStateProperty.resolveWith((states) {
              final selected = states.contains(WidgetState.selected);
              return TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: selected ? scheme.primary : palette.secondaryLabel,
              );
            })
          : null,
      iconTheme: apple
          ? WidgetStateProperty.resolveWith((states) {
              final selected = states.contains(WidgetState.selected);
              return IconThemeData(
                color: selected ? scheme.primary : palette.secondaryLabel,
              );
            })
          : null,
    ),
    // Cells. On Apple: no elevation, no rounded floating corners by default —
    // the grouped-list widgets round the outer corners of a whole section
    // instead. On other platforms Material's filled card is correct.
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(apple ? 10 : 12),
        side: apple
            ? BorderSide.none
            : BorderSide(color: palette.separator, width: 0.5),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: apple ? scheme.primary : scheme.onSurfaceVariant,
      textColor: scheme.onSurface,
      subtitleTextStyle: base.textTheme.bodySmall?.copyWith(
        color: palette.secondaryLabel,
      ),
    ),
    // Adaptive controls draw the Cupertino switch/slider on Apple automatically.
    switchTheme: apple ? null : base.switchTheme,
    dialogTheme: DialogThemeData(
      backgroundColor: apple ? scheme.surface : null,
    ),
    // A segmented / filled selection accent that stays on-brand across palettes.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
      ),
    ),
  );
}
