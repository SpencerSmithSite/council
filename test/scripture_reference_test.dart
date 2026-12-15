import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:council/src/services/scripture_reference.dart';

/// `shared/golden/references/references.json`, the contract with the Apple
/// app's `ScriptureReference`: the same book table, the same pattern, and the
/// same answer for every test string.
void main() {
  final golden = jsonDecode(
    File('shared/golden/references/references.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  Map<String, Object?>? encode(ScriptureReference? r) => r == null
      ? null
      : {
          'book': r.book.name,
          'chapter': r.chapter,
          'verse': r.verse,
          'endChapter': r.endChapter,
          'endVerse': r.endVerse,
          'display': r.display,
        };

  test('the book table is the fixture\'s', () {
    expect(
      [
        for (final b in bibleBooks)
          {
            'name': b.name,
            'ordinal': b.ordinal,
            'chapters': b.chapters,
            'aliases': b.aliases,
          },
      ],
      golden['books'],
    );
  });

  test('the pattern is the fixture\'s', () {
    expect(ScriptureReference.pattern, golden['pattern']);
  });

  for (final c in (golden['parse'] as List).cast<Map<String, dynamic>>()) {
    test('parse ${jsonEncode(c['input'])}', () {
      expect(encode(ScriptureReference.parse(c['input'] as String)),
          c['expected']);
    });
  }

  for (final c in (golden['findAll'] as List).cast<Map<String, dynamic>>()) {
    test('findAll ${jsonEncode(c['input'])}', () {
      expect(
        [for (final r in ScriptureReference.findAll(c['input'] as String)) encode(r)],
        c['expected'],
      );
    });
  }

  test('a run into the next chapter marks to the end of the first', () {
    final r = ScriptureReference.parse('Romans 3:21-4:2')!;
    expect(r.chapterTitle, 'Romans 3');
    expect(r.versesInFirstChapter, (first: 21, last: null));
    expect(ScriptureReference.parse('Jude 5-7')!.chapterTitle, 'Jude 1');
    expect(ScriptureReference.parse('Psalm 23')!.versesInFirstChapter, isNull);
  });
}
