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

  group('beside a named author', () {
    /// Titles and names from the published collections that a question about
    /// something else also spells.
    final shelf = EntityRecogniser.build(
      sources: [
        {'id': 1, 'title': 'The Bondage of the Will', 'author': 'Martin Luther'},
        {'id': 2, 'title': 'The Small Catechism', 'author': 'Martin Luther'},
        {'id': 3, 'title': 'Merits and Remission of Sin, and Infant Baptism',
         'author': 'Augustine of Hippo'},
        {'id': 4, 'title': 'Confessions', 'author': 'Augustine of Hippo'},
        {'id': 5, 'title': 'Concerning Free Will', 'author': 'Methodius'},
        {'id': 6, 'title': 'Summa Theologica', 'author': 'Thomas Aquinas'},
        {'id': 7, 'title': 'The Westminster Confession of Faith',
         'author': 'Westminster Assembly'},
        {'id': 8, 'title': 'A Serious Call', 'author': 'William Law'},
        {'id': 9, 'title': 'History of Armenia', 'author': 'Moses of Chorene'},
        {'id': 10, 'title': 'The Holy Bible', 'author': null},
        {'id': 11, 'title': 'The Imitation of Christ',
         'author': 'Thomas à Kempis'},
        {'id': 12, 'title': 'Brief Statement of the Doctrinal Position',
         'author': 'Evangelical Lutheran Synod of Missouri, Ohio, and Other States'},
        // Names that are words in Scripture first.
        {'id': 13, 'title': 'The Christian\'s Secret of a Happy Life',
         'author': 'Hannah Whitall Smith'},
        {'id': 14, 'title': 'The Holy Bible: Webster\'s Revision',
         'author': 'Noah Webster'},
        {'id': 15, 'title': 'The Holy Bible: Literal Translation',
         'author': 'Robert Young'},
        {'id': 16, 'title': 'Institutes of the Christian Religion',
         'author': 'John Calvin'},
        {'id': 17, 'title': 'Systematic Theology',
         'author': 'Augustus Hopkins Strong'},
        {'id': 18, 'title': 'The Canons and Decrees of the Council of Trent',
         'author': null},
      ],
      traditions: [
        {'id': 1, 'name': 'Catholic'},
        {'id': 2, 'name': 'Lutheran'},
        {'id': 3, 'name': 'Reformed'},
        {'id': 13, 'name': 'Scripture'},
        {'id': 17, 'name': 'Eastern Catholic'},
      ],
    );
    const luther = {1, 2};

    void only(String question, Set<int> sources) {
      final found = shelf.recognise(question);
      expect(found.sourceIds, sources, reason: question);
      expect(found.traditionIds, isEmpty, reason: question);
      expect(found.authorSourceIds, sources, reason: question);
    }

    test('the subject brings in nobody else', () {
      only('What does Luther say about infant baptism?', luther);
      only('What did Aquinas say about the free will of man?', {6});
      // Most of a title, a tradition and another author's surname.
      only('What does Luther say about the law?', luther);
      only('what does luther say about the law of moses', luther);
      only('What did Luther teach about Scripture?', luther);
      only('What did Luther think of the Catholic mass?', luther);
      only('What did Luther write on Eastern Catholic rites?', luther);
      only('Did Luther believe in free will?', luther);
      only('What does Luther say about sin and infant baptism?', luther);
      only('What does Luther say about the difference between free will and grace?',
          luther);
    });

    test('and stays among the words searched for', () {
      final found = shelf.recognise('What does Luther say about the law?');
      expect(found.nameWords, contains('luther'));
      expect(found.nameWords, isNot(contains('law')));
    });

    test('a possessive names them too', () {
      only("What is Luther's view of free will?", luther);
      only("What was Aquinas' view of infant baptism?", {6});
    });

    test('a second author is a second voice', () {
      expect(
          shelf.recognise('How do Luther and Augustine differ on free will?')
              .sourceIds,
          {1, 2, 3, 4});
      expect(
          shelf.recognise('Compare Aquinas with Augustine on infant baptism')
              .authors,
          unorderedEquals(['Thomas Aquinas', 'Augustine of Hippo']));
    });

    test('so is a work or a tradition set beside them', () {
      for (final question in [
        'What do Luther and the Westminster Confession say about free will?',
        'What do the Westminster Confession and Martin Luther say on free will?',
        'How does Luther differ from the Westminster Confession on infant baptism?',
        'How does Luther on infant baptism differ from the Westminster '
            'Confession?',
        'Luther versus the Westminster Confession on free will',
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, {1, 2, 7}, reason: question);
        // The comparison widens the scope, not whose question it is.
        expect(found.authorSourceIds, luther, reason: question);
      }
      for (final question in [
        'How do Luther and Catholics differ on infant baptism?',
        'Did Luther agree with the Catholic church about free will?',
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, luther, reason: question);
        expect(found.traditionIds, {1}, reason: question);
      }
    });

    test('a name in what an author is asked about is a word to search for', () {
      for (final (question, author, subject) in [
        ('What did Aquinas say about Hannah?', {6}, 'hannah'),
        ('What did Luther teach about Noah?', luther, 'noah'),
        ('What did Calvin say about the rich young ruler?', {16}, 'young'),
        ('On Noah, what did Luther say?', luther, 'noah'),
        ('How would Calvin answer the young?', {16}, 'young'),
        ("What was Luther's teaching on Hannah and Noah?", luther, 'hannah'),
        // Given in full, a name is still what they are asked about.
        ('What did Luther say about Noah Webster?', luther, 'webster'),
        ('What did Aquinas say about Augustine?', {6}, 'augustine'),
        ("What did Luther think of Augustine's view of grace?", luther,
            "augustine's"),
        ('Luther on Augustine', luther, 'augustine'),
        ('Was Augustine condemned by Luther?', luther, 'augustine'),
        // Nor does being one of several things.
        ("What does Luther say about grace and Augustine's view of free will?",
            luther, "augustine's"),
        ('What does Luther say about grace and Augustine’s view of free will?',
            luther, 'augustine'),
        ("What is Luther's view of Aquinas and Augustine?", luther, 'augustine'),
        ('Luther on Aquinas and Augustine', luther, 'augustine'),
      ]) {
        only(question, author);
        expect(shelf.recognise(question).nameWords, isNot(contains(subject)),
            reason: question);
      }
    });

    test('a name given in full is a second voice where it is set beside one',
        () {
      for (final (question, authors) in [
        ('How do Luther and Hannah Whitall Smith differ on holiness?',
            {1, 2, 13}),
        ('Did Luther agree with William Law about Hannah?', {1, 2, 8}),
        ('What do Aquinas, Luther and Calvin say about Noah?', {1, 2, 6, 16}),
        ("How does Luther's view of grace differ from Augustine's?",
            {1, 2, 3, 4}),
        ("Luther's view of grace compared with Augustine's", {1, 2, 3, 4}),
        ('What do Luther and Calvin teach on grace?', {1, 2, 16}),
        ('What are the views of Luther and Calvin on grace?', {1, 2, 16}),
        ('What did Luther teach about grace and what did Calvin teach?',
            {1, 2, 16}),
        ('Unlike Calvin, did Luther think grace could be lost?', {1, 2, 16}),
        ('Compare Luther on grace with Augustine', {1, 2, 3, 4}),
        ('Is Luther closer to Augustine or to Calvin on predestination?',
            {1, 2, 3, 4, 16}),
        // As a phone types it.
        ('Luther’s and Augustine’s views of grace', {1, 2, 3, 4}),
      ]) {
        only(question, authors);
      }
    });

    test('a Bible beside them counts where it is joined or compared', () {
      for (final question in [
        'What did Luther say about the Webster Bible?',
        "What did Luther think of Young's Literal Translation?",
        'What did Luther say about Webster compared with Robert Young?',
      ]) {
        only(question, luther);
      }
      for (final (question, bible) in [
        ('Compare Luther with Robert Young on translation', 15),
        ('Did Luther agree with Noah Webster about Hannah?', 14),
        ('How do Luther and the Webster Bible put John 1?', 14),
        ('How does the Webster Bible differ from Luther on faith?', 14),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, {...luther, bible}, reason: question);
        // The answer is still Luther's to give.
        expect(found.authorSourceIds, luther, reason: question);
      }
      // Asked about him, a Bible is the one that answers.
      final webster = shelf.recognise('What does the Webster Bible say about Luther?');
      expect(webster.sourceIds, {14});
      expect(webster.authors, isEmpty);
    });

    test('comparing ideas is not comparing authors', () {
      for (final question in [
        'What did Luther teach about grace versus free will?',
        'How does Luther compare baptism with infant baptism?',
        'How does Luther compare infant baptism with circumcision?',
        'Did Luther agree with infant baptism?',
        'What does Luther say about grace compared with free will?',
        'Luther and free will',
        'Compare Luther on grace with free will',
        'What does Luther say about grace and free will?',
        'Did Luther think works matter more than infant baptism?',
        // Whatever else it names, one side of it is a topic.
        'What did Luther say about justification by faith versus Catholic teaching?',
        'What did Luther say about the gospel versus the Catholic tradition?',
        'What did Luther say about how grace differs from Catholic teaching?',
        'Luther on grace versus the Catholic church',
        'What did Luther teach about grace versus the Westminster Confession?',
        'What does Luther say about grace compared with Augustine?',
        // Somebody else's comparison.
        'What did Luther say about Augustine compared with Calvin?',
        'What did Luther say about the difference between Augustine and Calvin?',
      ]) {
        only(question, luther);
      }
      for (final question in [
        'Compare Luther with the Westminster Confession',
        'Compare the Westminster Confession with Luther',
        'How does the Westminster Confession differ from Luther on grace?',
        "How does Luther's teaching on grace differ from the Westminster Confession?",
        "Luther's teaching on grace versus the Westminster Confession's teaching",
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, {1, 2, 7}, reason: question);
        expect(found.authorSourceIds, luther, reason: question);
      }
      // A work whose title is no kind of work, set directly beside them.
      expect(
          shelf.recognise('How does Luther compare with the Imitation of Christ '
              'on grace?').sourceIds,
          luther,
          reason: 'one word of a title names no work');
      expect(
          shelf.recognise('Compare Luther with the Canons and Decrees of the '
              'Council of Trent').sourceIds,
          {1, 2, 18});
    });

    test('both sides of a comparison answer, whatever it is about', () {
      // Every shape is tried with every topic, because who is asked mustn't
      // turn on who or what they are asked about.
      const shapes = [
        'Compare {A} and {B} on {T}',
        'Compare {A} with {B} on {T}',
        'Compare {A} on {T} with {B} on {T}',
        'Compare {A} on {T} and {B} on {T}',
        'Compare what {A} says about {T} with what {B} says about it',
        'Compare what {A} taught about {T} and what {B} taught about it',
        'Compare how {A} and {B} read {T}',
        'Compare how {A} reads {T} with how {B} reads it',
        "Compare {A}'s view of {T} with {B}'s",
        "Compare {A}'s and {B}’s views of {T}",
        "Compare {A}'s teaching on {T} with {B}'s teaching on it",
        "Compare {A}'s use of {T} with {B}’s",
        'What is the difference between {A} and {B} on {T}?',
        'How do {A} and {B} compare on {T}?',
        'How do {A} and {B} differ on {T}?',
        'How does {A} compare with {B} on {T}?',
        "How does {A}'s view of {T} differ from {B}'s?",
        'How does {A}’s view of {T} compare with {B}’s?',
        'Do {A} and {B} agree about {T}?',
        'Does {A} agree with {B} on {T}?',
        'What do {A} and {B} say about {T}?',
        'What did {A} teach about {T}, and what did {B} teach?',
        'On {T}, compare {A} and {B}',
        'On {T}, how do {A} and {B} compare?',
        'With regard to {T}, compare {A} and {B}',
        '{A} and {B} on {T}',
        '{A} versus {B} on {T}',
      ];
      const topics = [
        'Augustine',
        'Augustine and Aquinas',
        "Augustine's view of grace",
        "grace and Augustine's view of free will",
        'Augustine’s dispute with Aquinas',
        "Augustine's letters to Aquinas",
        'Catholic teaching',
        'Noah Webster',
        'infant baptism',
        'grace versus free will',
        'what Augustine taught about grace',
        'how Augustine understood predestination',
        'what Augustine and Aquinas taught',
        "Augustine's reply to what Aquinas taught",
        'whether Augustine was right',
      ];
      for (final (a, b, sources) in [
        ('Luther', 'Calvin', {1, 2, 16}),
        ('John Calvin', 'Martin Luther', {1, 2, 16}),
      ]) {
        for (final shape in shapes) {
          for (final topic in topics) {
            only(
                shape
                    .replaceAll('{A}', a)
                    .replaceAll('{B}', b)
                    .replaceAll('{T}', topic),
                sources);
          }
        }
      }
    });

    test('a comparison asks its sides, and not what they are compared on', () {
      for (final (question, sources, traditions) in [
        (
          'Compare Luther on grace with Augustine',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Compare Luther on grace and Augustine',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Compare Luther and Calvin to Augustine',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          "Compare Luther's and Calvin's views with Augustine's",
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Compare what Luther and Calvin say about Augustine with what Aquinas says',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare what Luther says, what Calvin says and what Aquinas says about Augustine',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare Luther, Calvin and Aquinas on Augustine',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "Compare Luther's use of Augustine with Calvin's use of Aquinas",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther on Augustine and Calvin on Aquinas',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Compare Luther's debt to Augustine with Calvin's",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Compare Luther's and Calvin's debt to Augustine",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and the Westminster Confession on Augustine',
          {1, 2, 7},
          <int>{}
        ),
        (
          'Compare the Webster Bible and Luther on Augustine',
          {1, 2, 14},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on the Westminster Confession',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Catholics and Luther on Augustine',
          {1, 2},
          {1}
        ),
        (
          'Compare Luther on Augustine and Catholics on Augustine',
          {1, 2},
          {1}
        ),
        (
          "How does the Catholic view of Augustine differ from Luther's?",
          {1, 2},
          {1}
        ),
        (
          'What does Luther say about Augustine and what do Catholics say about it?',
          {1, 2},
          {1}
        ),
        (
          "Compare Catholic teaching on Luther with Calvin's",
          {16},
          {1}
        ),
        (
          'Compare Catholic and Reformed views of Augustine',
          <int>{},
          {1, 3}
        ),
        (
          "What is the difference between Luther's view of Augustine and Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "What is the difference between Luther's view of Augustine's doctrine of grace and Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare what Luther and Calvin think about how Augustine understood predestination',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on what Augustine taught and what Aquinas taught',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther with Calvin on what Augustine and Aquinas taught',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on what Catholics teach',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on what the Westminster Confession says',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on grace with what Augustine taught',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Compare Luther on grace with what Augustine taught',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, what Calvin says about it and what Aquinas says about it',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Do Luther and Calvin agree on what Augustine taught?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther on what Augustine taught',
          {1, 2},
          <int>{}
        ),
        (
          'Catholic teaching according to Luther',
          {1, 2},
          <int>{}
        ),
        (
          'Compare Luther on Augustine and Aquinas',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about how Augustine differs from Calvin?',
          {1, 2},
          <int>{}
        ),
        (
          'How would Luther compare Augustine and Aquinas?',
          {1, 2},
          <int>{}
        ),
        (
          'Compare Augustine and Aquinas according to Luther',
          {1, 2},
          <int>{}
        ),
        (
          'According to Luther, how do Augustine and Aquinas compare?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Augustine teach according to Luther?',
          {1, 2},
          <int>{}
        ),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, sources, reason: question);
        expect(found.traditionIds, traditions, reason: question);
      }
    });

    test('one question after another is asked of whoever each names', () {
      const firsts = [
        'According to {A}, what is {T}?',
        'What did {A} say about {T}?',
        "What is {A}'s view of {T}?",
        '{A} on {T}.',
        "Explain {A}'s teaching on {T}.",
      ];
      const seconds = [
        'And what does {B} say about it?',
        'What did {B} teach about Aquinas?',
        'What about {B}?',
        "And {B}'s?",
        'According to {B}?',
        'Does {B} agree?',
        "How does that differ from {B}'s view?",
      ];
      // Whoever these name is only spoken of.
      const others = [
        'Who was Aquinas?',
        'Did he know Aquinas?',
        'Was Aquinas right?',
        'And what about baptism?',
        'What does the Bible say about it?',
      ];
      for (final first in firsts) {
        for (final topic in [
          'grace',
          'Augustine',
          'what Augustine taught',
          'St. Augustine on grace',
        ]) {
          final asked =
              first.replaceAll('{A}', 'Luther').replaceAll('{T}', topic);
          for (final second in seconds) {
            only('$asked ${second.replaceAll('{B}', 'Calvin')}', {1, 2, 16});
          }
          for (final other in others) {
            only('$asked $other', luther);
            only('$other $asked', luther);
          }
        }
      }
      for (final (question, sources, traditions) in [
        (
          'According to Luther, what is grace? And what does Calvin say about it?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'According to Luther what is grace and what does Calvin say about it',
          {1, 2, 16},
          <int>{}
        ),
        (
          'According to Luther, what did Augustine teach about grace?',
          {1, 2},
          <int>{}
        ),
        (
          'According to Luther, what is grace? And what do Catholics say?',
          {1, 2},
          {1}
        ),
        (
          'According to Luther, what is grace? What does the Westminster Confession say?',
          {1, 2, 7},
          <int>{}
        ),
        (
          'What does Luther say about St. Augustine? And Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on Augustine. Who is right?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on grace. What did Aquinas teach?',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'What is grace in Luther? And in Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about grace versus Catholic teaching? Explain it simply.',
          {1, 2},
          <int>{}
        ),
        (
          "I've been reading Augustine. What does Luther say about grace?",
          {1, 2},
          <int>{}
        ),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, sources, reason: question);
        expect(found.traditionIds, traditions, reason: question);
      }
    });

    test('a request for what somebody holds asks them, and so does the next',
        () {
      const requests = [
        "Can you summarize {A}'s view of {T}?",
        "Describe {A}'s position on {T}.",
        'Could you please explain {A}’s doctrine of {T}?',
        "I'd like to know {A}'s thoughts on {T}.",
        "Help me understand {A}'s teaching on {T}.",
        "Give me a short summary of {A}'s view of {T}.",
        "Walk me through {A}'s argument about {T}.",
        'Summarise {A} on {T}.',
        'Can you tell me what {A} says about {T}?',
        'I want to know how {A} understood {T}.',
        'Explain how {A} saw {T}.',
        'What are the main points {A} makes about {T}?',
        'Show me where {A} writes about {T}.',
        'In {A}, what is {T}?',
      ];
      const nexts = [
        'What about {B}?',
        'And {B}?',
        'What does {B} say?',
        "How about {B}'s view?",
        'Now do {B}.',
        'Can you do the same for {B}?',
        "Could you also summarize {B}'s view?",
        'Is {B} different?',
        'How is {B} different?',
        'Please compare with {B}.',
      ];
      for (final request in requests) {
        for (final topic in ['grace', 'Augustine', 'what Augustine taught']) {
          final asked =
              request.replaceAll('{A}', 'Luther').replaceAll('{T}', topic);
          only(asked, luther);
          for (final next in nexts) {
            only('$asked ${next.replaceAll('{B}', 'Calvin')}', {1, 2, 16});
          }
        }
      }
    });

    test('a comparison asks every side, however each of them is put', () {
      const sides = [
        'what {A} says about {T}',
        'how {A} views {T}',
        '{A} on {T}',
        "{A}'s view of {T}",
        "{A}'s teaching on {T}",
        'why {A} defended {T}',
        'what {A} taught about {T}',
      ];
      String side(String shape, String author, String topic) =>
          shape.replaceAll('{A}', author).replaceAll('{T}', topic);
      for (final one in sides) {
        for (final two in sides) {
          for (final three in sides) {
            for (final list in [
              'Compare {1}, {2} and {3}',
              'Compare {1}, {2}, and {3}.',
              'Compare {1} with {2} and {3}',
            ]) {
              only(
                  list
                      .replaceAll('{1}', side(one, 'Luther', 'grace'))
                      .replaceAll('{2}', side(two, 'Calvin', 'faith'))
                      .replaceAll('{3}', side(three, 'Aquinas', 'hope')),
                  {1, 2, 6, 16});
            }
          }
          // Whoever they all speak about is none of them.
          for (final joined in ['with', 'and']) {
            only(
                'Compare ${side(one, 'Luther', 'Augustine')} $joined '
                '${side(two, 'Calvin', 'Augustine')}',
                {1, 2, 16});
          }
        }
      }
    });

    test('a question put in other words asks whoever it names', () {
      for (final (question, sources, traditions) in [
        (
          'Can you compare Luther and Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Could you please compare Luther's view of grace with Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'I want you to compare Luther and Calvin on Augustine.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Summarise the Catholic view of grace. What about Luther?',
          {1, 2},
          {1}
        ),
        (
          'Who was Augustine? What does Luther say about him?',
          {1, 2},
          <int>{}
        ),
        (
          "Tell me about Luther's life. What did Calvin teach about baptism?",
          {16},
          <int>{}
        ),
        (
          'Who was Aquinas? According to Luther, what is grace?',
          {1, 2},
          <int>{}
        ),
        (
          'My pastor quoted Luther on grace. What does Calvin say?',
          {16},
          <int>{}
        ),
        (
          'According to Calvin, was Luther right about grace?',
          {16},
          <int>{}
        ),
        (
          'In Augustine, what does Luther find most helpful?',
          {1, 2},
          <int>{}
        ),
        (
          "From Luther's works, what is grace?",
          {1, 2},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, what Calvin says about faith and what the Westminster Confession says about hope',
          {1, 2, 7, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, what Catholics say about faith, and how Calvin views hope.',
          {1, 2, 16},
          {1}
        ),
        (
          'Compare Luther, Calvin, and Aquinas on what Augustine taught.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "Compare Luther's view of grace with Calvin's and Aquinas's.",
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on where Augustine went wrong and why Aquinas followed him.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on grace, on faith, and on Augustine.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin on Augustine, Aquinas and grace.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther on Augustine, grace and works with Calvin on the same.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare where Luther agrees with Augustine and where Calvin agrees with Augustine.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about how Augustine understood grace with how Calvin understood it.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Compare Luther on grace and Augustine's view of free will with Calvin's",
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther say about grace, and Calvin about faith?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther on grace, Calvin on faith, Aquinas on hope',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Luther on Augustine, Calvin on Aquinas',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther on Augustine, Aquinas and grace',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about Zwingli, Calvin and grace?',
          {1, 2},
          <int>{}
        ),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, sources, reason: question);
        expect(found.traditionIds, traditions, reason: question);
      }
    });

    test('whoever is left out, or only spoken of, answers nothing', () {
      const asides = [
        // What the reader says to leave out.
        "Please don't include {A}'s view.",
        "Leave {A}'s view out.",
        "I don't want {A}'s opinion.",
        "Ignore {A}'s commentary.",
        "Skip {A}'s sermons.",
        "Not {A}'s view.",
        "No need for {A}'s take.",
        "Tell me without using {A}'s view.",
        "Could you please avoid {A}'s teaching?",
        "You already gave me {A}'s view.",
        'Do not quote {A}.',
        "I'm not interested in {A}'s position.",
        // What the reader says before asking.
        "{A}'s theology changed the Reformation.",
        "The pastor cited {A}'s view.",
        "My small group is reading {A}'s commentary on Galatians.",
        "I grew up with {A}'s teaching on baptism.",
        "{A}'s view of the Mass caused an uproar.",
        "{A}'s position on the Supper is well known.",
        "{A}'s view of women upset her.",
        "Many people quote {A}'s teaching on work.",
        "Have you read {A}'s sermon on prayer?",
        "Let me tell you, {A}'s writing is wild.",
        "I disagree with {A}'s view of marriage.",
        "{A}'s life fascinates me.",
      ];
      const questions = [
        'What does {B} say about grace?',
        'How does {B} explain grace?',
        "Summarise {B}'s view of grace.",
        'Did {B} write about grace?',
      ];
      for (final aside in asides) {
        for (final question in questions) {
          for (final (a, b, sources) in [
            ('Luther', 'Calvin', {16}),
            ('Augustine', 'Luther', luther),
          ]) {
            final said = aside.replaceAll('{A}', a);
            final asked = question.replaceAll('{B}', b);
            only('$said $asked', sources);
            only('$asked $said', sources);
          }
        }
      }
    });

    test('what a side is about stays inside it, and a church can be asked', () {
      for (final (question, sources, traditions) in [
        (
          'Compare what Luther says about Augustine and how Augustine reads Paul with what Calvin says about him.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, and why Augustine influenced him, with what Calvin says about grace.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Compare Luther's view of original sin and how Augustine shaped it with Calvin's view.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare Luther on free will, and how Augustine argued it, with Calvin on free will.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare how Aquinas orders the virtues and where Augustine differs with how Luther treats them.',
          {1, 2, 6},
          <int>{}
        ),
        (
          "Compare Calvin's teaching on the law and how Aquinas divides it to Luther's teaching on the law.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about grace and what Augustine says about it with what Calvin says about it.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Compare how Calvin preached, how Augustine preached, and how Luther preached.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'How does what Luther says about Augustine compare with what Calvin says about Augustine?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Which is stricter, Luther's view of divorce or Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Is Calvin's view of election the same as Augustine's?",
          {3, 4, 16},
          <int>{}
        ),
        (
          "I want Augustine's view of war and Aquinas's view of war.",
          {3, 4, 6},
          <int>{}
        ),
        (
          "Instead of Luther's view of grace, give me Calvin's.",
          {16},
          <int>{}
        ),
        (
          "Instead of Luther's view, what do Catholics say about grace?",
          <int>{},
          {1}
        ),
        (
          "Summarize Calvin's view of grace, but leave out Luther's.",
          {16},
          <int>{}
        ),
        (
          "Compare Luther and Calvin on grace. Leave out Augustine's view.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't tell me what Luther says. What does Calvin say?",
          {16},
          <int>{}
        ),
        (
          "Don't Luther and Calvin agree on grace?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'How did Augustine influence Calvin?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'How was Calvin influenced by Augustine?',
          {3, 4, 16},
          <int>{}
        ),
        (
          "Was Luther right about Augustine? Explain Calvin's position too.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Why did the Catholic Church excommunicate Luther?',
          <int>{},
          {1}
        ),
        (
          "Do Catholics accept Luther's view of faith?",
          <int>{},
          {1}
        ),
        (
          'How is Luther viewed by Catholics?',
          <int>{},
          {1}
        ),
        (
          'Catholic response to Luther',
          <int>{},
          {1}
        ),
        (
          'Does the Westminster Confession quote Calvin?',
          {7},
          <int>{}
        ),
        (
          'How does the Council of Trent answer Luther?',
          {18},
          <int>{}
        ),
        (
          'Was Luther right according to the Council of Trent?',
          {18},
          <int>{}
        ),
        (
          'According to Catholics, why was Luther excommunicated?',
          <int>{},
          {1}
        ),
        (
          "Compare Augustine's Confessions with the Westminster Confession",
          {3, 4, 7},
          <int>{}
        ),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, sources, reason: question);
        expect(found.traditionIds, traditions, reason: question);
      }
    });

    test('a name that is also a polite word is still a name', () {
      final shelf = EntityRecogniser.build(sources: const [
        {'id': 1, 'title': 'Grace', 'author': 'Christopher Love'},
        {'id': 2, 'title': 'Utopia', 'author': 'Thomas More'},
        {'id': 3, 'title': 'Institutes', 'author': 'John Calvin'},
      ], traditions: const []);
      expect(shelf.recognise('I would like Christopher Love').sourceIds, {1});
      expect(shelf.recognise('I want to hear Thomas More on Calvin').sourceIds,
          {2});
      expect(shelf.recognise('Could you please help me?').isEmpty, isTrue);
    });

    test('a tradition or a work asked about an author speaks for itself', () {
      final catholics = shelf.recognise('What do Catholics say about Luther?');
      expect(catholics.traditionIds, {1});
      expect(catholics.sourceIds, isEmpty);
      expect(catholics.nameWords, isNot(contains('luther')));

      // All of a list is what they are asked about.
      final list = shelf.recognise(
          'What do Catholics say about Martin Luther and John Calvin?');
      expect(list.traditionIds, {1});
      expect(list.sourceIds, isEmpty);

      final trent = shelf.recognise(
          'What does the Council of Trent say about Luther?');
      expect(trent.sourceIds, {18});
      expect(trent.authors, isEmpty);

      final both = shelf.recognise(
          'What do Catholics teach about grace and what does Luther teach?');
      expect(both.traditionIds, {1});
      expect(both.authorSourceIds, luther);

      // Nothing here speaks but the author it asks.
      only('On Catholic teaching about Mary, what did Luther say?', luther);
    });

    test('an ordinary word brings nobody in by itself', () {
      for (final question in [
        'What is the law?',
        'Who was the rich young ruler?',
        'Why did Noah build the ark?',
        'What did Hannah pray for?',
        'What do other churches say?',
        'What did Moses say about divorce?',
        'What does law mean in Romans?',
        'What does the law teach about sin?',
      ]) {
        expect(shelf.recognise(question).sourceIds, isEmpty, reason: question);
      }
      // A surname that is a word still names its writer where it is asked.
      expect(shelf.recognise('What does Strong say about the atonement?')
          .sourceIds, {17});
      expect(shelf.recognise('What did Moses of Chorene write?').authors,
          ['Moses of Chorene']);
    });

    test('a word that is only sometimes a name keeps nobody out', () {
      // "Other" is in the Missouri Synod's name, "Lutheran" is a tradition.
      final other = shelf.recognise('What do other Catholic writers say?');
      expect(other.traditionIds, {1});
      expect(other.authors, isEmpty);
      final lutheran = shelf.recognise('What does the Lutheran church teach?');
      expect(lutheran.traditionIds, {2});
      expect(lutheran.authors, isEmpty);
      // "Law" is a subject until the rest of the name is beside it.
      expect(shelf.recognise('What is the law?').authors, isEmpty);
      only('What does William Law say about infant baptism?', {8});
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
        'What does the Bible say about the rich young ruler?',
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
      final library = of([
        ...all,
        // Shares a word with a translator's name.
        {'id': 760, 'title': 'Letter to a Young Widow', 'author': null},
      ]);
      expect(
          library.recognise('What does the Letter to a Young Widow say?')
              .sourceIds,
          {760});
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
        // Its words are spent, and don't name a "Letter to a Young Widow" too.
        'How did Robert Young translate John 1?': 1801,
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
