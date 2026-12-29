import 'dart:typed_data';

import 'package:council/src/services/search/vector_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A scope is applied before the nearest chunks are cut to a number, not
/// after: the best of a small work stay findable however many chunks of the
/// rest of the library are nearer.
void main() {
  test('the nearest inside a scope are found past any number outside it',
      () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    addTearDown(db.close);
    await db.execute('CREATE TABLE chunk_embeddings '
        '(chunk_id INTEGER PRIMARY KEY, vector BLOB)');
    await db.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
        'content_unit_id INTEGER, char_start INTEGER, char_end INTEGER)');
    // Unit 1 to 50 point straight at the question, 98 and 99 less so.
    Future<void> chunk(int id, int nearness) async {
      final vector = Int8List(VectorIndex.dims)..[0] = nearness;
      await db.insert('chunk_embeddings',
          {'chunk_id': id, 'vector': vector.buffer.asUint8List()});
      await db.insert('content_chunks',
          {'id': id, 'content_unit_id': id, 'char_start': 0, 'char_end': 1});
    }

    for (var id = 1; id <= 50; id++) {
      await chunk(id, 127);
    }
    await chunk(98, 60);
    await chunk(99, 90);

    final index = await VectorIndex.load(db);
    final question = Float32List(VectorIndex.dims)..[0] = 1;
    List<int> units(Set<int>? allowed) => [
          for (final m
              in index.search(question, limit: 10, allowedUnitIds: allowed))
            m.contentUnitId
        ];
    expect(units({98, 99}), [99, 98]);
    expect(units(const {}), isEmpty);
    expect(units(null), hasLength(10));
    expect(index.search(question, limit: 0), isEmpty);
    expect(index.search(question, limit: -1), isEmpty);
  });
}
