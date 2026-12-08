import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/theme/window_translucency.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('is off by default, with sliders ready at 30% and two-thirds blur',
      () async {
    final settings = SettingsProvider();
    await settings.load();

    expect(settings.translucencyScope, TranslucencyScope.off);
    expect(settings.transparency, 0.3);
    expect(settings.blur, closeTo(2 / 3, 1e-9));
  });

  test('persists scope, transparency and blur', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setTranslucencyScope(TranslucencyScope.wholeApp);
    await settings.setTransparency(0.55);
    await settings.setBlur(0.2);

    final reloaded = SettingsProvider();
    await reloaded.load();

    expect(reloaded.translucencyScope, TranslucencyScope.wholeApp);
    expect(reloaded.transparency, 0.55);
    expect(reloaded.blur, 0.2);
  });

  test('clamps the sliders to 0–1', () async {
    final settings = SettingsProvider();
    await settings.load();

    await settings.setTransparency(1.4);
    await settings.setBlur(-0.3);

    expect(settings.transparency, 1.0);
    expect(settings.blur, 0.0);
  });

  test('resetAll turns translucency back off', () async {
    final settings = SettingsProvider();
    await settings.load();
    await settings.setTranslucencyScope(TranslucencyScope.sidebar);
    await settings.setTransparency(0.8);

    await settings.resetAll();

    expect(settings.translucencyScope, TranslucencyScope.off);
    expect(settings.transparency, 0.3);
  });

  test('an unknown stored scope reads as off', () {
    expect(TranslucencyScope.fromName('frosted'), TranslucencyScope.off);
    expect(TranslucencyScope.fromName(null), TranslucencyScope.off);
  });

  test('the blur slider snaps to the four Windows backdrops in order', () {
    expect(WindowsBackdrop.forBlur(0), WindowsBackdrop.clear);
    expect(WindowsBackdrop.forBlur(0.1), WindowsBackdrop.clear);
    expect(WindowsBackdrop.forBlur(1 / 3), WindowsBackdrop.aero);
    expect(WindowsBackdrop.forBlur(0.5), WindowsBackdrop.acrylic);
    expect(WindowsBackdrop.forBlur(2 / 3), WindowsBackdrop.acrylic);
    expect(WindowsBackdrop.forBlur(1), WindowsBackdrop.mica);
    expect(WindowsBackdrop.forBlur(7), WindowsBackdrop.mica);
  });

  test('sidebar frosting and opacity follow the sliders', () {
    const t = WindowTranslucency(
      scope: TranslucencyScope.sidebar,
      transparency: 0.25,
      blur: 0.5,
    );
    expect(t.surfaceOpacity, 0.75);
    expect(t.sidebarSigma, WindowTranslucency.maxSidebarSigma / 2);
    expect(t.sidebarIsTranslucent, isTrue);
    expect(t.windowIsTranslucent, isFalse);
  });

  test('high contrast turns translucency off', () {
    const t = WindowTranslucency(
      scope: TranslucencyScope.wholeApp,
      transparency: 0.5,
      blur: 1,
    );
    expect(t.honouring(const MediaQueryData(highContrast: true)),
        WindowTranslucency.off);
    expect(t.honouring(const MediaQueryData()), t);
  });

  test('a see-through theme fades the page, not the cards', () {
    final theme = ThemeData(
      scaffoldBackgroundColor: const Color(0xFFF3F3F3),
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xFFF3F3F3)),
      colorScheme: const ColorScheme.light(surface: Color(0xFFFBFBFB)),
    );
    final faded = seeThroughTheme(theme, 0.4);

    expect(faded.scaffoldBackgroundColor.a, closeTo(0.4, 0.01));
    expect(faded.appBarTheme.backgroundColor!.a, closeTo(0.4, 0.01));
    expect(faded.colorScheme.surface, theme.colorScheme.surface);
  });
}
