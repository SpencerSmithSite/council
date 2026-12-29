/// Watches Ask search, and splits what it did into the stages that
/// `shared/golden/search/search.json` holds.
///
/// Kept apart from the golden test so that `test/search_recorder_test.dart` can
/// try it on questions the fixture's corpus has no author for.
library;

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/hybrid_ranker.dart';
import 'package:council/src/services/search/semantic_search.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

List<int> idsOf(List<Map<String, Object?>> rows) =>
    [for (final r in rows) r['id'] as int];

/// FTS5 `rank` (bm25) per row, or null for rows from the LIKE fallback.
List<double?> ranksOf(List<Map<String, Object?>> rows) =>
    [for (final r in rows) (r['rank'] as num?)?.toDouble()];

/// Split what `searchForRAG` did into its stages, from the recorded calls.
Map<String, Object?> ragStages(
  List<RecordedCall> calls,
  List<Map<String, Object?>> rows,
  List<int> unscopedIds, {
  required int fusionLimit,
}) {
  // The last, not the first: when nothing in the scope answers, every ranking
  // runs again over the whole library, and those are the ones that are fused.
  final semanticAt = calls.lastIndexWhere((c) => c.kind == 'semantic');
  if (semanticAt < 0) throw StateError('searchForRAG never ran semantic search');
  final before = calls.sublist(0, semanticAt);
  final after = calls.sublist(semanticAt + 1);

  final unclassified = calls.where((c) => c.kind == 'other');
  if (unclassified.isNotEmpty) {
    throw StateError('unrecognised query in searchForRAG — update RecordedCall.classify:'
        '\n${unclassified.first.sql}');
  }

  // Every ranking looks inside the scope a question names. Only when none of
  // them finds anything there do all of them run again over the whole library.
  // A scoped query after the last semantic search is a named tradition's
  // (`namedTraditionCalls`).
  const wholeLibrary = {'phrase', 'near', 'fts', 'like'};
  final lexicalCalls = [
    ...before
        .where((c) => c.kind == 'ftsScoped' || wholeLibrary.contains(c.kind)),
    ...after.where((c) => wholeLibrary.contains(c.kind)),
  ];
  final tagCalls = calls.where((c) => c.kind == 'tags').toList();
  final proximityCalls = calls.where((c) => c.kind == 'proximity').toList();
  final proximity = proximityCalls.isEmpty ? null : proximityCalls.single;
  final semantic = calls[semanticAt];

  // searchForRAG assigns ftsResults from the scoped query, or from `search`:
  // scoped when the scoped query was the last to run, otherwise what `search`
  // returned, which merges its phrase, near and OR calls (or is its LIKE
  // fallback).
  final lexical = lexicalCalls.isEmpty
      ? <int>[]
      : lexicalCalls.last.kind == 'ftsScoped'
          ? lexicalCalls.last.ids
          : unscopedIds;
  final tags = tagCalls.isEmpty ? <int>[] : tagCalls.last.ids;

  return {
    'lexicalCalls': [
      for (final c in lexicalCalls)
        {
          'kind': c.kind,
          'limit': c.limit,
          'ids': c.ids,
          'ranks': c.ranks,
        },
    ],
    'lexical': lexical,
    'tagIds': tags,
    // Ask's fourth ranking: pairs of the question's words close together,
    // in the scope the lexical ranking used. Null when the question has
    // fewer than two terms to pair and nothing ran.
    'proximity': proximity == null
        ? null
        : {
            'match': proximity.args.first,
            'limit': proximity.limit,
            'ids': proximity.ids,
            'ranks': proximity.ranks,
          },
    'semanticLimit': semantic.limit,
    'allowedUnitIds':
        semantic.allowed == null ? null : _ranges(semantic.allowed!),
    'allowedUnitCount': semantic.allowed?.length,
    'semantic': semantic.ids,
    'fused': HybridRanker.fuse(
      lexical: lexical,
      semantic: semantic.ids,
      tags: tags,
      proximity: proximity?.ids ?? const [],
      limit: fusionLimit,
    ),
    'namedTraditionCalls': [
      for (final c in after.where((c) => c.kind == 'ftsScoped'))
        {'limit': c.limit, 'ids': c.ids, 'ranks': c.ranks},
    ],
    // The KJV chapters the question names, looked up after fusion
    // (`_namedScripture`): each title asked for and the unit found, if any.
    // Those found lead `final`.
    'scripture': [
      for (final c in after.where((c) => c.kind == 'scripture'))
        {'title': c.args[1], 'ids': c.ids},
    ],
    'final': idsOf(rows),
    'finalContent': [
      for (final r in rows)
        {
          'id': r['id'],
          'length': (r['content'] as String).length,
          'head': _head(r['content'] as String),
        },
    ],
  };
}

