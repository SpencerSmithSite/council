import 'dart:math';

import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a mark is found is written back, so looking for it again from there
/// has to find it there: a mark that moves or grows on each opening ends up on
/// words nobody marked, and can't be erased where it was first drawn.
///
/// The passages are made up (always the same ones), of a few sentences that
/// come again and again, and the quotes begin and end with words that stand in
/// several places or have gone. Rules that let the stored offsets decide more
/// than which of two places is nearer fail here, and pass the golden cases.
void main() {
  const opening = 'It hath seemed good to the holy synod to ordain';
  const closing = 'and this decree shall be read out in every church';
  const middle = 'No one shall be received to orders without a good report';
  const others = [
    'Bishops shall see that this decree is observed.',
    'Let nothing new be brought in without the counsel of the metropolitan.',
    'The revenues shall be given to the poor of that place.',
    'Whoever does otherwise shall answer for it before the provincial synod.',
    'So it was decreed.',
    'The parish priests shall teach the children the rudiments of the faith.',
  ];

  for (final gap in [false, true]) {
    test(
        'a second look changes nothing${gap ? ', for a quote with a gap' : ''}',
        () {
      final random = Random(3);
      String any(List<String> of) => of[random.nextInt(of.length)];
      var moved = 0;
      for (var i = 0; i < 10000; i++) {
        final content = [
          for (var p = 3 + random.nextInt(6); p > 0; p--)
            [
              for (var s = 1 + random.nextInt(3); s > 0; s--)
                random.nextBool()
                    ? any(others)
                    : any(['$opening.', '$closing.', '$middle.']),
            ].join(' '),
        ].join('\n\n');
        final quote = gap
            ? [
                '$opening ${any(['', others[0]])}',
                if (random.nextInt(3) == 0) middle,
                '${any(['', others[1]])} $closing',
              ].join('\n\n\u2026 ')
            : '$opening ${any(others)} '
                '${any(['', 'Nothing remains of these words.'])} $closing.';

        final passage = segmentPassage(content);
        final anchors = PassageAnchors(passage, content);
        final from = random.nextInt(passage.segments.length);
        final to = from + random.nextInt(passage.segments.length - from);
        final start =
            max(0, passage.segments[from].start + random.nextInt(30) - 15);
        final end =
            max(start + 5, passage.segments[to].end + random.nextInt(30) - 15);

        if (anchors.locate(start, end, quote)
            case AnchorMoved(start: final s, end: final e)) {
          moved++;
          expect(anchors.locate(s, e, quote), isA<AnchorInPlace>(),
              reason: 'from $start\u2013$end to $s\u2013$e, and on from there: '
                  '"$quote" in "$content"');
        }
      }
      expect(moved, greaterThan(5000));
    });
  }
}
