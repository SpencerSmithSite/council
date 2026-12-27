import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where `PassageAnchors` puts every annotation in
/// `shared/golden/anchors/anchors.json`.
///
/// The Apple app ports `annotation_anchors.dart` as `AnnotationAnchors` in
/// CouncilCore and checks itself against the same file in
/// `AnchorsGoldenTests`. Both apps write the offsets they settle on back to
/// the user database, so they have to settle on the same ones.
///
/// The fixture carries its inputs. After an intended change to the anchoring,
/// rewrite the outputs with
///
///     flutter test test/anchors_golden_test.dart --dart-define=UPDATE_GOLDENS=true
///
/// See `shared/golden/anchors/README.md`.
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/anchors/anchors.json';

  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final cases = (golden['cases'] as List).cast<Map<String, dynamic>>();

  if (update) {
    test('rewrite $path', () {
      final fixture = {
        'comment': 'Inputs: hand-written cases, then annotations made on units '
            'as they read before the corpus v19 corrections, with the units '
            'as they read after, and on Geneva Bible chapters as they read '
            'before and after their misprints were corrected. Outputs written by '
            'test/anchors_golden_test.dart (--dart-define=UPDATE_GOLDENS=true) '
            'from lib/src/reader/annotation_anchors.dart. Checked by that test '
            'and by apple/CouncilCore AnchorsGoldenTests. See README.md beside '
            'this file.',
        'cases': [
          for (final c in cases)
            {
              'id': c['id'],
              'why': c['why'],
              'content': c['content'],
              'annotations': [
                for (final a
                    in (c['annotations'] as List).cast<Map<String, dynamic>>())
                  {
                    'start': a['start'],
                    'end': a['end'],
                    'quote': a['quote'],
                    if (a.containsKey('reference')) 'reference': a['reference'],
                    if (a.containsKey('title')) 'title': a['title'],
                    'result': _result(c['content'] as String, a),
                  },
              ],
            },
        ],
      };
      File(path).writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(fixture)}\n');
    });
    return;
  }

  test('case ids are unique and every annotation has its result', () {
    final ids = cases.map((c) => c['id']).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final c in cases) {
      for (final a in c['annotations'] as List) {
        expect((a as Map).containsKey('result'), isTrue,
            reason: '${c['id']} has no outputs; regenerate with '
                '--dart-define=UPDATE_GOLDENS=true');
      }
    }
  });

  group('anchors golden', () {
    for (final c in cases) {
      final id = c['id'] as String;
      test(id, () {
        final annotations =
            (c['annotations'] as List).cast<Map<String, dynamic>>();
        for (var i = 0; i < annotations.length; i++) {
          expect(_result(c['content'] as String, annotations[i]),
              annotations[i]['result'],
              reason: '$id: annotation $i');
        }
      });
    }
  });

  // Read off the page rather than from the code: a verse starts where its
  // number does and ends with its line.
  group('Geneva marks land on the verses their reference names', () {
    for (final c in cases) {
      final id = c['id'] as String;
      if (!id.startsWith('verses-geneva-')) continue;
      test(id, () {
        final content = c['content'] as String;
        for (final a
            in (c['annotations'] as List).cast<Map<String, dynamic>>()) {
          final verses = (a['reference'] as String).split(':').last;
          final numbers = RegExp('[0-9]+').allMatches(verses);
          final first = '\n$content'.indexOf('\n${numbers.first[0]}. ');
          final last = '\n$content'.indexOf('\n${numbers.last[0]}. ');
          final end = content.indexOf('\n', last);
          expect(a['result'], [first, end < 0 ? content.length : end],
              reason: a['reference'] as String);
        }
      });
    }
  });

  group('anchor invariants', () {
    for (final c in cases) {
      final annotations =
          (c['annotations'] as List).cast<Map<String, dynamic>>();
      // The golden already detects an unexpected move. The second look
      // only has something to assert for cases with a recorded move.
      if (!annotations.any((a) => a['result'] is List)) continue;
      test(c['id'] as String, () {
        final content = c['content'] as String;
        final passage = segmentPassage(content);
        final anchors = PassageAnchors(passage, content);
        for (final a in annotations) {
          final start = a['start'] as int;
          final end = a['end'] as int;
          final quote = a['quote'] as String?;
          final reference = a['reference'] as String?;
          final title = a['title'] as String?;
          final result = anchors.locate(start, end, quote,
              reference: reference, title: title);
          // Whatever it settles on is whole segments, so a second look finds
          // it in place and writes nothing.
          if (result case AnchorMoved(start: final s, end: final e)) {
            expect(passage.segments.any((g) => g.start == s), isTrue);
            expect(passage.segments.any((g) => g.end == e), isTrue);
            expect(
                anchors.locate(s, e, quote, reference: reference, title: title),
                isA<AnchorInPlace>(),
                reason: '${c['id']}: moved to $s–$e, then not in place there');
          }
        }
      });
    }
  });
}

/// `"inPlace"`, `"lost"`, or the `[start, end]` it moved to.
Object _result(String content, Map<String, dynamic> annotation) {
  final anchors = PassageAnchors(segmentPassage(content), content);
  return switch (anchors.locate(annotation['start'] as int,
      annotation['end'] as int, annotation['quote'] as String?,
      reference: annotation['reference'] as String?,
      title: annotation['title'] as String?)) {
    AnchorInPlace() => 'inPlace',
    AnchorLost() => 'lost',
    AnchorMoved(:final start, :final end) => [start, end],
  };
}
