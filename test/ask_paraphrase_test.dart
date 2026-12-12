import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/entity_recogniser.dart';

/// Ask finds the passage a question paraphrases.
///
/// "What does Augustine mean when he says our heart is restless?" did not
/// bring back *Confessions* I.1 ("our hearts are restless until they rest in
/// You"). Inside Augustine's works the OR of "Augustine", "heart" and
/// "restless" ranked letters addressed to him, which say his name and
/// "heart" often, above the one passage that holds the two words together.
/// Two changes: the words that named the scope are not searched for inside
/// it, and passages holding two of the question's words close together are a
/// ranking of their own, fused with the others.
void main() {
  late Database corpus;
  late DatabaseService db;

  const question =
      'What does Augustine mean when he says our heart is restless?';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    corpus = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await corpus.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await corpus.execute("CREATE VIRTUAL TABLE content_fts USING fts5(content, "
        "title, content='content_units', content_rowid='id')");
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'slug TEXT, name TEXT)');
    await corpus.execute('CREATE TABLE content_tags (content_unit_id INTEGER, '
        'tag_id INTEGER)');
    await corpus.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
        'content_unit_id INTEGER, sequence INTEGER, char_start INTEGER, '
        'char_end INTEGER)');

    await corpus.insert('traditions', {'id': 1, 'name': 'Early Church'});
    const sources = {
      1: ('Confessions', 'Augustine of Hippo'),
      2: ('Letters', 'Augustine of Hippo'),
      3: ('On Patience', 'Augustine of Hippo'),
      4: ('Letters', 'Jerome'),
    };
    for (final MapEntry(key: id, value: (title, author)) in sources.entries) {
      await corpus.insert('sources', {
        'id': id,
        'title': title,
        'author': author,
        'tradition_id': 1,
      });
    }

    const units = {
      // A letter to Augustine: his name, "heart" over and over, and
      // "restless" once, far from it.
      10: (2, 'To Augustine, my lord: Augustine, the heart of your friend '
          'is with you, and the heart that loves you, Augustine, thanks God. '
          'The sea was restless when the letter left.'),
      11: (2, 'Augustine to Jerome. My heart is full; your heart is wise, and '
          'every heart that reads you is taught. A restless crowd stood '
          'outside the church.'),
      // The line itself.
      20: (1, 'Great are You, O Lord. You move us to delight in praising You; '
          'for You have made us for Yourself, and our hearts are restless '
          'until they rest in You.'),
      30: (3, 'Patience keeps the heart. The heart that is patient bears all '
          'things, and the heart is not moved.'),
      40: (4, 'Jerome to Augustine: my restless heart greets you.'),
    };
    for (final MapEntry(key: id, value: (source, text)) in units.entries) {
      await corpus.insert('content_units', {
        'id': id,
        'source_id': source,
        'sequence': id,
        'title': 'Unit $id',
        'unit_type': 'section',
        'content': text,
      });
    }
    await corpus
        .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    db = DatabaseService()..useForTesting(corpus);
  });

  tearDown(() async => corpus.close());

  List<int> ids(List<Map<String, Object?>> rows) =>
      [for (final r in rows) r['id'] as int];

  test('the OR of the words alone ranks the line below the letters', () async {
    // What Ask searched inside Augustine's works before.
    final rows = await corpus.rawQuery(
      'SELECT cu.id FROM content_fts fts JOIN content_units cu '
      'ON fts.rowid = cu.id WHERE content_fts MATCH ? AND cu.source_id IN '
      '(1, 2, 3) ORDER BY fts.rank, cu.id',
      [DatabaseService.ftsMatchQuery(question)],
    );
    expect(ids(rows).first, isNot(20));
  });

  test('Ask puts the paraphrased line first', () async {
    final rows = await db.searchForRAG(question, limit: 3);
    expect(ids(rows).first, 20);
  });

  test('only the line holds the two words close together', () async {
    final rows = await corpus.rawQuery(
      'SELECT cu.id FROM content_fts fts JOIN content_units cu '
      'ON fts.rowid = cu.id WHERE content_fts MATCH ? AND cu.source_id IN '
      '(1, 2, 3) ORDER BY fts.rank, cu.id',
      [DatabaseService.proximityMatchQuery(['heart', 'restless'])],
    );
    expect(ids(rows), [20]);
  });

  test('also when the question adds a word the line lacks', () async {
    final rows = await db.searchForRAG(
        'What did Augustine mean by our hearts being restless?',
        limit: 3);
    expect(ids(rows).first, 20);
  });

  test('the scope still holds: Jerome stays out', () async {
    final rows = await db.searchForRAG(question, limit: 6);
    expect(ids(rows), isNot(contains(40)));
  });

  group('expressions', () {
    test('the recogniser reports the words that named an author', () async {
      final recogniser = await db.recogniser;
      final named = recogniser.recognise(question);
      expect(named.labels, ['Augustine of Hippo']);
      expect(named.nameWords, {'augustine'});
    });

    test('scoped terms leave the name out', () async {
      final named = (await db.recogniser).recognise(question);
      expect(DatabaseService.scopedTerms(question, named),
          ['heart', 'restless']);
    });

    test('a question that is only a name keeps it', () {
      const named = RecognisedEntities(
          sourceIds: {1}, labels: ['Augustine'], nameWords: {'augustine'});
      expect(DatabaseService.scopedTerms('Tell me about Augustine', named),
          ['Augustine']);
    });

    test('words that named a work stay in', () async {
      final named = (await db.recogniser)
          .recognise('What do the Confessions of Augustine say about time?');
      expect(named.nameWords, {'augustine'});
      expect(
          DatabaseService.scopedTerms(
              'What do the Confessions of Augustine say about time?', named),
          ['Confessions', 'time']);
    });

    test('proximity pairs each term with the next two', () {
      expect(DatabaseService.proximityMatchQuery(['heart', 'restless']),
          'NEAR("heart"* "restless"*, 4)');
      expect(
          DatabaseService.proximityMatchQuery(
              ['hearts', 'Restless', 'until', 'rest', 'restless']),
          'NEAR("hearts"* "Restless"*, 4) OR NEAR("hearts"* "until"*, 4) OR '
          'NEAR("Restless"* "until"*, 4) OR NEAR("Restless"* "rest"*, 4) OR '
          'NEAR("until"* "rest"*, 4)');
    });

    test('proximity needs two distinct terms', () {
      expect(DatabaseService.proximityMatchQuery(const []), '');
      expect(DatabaseService.proximityMatchQuery(['grace']), '');
      expect(DatabaseService.proximityMatchQuery(['Grace', 'grace']), '');
    });

    test('proximity pairs at most the first eight terms', () {
      final terms = [for (var i = 0; i < 12; i++) 'word$i'];
      final match = DatabaseService.proximityMatchQuery(terms);
      expect('NEAR('.allMatches(match).length, 13);
      expect(match, isNot(contains('word8')));
    });

    test('its window is below the smallest near window', () {
      // The golden test tells the two queries apart by it.
      expect(DatabaseService.nearMatchQuery('one two'),
          'NEAR("one"* "two"*, 8)');
      expect(DatabaseService.proximityWindow, lessThan(8));
    });
  });
}
