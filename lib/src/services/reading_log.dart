import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'reading_widgets.dart';

/// The days the reader read: one entry per calendar day, written when a
/// plan's day is marked read or a chapter is read to its end. What the
/// widgets' streak and season grid are made of, since the plans keep only
/// which of their days are read, not when.
///
/// Stored under `reading_log` as a JSON array of "yyyy-MM-dd" in a string,
/// the key and shape the native Apple app uses (`ReadingLogStore`), and which
/// the Android widgets read and write too (ReadingStats.kt). It names days,
/// never passages.
class ReadingLogStore {
  static const key = 'reading_log';

  /// Told when a day is logged, so the widgets are drawn again. Set once by
  /// the app.
  static void Function()? onChanged;

  Future<Set<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getString(key));
  }

  /// Logs [now]'s day as read. Returns whether it was new. A day that can't be
  /// logged is only missed: the reading it came of stands.
  Future<bool> record([DateTime? now]) async {
    final day = dayOf(now ?? DateTime.now());
    // The widgets log days too.
    final bool added;
    try {
      added = await ReadingWidgets.edit(key, (stored) {
        final days = decode(stored);
        return days.add(day) ? jsonEncode(days.toList()..sort()) : null;
      });
    } catch (e) {
      debugPrint('$day was not logged as read: $e');
      return false;
    }
    if (added) onChanged?.call();
    return added;
  }

  /// The reader's own calendar day, wherever they are: "2026-12-21".
  static String dayOf(DateTime time) => '${'${time.year}'.padLeft(4, '0')}-'
      '${'${time.month}'.padLeft(2, '0')}-${'${time.day}'.padLeft(2, '0')}';

  static final _day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// The days in a stored log. Anything that isn't a day there is (2026-02-29,
  /// a word) is left out rather than failing the rest.
  static Set<String> decode(String? stored) {
    if (stored == null) return {};
    try {
      final raw = jsonDecode(stored);
      if (raw is! List) return {};
      return {
        for (final item in raw)
          if (item is String && _isDay(item)) item,
      };
    } on FormatException {
      return {};
    }
  }

  static bool _isDay(String text) {
    final m = _day.firstMatch(text);
    if (m == null) return false;
    final [year, month, day] = [for (var i = 1; i <= 3; i++) int.parse(m[i]!)];
    // DateTime rolls 29 February over into March; a day that isn't one comes
    // back changed.
    return dayOf(DateTime.utc(year, month, day)) == text;
  }
}

/// Whether the reader read a chapter to its end: the page settled on the
/// section after the one it last settled on, by reading on, not by a jump
/// from the contents. The Apple app's `ChapterReading`.
class ChapterReading {
  /// How long a section is open before the reader has settled on it, so that
  /// paging quickly past five chapters doesn't count as reading them.
  static const pause = Duration(milliseconds: 600);

  int? _last;

  /// The reader went somewhere without reading on: reading is measured from
  /// wherever the page next settles.
  void jumped() => _last = null;

  /// The page settled on section [index]. Returns whether the one before it
  /// was read to its end to get there.
  bool settled(int index) {
    final last = _last;
    _last = index;
    return last != null && index == last + 1;
  }
}
