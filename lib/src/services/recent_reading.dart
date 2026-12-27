import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A work the reader has had open, and where: what Home's "Continue reading"
/// and "Recently" are made of.
class RecentReading {
  final int sourceId;

  /// The work's title, kept so Home can list it without a database query.
  final String title;

  /// The work's author, if it has one, kept for Home's Recently rows. Null
  /// in entries written before it was recorded.
  final String? author;

  /// The section that was open ("Romans 8"), if it had a title.
  final String? section;

  /// The section's index in the work's running order, as
  /// `reading_position_<id>` stores it.
  final int index;

  final DateTime at;

  const RecentReading({
    required this.sourceId,
    required this.title,
    this.author,
    required this.section,
    required this.index,
    required this.at,
  });

  Map<String, Object?> toJson() => {
        'sourceId': sourceId,
        'title': title,
        if (author != null && author!.isNotEmpty) 'author': author,
        if (section != null) 'section': section,
        'index': index,
        'at': at.millisecondsSinceEpoch,
      };

  static RecentReading? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['sourceId'];
    final title = raw['title'];
    final index = raw['index'];
    final at = raw['at'];
    if (id is! int || title is! String || index is! int || at is! int) {
      return null;
    }
    // Further from 1970 than a DateTime can hold: a damaged entry, skipped
    // like any other rather than failing the list.
    if (at.abs() > 8640000000000000) return null;
    final section = raw['section'];
    final author = raw['author'];
    return RecentReading(
      sourceId: id,
      title: title,
      author: author is String && author.isNotEmpty ? author : null,
      section: section is String ? section : null,
      index: index,
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

/// The works most recently read, newest first, one entry per work.
///
/// Stored under `recent_reading` as a JSON array, the same key and shape the
/// native Apple app uses (`RecentReadingStore`), so the Phase 7 migration
/// carries it across. Malformed entries are skipped rather than failing the
/// list.
class RecentReadingStore {
  static const key = 'recent_reading';
  static const limit = 8;

  /// Told after every write, so the Continue reading widget follows. Set
  /// once by the app.
  static void Function()? onChanged;

  /// [recent] less the works [inLibrary] says the library no longer holds: a
  /// collection removed, or a work withdrawn from the library, would
  /// otherwise be offered under Continue reading and open on nothing. Only a
  /// filter on what is shown: the history keeps them, so a work comes back
  /// if its collection is installed again.
  static Future<List<RecentReading>> held(List<RecentReading> recent,
          Future<bool> Function(int sourceId) inLibrary) async =>
      [
        for (final r in recent)
          if (await inLibrary(r.sourceId)) r,
      ];

  Future<List<RecentReading>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getString(key));
  }

  /// Puts [entry] first, replacing any earlier entry for the same work.
  Future<void> note(RecentReading entry) async {
    final prefs = await SharedPreferences.getInstance();
    final list = [
      entry,
      for (final e in decode(prefs.getString(key)))
        if (e.sourceId != entry.sourceId) e,
    ].take(limit).toList();
    await prefs.setString(
        key, jsonEncode([for (final e in list) e.toJson()]));
    onChanged?.call();
  }

  static List<RecentReading> decode(String? stored) {
    if (stored == null) return const [];
    try {
      final raw = jsonDecode(stored);
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (RecentReading.fromJson(item) case final e?) e,
      ];
    } on FormatException {
      return const [];
    }
  }
}
