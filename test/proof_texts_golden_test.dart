import 'dart:convert';
import 'dart:io';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/proof_passages.dart';
import 'package:council/src/services/proof_text_misprints.dart';
import 'package:council/src/services/proof_texts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Which words of a confession or a catechism cite Scripture, and what they
/// open, against `shared/golden/proof-texts`, which the Apple app's
/// `ProofTextsGoldenTests` checks itself against too. See the README beside the
/// fixture for the rules and how to regenerate it.
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/proof-texts/proof-texts.json';
  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  List<Map<String, dynamic>> list(String key) =>
      (golden[key] as List).cast<Map<String, dynamic>>();

  setUpAll(sqfliteFfiInit);

  ProofTextStyle styleOf(Map<String, dynamic> from) {
    final flags = (from['style'] as List).cast<String>();
    return ProofTextStyle(
      commas: flags.contains('commas'),
      greekPsalms: flags.contains('greekPsalms'),
      latin: flags.contains('latin'),
      fourKings: flags.contains('fourKings'),
      misprints: proofTextMisprints[from['work']] ?? const [],
    );
  }

  Map<String, Object?> style(Map<String, dynamic> s) {
    final style = ProofTextStyle.of(
        type: s['type'] as String?, slug: s['slug'] as String?);
    return {
      'type': s['type'],
      'slug': s['slug'],
      'style': style == null
          ? null
          : [
              if (style.commas) 'commas',
              if (style.greekPsalms) 'greekPsalms',
              if (style.latin) 'latin',
              if (style.fourKings) 'fourKings',
            ],
    };
  }

  Map<String, Object?> psalm(Map<String, dynamic> p) {
    final (chapter, verse) =
        ProofTexts.kingJamesPsalm(p['psalm'] as int, p['verse'] as int?);
    return {
      'psalm': p['psalm'],
      'verse': p['verse'],
      'kingJames': [chapter, verse],
    };
  }

  Map<String, Object?> text(Map<String, dynamic> t) => {
        'about': t['about'],
        'style': t['style'],
        if (t['work'] != null) 'work': t['work'],
        'text': t['text'],
        'found': [
          for (final p in ProofTexts.find(t['text'] as String, styleOf(t)))
            {
              'at': [p.start, p.end],
              'words': (t['text'] as String).substring(p.start, p.end),
              'label': p.label,
              if (p.display != p.label) 'kingJames': p.display,
              'references': [for (final r in p.references) r.display],
            },
        ],
      };

  /// A library with only [installed] of the fixture's Bibles.
  Future<DatabaseService> library(List<String> installed) async {
    final corpus = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'slug TEXT, title TEXT)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, title TEXT, content TEXT)');
    for (final (i, b) in list('bibles').indexed) {
      if (!installed.contains(b['slug'])) continue;
      await corpus.insert(
          'sources', {'id': i + 1, 'slug': b['slug'], 'title': b['title']});
      for (final c in list('chapters')) {
        if (c['bible'] != b['slug']) continue;
        await corpus.insert('content_units', {
          'id': c['id'],
          'source_id': i + 1,
          'title': c['title'],
          'content': c['content'],
        });
      }
    }
    return DatabaseService()..useForTesting(corpus);
  }

  Future<Map<String, Object?>> passage(Map<String, dynamic> p) async {
    final db = await library((p['installed'] as List).cast<String>());
    final style = styleOf(p);
    final proof = ProofTexts.find(p['text'] as String, style).single;
    final found = await db.proofPassage(proof, style);
    await db.database.close();
    return {
      'installed': p['installed'],
      'style': p['style'],
      'text': p['text'],
      'bible': found.bible,
      'chapters': [
        for (final c in found.chapters)
          {
            'title': c.title,
            'unit': c.unitId,
            'runs': [
              for (final run in c.runs)
                [for (final v in run) '${v.number} ${v.text}'],
            ],
          },
      ],
    };
  }

  Map<String, Object?> lines(Map<String, dynamic> l) => {
        'lines': l['lines'],
        'verses': [
          for (final v in proofVerses(l['lines'] as String))
            '${v.number} ${v.text}',
        ],
      };

  if (update) {
    test('rewrite $path', () async {
      final out = {
        ...golden,
        'styles': [for (final s in list('styles')) style(s)],
        'psalms': [for (final p in list('psalms')) psalm(p)],
        'texts': [for (final t in list('texts')) text(t)],
        'passages': [for (final p in list('passages')) await passage(p)],
        'lines': [for (final l in list('lines')) lines(l)],
        'misprints': proofTextMisprints,
      };
      File(path).writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(out)}\n');
    });
    return;
  }

  test('which works open their citations, and how they write them', () {
    expect(list('styles'), isNotEmpty);
    for (final s in list('styles')) {
      expect(s.containsKey('style'), isTrue);
      expect(style(s), s);
    }
  });

  test('Greek psalms in the King James numbering', () {
    expect(list('psalms'), isNotEmpty);
    for (final p in list('psalms')) {
      expect(p.containsKey('kingJames'), isTrue);
      expect(psalm(p), p);
    }
  });

  test('citations found', () {
    expect(list('texts'), isNotEmpty);
    for (final t in list('texts')) {
      expect(t.containsKey('found'), isTrue);
      expect(text(t), t, reason: '${t['about']}: ${t['text']}');
    }
  });

  test('the words they open', () async {
    expect(list('passages'), isNotEmpty);
    for (final p in list('passages')) {
      expect(p.containsKey('chapters'), isTrue);
      expect(await passage(p), p, reason: '${p['text']}');
    }
  });

  test('the verses in a chapter\'s lines', () {
    expect(list('lines'), isNotEmpty);
    for (final l in list('lines')) {
      expect(l.containsKey('verses'), isTrue);
      expect(lines(l), l);
    }
  });

  test('citations that print a wrong number', () {
    expect(proofTextMisprints, isNotEmpty);
    expect(proofTextMisprints, golden['misprints']);
    for (final MapEntry(key: slug, value: all) in proofTextMisprints.entries) {
      expect(all.toSet(), hasLength(all.length), reason: slug);
      expect(all, everyElement(isNotEmpty));
    }
  });

  test('citations come in order and never overlap', () {
    for (final t in list('texts')) {
      var end = 0;
      for (final p in ProofTexts.find(t['text'] as String, styleOf(t))) {
        expect(p.start, greaterThanOrEqualTo(end));
        expect(p.end, greaterThan(p.start));
        end = p.end;
      }
    }
  });
}
