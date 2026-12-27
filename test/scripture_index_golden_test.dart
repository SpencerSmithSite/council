import 'dart:convert';
import 'dart:io';

import 'package:council/src/services/scripture_index.dart';
import 'package:council/src/services/verse_numbers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The verse sheet's look-up, against `shared/golden/scripture-index`, which
/// the Apple app's `ScriptureIndexGoldenTests` checks itself against too.
/// See the README beside the fixture for the rules and how to regenerate it.
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/scripture-index/scripture-index.json';
  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  List<Map<String, dynamic>> list(String key) =>
      (golden[key] as List).cast<Map<String, dynamic>>();

  late Database corpus;
  late ScriptureIndex index;

  setUpAll(() async {
    sqfliteFfiInit();
    Future<Database> memory() => databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        );
    corpus = await memory();
    await corpus.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'slug TEXT UNIQUE)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, content TEXT)');
    for (final s in list('sources')) {
      int? type;
      if (s['type'] != null) {
        await corpus.insert('source_types', {'slug': s['type']},
            conflictAlgorithm: ConflictAlgorithm.ignore);
        type = (await corpus.query('source_types',
                where: 'slug = ?', whereArgs: [s['type']]))
            .single['id'] as int;
      }
      await corpus.insert('sources', {
        'id': s['id'],
        'title': s['title'],
        'author': s['author'],
        'source_type_id': type,
      });
    }
    for (final u in list('units')) {
      await corpus.insert('content_units', {
        'id': u['id'],
        'source_id': u['source'],
        'sequence': u['sequence'],
        'title': u['title'],
        'content': u['content'],
      });
    }
    final refs = await memory();
    await refs.execute('CREATE TABLE passage_refs (chapter INTEGER, '
        'first INTEGER, last INTEGER, kind INTEGER, unit_id INTEGER, '
        'at INTEGER)');
    for (final r in (golden['refs'] as List).cast<List<dynamic>>()) {
      await refs.rawInsert(
          'INSERT INTO passage_refs VALUES (?, ?, ?, ?, ?, ?)', r);
    }
    await refs.execute('CREATE TABLE verse_links (verse INTEGER, '
        'rank INTEGER, first INTEGER, last INTEGER)');
    for (final l in (golden['links'] as List).cast<List<dynamic>>()) {
      await refs.rawInsert('INSERT INTO verse_links VALUES (?, ?, ?, ?)', l);
    }
    index = ScriptureIndex(refs);
  });

  VerseNumbers numbers(Map<String, dynamic> entry) => entry['numbers'] == null
      ? VerseNumbers.kingJames
      : VerseNumbers.of(entry['numbers'] as String)!;

  Map<String, Object?> title(Map<String, dynamic> t) {
    final key =
        VerseKey.of(t['title'] as String?, t['verse'] as int, numbers(t));
    return {
      'title': t['title'],
      'verse': t['verse'],
      if (t['numbers'] != null) 'numbers': t['numbers'],
      'key': key == null ? null : [key.book, key.chapter, key.verse],
      'display': key?.display,
    };
  }

  Future<Map<String, Object?>> lookUp(Map<String, dynamic> l) async {
    final k = (l['key'] as List).cast<int>();
    final works = await index.lookUp(corpus, VerseKey(k[0], k[1], k[2]),
        numbers: numbers(l));
    return {
      'key': k,
      if (l['numbers'] != null) 'numbers': l['numbers'],
      'expected': [
        for (final w in works)
          {
            'group': w.group.name,
            'source': w.sourceId,
            'title': w.title,
            'author': w.author,
            'sections': [
              for (final s in w.sections)
                [s.unitId, s.first, s.last, s.at],
            ],
            'best': w.best.unitId,
            'bestTitle': w.best.unitTitle,
            'excerpt': w.excerpt,
          },
      ],
    };
  }

  Future<Map<String, Object?>> related(Map<String, dynamic> r) async {
    final k = (r['key'] as List).cast<int>();
    final verses = await index.related(corpus, VerseKey(k[0], k[1], k[2]),
        bible: r['bible'] as int, numbers: numbers(r));
    return {
      'key': k,
      'bible': r['bible'],
      if (r['numbers'] != null) 'numbers': r['numbers'],
      'expected': [
        for (final v in verses)
          {
            'reference': v.reference.display,
            'unit': v.unitId,
            'words': v.words,
          },
      ],
    };
  }

  if (update) {
    test('rewrite $path', () async {
      final out = {
        ...golden,
        'titles': [for (final t in list('titles')) title(t)],
        'lookups': [for (final l in list('lookups')) await lookUp(l)],
        'related': [for (final r in list('related')) await related(r)],
      };
      File(path).writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(out)}\n');
    });
    return;
  }

  test('chapter titles become verse keys', () {
    for (final t in list('titles')) {
      expect(title(t), t);
    }
  });

  test('look-ups', () async {
    for (final l in list('lookups')) {
      expect(l.containsKey('expected'), isTrue);
      expect(await lookUp(l), l, reason: '${l['key']}');
    }
  });

  test('related verses', () async {
    for (final r in list('related')) {
      expect(r.containsKey('expected'), isTrue);
      expect(await related(r), r, reason: '${r['key']}');
    }
  });

  test('the bundled index is the version the app expects', () async {
    final folder = await Directory.systemTemp.createTemp('scripture-index');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/index.db');
    await file.writeAsBytes(gzip.decode(
        await File('assets/scripture_index.db.gz').readAsBytes()));
    final db = await databaseFactoryFfi.openDatabase(file.path);
    final version = await db.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, ScriptureIndex.version);
    // Every book is treated or cited somewhere in the library.
    final books = await db
        .rawQuery('SELECT COUNT(DISTINCT chapter / 1000) AS n FROM passage_refs');
    expect(books.single['n'], 66);
    final linked = await db.rawQuery(
        'SELECT COUNT(DISTINCT verse / 1000000) AS n FROM verse_links');
    expect(linked.single['n'], 66);
    await db.close();
  });
}
