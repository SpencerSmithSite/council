import 'package:flutter/material.dart';

import 'themes.dart';

// `QuietAccent` and `QuietColours` are generated from the "quiet" object in
// shared/themes.json (which the native Apple app reads too) by
// tools/generate_themes.py.
part 'quiet.g.dart';

/// The id of Quiet, the house theme and the default for anyone who has not
/// chosen another.
const String kQuietThemeId = 'quiet';

// Quiet is the one theme whose accent the reader picks: everything else about
// it (the warm white page, the blue-grey night, the ink and the hairlines)
// stays put, so the accent is the only colour that can change and it has to
// look right against both of those grounds.
//
// Each accent is a pair, because one colour cannot do both jobs: on the light
// page it has to be dark enough to read as text (every light accent is at
// least 4.5:1 on the page), and on the dark page light enough for the same
// reason. The pairs are the same hue at the two lightnesses, so the choice
// survives the switch between light and dark.

/// Quiet in a given accent.
NamedTheme quietTheme(QuietAccent accent) => NamedTheme(
      id: kQuietThemeId,
      label: 'Quiet',
      light: buildPalette(
        brightness: Brightness.light,
        bg: QuietColours.lightBg,
        surface: QuietColours.lightSurface,
        surface2: QuietColours.lightSurface2,
        text: QuietColours.lightText,
        subtext: QuietColours.lightSubtext,
        separator: QuietColours.lightSeparator,
        accent: accent.light,
        onAccent: QuietColours.lightOnAccent,
      ),
      dark: buildPalette(
        brightness: Brightness.dark,
        bg: QuietColours.darkBg,
        surface: QuietColours.darkSurface,
        surface2: QuietColours.darkSurface2,
        text: QuietColours.darkText,
        subtext: QuietColours.darkSubtext,
        separator: QuietColours.darkSeparator,
        accent: accent.dark,
        onAccent: QuietColours.darkOnAccent,
      ),
    );
