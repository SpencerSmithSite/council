import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/inset_group.dart';
import '../theme/palette.dart';
import '../theme/glass_controls.dart';
import '../theme/themes.dart';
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

    // Default first, then the named catalogue in the order it was defined.
    final options = <({String id, String label})>[
      (id: kDefaultThemeId, label: 'Default'),
      for (final t in kNamedThemes) (id: t.id, label: t.label),
    ];

    final top = MediaQuery.of(context).padding.top;

    // Full-bleed like the Settings and Browse screens it is pushed from: a
    // scrolling large title with a floating round back button, and the content
    // in grouped inset sections rather than under a solid app bar.
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                  bottom: 16 + MediaQuery.of(context).padding.bottom),
              children: [
                const LargeTitle('Theme'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InsetGroup(
                        header: 'Appearance',
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: SizedBox(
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
                                      value: AppThemeMode.dark,
                                      label: Text('Dark')),
                                ],
                                selected: {settings.appThemeMode},
                                showSelectedIcon: false,
                                onSelectionChanged: (s) =>
                                    settings.setThemeMode(s.first),
                              ),
                            ),
                          ),
                        ],
                      ),
                      // Before the theme list rather than after it: the list
                      // is long, and this would be lost beneath it.
                      if (WindowTranslucency.isOffered) ...[
                        const SizedBox(height: 22),
                        const _TranslucencySection(),
                      ],
                      const SizedBox(height: 22),
                      InsetGroup(
                        header: 'Theme',
                        children: [
                          for (final option in options)
                            _ThemeOptionTile(
                              label: option.label,
                              palette: previewPalette(option.id, brightness),
                              selected: settings.themeId == option.id,
                              onTap: () => settings.setThemeId(option.id),
                            ),
                        ],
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

/// One row in the theme list: a live swatch, the name, and a check when chosen.
class _ThemeOptionTile extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
        child: Row(
          children: [
            _ThemeSwatch(palette: palette),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
              ),
            ),
            if (selected)
              Icon(AppIcons.check, color: scheme.primary, size: 22),
          ],
        ),
      ),
    );
  }
}

/// A miniature of the app in a theme: the page colour behind a cell that holds
/// an accent dot and two text bars. Small, but every colour that defines a theme
/// is present, so two themes are told apart at a glance.
class _ThemeSwatch extends StatelessWidget {
  final AppPalette palette;
  const _ThemeSwatch({required this.palette});

  @override
  Widget build(BuildContext context) {
    final scheme = palette.scheme;
    return Container(
      width: 62,
      height: 46,
      decoration: BoxDecoration(
        color: palette.groupedBackground,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: palette.separator, width: 1),
      ),
      padding: const EdgeInsets.all(6),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Container(
              height: 3,
              width: 22,
              decoration: BoxDecoration(
                color: palette.secondaryLabel,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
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
              'of blur; Strong is Mica, which shows only your wallpaper.'
          : 'Your desktop shows through the page. Any blur behind the window '
              'comes from your desktop (KDE Plasma on X11 blurs it), so the '
              'Blur slider sets the sidebar.',
    };

    return InsetGroup(
      header: 'Transparency',
      footer: footer,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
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
        ),
        if (scope != TranslucencyScope.off) ...[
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
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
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
