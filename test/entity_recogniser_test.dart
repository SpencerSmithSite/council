import 'package:flutter_test/flutter_test.dart';
import 'package:council/src/services/search/entity_recogniser.dart';

/// Fixtures mirroring the shape of the real corpus: an author with many works,
/// multi-word confession titles, and titles whose words are also ordinary
/// theological vocabulary.
EntityRecogniser _recogniser() => EntityRecogniser.build(
      sources: [
        for (var i = 1; i <= 6; i++)
          {'id': i, 'title': 'On the Trinity, Book $i', 'author': 'Augustine of Hippo'},
        {'id': 10, 'title': 'Council of Trent', 'author': null},
        {'id': 11, 'title': 'The Heidelberg Catechism', 'author': null},
        {'id': 12, 'title': 'The Belgic Confession', 'author': null},
        {'id': 13, 'title': 'Homilies on Matthew', 'author': 'John Chrysostom'},
        {'id': 14, 'title': 'Homilies on Acts', 'author': 'John Chrysostom'},
        // A second John, so "John" alone genuinely disambiguates nothing —
        // the real corpus has Chrysostom, Damascus and Cassian.
        {'id': 15, 'title': 'Exposition of the Orthodox Faith', 'author': 'John of Damascus'},
        // Titles built from ordinary vocabulary — the false-positive traps.
        {'id': 20, 'title': 'Who is the Rich Man That Shall Be Saved?', 'author': null},
        {'id': 21, 'title': 'Apocalypse of the Virgin', 'author': null},
        {'id': 22, 'title': 'Twelve Topics on the Faith', 'author': null},
      ],
      traditions: [
        {'id': 1, 'name': 'Catholic'},
        {'id': 2, 'name': 'Lutheran'},
        {'id': 3, 'name': 'Reformed'},
        {'id': 4, 'name': 'Early Church'},
      ],
    );

