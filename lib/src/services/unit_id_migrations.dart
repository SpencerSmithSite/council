import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'bookmark_service.dart';
import 'user_database.dart';

typedef _UnitMove = ({int? newId, String work, String newWork});

/// The maps carried by the app release, in order so a reader can skip releases.
class UnitIdMigrations {
  UnitIdMigrations._(this._maps, this.idSpace);

  final List<Map<int, _UnitMove>> _maps;
  final int idSpace;

  static Future<UnitIdMigrations> load(int idSpace) async => fromJson(
      await rootBundle.loadString('assets/unit_id_migrations.json'), idSpace);

  static UnitIdMigrations fromJson(String json, int idSpace) {
    final maps = <Map<int, _UnitMove>>[];
    var lastSpace = 0;
    for (final transition
        in (jsonDecode(json) as Map<String, dynamic>)['transitions'] as List) {
      final from = transition['fromIdSpace'] as int;
      final to = transition['toIdSpace'] as int;
      if (from < 1 || from < lastSpace || to != from + 1 || to > idSpace) {
        throw const FormatException('Invalid annotation migration id space');
      }
      lastSpace = to;
      final moves = <int, _UnitMove>{};
      final destinations = <int>{};
      for (final row in transition['units'] as List) {
        final old = row['oldId'] as int;
        final target = row['newId'] as int?;
        if (old < 1 ||
            moves.containsKey(old) ||
            (target != null && (target <= old || !destinations.add(target)))) {
          throw const FormatException('Invalid annotation migration unit IDs');
        }
        final work = row['work'] as String;
        moves[old] = (
          newId: target,
          work: work,
          newWork: row['newWork'] as String? ?? work
        );
      }
      if (moves.keys.any(destinations.contains)) {
        throw const FormatException('Annotation migration reuses a unit ID');
      }
      maps.add(moves);
    }
    return UnitIdMigrations._(maps, idSpace);
  }

  /// When a release carries a migration, an old installed corpus and its
  /// downloaded packs must be discarded even if the core itself did not change.
  int? get corpusIdSpace => _maps.isEmpty ? null : idSpace;

  Future<void> apply() async {
    if (_maps.isEmpty) return;
    await applyTo(
        await UserDatabase.open(), await SharedPreferences.getInstance());
  }

  /// Safe to repeat after an interruption. The new ids are outside the old
  /// space, detached rows are left alone and bookmark archival precedes the
  /// preference write that removes the old link.
  ///
  /// A non-empty work title is checked because older corpora could reuse
  /// a unit ID for another work. A title mismatch may also be a rename.
  /// In either case keep the saved entry under its original title in Unplaced.
  Future<void> applyTo(Database db, SharedPreferences prefs) async {
    for (final moves in _maps) {
      final bookmarks =
          _bookmarkPlan(prefs.getString(BookmarkService.key), moves);
      await db.transaction((txn) async {
        for (final table in ['highlights', 'notes']) {
          final rows = await txn.query(table,
              columns: ['content_unit_id'],
              where: 'unplaced != 1 AND content_unit_id IS NOT NULL',
              distinct: true);
          final batch = txn.batch();
          for (final row in rows) {
            final id = row['content_unit_id'] as int;
            final move = moves[id];
            if (move == null) continue;
            if (move.newId case final target?) {
              batch.rawUpdate('''
                UPDATE $table SET content_unit_id = ?, unplaced = 2,
                  source_title = ?
                WHERE content_unit_id = ? AND unplaced != 1
                  AND (source_title IS NULL OR source_title IN ('', ?))
              ''', [target, move.newWork, id, move.work]);
            }
            batch.rawUpdate('''
              UPDATE $table SET unplaced = 1,
                source_title = coalesce(nullif(source_title, ''), ?)
              WHERE content_unit_id = ? AND unplaced != 1
            ''', [move.work, id]);
          }
          await batch.commit(noResult: true);
        }
        for (final bookmark in bookmarks.unplaced) {
          await txn.insert('unplaced_bookmarks', bookmark,
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      });
      if (bookmarks.active case final active?) {
        if (!await prefs.setString(BookmarkService.key, jsonEncode(active))) {
          throw StateError('Could not save migrated bookmarks');
        }
      }
    }
  }
}

({List<dynamic>? active, List<Map<String, Object?>> unplaced}) _bookmarkPlan(
    String? text, Map<int, _UnitMove> moves) {
  const unchanged = (active: null, unplaced: <Map<String, Object?>>[]);
  if (text == null) return unchanged;
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return unchanged;
  }
  if (decoded is! List) return unchanged;
  final occupied = decoded
      .map(Bookmark.tryFromJson)
      .nonNulls
      .map((bookmark) => bookmark.contentId)
      .toSet();
  final active = <dynamic>[];
  final unplaced = <Map<String, Object?>>[];
  var changed = false;
  for (final entry in decoded) {
    final bookmark = Bookmark.tryFromJson(entry);
    final move = moves[bookmark?.contentId];
    if (bookmark == null || move == null) {
      active.add(entry);
      continue;
    }
    changed = true;
    final target = move.newId;
    if (target != null &&
        (bookmark.source.isEmpty || bookmark.source == move.work) &&
        occupied.add(target)) {
      active.add({
        ...entry as Map<String, dynamic>,
        'contentId': target,
        'source': move.newWork
      });
    } else {
      unplaced.add({
        'content_unit_id': bookmark.contentId,
        'title': bookmark.title,
        'source_title': bookmark.source.isEmpty ? move.work : bookmark.source,
        'preview': bookmark.preview,
        'added_at': (entry as Map<String, dynamic>)['addedAt'],
      });
    }
  }
  return (active: changed ? active : null, unplaced: unplaced);
}
