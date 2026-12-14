import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:council/src/services/inference/chat_prompt.dart';
import 'package:council/src/services/search/ask_quote_check.dart';
import 'package:council/src/services/search/quote_check.dart';

/// Ask's Exact / Close labels and "is this quote real?" (AskQuoteCheck).
///
/// The Apple app's AskQuoteCheckTests.swift has the same cases.
void main() {
  const line = 'our heart is restless until it repose in Thee';

  Map<String, dynamic> row(int id, int source, String content,
          {String? author, String? title, String? date}) =>
      {
        'id': id,
        'source_id': source,
        'content': content,
        'source_author': author,
        'source_title': title,
        'date_composed': date,
      };

  final spurgeon = row(
      1,
      1,
      'As the old saint said, our heart is restless until it repose in Thee, '
      'and so it is with every soul.',
      author: 'Charles Spurgeon',
      title: 'Sermons',
      date: '1880');
  final augustine = row(
      2,
      2,
      'Great art Thou, O Lord, and greatly to be praised. Thou hast made us '
      'for Thyself, and our heart is restless, until it repose in Thee.',
      author: 'Augustine of Hippo',
      title: 'The Confessions',
      date: 'c. 397');
  final luther = row(
      3, 3, 'The heart is never restless where the Word is heard.',
      author: 'Martin Luther', title: 'Table Talk', date: '1566');
  final topical = [
    for (var i = 10; i < 16; i++)
      row(i, i, 'Passage $i on rest and the restless soul.', date: '1700'),
  ];
  const known = ['Charles Spurgeon', 'Augustine of Hippo', 'Martin Luther'];

  group('lookupQuery', () {
    test('a quoted line is looked up as Search would look it up', () {
      expect(AskQuoteCheck.lookupQuery('Did Luther say "$line"?'), '"$line"');
      expect(AskQuoteCheck.lookupQuery('Who wrote “Here I stand”?'),
          '"Here I stand"');
    });

    test('nothing to look up without quote marks or with one word', () {
      expect(AskQuoteCheck.lookupQuery('What is grace?'), isNull);
      expect(AskQuoteCheck.lookupQuery('What does "grace" mean?'), isNull);
    });
  });

  group('plan', () {
    test('a quoted line retrieval missed leads the passages', () {
      const question = 'Did Luther really say "$line"?';
      final plan = AskQuoteCheck.plan(
        question: question,
        retrieved: topical,
        lookup: [spurgeon, augustine, luther],
        known: known,
      );
      // Augustine's, the earliest work that holds it, leads; there are still
      // six, the last of retrieval's dropped.
      expect(plan.retrieved.map((r) => r['id']), [2, 10, 11, 12, 13, 14]);
      expect(plan.matches, [
        QuoteMatchKind.exact,
        for (var i = 0; i < 5; i++) QuoteMatchKind.none,
      ]);
      final verdict = plan.verdict!;
      expect(verdict.kind, QuoteMatchKind.exact);
      expect(verdict.quote, line);
      expect(verdict.citation, 0);
      expect(verdict.words, '…our heart is restless, until it repose in Thee.');
      expect(verdict.alsoIn, 2);
      expect(verdict.namedAuthor, 'Martin Luther');
      expect(verdict.headline, 'Word for word');
      expect(verdict.verdict.attributionNote('Augustine of Hippo'),
          'Found in Augustine of Hippo, not Martin Luther.');
    });

    test('a passage retrieval already holds the line in stays where it is', () {
      final plan = AskQuoteCheck.plan(
        question: '"$line"',
        retrieved: [topical[0], augustine, topical[1]],
        lookup: [augustine, spurgeon],
      );
      expect(plan.retrieved.map((r) => r['id']), [10, 2, 11]);
      expect(plan.matches,
          [QuoteMatchKind.none, QuoteMatchKind.exact, QuoteMatchKind.none]);
      expect(plan.verdict!.citation, 1);
      expect(plan.verdict!.namedAuthor, isNull);
    });

    test('the pinned passage is the first citation', () {
      final plan = AskQuoteCheck.plan(
        question: 'Is "$line" Augustine?',
        retrieved: topical.sublist(0, 2),
        lookup: [augustine],
        pinned: (id: 99, content: 'Thou hast made us for Thyself.'),
        known: known,
      );
      expect(plan.retrieved.map((r) => r['id']), [2, 10, 11]);
      expect(plan.matches, [
        QuoteMatchKind.none,
        QuoteMatchKind.exact,
        QuoteMatchKind.none,
        QuoteMatchKind.none,
      ]);
      expect(plan.verdict!.citation, 1);
      // Named, and his: no note.
      expect(plan.verdict!.namedAuthor, 'Augustine of Hippo');
      expect(
          plan.verdict!.verdict.attributionNote('Augustine of Hippo'), isNull);
    });

    test('a quoted line found nowhere says so, and changes nothing', () {
      final plan = AskQuoteCheck.plan(
        question: 'Who said “Here I stand, I can do no other”?',
        retrieved: topical,
        lookup: [luther],
        within: 'Martin Luther',
      );
      expect(plan.retrieved, same(topical));
      final verdict = plan.verdict!;
      expect(verdict.kind, QuoteMatchKind.none);
      expect(verdict.citation, isNull);
      expect(verdict.words, isNull);
      expect(verdict.found, isFalse);
      expect(verdict.headline, 'Not in Martin Luther');
    });

    test('a question about a topic gets no verdict and no labels', () {
      final plan = AskQuoteCheck.plan(
        question: 'Why is the heart restless?',
        retrieved: [spurgeon, luther],
      );
      expect(plan.verdict, isNull);
      expect(plan.matches, [QuoteMatchKind.none, QuoteMatchKind.none]);
      expect(plan.retrieved.map((r) => r['id']), [1, 3]);
    });

    test('a pasted line retrieval found gets a verdict', () {
      final plan = AskQuoteCheck.plan(
        question: line,
        retrieved: [luther, spurgeon],
      );
      expect(plan.matches, [QuoteMatchKind.none, QuoteMatchKind.exact]);
      expect(plan.verdict!.kind, QuoteMatchKind.exact);
      expect(plan.verdict!.citation, 1);
      expect(plan.verdict!.words,
          '…our heart is restless until it repose in Thee…');
    });

    test('one word has nothing to check', () {
      final plan =
          AskQuoteCheck.plan(question: 'Grace?', retrieved: [spurgeon]);
      expect(plan.matches, isNull);
      expect(plan.verdict, isNull);
    });
  });

  group('excerpt', () {
    test('a short passage is given whole', () {
      final content = augustine['content'] as String;
      expect(AskQuoteCheck.excerpt(content, QuoteCheck.match(line, content)),
          content);
    });

    test('a long one from the sentence the line is in', () {
      final before = 'Lorem ipsum dolor sit amet. ' * 30; // 840 units
      final after = ' Consectetur adipiscing elit sed do.' * 60;
      final content = '${before}Thou hast made us for Thyself, and $line.'
          '$after';
      final match = QuoteCheck.match(line, content);
      final excerpt = AskQuoteCheck.excerpt(content, match);
      expect(excerpt, startsWith('…Thou hast made us for Thyself, and $line.'));
      expect(excerpt, endsWith('…'));
      expect(
          excerpt.length, lessThanOrEqualTo(AskQuoteCheck.excerptLength + 2));
      expect(excerpt.substring(excerpt.length - 2), isNot(startsWith(' ')));
    });

    test('no sentence start nearby: from the words themselves', () {
      final content = '${'word ' * 100}$line${' more' * 300}';
      final excerpt =
          AskQuoteCheck.excerpt(content, QuoteCheck.match(line, content));
      expect(excerpt, startsWith('…$line more'));
    });
  });

  group('stored with the citations', () {
    const verdict = AskQuoteVerdict(
      kind: QuoteMatchKind.near,
      quote: line,
      citation: 0,
      words: 'our heart is restless, until it repose in Thee',
      alsoIn: 1,
      namedAuthor: 'Martin Luther',
    );

    test('labels and the verdict, only when set', () {
      final citations = Citation.labelled(
        const [
          Citation(contentId: 2, source: 'The Confessions'),
          Citation(contentId: 10, source: 'Sermons'),
        ],
        [QuoteMatchKind.near, QuoteMatchKind.none],
        verdict,
      );
      expect(
        jsonEncode([for (final c in citations) c.toJson()]),
        '[{"contentId":2,"source":"The Confessions","author":null,'
        '"tradition":null,"sourceUrl":null,"match":"near","quoteCheck":'
        '{"kind":"near","quote":"$line","citation":0,"words":'
        '"our heart is restless, until it repose in Thee","alsoIn":1,'
        '"namedAuthor":"Martin Luther"}},{"contentId":10,"source":"Sermons",'
        '"author":null,"tradition":null,"sourceUrl":null}]',
      );
    });

    test('read back', () {
      final json = jsonDecode(jsonEncode(Citation.labelled(
              const [Citation(contentId: 2, source: 'The Confessions')],
              [QuoteMatchKind.near],
              verdict)
          .single
          .toJson())) as Map<String, dynamic>;
      final back = Citation.fromJson(json);
      expect(back.match, QuoteMatchKind.near);
      expect(back.quoteCheck!.kind, QuoteMatchKind.near);
      expect(back.quoteCheck!.words, verdict.words);
      expect(back.quoteCheck!.namedAuthor, 'Martin Luther');
      expect(back.quoteCheck!.within, isNull);
    });

    test('older citations, and ones this build cannot read, have neither', () {
      final old = Citation.fromJson(
          {'contentId': 2, 'source': 'The Confessions', 'author': null});
      expect(old.match, isNull);
      expect(old.quoteCheck, isNull);
      final odd = Citation.fromJson({
        'contentId': 2,
        'source': 'The Confessions',
        'match': 'loose',
        'quoteCheck': {'kind': 'exact'},
      });
      expect(odd.match, isNull);
      expect(odd.quoteCheck, isNull);
    });
  });
}
