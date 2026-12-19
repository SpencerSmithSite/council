import 'package:sqflite/sqflite.dart';
import 'search_spelling.dart';

/// A disposable, contentless FTS index of only passages whose spelling folds.
/// The original index continues to serve literal matches. No corpus row moves.
class SpellingIndex {
  static Future<bool> exists(DatabaseExecutor db) async => (await db
          .rawQuery("SELECT 1 FROM sqlite_master WHERE name='spelling_fts'"))
      .isNotEmpty;

  static Future<void> prepare(DatabaseExecutor db) async {
    if ((await db
            .rawQuery("SELECT 1 FROM sqlite_master WHERE name='content_units'"))
        .isEmpty) {
      return;
    }
    await db.execute('CREATE TABLE IF NOT EXISTS spelling_index_state '
        '(version INTEGER NOT NULL)');
    final state = await db.rawQuery('SELECT version FROM spelling_index_state');
    if (state.isNotEmpty &&
        state.single['version'] == SearchSpelling.version &&
        await exists(db)) {
      return;
    }
    await db.execute('DROP TABLE IF EXISTS spelling_fts');
    await db.execute("CREATE VIRTUAL TABLE spelling_fts USING "
        "fts5(content, title, variants, content='')");
    await add(db);
    await db.execute('DELETE FROM spelling_index_state');
    await db
        .insert('spelling_index_state', {'version': SearchSpelling.version});
  }

  /// Called in the same transaction as a pack merge, after its units arrive.
  static Future<void> add(DatabaseExecutor db,
      {String where = '1', List<Object?> arguments = const []}) async {
    if (!await exists(db)) return;
    var after = -1;
    while (true) {
      final rows = await db.rawQuery(
          'SELECT u.id, u.content, u.title FROM content_units u '
          'JOIN content_fts f ON f.rowid = u.id '
          'WHERE content_fts MATCH ? AND u.id > ? AND ($where) ORDER BY u.id LIMIT 200',
          [SearchSpelling.indexMatch, after, ...arguments]);
      if (rows.isEmpty) break;
      for (final row in rows) {
        final content = row['content'] as String? ?? '';
        final title = row['title'] as String? ?? '';
        final folded = SearchSpelling.normalize(content);
        final foldedTitle = SearchSpelling.normalize(title);
        if (folded != content || foldedTitle != title) {
          await db.execute(
              'INSERT INTO spelling_fts(rowid, content, title, variants) '
              'VALUES(?, ?, ?, ?)',
              [
                row['id'],
                folded,
                foldedTitle,
                SearchSpelling.variantWords('$content $title')
              ]);
        }
      }
      after = rows.last['id'] as int;
    }
  }

  /// FTS5 contentless deletion needs the tokens originally indexed. Read them
  /// from the still-present units before a pack is removed or replaced.
  static Future<void> remove(DatabaseExecutor db,
      {required String where, required List<Object?> arguments}) async {
    if (!await exists(db)) return;
    final rows = await db.rawQuery(
        'SELECT u.id, u.content, u.title '
        'FROM content_units u JOIN spelling_fts f ON f.rowid = u.id '
        'WHERE $where',
        arguments);
    for (final row in rows) {
      await db.execute(
          'INSERT INTO spelling_fts(spelling_fts, rowid, content, title, variants) '
          "VALUES('delete', ?, ?, ?, ?)",
          [
            row['id'],
            SearchSpelling.normalize(row['content'] as String? ?? ''),
            SearchSpelling.normalize(row['title'] as String? ?? ''),
            SearchSpelling.variantWords(
                '${row['content'] ?? ''} ${row['title'] ?? ''}')
          ]);
    }
  }

  /// RRF keeps the two indexes' incomparable BM25 scales apart. Literal
  /// phrase queries get their own tier before spelling-equivalent phrases.
  static List<Map<String, dynamic>> fuse(
      List<List<Map<String, dynamic>>> rankings, int limit) {
    if (rankings.length == 1) return rankings.single;
    final scores = <int, double>{};
    final rows = <int, Map<String, dynamic>>{};
    for (final ranking in rankings) {
      for (var i = 0; i < ranking.length; i++) {
        final row = ranking[i], id = row['id'] as int;
        rows.putIfAbsent(id, () => row);
        scores[id] = (scores[id] ?? 0) + 1 / (60 + i + 1);
      }
    }
    final ids = scores.keys.toList()
      ..sort((a, b) {
        final score = scores[b]!.compareTo(scores[a]!);
        return score == 0 ? a.compareTo(b) : score;
      });
    return ids.take(limit).map((id) => rows[id]!).toList();
  }
}
