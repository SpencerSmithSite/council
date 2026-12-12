import 'package:council/src/services/inference/chat_prompt.dart';
import 'package:council/src/services/inference/citation_check.dart';
import 'package:flutter_test/flutter_test.dart';

/// The same cases as the Apple app's CitationCheckTests
/// (apple/CouncilCore/Tests/CouncilCoreTests/CitationCheckTests.swift).
void main() {
  group('CitationCheck.outOfRange', () {
    test('every marker in range: nothing to report', () {
      expect(CitationCheck.outOfRange('Grace precedes [1]. So [2, 3].', 3),
          isEmpty);
    });

    test('a number past the source count', () {
      expect(
          CitationCheck.outOfRange(
              'The Council of Orange affirmed it [7].', 6),
          [7]);
    });

    test('zero is never a source', () {
      expect(CitationCheck.outOfRange('As stated [0].', 6), [0]);
    });

    test('lists and ranges: each number on its own, sorted, once', () {
      expect(
          CitationCheck.outOfRange(
              'See [2, 9] and [1-8], [3–9] and [9][4].', 6),
          [8, 9]);
    });

    test('no sources: nothing to check against', () {
      expect(CitationCheck.outOfRange('Something [3].', 0), isEmpty);
    });

    test('not markers: escaped, images, links, definitions, letters', () {
      expect(
          CitationCheck.outOfRange(
              r'\[9] ![9] [9](https://x) [a9] [9a] [] [ ]', 2),
          isEmpty);
      expect(CitationCheck.outOfRange('[9]: https://x', 2), isEmpty);
    });

    test('code is left alone', () {
      expect(
          CitationCheck.outOfRange(
              'Inline `[9]` and ``a [8] b`` here [1].\n'
              '```\n[7]\n```\n'
              '~~~\n[6]\n~~~\n'
              'After [5].',
              2),
          [5]);
    });

    test('an unclosed fence hides the rest', () {
      expect(CitationCheck.outOfRange('[1]\n```\n[9]', 2), isEmpty);
    });

    test('years in brackets are not citations', () {
      expect(CitationCheck.outOfRange('The schism [1054] split them [1].', 2),
          isEmpty);
    });

    test('Windows line ends still end a fence', () {
      expect(
          CitationCheck.outOfRange('```\r\n[9]\r\n```\r\nAfter [5].', 2), [5]);
    });

    test('a marker at the end of a line, and one unclosed', () {
      expect(CitationCheck.outOfRange('Ends here [4]\nThen [5', 3), [4]);
    });
  });

  group('CitationCheck.notice', () {
    test('none', () {
      expect(CitationCheck.notice(const [], 6), isNull);
    });

    test('one', () {
      expect(
          CitationCheck.notice(const [7], 6),
          'This answer cites [7], but it was given only 6 sources. '
          'Treat the statement marked [7] as unsupported.');
    });

    test('two, over one source', () {
      expect(
          CitationCheck.notice(const [2, 3], 1),
          'This answer cites [2] and [3], but it was given only 1 source. '
          'Treat the statements marked [2] and [3] as unsupported.');
    });

    test('three', () {
      expect(
          CitationCheck.notice(const [7, 8, 9], 6),
          'This answer cites [7], [8] and [9], but it was given only 6 '
          'sources. Treat the statements marked [7], [8] and [9] as '
          'unsupported.');
    });
  });

  group('the prompt keeps the model to its sources', () {
    test('the system prompt no longer invites outside knowledge', () {
      expect(ChatPrompt.systemPrompt, isNot(contains('Church Fathers')));
      expect(ChatPrompt.systemPrompt, isNot(contains('dates and attributions')));
      expect(ChatPrompt.systemPrompt, contains('answer only from'));
    });

    test('the closing instruction names the range', () {
      expect(ChatPrompt.closingInstruction(1),
          startsWith('Answer only from source [1] above'));
      expect(ChatPrompt.closingInstruction(6),
          startsWith('Answer only from sources [1] to [6] above'));
    });
  });
}
