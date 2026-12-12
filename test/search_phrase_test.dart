import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';

/// Exact and near phrases rank before the OR of a query's words.
///
/// bm25 over `"made"* OR "man"* OR …` rewards a passage for saying "God" and
/// "made" often, so a famous line made of common words sank below sermons
/// that use those words a lot: against the full library, Athanasius's "made
/// man that we might be made God" was not in the top 40. `search` now asks
/// for the phrase first, then the terms near each other, then any of them.
void main() {
  late Database db;
  late DatabaseService service;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await db.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await db.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await db.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await db.execute("CREATE VIRTUAL TABLE content_fts USING fts5(content, "
        "title, content='content_units', content_rowid='id')");
    await db.insert('sources', {'id': 1, 'title': 'Library'});
    const units = {
      // Says "God" and "made" over and over: bm25's favourite.
      1: 'God made the heaven. God made the earth. God made man, and God '
          'made all things, and God saw that what He had made was good.',
      // The line itself, once, in a longer passage.
      2: 'For He was made man that we might be made God; and He manifested '
          'Himself by a body that we might receive the idea of the unseen '
          'Father, and He endured the insolence of men.',
      // The same words close together, not in order.
      3: 'That God might be made known to man, the Word was made flesh.',
      4: 'Nothing here about it at all.',
    };
    for (final entry in units.entries) {
      await db.insert('content_units', {
        'id': entry.key,
        'source_id': 1,
        'sequence': entry.key,
        'title': 'Unit ${entry.key}',
        'content': entry.value,
      });
    }
    await db.execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    service = DatabaseService()..useForTesting(db);
  });

  tearDown(() async => db.close());

  List<int> ids(List<Map<String, dynamic>> rows) =>
      [for (final r in rows) r['id'] as int];

  test('the any-word query alone ranks the line below a wordier passage',
      () async {
    // What search did before: the passage that says the words most wins.
    final rows = await db.rawQuery(
      'SELECT rowid FROM content_fts WHERE content_fts MATCH ? ORDER BY rank',
      [DatabaseService.ftsMatchQuery('made man that we might be made God')],
    );
    expect(rows.first['rowid'], isNot(2));
  });

  test('the exact phrase comes first, then near, then any word', () async {
    final rows = await service.search('made man that we might be made God');
    expect(ids(rows), [2, 3, 1]);
  });

  test('a quoted part of a question is the phrase', () async {
    final rows =
        await service.search('who wrote “we might be made God”?');
    expect(ids(rows).first, 2);
  });

  test('a row found by an earlier query keeps its place and is not repeated',
      () async {
    final rows = await service.search('made man that we might be made God');
    expect(ids(rows).toSet().length, rows.length);
  });

  test('the limit holds across the three queries', () async {
    final rows =
        await service.search('made man that we might be made God', limit: 2);
    expect(ids(rows), [2, 3]);
  });

  group('expressions', () {
    test('a single word is not a phrase', () {
      expect(DatabaseService.phraseMatchQuery('grace'), '');
      expect(DatabaseService.nearMatchQuery('grace'), '');
    });

    test('the whole query is the phrase, as typed', () {
      expect(DatabaseService.phraseMatchQuery("the Lord's Supper"),
          '"the Lord\'s Supper"');
    });

    test('quoted parts are the phrases, straight or curly', () {
      expect(DatabaseService.phraseMatchQuery('"faith alone" or "grace alone"'),
          '"faith alone" OR "grace alone"');
      expect(
          DatabaseService.phraseMatchQuery(
              'where is “the bread of life”'),
          '"the bread of life"');
    });

    test('an unmatched quote is text, written doubled', () {
      expect(DatabaseService.phraseMatchQuery('say "hi'), '"say ""hi"');
    });

    test('a pasted paragraph is too long to try whole', () {
      final long = List.filled(DatabaseService.phraseMaxWords + 1, 'grace')
          .join(' ');
      expect(DatabaseService.phraseMatchQuery(long), '');
    });

    test('near asks for each distinct term once, with room between', () {
      expect(
          DatabaseService.nearMatchQuery(
              'light from light, true God from true God'),
          'NEAR("light"* "true"* "God"*, 9)');
    });
  });
}
