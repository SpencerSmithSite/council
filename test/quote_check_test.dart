import 'package:council/src/services/search/quote_check.dart';
import 'package:flutter_test/flutter_test.dart';

/// The same cases as the Apple app's QuoteCheckTests
/// (apple/CouncilCore/Tests/CouncilCoreTests/QuoteCheckTests.swift).
void main() {
  const athanasius = 'For He was made man that we might be made God; and He '
      'manifested Himself by a body that we might receive the idea of the '
      'unseen Father.';
  const augustine = 'Great art Thou, O Lord, and greatly to be praised; great '
      'is Thy power, and Thy wisdom infinite. Thou hast made us for Thyself, '
      'and our heart is restless, until it repose in Thee.';

  String marked(String content, QuoteMatch m) =>
      content.substring(m.start, m.end);

  group('QuoteCheck.match', () {
    test('word for word, whatever the case and punctuation', () {
      final m =
          QuoteCheck.match('made man, that we might be made God', athanasius);
      expect(m.kind, QuoteMatchKind.exact);
      expect(marked(athanasius, m), 'made man that we might be made God');
    });

    test('accents and curly apostrophes are ignored', () {
      expect(QuoteCheck.match('Nicée', 'the council of Nicee met').kind,
          QuoteMatchKind.exact);
      expect(QuoteCheck.match('God’s grace', "it is God's grace alone").kind,
          QuoteMatchKind.exact);
    });

    test('a word different is near', () {
      final m = QuoteCheck.match(
          'You have made us for yourself, and our heart is restless until it '
          'rests in you',
          augustine);
      // Modern wording of the Confessions: more than one word in six is
      // different, but most of it is there in order.
      expect(m.kind, QuoteMatchKind.partial);
      final near = QuoteCheck.match(
          'Thou hast made us for Thyself, and our heart is restless, until it '
          'rest in Thee',
          augustine);
      expect(near.kind, QuoteMatchKind.near);
      expect(marked(augustine, near),
          'Thou hast made us for Thyself, and our heart is restless, until it repose in Thee');
    });

    test('a word left out is near', () {
      expect(
          QuoteCheck.match(
                  'Great art Thou O Lord and greatly be praised', augustine)
              .kind,
          QuoteMatchKind.near);
    });

    test('an old spelling is near, never exact', () {
      expect(
          QuoteCheck.match('the kingdom of heauen is at hand',
                  'Repent ye: for the kingdom of heaven is at hand.')
              .kind,
          QuoteMatchKind.near);
      expect(
          QuoteCheck.match('our Saviour Jesus', 'unto our Savior Jesus Christ')
              .kind,
          QuoteMatchKind.near);
    });

    test('short words are not spellings of each other', () {
      // "made God" against "make God": "made" and "make" are four letters,
      // one apart, so they count; "be" and "he" do not.
      expect(QuoteCheck.match('might be made', 'might he made').kind,
          QuoteMatchKind.none);
    });

    test('half or more in order is partial', () {
      final m = QuoteCheck.match(
          'Thou hast made us for Thyself and our heart is never at peace',
          augustine);
      expect(m.kind, QuoteMatchKind.partial);
      expect(marked(augustine, m),
          'Thou hast made us for Thyself, and our heart is');
      // Under half: a run of six words in fifteen is not enough.
      expect(
          QuoteCheck.match(
                  'Thou hast made us for Thyself and we shall never find '
                  'peace anywhere else at all',
                  augustine)
              .kind,
          QuoteMatchKind.none);
    });

    test('the words scattered about are not a match', () {
      expect(
          QuoteCheck.match('God made man',
                  'Man is mortal. In the beginning God made all.')
              .kind,
          QuoteMatchKind.none);
      expect(
          QuoteCheck.match(
                  'Preach the gospel at all times and if necessary use words',
                  augustine)
              .kind,
          QuoteMatchKind.none);
    });

    test('short quotations are exact or near only', () {
      expect(QuoteCheck.match('lamb of God', 'the lamb of Christ').kind,
          QuoteMatchKind.none);
      expect(QuoteCheck.match('grace alone', 'grace is alone').kind,
          QuoteMatchKind.none);
      expect(QuoteCheck.match('grace alone', 'by grace alone we').kind,
          QuoteMatchKind.exact);
    });

    test('matching only the checked prefix is partial', () {
      final prefix = List.filled(QuoteCheck.maxWords, 'word').join(' ');
      expect(QuoteCheck.match(prefix, prefix).kind, QuoteMatchKind.exact);
      expect(QuoteCheck.match('$prefix missing ending', prefix).kind,
          QuoteMatchKind.partial);
    });

    test('a four-word quotation can be near with one word missing', () {
      expect(QuoteCheck.match('thy kingdom come today', 'thy kingdom come').kind,
          QuoteMatchKind.near);
    });

    test('nothing to match', () {
      expect(QuoteCheck.match('', athanasius), QuoteMatch.nothing);
      expect(QuoteCheck.match('made man', ''), QuoteMatch.nothing);
    });
  });

  group('QuoteCheck.quotations', () {
    test('quoted parts, straight or curly', () {
      expect(QuoteCheck.quotations('“the bread of life” Augustine'),
          ['the bread of life']);
      expect(QuoteCheck.quotations('"faith alone" or "grace alone"'),
          ['faith alone', 'grace alone']);
    });

    test('the whole query when nothing is quoted', () {
      expect(QuoteCheck.quotations('the bread of life'), ['the bread of life']);
      expect(QuoteCheck.quotations('grace'), isEmpty);
      expect(QuoteCheck.quotations('"grace" Luther'), isEmpty);
    });

    test('isQuoted and attribution', () {
      expect(QuoteCheck.isQuoted('"faith alone" Luther'), isTrue);
      expect(QuoteCheck.isQuoted('faith alone'), isFalse);
      expect(QuoteCheck.isQuoted('say "hi'), isFalse);
      expect(QuoteCheck.attribution('“faith alone” — Luther'), '— Luther');
      expect(QuoteCheck.attribution('faith alone Luther'), '');
    });

    test('offersVerdict', () {
      expect(QuoteCheck.offersVerdict('"faith alone"', QuoteMatchKind.none),
          isTrue);
      expect(
          QuoteCheck.offersVerdict(
              'Be still and know that I am God', QuoteMatchKind.exact),
          isTrue);
      expect(
          QuoteCheck.offersVerdict(
              'what does Calvin say about grace', QuoteMatchKind.none),
          isFalse);
      expect(
          QuoteCheck.offersVerdict(
              'what does Calvin say about grace', QuoteMatchKind.partial),
          isFalse);
      expect(QuoteCheck.offersVerdict('lamb of God', QuoteMatchKind.exact),
          isFalse);
    });
  });

  group('QuoteCheck.namedAuthor', () {
    const authors = [
      'John Calvin',
      'Martin Luther',
      'Augustine of Hippo',
      'Jonathan Edwards',
      'John Owen',
      'Gregory of Nyssa',
      'Gregory of Nazianzus',
    ];

    test('a surname names its author', () {
      expect(QuoteCheck.namedAuthor('— Luther', authors), 'Martin Luther');
      expect(QuoteCheck.namedAuthor('St. Augustine', authors),
          'Augustine of Hippo');
      expect(QuoteCheck.namedAuthor('calvin said it', authors), 'John Calvin');
    });

    test('a shared first name names no one', () {
      expect(QuoteCheck.namedAuthor('John', authors), isNull);
      expect(QuoteCheck.namedAuthor('Gregory', authors), isNull);
      expect(QuoteCheck.namedAuthor('', authors), isNull);
      expect(QuoteCheck.namedAuthor('Francis of Assisi', authors), isNull);
    });

    test('sameAuthor', () {
      expect(QuoteCheck.sameAuthor('Calvin', 'John Calvin'), isTrue);
      expect(QuoteCheck.sameAuthor('Martin Luther', 'John Calvin'), isFalse);
    });
  });

  group('QuoteCheck.judge', () {
    test('the best match wins, then the earliest work', () {
      final verdict = QuoteCheck.judge(
        '"our heart is restless until it repose in Thee" — Luther',
        [
          'Nothing about it here.',
          'As Augustine said, our heart is restless, until it repose in Thee.',
          augustine,
          'our heart is restless until it rests in Thee',
        ],
        years: ['1850', '1880', 'c. 397', '1900'],
        works: [1, 2, 3, 4],
        known: const ['Martin Luther', 'Augustine of Hippo'],
      );
      expect(verdict.kind, QuoteMatchKind.exact);
      expect(verdict.index, 2);
      expect(verdict.alsoIn, 2);
      expect(verdict.namedAuthor, 'Martin Luther');
      expect(verdict.quote, 'our heart is restless until it repose in Thee');
    });

    test('found nowhere', () {
      final verdict = QuoteCheck.judge(
          '"Preach the gospel at all times; if necessary, use words"',
          [augustine, athanasius]);
      expect(verdict.kind, QuoteMatchKind.none);
      expect(verdict.index, isNull);
      expect(verdict.alsoIn, 0);
    });

    test('what it says', () {
      const found = QuoteVerdict(
          kind: QuoteMatchKind.exact,
          quote: 'x y',
          alsoIn: 3,
          namedAuthor: 'Martin Luther');
      expect(found.headline(), 'Word for word');
      expect(found.attributionNote('John Calvin'),
          'Found in John Calvin, not Martin Luther.');
      expect(found.attributionNote('Luther'), isNull);
      expect(found.attributionNote(null), 'Not found under Martin Luther.');
      expect(found.alsoNote, 'Also in 2 other works.');
      const partial = QuoteVerdict(
          kind: QuoteMatchKind.partial,
          quote: 'x y',
          alsoIn: 2,
          namedAuthor: 'Martin Luther');
      expect(partial.headline(), 'Only in part');
      expect(partial.attributionNote('John Calvin'),
          'Closest found in John Calvin, not Martin Luther.');
      expect(partial.attributionNote('Luther'), isNull);
      expect(partial.attributionNote(null), isNull);
      expect(partial.alsoNote, 'Also in 1 other work.');
      const none = QuoteVerdict(kind: QuoteMatchKind.none, quote: 'x y');
      expect(none.headline(), 'No match found');
      expect(none.headline(within: 'John Owen'), 'No match found');
      expect(none.explanation(within: 'John Owen'),
          'The search did not find these words in John Owen.');
      expect(none.alsoNote, isNull);
      expect(none.attributionNote('John Calvin'), isNull);
    });

    test('matchAny says which quotation matched', () {
      final m = QuoteCheck.matchAny(
          ['faith alone', 'the Word was God'], 'and the Word was God.');
      expect(m.kind, QuoteMatchKind.exact);
      expect(m.quote, 1);
    });

    test('years', () {
      expect(QuoteCheck.yearOf('c. 397'), 397);
      expect(QuoteCheck.yearOf('1536–1559'), 1536);
      expect(QuoteCheck.yearOf('4th century'), 350);
      expect(QuoteCheck.yearOf('150 BC'), -150);
      expect(QuoteCheck.yearOf('unknown') > 3000, isTrue);
      expect(QuoteCheck.yearOf(null) > 3000, isTrue);
    });
  });

  group('sourceWords', () {
    const augustine = 'Great art Thou, O Lord, and greatly to be praised. '
        'Thou hast made us for Thyself, and our heart is restless, until it '
        'repose in Thee.';
    const athanasius = 'He was made man that we might be made God.';

    String shown(String quote, String content) =>
        QuoteCheck.sourceWords(content, QuoteCheck.match(quote, content));

    test('word for word: the words, with their full stop', () {
      expect(shown('our heart is restless until it repose in Thee', augustine),
          '…our heart is restless, until it repose in Thee.');
      expect(shown('made man that we might be made God', athanasius),
          '…made man that we might be made God.');
    });

    test('a close match reaches to the ends of its sentence', () {
      expect(shown('he was made man so that we might be made God', athanasius),
          'He was made man that we might be made God.');
      // Another translation of the line: the source's last word is shown.
      const translated = 'Thou hast made us for Thyself, and our hearts are '
          'restless until they rest in You.';
      final m = QuoteCheck.match(
          'our heart is restless until it rests in thee', translated);
      expect(m.kind, QuoteMatchKind.partial);
      expect(QuoteCheck.sourceWords(translated, m),
          '…our hearts are restless until they rest in You.');
    });

    test('but not more than six words, and says where it stops short', () {
      const long = 'One two three four five six seven eight nine our heart '
          'is restless until it rests in thee and ten eleven twelve thirteen '
          'fourteen fifteen sixteen';
      final m =
          QuoteCheck.match('our heart is restless until it rest in thee', long);
      expect(m.kind, QuoteMatchKind.near);
      expect(QuoteCheck.sourceWords(long, m),
          '…our heart is restless until it rests in thee…');
    });

    test('nothing for no match', () {
      expect(QuoteCheck.sourceWords(athanasius, QuoteMatch.nothing), '');
    });
  });
}