void main() {
  late EntityRecogniser recogniser;

  setUp(() => recogniser = _recogniser());

  group('traditions', () {
    test('recognises a tradition named adjectivally', () {
      // Questions say "what do Lutherans believe", not "the Lutheran tradition".
      final result = recogniser.recognise(
        'What are the differences between Catholic and Lutheran beliefs?',
      );
      expect(result.traditionIds, {1, 2});
    });

    test('matches metadata, not body vocabulary', () {
      // "Catholic" in a question means the modern communion; matching the
      // tradition row cannot be confused by Augustine's use of the word for
      // the universal church.
      expect(recogniser.recognise('Catholic teaching').traditionIds, {1});
    });

    test('a shared word goes to the shortest name, whatever the row order', () {
      // SQLite once returned these alphabetically, and the last row to claim
      // a word kept it: "catholic" meant Polish National Catholic.
      const rows = [
        {'id': 2, 'name': 'Catholic'},
        {'id': 3, 'name': 'Eastern Orthodox'},
        {'id': 4, 'name': 'Oriental Orthodox'},
        {'id': 18, 'name': 'Eastern Catholic'},
        {'id': 28, 'name': 'Polish National Catholic'},
      ];
      for (final traditions in [rows, rows.reversed.toList()]) {
        final r = EntityRecogniser.build(sources: const [], traditions: traditions);
        expect(r.recognise('Catholic teaching').traditionIds, {2});
        expect(r.recognise('Roman Catholics').traditionIds, {2});
        expect(r.recognise('Eastern icons').traditionIds, {3});
        expect(r.recognise('Orthodox icons').traditionIds, {3});
        // A name given in full is that tradition, not its words separately.
        expect(r.recognise('Oriental Orthodox').traditionIds, {4});
        expect(r.recognise('Eastern Catholic rites').traditionIds, {18});
        expect(r.recognise('Polish National Catholic').traditionIds, {28});
      }
    });
  });

  group('authors', () {
    test('scopes to everything an author wrote', () {
      final result = recogniser.recognise('What did Augustine say about grace?');
      expect(result.sourceIds, {1, 2, 3, 4, 5, 6});
      expect(result.labels, contains('Augustine of Hippo'));
    });

    test('resolves an author by a distinctive surname alone', () {
      final result = recogniser.recognise('What does Chrysostom say about wealth?');
      expect(result.sourceIds, {13, 14});
    });

    test('ignores a forename shared between authors', () {
      // "John" alone identifies nobody, and must not scope.
      expect(recogniser.recognise('what did John teach').isEmpty, isTrue);
    });
  });

  group('works', () {
    test('recognises a work named in full', () {
      final result = recogniser.recognise('What topics were covered at the Council of Trent?');
      expect(result.sourceIds, contains(10));
    });

    test('recognises a long title from a distinctive token plus one more', () {
      // Renaming "Council of Trent" to its full form broke scoping: two of
      // four title tokens fell under the fraction threshold. "Trent" is
      // distinctive, so two tokens including it is enough.
      final long = EntityRecogniser.build(
        sources: [
          {'id': 30, 'title': 'The Canons and Decrees of the Council of Trent',
           'author': null},
          {'id': 31, 'title': 'Twelve Topics on the Faith', 'author': null},
        ],
        traditions: const [],
      );

      expect(
        long.recognise('What did the Council of Trent decree about justification?')
            .sourceIds,
        contains(30),
      );
      // Still must not fire on one ordinary token.
      expect(long.recognise('What topics matter most?').sourceIds, isEmpty);
    });

    test('recognises a multi-word confession title', () {
      expect(
        recogniser.recognise('the Heidelberg Catechism on the sacraments').sourceIds,
        contains(11),
      );
      expect(
        recogniser.recognise('what does the Belgic Confession say').sourceIds,
        contains(12),
      );
    });
  });

  group('false positives', () {
    // These are the cases that made a rare-token rule untenable: each word is
    // rare among titles while being ordinary theological vocabulary.
    test('a topical question does not scope to a similarly-worded title', () {
      expect(recogniser.recognise('How is a person saved?').isEmpty, isTrue);
      expect(recogniser.recognise('What topics matter most?').isEmpty, isTrue);
    });

    test('a question about the Virgin Mary is not a question about one work', () {
      final result = recogniser.recognise('What did Aquinas say about the Virgin Mary?');
      expect(result.sourceIds, isNot(contains(21)));
    });

    test('naming many works means naming a topic, not a work', () {
      // "Trinity" appears in six titles; the question is about the doctrine.
      final result = recogniser.recognise('Explain the doctrine of the Trinity');
      expect(result.sourceIds, isEmpty);
    });

    test('an ordinary question scopes to nothing', () {
      expect(recogniser.recognise('Is the Son equal to the Father?').isEmpty, isTrue);
      expect(recogniser.recognise('').isEmpty, isTrue);
    });
  });

  group('Bibles', () {
    const kjv = {
      'id': 970,
      'title': 'The Holy Bible: King James Version',
      'author': 'Anonymous',
    };
    const web = {
      'id': 1100,
      'title': 'The Holy Bible: World English Bible',
      'author': 'World English Bible',
    };
    const asv = {
      'id': 1101,
      'title': 'The Holy Bible: American Standard Version',
      'author': 'American Standard Version',
    };
    const berean = {
      'id': 1800,
      'title': 'The Holy Bible: Berean Standard Bible',
      'author': 'Berean Standard Bible',
    };
    const young = {
      'id': 1801,
      'title': "The Holy Bible: Young's Literal Translation",
      'author': 'Robert Young',
    };
    const darby = {
      'id': 1802,
      'title': 'The Holy Bible: Darby Translation',
      'author': 'John Nelson Darby',
    };
    const webster = {
      'id': 1803,
      'title': "The Holy Bible: Webster's Revision",
      'author': 'Noah Webster',
    };
    const geneva = {
      'id': 1804,
      'title': 'The Holy Bible: Geneva Bible (1599)',
      'author': 'Geneva Bible',
    };
    const douay = {
      'id': 1102,
      'title': 'The Holy Bible: Douay-Rheims (Challoner Revision)',
      'author': 'Richard Challoner',
    };
    const all = [kjv, web, asv, douay, berean, young, darby, webster, geneva];
    EntityRecogniser of(List<Map<String, Object?>> sources) =>
        EntityRecogniser.build(sources: sources, traditions: const []);

    test('an ordinary question names none, with one installed or all', () {
      final libraries = [
        for (final bible in all) of([kjv, bible]),
        of(all),
      ];
      for (final question in [
        'Why did Noah build the ark?',
        'What did God promise Noah?',
        'Where in the Bible is Noah?',
        'What should young people do?',
        'What does the Bible say to young people?',
        'Should we read the Bible as literal?',
        'What does the Bible teach about grace?',
        'What did Calvin do in Geneva?',
        'Did Robert write to John?',
        'Who was James, and which king killed him?',
        'Is the English Bible a good translation?',
        'What is the standard for an elder?',
      ]) {
        for (final library in libraries) {
          expect(library.recognise(question).isEmpty, isTrue, reason: question);
        }
      }
    });

    test('its name or its translator names it', () {
      final library = of(all);
      const named = {
        'What does the King James Bible say about grace?': 970,
        'faith in the World English Bible': 1100,
        'the American Standard Version on hope': 1101,
        'Tobit in the Douay-Rheims': 1102,
        'What does the Berean Bible say about grace?': 1800,
        "Romans 3 in Young's Literal Translation": 1801,
        'Romans 3 in Young’s translation': 1801,
        'How did Robert Young put John 1?': 1801,
        'What did Darby say about the church?': 1802,
        "love in Darby's Bible": 1802,
        'the John Nelson Darby translation': 1802,
        'What did Noah Webster change?': 1803,
        'What did Webster change?': 1803,
        "Webster's Revision on marriage": 1803,
        'What does the Geneva Bible say about bishops?': 1804,
      };
      for (final MapEntry(key: question, value: id) in named.entries) {
        expect(library.recognise(question).sourceIds, {id}, reason: question);
      }
    });

    test('the words that named it are not searched for', () {
      final library = of(all);
      expect(library.recognise('What did Noah Webster say of the ark?').nameWords,
          {'noah', 'webster'});
      expect(library.recognise('the ark in Webster').nameWords, {'webster'});
      expect(
          library.recognise('grace in the King James Bible').nameWords, isEmpty);
    });

    test('a translator with other works is still their author', () {
      final library = of([
        ...all,
        {'id': 5, 'title': 'Synopsis', 'author': 'John Nelson Darby'},
        {'id': 6, 'title': 'Sermons', 'author': 'Daniel Webster'},
      ]);
      expect(library.recognise('What did Darby say?').sourceIds, {5, 1802});
      // Two Websters now, so the surname alone is the other one's.
      expect(library.recognise('What did Webster say?').sourceIds, {6});
    });
  });

  test('reports what it understood, for showing the user', () {
    // Silently narrowing a search is worse than saying what was narrowed to.
    final result = recogniser.recognise('What did Augustine say about the Trinity?');
    expect(result.labels, isNotEmpty);
    expect(result.isNotEmpty, isTrue);
  });
}
