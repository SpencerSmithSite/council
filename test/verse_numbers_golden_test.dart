import 'dart:convert';
import 'dart:io';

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
          'passages': [
            for (final p in numbers(r).passagesHere(
                ScriptureReference.parse(r['reference'] as String)!))
              p.display,
          ],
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
}
