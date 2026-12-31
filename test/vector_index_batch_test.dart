import 'dart:math';
import 'dart:typed_data';

import 'package:council/src/services/search/vector_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The index scores four chunks at a time. That may only change how long it
/// takes: every score, and the order of chunks that tie, has to be what
/// scoring them one by one gives, because shared/golden/search holds both
/// apps to them.
void main() {
  sqfliteFfiInit();

  // 0 to 9 leave every possible number of chunks over after the fours.
  for (final size in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 203]) {
    test('$size chunks score as they do one by one', () async {
      final random = Random(size);
      final vectors = <Int8List>[];
      for (var i = 0; i < size; i++) {
        // Every third repeats an earlier one, so that some tie.
        vectors.add(i % 3 == 2
            ? vectors[random.nextInt(i)]
            : Int8List.fromList([
                for (var d = 0; d < VectorIndex.dims; d++)
                  random.nextInt(255) - 127,
              ]));
      }
      final question = Float32List.fromList([
        for (var d = 0; d < VectorIndex.dims; d++)
          (random.nextDouble() - 0.5) / 10,
      ]);

      final index = await _load(vectors);
      final units = [for (var i = 0; i < size; i++) _unit(i)];
      final scopes = <Set<int>?>[
        null,
        const {},
        units.toSet(),
        // Two in every five units, so the fours are not neighbours.
        {for (final unit in units) if (unit % 5 < 2) unit},
        if (size > 0) {units.last},
      ];
      for (final scope in scopes) {
        for (final limit in [1, 5, 300]) {
          final found =
              index.search(question, limit: limit, allowedUnitIds: scope);
          expect(
            [for (final m in found) (m.chunkId, m.contentUnitId, m.score)],
            _oneByOne(vectors, question, limit, scope),
            reason: 'scope $scope, limit $limit',
          );
        }
      }
    });
  }
}

/// Two chunks to a unit.
int _unit(int i) => i ~/ 2 + 1;

/// The same search written the plain way: all scored, then a stable sort.
List<(int, int, double)> _oneByOne(
    List<Int8List> vectors, Float32List question, int limit, Set<int>? scope) {
  final scored = <(int, int, double)>[];
  for (var i = 0; i < vectors.length; i++) {
    if (scope != null && !scope.contains(_unit(i))) continue;
    var dot = 0.0;
    for (var d = 0; d < VectorIndex.dims; d++) {
      dot += vectors[i][d] * question[d];
    }
    scored.add((i + 1, _unit(i), dot / 127.0));
  }
  scored.sort((a, b) {
    final byScore = b.$3.compareTo(a.$3);
    return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
  });
  return scored.take(limit).toList();
}

Future<VectorIndex> _load(List<Int8List> vectors) async {
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false));
  addTearDown(db.close);
  await db.execute('CREATE TABLE chunk_embeddings '
      '(chunk_id INTEGER PRIMARY KEY, vector BLOB)');
  await db.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
      'content_unit_id INTEGER, char_start INTEGER, char_end INTEGER)');
  final batch = db.batch();
  for (var i = 0; i < vectors.length; i++) {
    batch.insert('chunk_embeddings',
        {'chunk_id': i + 1, 'vector': vectors[i].buffer.asUint8List()});
    batch.insert('content_chunks', {
      'id': i + 1,
      'content_unit_id': _unit(i),
      'char_start': 0,
      'char_end': 1,
    });
  }
  await batch.commit(noResult: true);
  return VectorIndex.load(db);
}
