import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:flutter_test/flutter_test.dart';

/// Marks made on the Geneva Bible before its corrections, looked for after.
///
/// `geneva_v23.json` has every line that differs in the published corpus v23, so
/// the chapters are the ones readers have marked, end notes and all;
/// `tools/geneva_v23.py` writes it again after new corrections. Every verse,
/// every pair of verses however far apart, and runs of neighbouring verses are
/// marked on that text as the reader would mark them, and have to be found on
/// the same verses of the corrected one.
///
/// Every pair rather than a sample: the first check of these corrections took
/// neighbours and near neighbours only, and passed while marks on verses far
/// apart were lost. Of the runs, those of up to six verses and those that reach
/// the chapter's end, since all 322,046 take a minute and a half (all were right
/// on 2026-12-23).
void main() {
  final units =
      ((jsonDecode(File('tools/data/enggnv_units.json').readAsStringSync())
              as List)
          .first as Map)['units'] as List;
  final corrected = {
    for (final unit in units.cast<Map<String, dynamic>>())
      unit['title'] as String: unit['content'] as String,
  };
  final corrections = ((jsonDecode(
              File('tools/data/enggnv_corrections.json').readAsStringSync())
          as Map)['corrections'] as List)
      .map((c) => (c as List).cast<String>());

  final published =
      (jsonDecode(File('test/geneva_v23.json').readAsStringSync()) as Map)
          .cast<String, Map<String, dynamic>>();
  final before = {
    for (final MapEntry(key: title, value: lines) in published.entries)
      title: [
        for (final line in corrected[title]!.split('\n'))
          lines[line.split('. ').first] as String? ?? line,
      ],
  };

  test('the published lines are there for every correction', () {
    expect(before, hasLength(580));
    for (final [place, wrong, _] in corrections) {
      final colon = place.lastIndexOf(':');
      expect(published[place.substring(0, colon)]?[place.substring(colon + 1)],
          contains(wrong),
          reason: '$place: run tools/geneva_v23.py');
    }
  });

  void check(String what, int expected,
      Iterable<List<int>> Function(int verses) selections) {
    test('$what lands on its own verses', () {
      final astray = <String>[];
      var marks = 0;
      for (final MapEntry(key: title, value: lines) in before.entries) {
        final after = corrected[title]!;
        // Where each verse stands, read off the lines and not the segmenter.
        final places = <(int, int)>[];
        var at = 0;
        for (final line in after.split('\n')) {
          places.add((at, at + line.length));
          at += line.length + 1;
        }
        final passage = segmentPassage(lines.join('\n'));
        final anchors = PassageAnchors(segmentPassage(after), after);
        expect(passage.segments, hasLength(places.length), reason: title);

        for (final chosen in selections(places.length)) {
          final segments = [for (final i in chosen) passage.segments[i]];
          final reference = referenceFor(title, segments);
          final (start, end) = (segments.first.start, segments.last.end);
          final found = switch (anchors.locate(
              start, end, quoteFor(passage, chosen),
              reference: reference, title: title)) {
            AnchorInPlace() => (start, end),
            AnchorMoved(:final start, :final end) => (start, end),
            AnchorLost() => null,
          };
          marks++;
          if (found != (places[chosen.first].$1, places[chosen.last].$2)) {
            astray.add('$reference: $found');
          }
        }
      }
      expect(marks, expected);
      expect(astray, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  check('every verse, and every pair of verses,', 322046, (verses) sync* {
    for (var a = 0; a < verses; a++) {
      yield [a];
      for (var b = a + 1; b < verses; b++) {
        yield [a, b];
      }
    }
  });

  check('a run of verses', 91314, (verses) sync* {
    for (var a = 0; a < verses; a++) {
      for (var b = a + 1; b < verses; b++) {
        if (b - a < 6 || b == verses - 1) {
          yield [for (var i = a; i <= b; i++) i];
        }
      }
    }
  });
}
