import 'dart:io';

import 'package:council/src/theme/quiet.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Android widgets carry their own copy of Quiet's colours, since they
/// draw without Dart running. It must stay the same as the theme's, as
/// WidgetAccentTests holds the Apple widgets' to theirs.
void main() {
  String hex(Color colour) =>
      colour.toARGB32().toRadixString(16).toUpperCase().padLeft(8, '0');

  const kotlin = 'android/app/src/main/kotlin/site/spencersmith/council';
  final style = File('$kotlin/widgets/WidgetStyle.kt').readAsStringSync();

  test('every accent is Quiet’s', () {
    final accents = [
      for (final m in RegExp(
              r'^ {4}([A-Z]+)\(0x([0-9A-F]{8})\.toInt\(\), 0x([0-9A-F]{8})\.toInt\(\)\)',
              multiLine: true)
          .allMatches(style))
        (m[1]!.toLowerCase(), m[2], m[3]),
    ];
    expect(accents, [
      for (final a in QuietAccent.values) (a.name, hex(a.light), hex(a.dark)),
    ]);
  });

  test('so are the ink and the lines', () {
    final colours = {
      for (final m in RegExp(
              r'val (\w+) = if \(dark\) 0x([0-9A-F]{8})\.toInt\(\) else 0x([0-9A-F]{8})\.toInt\(\)')
          .allMatches(style))
        m[1]!: (m[3], m[2]),
    };
    (String, String) both(Color light, Color dark) => (hex(light), hex(dark));
    expect(
        colours['text'], both(QuietColours.lightText, QuietColours.darkText));
    expect(colours['secondary'],
        both(QuietColours.lightSubtext, QuietColours.darkSubtext));
    expect(colours['separator'],
        both(QuietColours.lightSeparator, QuietColours.darkSeparator));
    expect(colours['onAccent'],
        both(QuietColours.lightOnAccent, QuietColours.darkOnAccent));
    expect(colours['control'],
        both(QuietColours.lightSurface2, QuietColours.darkSurface2));
  });

  test('and the page', () {
    for (final (folder, colour) in [
      ('values', QuietColours.lightBg),
      ('values-night', QuietColours.darkBg),
    ]) {
      final file = File('android/app/src/main/res/$folder/widgets.xml');
      expect(file.readAsStringSync(),
          contains('"widget_page">#${hex(colour).substring(2)}<'));
    }
  });
}
