import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/search/library_scope.dart';
import 'package:council/src/services/search/pasted_text.dart';

/// `shared/golden/pasted/pasted.json`, the contract with the Apple app's
/// `PastedTextGoldenTests`: which passage a question has pasted into it, whom
/// the rest of it names, and what Ask answers from.
///
/// To write the answers again after a change, and read what changed in the diff:
///
///     UPDATE_PASTED_GOLDEN=1 flutter test test/pasted_text_golden_test.dart
void main() {
  final file = File('shared/golden/pasted/pasted.json');
  final golden = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final isUpdate = Platform.environment.containsKey('UPDATE_PASTED_GOLDEN');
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
      'CREATE TABLE tags (id INTEGER PRIMARY KEY, slug TEXT, name TEXT)',
      'CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER)',
      'CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, content_unit_id '
          'INTEGER, sequence INTEGER, char_start INTEGER, char_end INTEGER)',
      "CREATE VIRTUAL TABLE content_fts USING fts5(content, title, "
          "content='content_units', content_rowid='id')",
    ]) {
      await corpus.execute(sql);
    }
    for (final tradition in all('traditions')) {
      await corpus.insert('traditions', tradition);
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
    await corpus
        .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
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

  /// Ascending numbers as inclusive runs.
  List<List<int>> runs(List<int> numbers) {
    final found = <List<int>>[];
    for (final n in numbers) {
      if (found.isNotEmpty && found.last[1] == n - 1) {
        found.last[1] = n;
      } else {
        found.add([n, n]);
      }
    }
    return found;
  }

  for (final c in all('cases')) {
    test(c['why'] as String, () async {
      final question = c['question'] as String;
      final covers = {
        for (final unit in all('units'))
          if (PastedText.cover(question, unit['content'] as String)
              case final cover?)
            unit['id'] as int: cover,
      };
      String? date(int unit) => all('sources').singleWhere((s) =>
          s['id'] ==
          all('units').singleWhere((u) => u['id'] == unit)['source'])[
              'date_composed'] as String?;
      final chosen = PastedText.choose([
        for (final MapEntry(key: id, value: cover) in covers.entries)
          (id: id, date: date(id), cover: cover),
      ]);
      final words =
          PastedText.ownWords(question, [for (final id in chosen) covers[id]!]);
      final named = PastedText.named(await db.recogniser, words);
      final rows = await db.searchForRAG(question,
          limit: 6, within: scope(c['within']));
      final actual = {
        'probes': PastedText.probes(question),
        'covers': [
          for (final MapEntry(key: id, value: cover) in covers.entries)
            {
              'unit': id,
              'words': runs(cover.words),
              'counted': runs(cover.counted),
              'start': cover.start,
              'end': cover.end,
            },
        ],
        'chosen': chosen,
        'own': words.own,
        'all': words.all,
        'names': named.labels,
        'bibles': await db.biblesAnswering(question),
        'absent': (await db.passageNotFound(question,
                within: scope(c['within'])))
            ?.passages,
        'ask': [
          for (final row in rows)
            {
              'unit': row['id'],
              'askedAbout': row[DatabaseService.askedAbout] == true,
              'length': (row['content'] as String).length,
              'head': _head(row['content'] as String),
            },
        ],
      };
      if (isUpdate) {
        c['expected'] = actual;
      } else {
        expect(actual, c['expected']);
      }
    });
  }

  test('the letters are the ones the Apple app has', () {
    // What `QuoteCheck.words` splits a text into, and how it folds them, for
    // every character there is. The two apps' systems know different ones.
    final file = File('shared/golden/pasted/letters.json');
    final isWord = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
    final small = <List<int>>[], words = <List<int>>[];
    for (var code = 0; code <= 0x10FFFF; code++) {
      if (code >= 0xD800 && code <= 0xDFFF) continue;
      final letter = String.fromCharCode(code);
      final by = letter.toLowerCase().runes.single - code;
      if (by != 0) {
        final last = small.lastOrNull;
        final step = last == null ? 0 : code - last[1];
        if (last != null &&
            last[3] == by &&
            (last[0] == last[1] ? step <= 2 : step == last[2])) {
          last
            ..[1] = code
            ..[2] = step;
        } else {
          small.add([code, code, 1, by]);
        }
      }
      if (isWord.hasMatch(letter)) {
        if (words.isNotEmpty && words.last[1] == code - 1) {
          words.last[1] = code;
        } else {
          words.add([code, code]);
        }
      }
    }
    final actual = {'small': small, 'words': words};
    if (isUpdate) {
      String lines(List<List<int>> ranges) => ranges.map(jsonEncode).join(',\n  ');
      file.writeAsStringSync('{\n "small": [\n  ${lines(small)}\n ],\n'
          ' "words": [\n  ${lines(words)}\n ]\n}\n');
    } else {
      expect(actual, jsonDecode(file.readAsStringSync()));
    }
  });

  test('the passages of a question are found as the whole library is searched',
      () async {
    // `chosen` compares every passage of the fixture. Ask compares only those
    // that hold one of the probes, and has to come to the same ones.
    for (final c in all('cases').where((c) =>
        c['within'] == null && c['expected']['absent'] == null)) {
      final rows = await db.searchForRAG(c['question'] as String, limit: 6);
      final chosen = (c['expected']['chosen'] as List).cast<int>();
      expect([for (final row in rows) row['id']], containsAll(chosen),
          reason: c['why'] as String);
    }
  });
}

String _head(String text) => text.length <= 60 ? text : text.substring(0, 60);
