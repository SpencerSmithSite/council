import 'dart:convert';

import 'package:flutter/services.dart';

/// One verse for Home, from assets/daily_verses.json (built from the bundled
/// King James Version by tools/build_daily_verses.py).
class DailyVerse {
  final String reference;
  final String text;

  /// The KJV source and the chapter's content unit, to open the passage.
  final int sourceId;
  final int unitId;

  const DailyVerse({
    required this.reference,
    required this.text,
    required this.sourceId,
    required this.unitId,
  });
}

/// The verse for a date: entry (day of year - 1) mod count, the same rule the
/// native Apple app uses, so both show the same verse on the same day.
class DailyVerses {
  static const asset = 'assets/daily_verses.json';

  final int sourceId;
  final List<({String reference, String text, int unitId})> verses;

  const DailyVerses._(this.sourceId, this.verses);

  static DailyVerses? _cached;

  static Future<DailyVerses> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final doc = jsonDecode(await rootBundle.loadString(asset))
        as Map<String, dynamic>;
    final loaded = DailyVerses._(doc['sourceId'] as int, [
      for (final v in (doc['verses'] as List).cast<Map<String, dynamic>>())
        (
          reference: v['reference'] as String,
          text: v['text'] as String,
          unitId: v['unitId'] as int,
        ),
    ]);
    return _cached = loaded;
  }

  /// 1 for 1 January. Counted in calendar days, not lengths of 24 hours: in
  /// summer time the first hour of a day is only 23 hours after the last one
  /// began, and would show yesterday's verse.
  static int dayOfYear(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day)
          .difference(DateTime.utc(date.year))
          .inDays +
      1;

  DailyVerse forDate(DateTime date) {
    final v = verses[(dayOfYear(date) - 1) % verses.length];
    return DailyVerse(
      reference: v.reference,
      text: v.text,
      sourceId: sourceId,
      unitId: v.unitId,
    );
  }
}
