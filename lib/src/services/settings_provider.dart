import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/quiet.dart';
import '../theme/themes.dart';
import 'settings_service.dart';

/// Reactive view over [SettingsService].
///
/// The persisted preferences (theme, font size, citation visibility) are only
/// meaningful if the widget tree rebuilds when they change, so every screen
/// reads them from here rather than calling [SettingsService] directly.
class SettingsProvider extends ChangeNotifier {
  final SettingsService _settings = SettingsService();

  AppThemeMode _themeMode = AppThemeMode.system;
  String _themeId = kInitialThemeId;
  QuietAccent _quietAccent = QuietAccent.slate;
  double _fontScale = 1.0;
  bool _showCitations = true;
  bool _autoCheckUpdates = true;
  bool _isLoaded = false;
  bool _hasOnboarded = false;

  /// The brightness mode (System / Light / Dark). Paired with [themeId] it fully
  /// describes the appearance. Screens read this; `MaterialApp` reads [themeMode].
  AppThemeMode get appThemeMode => _themeMode;

  /// Derived so `MaterialApp` can switch its `theme`/`darkTheme`.
  ThemeMode get themeMode => _themeMode.themeMode;

  /// The chosen theme: Quiet unless the reader picked one of the palettes or
  /// High Contrast. A stored id this build does not offer (the retired
  /// platform "Default", or a retired palette) reads as Quiet; the stored
  /// value is left alone until the reader picks again.
  /// `MaterialApp` passes this to `resolveThemes`.
  String get themeId => _themeId;

  /// Quiet's accent. Kept when another theme is chosen, so going back to
  /// Quiet brings back the reader's colour.
  QuietAccent get quietAccent => _quietAccent;

  double get fontScale => _fontScale;
  bool get showCitations => _showCitations;

  /// Whether to look for a newer Council at launch. On unless turned off — see
  /// [SettingsService.getAutoCheckUpdates] for why that default is deliberate.
  bool get autoCheckUpdates => _autoCheckUpdates;

  /// False on first launch, and only then.
  bool get hasOnboarded => _hasOnboarded;

  /// False until the first load from disk completes.
  bool get isLoaded => _isLoaded;

  /// True when the theme follows the OS brightness rather than an override.
  bool get followsSystemTheme => _themeMode == AppThemeMode.system;

  Future<void> completeOnboarding() async {
    _hasOnboarded = true;
    await _settings.setHasOnboarded(true);
    notifyListeners();
  }

  Future<void> load() async {
    _themeMode = AppThemeMode.fromName(await _settings.getThemeMode());
    final storedTheme = await _settings.getThemeId();
    // A merged theme's former id is read as the theme that took it over; an
    // id this build doesn't know opens as Quiet. Neither rewrites storage.
    _themeId = (storedTheme == null ? null : namedThemeById(storedTheme)?.id) ??
        kInitialThemeId;
    _quietAccent = QuietAccent.fromName(await _settings.getQuietAccent());
    _fontScale = await _settings.getFontSize();
    _showCitations = await _settings.getShowCitations();
    _autoCheckUpdates = await _settings.getAutoCheckUpdates();
    _hasOnboarded = await _settings.getHasOnboarded();
    _isLoaded = true;
    notifyListeners();
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    await _settings.setThemeMode(mode.name);
  }

  Future<void> setThemeId(String id) async {
    _themeId = id;
    notifyListeners();
    await _settings.setThemeId(id);
  }

  /// Picks Quiet in [accent]: choosing an accent is choosing Quiet.
  Future<void> setQuietAccent(QuietAccent accent) async {
    _quietAccent = accent;
    _themeId = kQuietThemeId;
    notifyListeners();
    await _settings.setQuietAccent(accent.name);
    await _settings.setThemeId(kQuietThemeId);
  }

  Future<void> setFontScale(double scale) async {
    // SettingsService clamps on write; mirror it so the in-memory value and the
    // persisted value can't drift.
    _fontScale = scale.clamp(0.8, 1.5);
    notifyListeners();
    await _settings.setFontSize(_fontScale);
  }

  Future<void> setShowCitations(bool show) async {
    _showCitations = show;
    notifyListeners();
    await _settings.setShowCitations(show);
  }

  Future<void> setAutoCheckUpdates(bool value) async {
    _autoCheckUpdates = value;
    notifyListeners();
    await _settings.setAutoCheckUpdates(value);
  }

  Future<void> resetAll() async {
    await _settings.clearAll();
    await load();
  }
}
