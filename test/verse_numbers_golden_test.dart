import 'dart:convert';
import 'dart:io';

import 'package:council/src/services/psalm_numbering.dart';
import 'package:council/src/services/scripture_index.dart';
import 'package:council/src/services/scripture_reference.dart';
import 'package:council/src/services/verse_numbers.dart';
import 'package:flutter_test/flutter_test.dart';

/// Which King James verse another Bible's verse is, against
/// `shared/golden/verse-numbers`, which the Apple app's
/// `VerseNumbersGoldenTests` checks itself against too. See the README beside
/// the fixture for the rules and how to regenerate it.
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/verse-numbers/verse-numbers.json';
  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  List<Map<String, dynamic>> list(String key) =>
      (golden[key] as List).cast<Map<String, dynamic>>();

  VerseNumbers numbers(Map<String, dynamic> entry) =>
      VerseNumbers.of(entry['bible'] as String)!;
  VerseKey verse(Map<String, dynamic> entry) {
    final k = (entry['verse'] as List).cast<int>();
    return VerseKey(k[0], k[1], k[2]);
  }

  List<List<int>> keys(List<VerseKey> verses) =>
      [for (final v in verses) [v.book, v.chapter, v.verse]];

  final checks = <String, Map<String, Object?> Function(Map<String, dynamic>)>{
    'bibles': (b) => {
          'slug': b['slug'],
          'offered': VerseNumbers.of(b['slug'] as String) != null,
        },
    'verses': (v) => {
          'bible': v['bible'],
          'verse': v['verse'],
          'kingJames': keys(numbers(v).toKingJames(verse(v))),
          'display': numbers(v).kingJamesDisplay(verse(v)),
        },
    'kingJames': (v) => {
          'bible': v['bible'],
          'verse': v['verse'],
          'here': keys(numbers(v).fromKingJames(verse(v))),
        },
    'references': (r) => {
          'bible': r['bible'],
          'reference': r['reference'],
          'here': numbers(r)
              .referenceHere(
                  ScriptureReference.parse(r['reference'] as String)!)
              ?.display,
        },
  };

  if (update) {
    test('rewrite $path', () {
      final out = {
        ...golden,
        for (final MapEntry(:key, value: check) in checks.entries)
          key: [for (final entry in list(key)) check(entry)],
      };
      File(path).writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(out)}\n');
    });
    return;
  }

  for (final MapEntry(:key, value: check) in checks.entries) {
    test(key, () {
      expect(list(key), isNotEmpty);
      for (final entry in list(key)) {
        expect(check(entry), entry, reason: jsonEncode(entry));
      }
    });
  }

  // Ask has a rule of its own for the Psalms (psalm_numbering.dart), which
  // finds a passage with a verse to spare on either side. What it finds has to
  // hold the verses that this table says. The Douay-Rheims divides the fourth
  // psalm so differently that Ask has only the second half of two verses.
  for (final (slug, file, halves) in [
    (
      'the-holy-bible-douay-rheims-challoner-revision',
      'eng_dra_units.json',
      ['Psalm 4:6: Psalm 4:6, not 4:8', 'Psalm 4:7: Psalm 4:7, not 4:9'],
    ),
    (
      'the-septuagint-brenton-s-english-translation',
      'eng_Brenton_units.json',
      <String>[],
    ),
  ]) {
    test('Ask finds the same psalm in $slug', () {
      expect(greekNumberedBibles, contains(slug));
      final numbers = VerseNumbers.of(slug)!;
      final king = _psalmLengths('kjv_units.json');
      final here = _psalmLengths(file);
      final psalms = bibleBooks.indexWhere((b) => b.name == 'Psalms');
      var checked = 0;
      final apart = <String>[];
      for (final MapEntry(key: psalm, value: length) in king.entries) {
        for (var v = 1; v <= length; v++) {
          final asked = GreekPsalm.of(
                  ScriptureReference(bibleBooks[psalms], psalm, verse: v))
              .single;
          final there = asked.reference.chapter;
          final verse =
              v + (asked.shift ?? (here[there] ?? 0) - (king[psalm] ?? 0));
          for (final found
              in numbers.fromKingJames(VerseKey(psalms + 1, psalm, v))) {
            checked++;
            if (found.chapter != there || (found.verse - verse).abs() > 1) {
              apart.add('Psalm $psalm:$v: ${found.display}, not $there:$verse');
            }
          }
        }
      }
      expect(apart, halves);
      expect(checked, greaterThan(2400));
    });
  }
}

/// How many verses each psalm has in one of the Bibles the library is made
/// from.
Map<int, int> _psalmLengths(String file) {
  final work = (jsonDecode(File('tools/data/$file').readAsStringSync()) as List)
      .single as Map<String, dynamic>;
  return {
    for (final unit in (work['units'] as List).cast<Map<String, dynamic>>())
      if (RegExp(r'^Psalms (\d+)$').firstMatch(unit['title'] as String? ?? '')
          case final match?)
        int.parse(match[1]!): scriptureVerseCount(unit['content'] as String),
  };
}
