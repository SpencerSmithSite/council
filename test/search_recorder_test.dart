import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/semantic_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../integration_test/support/search_recorder.dart';

class _Meaning implements SemanticSearch {
  final List<int> ranking;
  const _Meaning(this.ranking);

  @override
  Future<List<int>> rankedUnits(String query,
          {int limit = 30, Set<int>? allowedUnitIds}) async =>
      [
        for (final id in ranking)
          if (allowedUnitIds == null || allowedUnitIds.contains(id)) id,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The search fixture is made from the core corpus, which has no author a
/// question can name, so what the recorder makes of one is tried here.
void main() {
  late Database corpus;
  late List<RecordedCall> calls;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    calls = [];
    corpus = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    for (final sql in [
      'CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT, '
          'branch_id INTEGER, sort_order INTEGER)',
      'CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT)',
      'CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, title TEXT, '
          'author TEXT, date_composed TEXT, source_url TEXT, license TEXT, '
          'tradition_id INTEGER, source_type_id INTEGER)',
      'CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, '
          'sequence INTEGER, title TEXT, unit_number INTEGER, unit_type TEXT, '
          'content TEXT)',
      'CREATE VIRTUAL TABLE content_fts USING fts5('
          'content, title, content=content_units, content_rowid=id)',
      'CREATE TABLE tags (id INTEGER PRIMARY KEY, slug TEXT, name TEXT)',
      'CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER)',
      'CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
          'content_unit_id INTEGER, sequence INTEGER, char_start INTEGER, '
          'char_end INTEGER)',
      "INSERT INTO sources (id, title, author) VALUES "
          "(1, 'The Small Catechism', 'Martin Luther'), "
          "(2, 'Confessions', 'Augustine of Hippo'), "
          "(3, 'The Holy Bible: King James Version', NULL)",
      "INSERT INTO content_units (id, source_id, sequence, title, content) "
          "VALUES (10, 1, 1, 'Creed', 'Grace is given freely.'), "
          "(20, 2, 1, 'Book 1', 'Grace and more grace.'), "
          "(30, 3, 1, 'Ephesians 2', 'By grace are ye saved.')",
      "INSERT INTO content_fts(content_fts) VALUES ('rebuild')",
    ]) {
      await corpus.execute(sql);
    }
  });

  tearDown(() => corpus.close());

  /// The stages the recorder makes of [question], checked against the order
  /// the answer was built in.
  Future<Map<String, Object?>> record(String question,
      {List<int> meaning = const []}) async {
    final service = DatabaseService()
      ..useForTesting(RecordingDatabase(corpus, calls))
      ..semantic = RecordingSemantic(_Meaning(meaning), calls);
    final plain = DatabaseService()..useForTesting(corpus);
    final unscoped = await plain.search(question, limit: 12);
    List<int>? fused;
    service.onFused = (ids) => fused = ids;
    final rows = await service.searchForRAG(question, limit: 6);
    final stages = ragStages(calls, rows, idsOf(unscoped), fusionLimit: 24);
    expect(stages['fused'], fused, reason: question);
    return stages;
  }

  test('a question that names an author on the device is recorded', () async {
    final stages = await record('Luther on grace');
    expect(calls.map((c) => c.kind), contains('holdsUnits'));
    expect(stages['lexical'], [10]);
    expect(stages['fused'], [10]);
    // Asking whether Luther is there finds no passage, and ranks none.
    expect(calls.where((c) => c.kind == 'holdsUnits').expand((c) => c.ids),
        isEmpty);
    expect(
        (stages['lexicalCalls'] as List)
            .map((c) => (c as Map<String, Object?>)['kind']),
        isNot(contains('holdsUnits')));
  });

  test('and one that names a Bible', () async {
    final stages =
        await record('What does the King James Bible say about grace?');
    expect(calls.map((c) => c.kind), contains('bibleTitles'));
    expect(stages['fused'], [30]);
  });

  test('and so is one whose author has nothing to say', () async {
    final stages = await record('What did Luther say about electricity?',
        meaning: [20]);
    expect(stages['fused'], isEmpty);
    expect(stages['final'], isEmpty);
  });
}
