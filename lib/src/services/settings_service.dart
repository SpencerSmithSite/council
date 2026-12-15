import 'package:shared_preferences/shared_preferences.dart';

class SettingsService {
  // Legacy keys, read only for migration now.
  //  * `dark_mode` predates named themes — a plain light/dark bool.
  //  * `theme_choice` was the single enum (system/light/dark/catppuccinMocha)
  //    before the mode and the named theme became two independent settings.
  static const String _darkModeKey = 'dark_mode';
  static const String _themeChoiceKey = 'theme_choice';
  // The two current keys: the brightness mode and the named theme.
  static const String _themeModeKey = 'theme_mode';
  static const String _themeIdKey = 'theme_id';
  static const String _quietAccentKey = 'quiet_accent';
  static const String _fontSizeKey = 'font_size';
  static const String _showCitationsKey = 'show_citations';
  static const String _autoCheckUpdatesKey = 'auto_check_updates';
  static const String _translucencyScopeKey = 'window_translucency_scope';
  static const String _transparencyKey = 'window_transparency';
  static const String _blurKey = 'window_blur';

  Future<SharedPreferences> get _prefs async => await SharedPreferences.getInstance();

  /// The stored brightness mode name (`system`/`light`/`dark`), or null if never
  /// set. Migrates old installs: the `theme_choice` enum's `catppuccinMocha` was
  /// a dark theme so it maps to `dark`; the pre-theme `dark_mode` bool maps
  /// true → `dark`, false → `light`.
  Future<String?> getThemeMode() async {
    final prefs = await _prefs;
    final stored = prefs.getString(_themeModeKey);
    if (stored != null) return stored;
    final legacy = prefs.getString(_themeChoiceKey);
    if (legacy != null) {
      if (legacy == 'light' || legacy == 'dark') return legacy;
      if (legacy == 'catppuccinMocha') return 'dark';
      return 'system';
    }
    if (prefs.containsKey(_darkModeKey)) {
      return (prefs.getBool(_darkModeKey) ?? false) ? 'dark' : 'light';
    }
    return null;
  }

  /// The stored named-theme id, or null if never set (the provider reads that as
  /// Quiet, the theme a fresh install starts on). The only legacy value that carried a named
  /// palette was `catppuccinMocha`, which becomes the `catppuccin` theme.
  Future<String?> getThemeId() async {
    final prefs = await _prefs;
    final stored = prefs.getString(_themeIdKey);
    if (stored != null) return stored;
    if (prefs.getString(_themeChoiceKey) == 'catppuccinMocha') {
      return 'catppuccin';
    }
    return null;
  }

  Future<void> setThemeMode(String name) async {
    final prefs = await _prefs;
    await prefs.setString(_themeModeKey, name);
    // The legacy keys can only mislead a future migration now that the two
    // string keys are authoritative.
    await prefs.remove(_darkModeKey);
    await prefs.remove(_themeChoiceKey);
  }

  Future<void> setThemeId(String id) async {
    final prefs = await _prefs;
    await prefs.setString(_themeIdKey, id);
    await prefs.remove(_themeChoiceKey);
  }

  /// Quiet's accent by name (`slate`, `sage`, …), or null if never chosen.
  Future<String?> getQuietAccent() async {
    final prefs = await _prefs;
    return prefs.getString(_quietAccentKey);
  }

  Future<void> setQuietAccent(String name) async {
    final prefs = await _prefs;
    await prefs.setString(_quietAccentKey, name);
  }

  /// Get font size multiplier (1.0 = default)
  /// Where the reader stopped in a given work.
  ///
  /// Per source rather than one global position: someone reading Genesis and
  /// dipping into Trent should find both where they left them. Stored as a
  /// section index because ids are stable within a corpus build but sections
  /// are what the reader is actually navigating.
  Future<int> getReadingPosition(int sourceId) async {
    final prefs = await _prefs;
    return prefs.getInt('reading_position_$sourceId') ?? 0;
  }

  Future<void> setReadingPosition(int sourceId, int index) async {
    final prefs = await _prefs;
    await prefs.setInt('reading_position_$sourceId', index);
  }

  Future<double> getFontSize() async {
    final prefs = await _prefs;
    return prefs.getDouble(_fontSizeKey) ?? 1.0;
  }
  
  /// Set font size multiplier
  Future<void> setFontSize(double size) async {
    final prefs = await _prefs;
    await prefs.setDouble(_fontSizeKey, size.clamp(0.8, 1.5));
  }
  
  /// Get show citations preference
  /// Whether the reader has been through first-run setup.
  ///
  /// Stored rather than inferred from an empty library: someone who
  /// deliberately removed every collection should not be walked through setup
  /// again every time they open the app.
  Future<bool> getHasOnboarded() async {
    final prefs = await _prefs;
    return prefs.getBool('has_onboarded') ?? false;
  }

