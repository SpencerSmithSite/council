import 'dart:convert';

import 'package:flutter/services.dart';

/// The books Home can read a devotional from.
enum DevotionalBook {
  /// *Morning and Evening*: a reading for each morning and each evening.
  morningEvening('morning-evening', 'Morning and Evening'),

  /// *Faith's Checkbook*: a promise for each day.
  checkbook('checkbook', 'Faith’s Checkbook');

  final String id;

  /// The name in the menus.
  final String shortTitle;

  const DevotionalBook(this.id, this.shortTitle);
}

/// Today's reading for Home, from assets/daily_devotional.json (built from
/// the corpus by tools/build_daily_devotional.py).
class DevotionalReading {
  final DevotionalBook book;

  /// Morning or evening, for *Morning and Evening*; null for the Checkbook.
  final bool? evening;

  /// The Checkbook's title for the day ("The Bible's First Promise").
  final String? title;

  /// The Scripture the reading is on, without quotation marks.
  final String text;
  final String reference;

  /// The reading's opening sentences.
  final String excerpt;

  /// The work and the content unit holding the reading, to open it. The work
  /// is in the Charles Spurgeon pack, so it may not be installed.
  final int sourceId;
  final int unitId;

  /// The work's full title, as the library shows it.
  final String sourceTitle;

  /// For the Checkbook, whose sections each hold several days: the day's
  /// title as the reader shows it, to bring it into view.
  final String? find;

  const DevotionalReading({
    required this.book,
    required this.evening,
    required this.title,
    required this.text,
    required this.reference,
    required this.excerpt,
    required this.sourceId,
    required this.unitId,
    required this.sourceTitle,
    this.find,
  });
}

typedef _Entry = ({
  String? title,
  String? find,
  String text,
  String reference,
  String excerpt,
  int unitId,
});

/// Spurgeon's readings by date: each book's entry for the reader's calendar
/// day, the same in both apps. Unlike the catechism, which runs on through
/// its questions, these are dated: 29 February is read only in leap years,
/// as in the books.
class DailyDevotionals {
  static const asset = 'assets/daily_devotional.json';

  /// The preference holding the chosen book's id, or [off]. Absent means
  /// the default, *Morning and Evening*.
  static const key = 'daily_devotional';

  /// Hides the devotional from Home.
  static const off = 'off';

  /// The hour, in the reader's day, from which Home offers the evening
  /// reading: 5 PM. Before 5 AM it is still the evening before, as Home's
  /// greeting says.
  static const eveningHour = 17;
  static const morningHour = 5;

  /// The pack holding both books.
  final String pack;
  final Map<DevotionalBook, ({int sourceId, String title})> sources;
  final Map<String, ({_Entry morning, _Entry evening})> _morningEvening;
  final Map<String, _Entry> _checkbook;

  const DailyDevotionals._(
      this.pack, this.sources, this._morningEvening, this._checkbook);

  static DailyDevotionals? _cached;

  static Future<DailyDevotionals> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final doc =
        jsonDecode(await rootBundle.loadString(asset)) as Map<String, dynamic>;
    return _cached = DailyDevotionals.fromJson(doc);
  }

  factory DailyDevotionals.fromJson(Map<String, dynamic> doc) {
    _Entry entry(Map<String, dynamic> e) => (
          title: e['title'] as String?,
          find: e['find'] as String?,
          text: e['text'] as String,
          reference: e['reference'] as String,
          excerpt: e['excerpt'] as String,
          unitId: e['unitId'] as int,
        );
    final me = doc['morningEvening'] as Map<String, dynamic>;
    final cb = doc['checkbook'] as Map<String, dynamic>;
    return DailyDevotionals._(
      doc['pack'] as String,
      {
        DevotionalBook.morningEvening: (
          sourceId: me['sourceId'] as int,
          title: me['title'] as String
        ),
        DevotionalBook.checkbook: (
          sourceId: cb['sourceId'] as int,
          title: cb['title'] as String
        ),
      },
      {
        for (final d in (me['days'] as List).cast<Map<String, dynamic>>())
          d['date'] as String: (
            morning: entry(d['morning'] as Map<String, dynamic>),
            evening: entry(d['evening'] as Map<String, dynamic>),
          ),
      },
      {
        for (final d in (cb['days'] as List).cast<Map<String, dynamic>>())
          d['date'] as String: entry(d),
      },
    );
  }

  /// The book a stored choice names: the default when nothing (or a book no
  /// longer offered) is stored, none when it is [off].
  static DevotionalBook? bookFor(String? choice) {
    if (choice == off) return null;
    for (final b in DevotionalBook.values) {
      if (b.id == choice) return b;
    }
    return DevotionalBook.morningEvening;
  }

  /// Whether [time] falls in the evening reading's hours.
  static bool isEvening(DateTime time) =>
      time.hour >= eveningHour || time.hour < morningHour;

  /// The day a reading at [time] belongs to: before 5 AM, the day before.
  static DateTime readingDay(DateTime time) {
    final day = DateTime(time.year, time.month, time.day);
    return time.hour < morningHour
        ? DateTime(day.year, day.month, day.day - 1)
        : day;
  }

  static String dateKey(DateTime day) =>
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// The reading for [time] from the chosen book. [evening] overrides the
  /// time of day for *Morning and Evening*, when the reader turns to the
  /// other reading.
  DevotionalReading? forTime(DateTime time, String? choice, {bool? evening}) {
    final book = bookFor(choice);
    if (book == null) return null;
    final key = dateKey(readingDay(time));
    final source = sources[book]!;
    final _Entry entry;
    bool? isEveningReading;
    switch (book) {
      case DevotionalBook.morningEvening:
        final day = _morningEvening[key];
        if (day == null) return null;
        isEveningReading = evening ?? isEvening(time);
        entry = isEveningReading ? day.evening : day.morning;
      case DevotionalBook.checkbook:
        final day = _checkbook[key];
        if (day == null) return null;
        entry = day;
    }
    return DevotionalReading(
      book: book,
      evening: isEveningReading,
      title: entry.title,
      text: entry.text,
      reference: entry.reference,
      excerpt: entry.excerpt,
      sourceId: source.sourceId,
      unitId: entry.unitId,
      sourceTitle: source.title,
      find: entry.find,
    );
  }
}
