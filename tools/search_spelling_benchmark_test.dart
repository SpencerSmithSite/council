import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/spelling_index.dart';

/// Run only on a disposable copy made by tools/benchmark_search_spelling.py.
void main() {
  final path = Platform.environment['COUNCIL_SPELLING_BENCH'];
  test('measure full corpus spelling index and warm searches', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(path!);
    addTearDown(db.close);
    // This opt-in test exercises searches against the disposable database.
    // ignore: invalid_use_of_visible_for_testing_member
    final service = DatabaseService()..useForTesting(db);
    final beforePages =
        (await db.rawQuery('PRAGMA page_count')).single.values.single as int;
    const queries = [
      'virtue',
      'heaven',
      'sin',
      'justify',
      'love',
      'heauen',
      'iustifie',
      'loue',
      '"all love of virtue"',
      '"from heaven laugh at their enterprises"',
      '"He was made man that we might be made God"',
      'justification by faith',
      'baptism',
      'grace'
    ];
    final timings = <String, Map<String, double>>{};
    final resultIds = <String, Map<String, List<int>>>{};
    for (final stage in ['before', 'after']) {
      if (stage == 'after') {
        final watch = Stopwatch()..start();
        await db.transaction((txn) => SpellingIndex.prepare(txn));
        timings['build'] = {'seconds': watch.elapsedMicroseconds / 1000000};
      }
      final measured = <String, double>{};
      final ids = <String, List<int>>{};
      for (final query in queries) {
        await service.search(query, limit: 40);
        final samples = <double>[];
        for (var i = 0; i < 7; i++) {
          final watch = Stopwatch()..start();
          final rows = await service.search(query, limit: 40);
          samples.add(watch.elapsedMicroseconds / 1000);
          ids[query] = rows.map((r) => r['id'] as int).toList();
        }
        samples.sort();
        measured[query] = samples[samples.length ~/ 2];
      }
      timings[stage] = measured;
      resultIds[stage] = ids;
    }
    final pageSize =
        (await db.rawQuery('PRAGMA page_size')).single.values.single as int;
    final pages =
        (await db.rawQuery('PRAGMA page_count')).single.values.single as int;
    final units = (await db.rawQuery('SELECT count(*) FROM spelling_fts'))
        .single
        .values
        .single as int;
    final bytes = (await db.rawQuery(
            'SELECT coalesce(sum(length(block)),0) FROM spelling_fts_data'))
        .single
        .values
        .single as int;
    final report = {
      'engine': 'Dart DatabaseService / sqflite FFI',
      'timingsMS': timings,
      'index': {
        'beforePages': beforePages,
        'pages': pages,
        'pageSize': pageSize,
        'indexedUnits': units,
        'ftsBytes': bytes
      },
      'resultIDs': resultIds
    };
    final output = File(path.replaceFirst(RegExp(r'\.db$'), '.dart.json'));
    output.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(report)}\n');
    expect(units, greaterThan(0));
  },
      skip: path == null
          ? 'Set COUNCIL_SPELLING_BENCH to a disposable corpus copy'
          : false,
      timeout: const Timeout(Duration(minutes: 10)));
}