  Future<void> setHasOnboarded(bool value) async {
    final prefs = await _prefs;
    await prefs.setBool('has_onboarded', value);
  }

  Future<bool> getShowCitations() async {
    final prefs = await _prefs;
    return prefs.getBool(_showCitationsKey) ?? true;
  }
  
  /// Home's catechism: an id from assets/daily_catechism.json, `off`, or
  /// null for the default (`DailyCatechisms.key`).
  Future<String?> getDailyCatechism() async {
    final prefs = await _prefs;
    return prefs.getString('daily_catechism');
  }

  Future<void> setDailyCatechism(String id) async {
    final prefs = await _prefs;
    await prefs.setString('daily_catechism', id);
  }

  /// Home's devotional: a book id from DevotionalBook, `off`, or null for
  /// the default (`DailyDevotionals.key`).
  Future<String?> getDailyDevotional() async {
    final prefs = await _prefs;
    return prefs.getString('daily_devotional');
  }

  Future<void> setDailyDevotional(String id) async {
    final prefs = await _prefs;
    await prefs.setString('daily_devotional', id);
  }

  /// Set show citations preference
  Future<void> setShowCitations(bool show) async {
    final prefs = await _prefs;
    await prefs.setBool(_showCitationsKey, show);
  }

  /// Whether to look for a newer Council at launch.
  ///
  /// On by default, and that default is the point. Council is a direct download
  /// everywhere but iOS — no Play Store, no Mac App Store, no package manager —
  /// so nothing tells a reader a new build exists. Off by default would leave
  /// most installs sitting on whatever version they first downloaded, which is
  /// what was happening before this existed.
  Future<bool> getAutoCheckUpdates() async {
    final prefs = await _prefs;
    return prefs.getBool(_autoCheckUpdatesKey) ?? true;
  }

  Future<void> setAutoCheckUpdates(bool value) async {
    final prefs = await _prefs;
    await prefs.setBool(_autoCheckUpdatesKey, value);
  }

  /// Which part of the window is see-through (Windows and Linux): a
  /// [TranslucencyScope] name, or null for never set, which reads as off.
  Future<String?> getTranslucencyScope() async {
    final prefs = await _prefs;
    return prefs.getString(_translucencyScopeKey);
  }

  Future<void> setTranslucencyScope(String name) async {
    final prefs = await _prefs;
    await prefs.setString(_translucencyScopeKey, name);
  }

  /// How see-through a translucent surface is, 0–1. The default is enough to
  /// show the effect is on without costing legibility.
  Future<double> getTransparency() async {
    final prefs = await _prefs;
    return (prefs.getDouble(_transparencyKey) ?? 0.3).clamp(0.0, 1.0);
  }

  Future<void> setTransparency(double value) async {
    final prefs = await _prefs;
    await prefs.setDouble(_transparencyKey, value.clamp(0.0, 1.0));
  }

  /// How strongly a translucent surface blurs what is behind it, 0–1.
  Future<double> getBlur() async {
    final prefs = await _prefs;
    return (prefs.getDouble(_blurKey) ?? 2 / 3).clamp(0.0, 1.0);
  }

  Future<void> setBlur(double value) async {
    final prefs = await _prefs;
    await prefs.setDouble(_blurKey, value.clamp(0.0, 1.0));
  }

  /// Clear all settings
  Future<void> clearAll() async {
    final prefs = await _prefs;
    await prefs.remove(_darkModeKey);
    await prefs.remove(_themeChoiceKey);
    await prefs.remove(_themeModeKey);
    await prefs.remove(_themeIdKey);
    await prefs.remove(_quietAccentKey);
    await prefs.remove(_fontSizeKey);
    await prefs.remove(_showCitationsKey);
    await prefs.remove(_autoCheckUpdatesKey);
    // Read-aloud's voice and speed (ReadAloudSettings).
    await prefs.remove('read_aloud_voice');
    await prefs.remove('read_aloud_rate');
    await prefs.remove(_translucencyScopeKey);
    await prefs.remove(_transparencyKey);
    await prefs.remove(_blurKey);
    // The dismissed "sent off this device" warnings come back.
    await prefs.remove('privacy_notices_dismissed');
    // Home's catechism goes back to the default (DailyCatechisms.key).
    await prefs.remove('daily_catechism');
    // And its devotional (DailyDevotionals.key).
    await prefs.remove('daily_devotional');
    // The reading-plan reminder goes off (ReadingReminderSettings); the
    // caller reschedules, which takes the pending ones away.
    await prefs.remove('reading_reminder');
    await prefs.remove('reading_reminder_minutes');
  }
}
