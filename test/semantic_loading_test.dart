import 'dart:async';
import 'dart:typed_data';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/query_encoder.dart';
import 'package:council/src/services/search/semantic_search.dart';
import 'package:council/src/services/search/vector_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Points every question the same way as every vector in the fixture.
class _Encoder implements QueryEncoder {
  @override
  Future<Float32List> encode(String query) async =>
      Float32List(VectorIndex.dims)..[0] = 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// When the model and the vectors are read: not until a question needs them,
/// once however many ask, and again after the library changes.
void main() {
  late Database corpus;
  late DatabaseService db;
  late int encoderLoads;
  late int indexLoads;

  /// What each load waits for once it has read, and whether it fails.
  late Future<void> gate;
  late bool encoderFails;
  late bool indexFails;

  setUpAll(sqfliteFfiInit);

  /// A unit whose words share nothing with the questions asked here, so that
  /// only its vector can find it.
  Future<void> unit(int id) async {
    await corpus.insert('content_units', {
      'id': id,
      'source_id': 1,
      'sequence': id,
      'title': 'Of justification',
      'content': 'Accounted righteous before God.',
    });
    await corpus.insert('content_chunks', {
      'id': id,
      'content_unit_id': id,
      'sequence': 0,
      'char_start': 0,
      'char_end': 9,
    });
    final vector = Int8List(VectorIndex.dims)..[0] = 127;
    await corpus.insert('chunk_embeddings',
        {'chunk_id': id, 'vector': vector.buffer.asUint8List()});
  }

  setUp(() async {
    encoderLoads = indexLoads = 0;
    gate = Future.value();
    encoderFails = indexFails = false;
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
      'CREATE TABLE chunk_embeddings '
          '(chunk_id INTEGER PRIMARY KEY, vector BLOB)',
      "INSERT INTO sources (id, title) VALUES (1, 'The Articles')",
    ]) {
      await corpus.execute(sql);
    }
    await unit(10);

    db = DatabaseService()..useForTesting(corpus);
    db.semantic = SemanticSearch(
      corpus,
      loadEncoder: () async {
        encoderLoads++;
        if (encoderFails) throw StateError('no model');
        return _Encoder();
      },
      loadIndex: (database) async {
        indexLoads++;
        // Read first, then held back: a change made meanwhile is not in it.
        final wait = gate;
        final index = await VectorIndex.load(database);
        await wait;
        if (indexFails) throw StateError('no index');
        return index;
      },
    );
  });

  tearDown(() => corpus.close());

  Future<Set<int>> ask([String question = 'How is a person saved?']) async => {
        for (final row in await db.searchForRAG(question)) row['id'] as int,
      };

  test('nothing is loaded until a question is asked', () async {
    await db.search('righteous');
    // Collections added and removed before anyone asks cost nothing either.
    db.semantic!.invalidate();
    await pumpEventQueue();
    expect((encoderLoads, indexLoads), (0, 0));

    expect(await ask(), {10});
    expect((encoderLoads, indexLoads), (1, 1));
  });

  test('questions asked together, and later, share one load', () async {
    final held = Completer<void>();
    gate = held.future;
    // As typing a question does, before it is sent.
    final preparing = db.semantic!.load();
    final both = Future.wait([ask(), ask('Who may be saved?')]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    held.complete();
    expect(await both, [
      {10},
      {10}
    ]);
    expect(await preparing, 1);
    await ask();
    expect((encoderLoads, indexLoads), (1, 1));
  });

  test('a question asked during the load waits for it', () async {
    final held = Completer<void>();
    gate = held.future;
    Set<int>? answer;
    final asking = ask().then((found) => answer = found);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(indexLoads, 1);
    expect(answer, isNull,
        reason: 'answered from its words alone, without waiting');
    held.complete();
    await asking;
    expect(answer, {10});
  });

  test('the index is read again after the library changes, once', () async {
    expect(await ask(), {10});
    await unit(11);
    db.semantic!.invalidate();
    db.semantic!.invalidate();
    await pumpEventQueue();
    expect(indexLoads, 1, reason: 'not until it is needed');

    expect(await ask(), {10, 11});
    await ask();
    // The model has nothing to do with the library.
    expect((encoderLoads, indexLoads), (1, 2));
  });

  test('a change during a load does not leave the old index behind', () async {
    final held = Completer<void>();
    gate = held.future;
    final before = ask();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(indexLoads, 1);

    await unit(11);
    db.semantic!.invalidate();
    gate = Future.value();
    // Asked after the change, so not answered from the load before it.
    expect(await ask(), {10, 11});
    held.complete();
    await before;
    expect(await ask(), {10, 11});
    expect(indexLoads, 2);
  });

  test('a load that fails leaves search by words, and is tried again',
      () async {
    encoderFails = true;
    expect(await db.semantic!.load(), isNull);
    expect(await ask(), isEmpty);
    await corpus.execute(
        "INSERT INTO content_fts(content_fts) VALUES ('rebuild')");
    expect(await ask('righteous'), {10});
    expect(indexLoads, 0);

    encoderFails = false;
    indexFails = true;
    expect(await ask(), isEmpty);
    indexFails = false;
    expect(await ask(), {10});
  });
}
