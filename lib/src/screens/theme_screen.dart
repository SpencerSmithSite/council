import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/palette.dart';
import '../theme/quiet.dart';
import '../theme/glass_controls.dart';
import '../theme/themes.dart';
import '../theme/quiet_widgets.dart';
import '../theme/window_translucency.dart';

/// The theme picker: a brightness mode on top, then the catalogue of themes.
///
/// The two controls are independent — the segmented mode says light or dark (or
/// follow the device), and the list says *which* light and dark. Each row paints
/// a live preview of that theme in the mode currently selected above, so the
/// list restyles itself the moment the mode changes and the choice can be made
/// by eye rather than by name.
class ThemeScreen extends StatelessWidget {
  const ThemeScreen({super.key});

  /// The brightness the swatches should preview: the fixed choice, or — when the
  /// mode follows the system — whatever the device is showing right now.
  Brightness _previewBrightness(BuildContext context, AppThemeMode mode) {
    return switch (mode) {
      AppThemeMode.light => Brightness.light,
      AppThemeMode.dark => Brightness.dark,
      AppThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final brightness = _previewBrightness(context, settings.appThemeMode);

    final quietChosen = settings.themeId == kQuietThemeId;
    // One list: Quiet, then the palettes, then High Contrast.
    final options = <(String, String)>[
      (kQuietThemeId, 'Quiet'),
      for (final t in kPaletteThemes) (t.id, t.label),
      (kHighContrastThemeId, 'High Contrast'),
    ];

    final top = MediaQuery.of(context).padding.top;

    // Full-bleed like the Settings and Browse screens it is pushed from: a
    // scrolling large title with a floating round back button. The theme list
    // sits straight on the page, the chosen row lifted onto a cell, rather
    // than in a grouped section.
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                  // Held to the Quiet measure on a wide window.
                  left: quietExtraInset(MediaQuery.sizeOf(context).width),
                  right: quietExtraInset(MediaQuery.sizeOf(context).width),
                  bottom: 24 + MediaQuery.of(context).padding.bottom),
              children: [
                const LargeTitle('Theme'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SectionLabel('Appearance'),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<AppThemeMode>(
                          segments: const [
                            ButtonSegment(
                                value: AppThemeMode.system,
                                label: Text('System')),
                            ButtonSegment(
                                value: AppThemeMode.light,
                                label: Text('Light')),
                            ButtonSegment(
                                value: AppThemeMode.dark, label: Text('Dark')),
                          ],
                          selected: {settings.appThemeMode},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) =>
                              settings.setThemeMode(s.first),
                        ),
                      ),
                      // Quiet's accents, while Quiet is the theme. Above the
                      // list rather than below it: below twenty rows it would
                      // be out of sight.
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: quietChosen
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 28),
                                  const _SectionLabel('Accent colour'),
                                  _AccentPicker(
                                    selected: settings.quietAccent,
                                    brightness: brightness,
                                    onPick: settings.setQuietAccent,
                                  ),
                                ],
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                      // Before the theme list rather than after it: the list
                      // is long, and this would be lost beneath it.
                      if (WindowTranslucency.isOffered) ...[
                        const SizedBox(height: 28),
                        const _TranslucencySection(),
                      ],
                      const SizedBox(height: 28),
                      const _SectionLabel('Theme'),
                      for (final (id, label) in options)
                        _ThemeOptionTile(
                          label: label,
                          palette: previewPalette(id, brightness,
                              accent: settings.quietAccent),
                          selected: settings.themeId == id,
                          onTap: () => settings.setThemeId(id),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: top + 8,
            left: AppleMetrics.edgeInset,
            child: GlassBubble(
              icon: AppIcons.back,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// A section's name above it: small, grey, spaced capitals.
class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 1.6,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Quiet's accent colours as a row of large dots, the chosen one ringed, with
/// its name underneath.
class _AccentPicker extends StatelessWidget {
  final QuietAccent selected;
  final Brightness brightness;
  final ValueChanged<QuietAccent> onPick;

  const _AccentPicker({
    required this.selected,
    required this.brightness,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final accent in QuietAccent.values)
              _AccentDot(
                colour: accent.forBrightness(brightness),
                label: accent.label,
                selected: accent == selected,
                onTap: () => onPick(accent),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 10, 2, 0),
          child: Text(
            selected.label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _AccentDot extends StatelessWidget {
  final Color colour;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _AccentDot({
    required this.colour,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // A hairline a shade darker than the dot keeps the pale accents from
    // dissolving into a light page.
    final edge = Color.lerp(colour, Colors.black, 0.12)!;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onTap,
          radius: 30,
          child: SizedBox(
            width: 60,
            height: 60,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                width: 60,
                height: 60,
                padding: EdgeInsets.all(selected ? 5 : 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? colour.withValues(alpha: 0.75)
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colour,
                    shape: BoxShape.circle,
                    border: Border.all(color: edge, width: 0.75),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row in the theme list: a dot in the theme's page colour holding its
/// accent, and the name. The chosen row is lifted onto a cell. Under the
/// pointer, or while pressed, the row shows the theme itself: its page colour,
/// edged with its own divider, and the name in its accent.
class _ThemeOptionTile extends StatefulWidget {
  final String label;
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeOptionTile({
    required this.label,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_ThemeOptionTile> createState() => _ThemeOptionTileState();
}

class _ThemeOptionTileState extends State<_ThemeOptionTile> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = widget.palette;
    final preview = _hovered || _pressed;
    final radius = BorderRadius.circular(14);
    final Color background;
    final Color edge;
    if (preview) {
      background = palette.groupedBackground;
      edge = palette.separator;
    } else if (widget.selected) {
      background = scheme.surface;
      edge = Colors.transparent;
    } else {
      background = Colors.transparent;
      edge = Colors.transparent;
    }
    return Semantics(
      selected: widget.selected,
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: background,
            borderRadius: radius,
            border: Border.all(color: edge, width: 1),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: (down) => setState(() => _pressed = down),
              borderRadius: radius,
              // The preview is the feedback; a splash over it would muddy
              // the theme's own colours.
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 13, horizontal: 19),
                child: Row(
                  children: [
                    _ThemeDot(palette: palette),
                    const SizedBox(width: 18),
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 160),
                        style: (Theme.of(context).textTheme.titleMedium ??
                                const TextStyle())
                            .copyWith(
                          fontWeight: FontWeight.w400,
                          color: preview
                              ? palette.scheme.primary
                              : scheme.onSurface,
                        ),
                        child: Text(widget.label),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A theme as a dot: its page colour, edged with its own divider, and its
/// accent in the middle, so themes with similar pages still tell apart.
class _ThemeDot extends StatelessWidget {
  final AppPalette palette;
  const _ThemeDot({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: palette.groupedBackground,
        shape: BoxShape.circle,
        border: Border.all(color: palette.separator, width: 1),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 11,
        height: 11,
        decoration: BoxDecoration(
          color: palette.scheme.primary,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Transparency and blur, on Windows and Linux.
///
/// The scope comes first because it decides what the sliders mean. With it off
/// the sliders are hidden rather than greyed out: there is nothing for them to
/// adjust, and two dead controls read as broken.
class _TranslucencySection extends StatefulWidget {
  const _TranslucencySection();

  @override
  State<_TranslucencySection> createState() => _TranslucencySectionState();
}

class _TranslucencySectionState extends State<_TranslucencySection> {
  /// Whether the window can be see-through here. Null until the runner
  /// answers; Linux says no without a compositor.
  bool? _windowSupported;

  @override
  void initState() {
    super.initState();
    WindowBackdropChannel.isSupported().then((supported) {
      if (mounted) setState(() => _windowSupported = supported);
    });
  }

  static String _percent(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final scope = settings.translucencyScope;
    final windowSupported = _windowSupported ?? false;
    final windows = Platform.isWindows;

    // Windows has four fixed materials behind a whole window rather than a
    // blur radius, so in that mode the blur slider snaps to them and names
    // them. The sidebar's blur is Flutter's own and goes smoothly.
    final steppedBlur = windows && scope == TranslucencyScope.wholeApp;
    final blurLabel = steppedBlur
        ? WindowsBackdrop.forBlur(settings.blur).label
        : _percent(settings.blur);

    final footer = switch (scope) {
      TranslucencyScope.off => windowSupported
          ? 'Let the sidebar, or the whole window, show what is behind it.'
          : 'Let the sidebar show the page behind it.',
      TranslucencyScope.sidebar =>
        'The sidebar frosts the page it slides over.',
      TranslucencyScope.wholeApp => windows
          ? 'Your desktop shows through the page. Windows offers four levels '
              'of blur; Strong is Mica, which tints the window with your '
              'wallpaper rather than showing the windows behind it.'
          : 'Your desktop shows through the page. Any blur behind the window '
              'comes from your desktop (KDE Plasma on X11 blurs it), so the '
              'Blur slider sets the sidebar.',
    };

    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Transparency'),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<TranslucencyScope>(
            segments: [
              for (final s in TranslucencyScope.values)
                ButtonSegment(
                  value: s,
                  label: Text(s.label),
                  enabled: s != TranslucencyScope.wholeApp ||
                      windowSupported ||
                      scope == TranslucencyScope.wholeApp,
                ),
            ],
            selected: {scope},
            showSelectedIcon: false,
            onSelectionChanged: (s) => settings.setTranslucencyScope(s.first),
          ),
        ),
        if (scope != TranslucencyScope.off) ...[
          const SizedBox(height: 8),
          _SliderRow(
            title: 'Transparency',
            value: settings.transparency,
            valueLabel: _percent(settings.transparency),
            onChanged: settings.setTransparency,
          ),
          _SliderRow(
            title: 'Blur',
            value: steppedBlur
                ? WindowsBackdrop.forBlur(settings.blur).index /
                    (WindowsBackdrop.values.length - 1)
                : settings.blur,
            valueLabel: blurLabel,
            divisions: steppedBlur ? WindowsBackdrop.values.length - 1 : null,
            onChanged: settings.setBlur,
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(
            footer,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: muted, height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// A titled 0–1 slider with its value on the right, like Font Size in
/// Settings.
class _SliderRow extends StatelessWidget {
  final String title;
  final double value;
  final String valueLabel;
  final int? divisions;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.title,
    required this.value,
    required this.valueLabel,
    required this.onChanged,
    this.divisions,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: Theme.of(context).textTheme.bodyLarge),
              ),
              Text(valueLabel, style: TextStyle(color: muted)),
            ],
          ),
          Slider.adaptive(
            value: value.clamp(0.0, 1.0),
            divisions: divisions,
            label: divisions == null ? null : valueLabel,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
