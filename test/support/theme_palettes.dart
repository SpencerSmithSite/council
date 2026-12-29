import 'package:flutter/material.dart';

import 'package:council/src/theme/palette.dart';
import 'package:council/src/theme/quiet.dart';
import 'package:council/src/theme/themes.dart';

final communityPalettes = <String, AppPalette>{
  for (final t in kNamedThemes) ...{
    '${t.label} (dark)': t.dark,
    '${t.label} (light)': t.light,
  },
  for (final a in QuietAccent.values) ...{
    'Quiet ${a.label} (dark)': quietTheme(a).dark,
    'Quiet ${a.label} (light)': quietTheme(a).light,
  },
};

final platformPalettes = <String, AppPalette>{
  'Apple (dark)': applePalette(Brightness.dark),
  'Apple (light)': applePalette(Brightness.light),
  'Fluent (dark)': fluentPalette(Brightness.dark),
  'Fluent (light)': fluentPalette(Brightness.light),
  'Material (dark)': materialPalette(Brightness.dark),
  'Material (light)': materialPalette(Brightness.light),
};
