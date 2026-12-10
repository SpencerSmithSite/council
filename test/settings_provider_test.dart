import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/theme/app_theme.dart';
import 'package:council/src/theme/quiet.dart';
import 'package:council/src/theme/themes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('defaults to system mode, Quiet theme, 1.0x text, citations on',
      () async {
    final settings = SettingsProvider();
    await settings.load();

    expect(settings.appThemeMode, AppThemeMode.system);
    expect(settings.themeId, kQuietThemeId);
    expect(settings.quietAccent, QuietAccent.slate);
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.fontScale, 1.0);
    expect(settings.showCitations, isTrue);
    expect(settings.isLoaded, isTrue);
  });

  test('persists and reloads mode and named theme independently', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setThemeMode(AppThemeMode.dark);
    await settings.setThemeId('nord');
    await settings.setFontScale(1.3);
    await settings.setShowCitations(false);

    final reloaded = SettingsProvider();
    await reloaded.load();

    expect(reloaded.appThemeMode, AppThemeMode.dark);
    expect(reloaded.themeId, 'nord');
    expect(reloaded.themeMode, ThemeMode.dark);
    expect(reloaded.fontScale, closeTo(1.3, 0.001));
    expect(reloaded.showCitations, isFalse);
  });

  test('migrates the legacy dark_mode bool to a brightness mode', () async {
    // A user who set Dark before named themes existed keeps that brightness,
    // and, having never picked a palette, gets the theme a fresh install does.
    SharedPreferences.setMockInitialValues({'dark_mode': true});
    final settings = SettingsProvider();
    await settings.load();
    expect(settings.appThemeMode, AppThemeMode.dark);
    expect(settings.themeId, kInitialThemeId);

    SharedPreferences.setMockInitialValues({'dark_mode': false});
    final light = SettingsProvider();
    await light.load();
    expect(light.appThemeMode, AppThemeMode.light);
    expect(light.themeId, kInitialThemeId);
  });

  test('migrates the legacy catppuccinMocha choice to mode+theme', () async {
    // The old single-enum value carried both a brightness and a palette; it
    // splits into a dark mode and the catppuccin theme.
    SharedPreferences.setMockInitialValues({'theme_choice': 'catppuccinMocha'});
    final settings = SettingsProvider();
    await settings.load();
    expect(settings.appThemeMode, AppThemeMode.dark);
    expect(settings.themeId, 'catppuccin');
  });

  test('migrates a legacy plain light/dark choice to the initial theme', () async {
    SharedPreferences.setMockInitialValues({'theme_choice': 'dark'});
    final settings = SettingsProvider();
    await settings.load();
    expect(settings.appThemeMode, AppThemeMode.dark);
    expect(settings.themeId, kInitialThemeId);
  });

  test('notifies listeners so the widget tree rebuilds', () async {
    final settings = SettingsProvider();
    await settings.load();

    var notifications = 0;
    settings.addListener(() => notifications++);

    await settings.setThemeMode(AppThemeMode.light);
    await settings.setThemeId('nord');
    await settings.setFontScale(0.9);
    await settings.setShowCitations(false);

    expect(notifications, 4);
  });

  test('clamps font scale to the supported range', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setFontScale(5.0);
    expect(settings.fontScale, 1.5);

    await settings.setFontScale(0.1);
    expect(settings.fontScale, 0.8);
  });

  test('resetAll restores defaults', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setThemeMode(AppThemeMode.dark);
    await settings.setThemeId('gruvbox');
    await settings.setFontScale(1.5);
    await settings.resetAll();

    expect(settings.appThemeMode, AppThemeMode.system);
    expect(settings.themeId, kInitialThemeId);
    expect(settings.fontScale, 1.0);
    expect(settings.showCitations, isTrue);
  });

  test('choosing an accent chooses Quiet, and the accent survives', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setThemeId('nord');
    await settings.setQuietAccent(QuietAccent.sage);
    expect(settings.themeId, kQuietThemeId);

    await settings.setThemeId('nord');
    final reloaded = SettingsProvider();
    await reloaded.load();
    expect(reloaded.themeId, 'nord');
    expect(reloaded.quietAccent, QuietAccent.sage);
  });

  test('a retired theme or the old platform Default opens as Quiet', () async {
    for (final id in [kDefaultThemeId, 'dracula', 'matrix', 'no-such-theme']) {
      SharedPreferences.setMockInitialValues({'theme_id': id});
      final settings = SettingsProvider();
      await settings.load();
      expect(settings.themeId, kQuietThemeId, reason: id);
    }
  });

  test('a merged theme opens from either of its former ids', () async {
    for (final (former, merged) in [
      ('solarized-light', 'solarized'),
      ('solarized-dark', 'solarized'),
      ('github-light', 'github'),
      ('github-dark', 'github'),
    ]) {
      SharedPreferences.setMockInitialValues({'theme_id': former});
      final settings = SettingsProvider();
      await settings.load();
      expect(settings.themeId, merged, reason: former);
    }
  });

  test('every offered palette resolves', () {
    for (final id in [...kPaletteThemeIds, kHighContrastThemeId]) {
      expect(namedThemeById(id), isNotNull, reason: id);
    }
    expect(kPaletteThemeIds.length + 1, kNamedThemes.length);
  });
}
