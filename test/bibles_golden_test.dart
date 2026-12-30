import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/inference/chat_prompt.dart';
import 'package:council/src/services/scripture_reference.dart';
import 'package:council/src/services/search/library_scope.dart';

/// `shared/golden/bibles/bibles.json`, the contract with the Apple app's
/// `BiblesGoldenTests`: which Bibles a question names, the words left to search
/// with, and the passages it is shown from them.
///
/// To write the answers again after a change, and read what changed in the diff:
///
///     UPDATE_BIBLES_GOLDEN=1 flutter test test/bibles_golden_test.dart
void main() {
  final file = File('shared/golden/bibles/bibles.json');
  final golden = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final isUpdate = Platform.environment.containsKey('UPDATE_BIBLES_GOLDEN');
  List<Map<String, dynamic>> all(String key) =>
      (golden[key] as List).cast<Map<String, dynamic>>();

  late Database corpus;
  late DatabaseService db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    corpus = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    for (final sql in [
      'CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT)',
      'CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT)',
      'CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, title TEXT, '
          'author TEXT, date_composed TEXT, source_url TEXT, license TEXT, '
          'tradition_id INTEGER, source_type_id INTEGER)',
      'CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, '
          'sequence INTEGER, title TEXT, unit_number INTEGER, unit_type TEXT, '
          'content TEXT)',
    ]) {
      await corpus.execute(sql);
    }
    for (final source in all('sources')) {
      await corpus.insert('sources', source);
    }
    for (final unit in all('units')) {
      await corpus.insert('content_units', {
        'id': unit['id'],
        'source_id': unit['source'],
        'sequence': unit['id'],
        'title': unit['title'],
        'content': unit['content'],
      });
    }
    db = DatabaseService()..useForTesting(corpus);
  });

  tearDownAll(() async {
    await corpus.close();
    if (!isUpdate) return;
    file.writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(golden)}\n');
  });

  LibraryScope? scope(Object? id) => id == null
      ? null
      : LibraryScope.work(all('sources').singleWhere((s) => s['id'] == id));

  Map<String, Object?>? encode(ScripturePassage? passage) => passage == null
      ? null
      : {
          'unit': passage.unitId,
          'reference': passage.reference.display,
          'verses': passage.verseLines,
        };

  void check(Map<String, dynamic> golden, Object? expected) {
    if (isUpdate) {
      golden['expected'] = expected;
    } else {
      expect(expected, golden['expected']);
    }
  }

  test('there are cases of every kind', () {
    for (final kind in ['sources', 'units', 'ask', 'search', 'pin']) {
      expect(all(kind), isNotEmpty, reason: kind);
    }
  });

  for (final (at, c) in all('ask').indexed) {
    test('ask $at: ${c['query']}', () async {
      final query = c['query'] as String;
      final recogniser = await db.recogniser;
      Future<Map<String, Object?>> answer(String query) async {
        final found = recogniser.recognise(query);
        final passages =
            await db.namedScripture(query, within: scope(c['within']));
        return {
          'bibles': found.bibles,
          'sourceIds': found.sourceIds.toList()..sort(),
          'words': DatabaseService.scopedTerms(query, found),
          'passages': [for (final p in passages) encode(p)],
          'lacking': ChatPrompt.passagesLacking(
              await db.passagesLacking(query, within: scope(c['within']))),
        };
      }

      final expected = await answer(query);
      check(c, expected);
      // However the reader's phone types the apostrophe.
      expect(await answer(query.replaceAll("'", '\u2019')), expected);
    });
  }

  for (final (at, c) in all('search').indexed) {
    test('search $at: ${c['text']}', () async {
      check(
          c,
          encode(await db.searchedPassage(c['text'] as String,
              within: scope(c['within']))));
    });
  }

  for (final (at, c) in all('pin').indexed) {
    test('pin $at: ${c['question']}', () async {
      final question = c['question'] as String;
      check(
          c,
          encode(await db.passageToPin(
              ScriptureReference.findAll(question).first, question,
              within: scope(c['within']))));
    });
  }
}
