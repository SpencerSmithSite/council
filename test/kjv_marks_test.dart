import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:flutter_test/flutter_test.dart';

/// Marks made on Malachi 4 while its last verse still ended in a heading of the
/// e-text's, looked for after it was taken out.
void main() {
  final units =
      ((jsonDecode(File('tools/data/kjv_units.json').readAsStringSync())
              as List)
          .first as Map)['units'] as List;
  final after = units.cast<Map<String, dynamic>>().singleWhere(
      (unit) => unit['title'] == 'Malachi 4')['content'] as String;
  final before = '$after *** The New Testament of the King James Bible';

  test('every selection of verses lands on its own', () {
    final then = segmentPassage(before);
    final now = segmentPassage(after);
    final anchors = PassageAnchors(now, after);
    expect(then.segments, hasLength(6));
    expect(now.segments, hasLength(6));

    for (var chosen = 1; chosen < 1 << 6; chosen++) {
      final verses = [
        for (var i = 0; i < 6; i++)
          if (chosen & 1 << i != 0) i,
      ];
      final start = then.segments[verses.first].start;
      final end = then.segments[verses.last].end;
      final reference = referenceFor(
          'Malachi 4', [for (final verse in verses) then.segments[verse]]);
      final found = anchors.locate(start, end, quoteFor(then, verses),
          reference: reference, title: 'Malachi 4');
      final place = (
        now.segments[verses.first].start,
        now.segments[verses.last].end,
      );
      expect(
          switch (found) {
            AnchorInPlace() => (start, end),
            AnchorMoved(:final start, :final end) => (start, end),
            AnchorLost() => null,
          },
          place,
          reason: reference);
      // And stays there the next time it is looked for.
      expect(
          anchors.locate(place.$1, place.$2, quoteFor(then, verses),
              reference: reference, title: 'Malachi 4'),
          isA<AnchorInPlace>(),
          reason: reference);
    }
  });
}