String _head(String s) => s.length <= 48 ? s : s.substring(0, 48);

/// A set of ids as sorted inclusive [start, end] runs.
List<List<int>> _ranges(Set<int> ids) {
  final sorted = ids.toList()..sort();
  final runs = <List<int>>[];
  for (final id in sorted) {
    if (runs.isNotEmpty && runs.last[1] == id - 1) {
      runs.last[1] = id;
    } else {
      runs.add([id, id]);
    }
  }
  return runs;
}

class RecordedCall {
  final String kind;
  final String sql;
  final List<Object?> args;
  final List<int> ids;
  final List<double?> ranks;
  final Set<int>? allowed;

  RecordedCall(this.kind, this.sql, this.args, this.ids, this.ranks, {this.allowed});

  /// The trailing LIMIT argument, for the queries that take one.
  int? get limit => kind == 'semantic'
      ? args.single as int
      : (args.isNotEmpty && args.last is int ? args.last as int : null);

  /// What a raw query was. `search`'s three FTS queries share their SQL and
  /// differ in the MATCH expression: a NEAR group, an OR of prefix terms
  /// (always ending `"*`), or quoted phrases (always ending `"`). Ask's
  /// proximity query, scoped or not, is NEAR groups whose window is
  /// [DatabaseService.proximityWindow], which no `nearMatchQuery` uses.
  static String classify(String sql, List<Object?>? args) {
    // Whether the question has a passage pasted into it (`PastedText`). It is
    // looked for before anything is ranked.
    if (sql.contains('ORDER BY fts.rowid')) return 'pasted';
    if (sql.contains('content_fts MATCH ?')) {
      final match = args!.first as String;
      if (match.startsWith('NEAR(') &&
          match.endsWith(', ${DatabaseService.proximityWindow})')) {
        return 'proximity';
      }
      if (sql.contains('AND (')) return 'ftsScoped';
      if (match.startsWith('NEAR(')) return 'near';
      return match.endsWith('"*') ? 'fts' : 'phrase';
    }
    if (sql.contains('LIKE ?')) return 'like';
    if (sql.contains('tg.slug IN')) return 'tags';
    if (sql.contains('SELECT cu.id FROM content_units cu')) return 'scopeUnits';
    if (sql.contains('WHERE cu.id IN')) return 'unitsByIds';
    if (sql.contains('FROM traditions WHERE id IN')) return 'traditionNames';
    if (sql.contains('WHERE s.slug = ? AND cu.title = ?')) return 'scripture';
    // Whether a named author has anything on the device, before the question is
    // kept to them. It answers yes or no and ranks nothing.
    if (sql.startsWith('SELECT 1 FROM content_units WHERE source_id IN')) {
      return 'holdsUnits';
    }
    // Which of the works a question is kept to are Bibles: the same of a Bible.
    if (sql.startsWith('SELECT title FROM sources WHERE id IN')) {
      return 'bibleTitles';
    }
    return 'other';
  }
}

/// Delegates to the real database and records every raw query with its rows.
class RecordingDatabase implements Database {
  final Database _inner;
  final List<RecordedCall> _calls;

  RecordingDatabase(this._inner, this._calls);

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final rows = await _inner.rawQuery(sql, arguments);
    // The core-only fixture has no disposable spelling index. Its schema
    // probe is cache bookkeeping, not a lexical retrieval stage.
    if (sql == "SELECT 1 FROM sqlite_master WHERE name='spelling_fts'") {
      return rows;
    }
    final kind = RecordedCall.classify(sql, arguments);
    final hasIds = rows.isNotEmpty && rows.first.containsKey('id');
    _calls.add(RecordedCall(
      kind,
      sql,
      arguments ?? const [],
      hasIds ? idsOf(rows) : const [],
      const {'fts', 'ftsScoped', 'phrase', 'near', 'proximity'}.contains(kind)
          ? ranksOf(rows)
          : const [],
    ));
    return rows;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) =>
      _inner.query(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not used by search');
}

/// Delegates to the real semantic search and records each ranking it returns.
class RecordingSemantic implements SemanticSearch {
  final SemanticSearch _inner;
  final List<RecordedCall> _calls;

  RecordingSemantic(this._inner, this._calls);

  @override
  int get vectorCount => _inner.vectorCount;

  @override
  Future<void> reload() => _inner.reload();

  @override
  void dispose() => _inner.dispose();

  @override
  Future<List<int>> rankedUnits(
    String query, {
    int limit = 30,
    Set<int>? allowedUnitIds,
  }) async {
    final ids = await _inner.rankedUnits(
      query,
      limit: limit,
      allowedUnitIds: allowedUnitIds,
    );
    _calls.add(RecordedCall('semantic', '', [limit], ids, const [],
        allowed: allowedUnitIds));
    return ids;
  }
}
