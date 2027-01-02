import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:council/src/services/database_service.dart';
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

  group('the two editions of the Westminster Confession', () {
    const ratified = 978, withProofs = 1698, directory = 1629;
    final rows = [
      {'id': 967, 'title': 'The Westminster Shorter Catechism', 'author': null},
      {'id': 968, 'title': 'The Westminster Larger Catechism', 'author': null},
      {'id': ratified, 'title': 'The Westminster Confession of Faith', 'author': null},
      {
        'id': directory,
        'title': 'The Directory for the Public Worship of God',
        'author': 'Westminster Assembly',
      },
      {
        'id': withProofs,
        'title': 'The Westminster Confession with Proofs',
        'author': null,
      },
      {'id': 16, 'title': 'Institutes of the Christian Religion', 'author': 'John Calvin'},
    ];
    final library = EntityRecogniser.build(sources: rows, traditions: const []);

    test('the one a question asks for answers it, and nothing beside it', () {
      for (final question in [
        'What does the Westminster Confession with Proofs say about justification?',
        'What does the 1647 Westminster Confession say about baptism?',
        'What does the Westminster Confession of 1647 say about baptism?',
        'What proofs does the Westminster Confession give for the Trinity?',
      ]) {
        final found = library.recognise(question);
        expect(found.sourceIds, {withProofs}, reason: question);
        expect(found.labels, ['The Westminster Confession with Proofs'],
            reason: question);
        // What named the edition is not searched for inside it.
        expect(DatabaseService.scopedTerms(question, found),
            isNot(contains(anyOf('proofs', '1647'))),
            reason: question);
      }
      for (final question in [
        'What does the 1690 Westminster Confession say about baptism?',
        'What does the 1646 Westminster Confession say about baptism?',
        'What does the Westminster Confession without the proofs say about baptism?',
      ]) {
        expect(library.recognise(question).sourceIds,
            isNot(contains(withProofs)),
            reason: question);
        expect(library.recognise(question).sourceIds, contains(ratified),
            reason: question);
      }
      expect(
          library
              .recognise('What does the 1690 Westminster Confession say?')
              .sourceIds,
          {ratified});
    });

    test('the first answers a question that asks for neither', () {
      final found = library
          .recognise('What does the Westminster Confession say about baptism?');
      expect(found.sourceIds, contains(ratified));
      expect(found.sourceIds, isNot(contains(withProofs)));
      expect(library.comparesEditions(found), isFalse);
    });

    test('both answer a question that asks for both', () {
      final found = library.recognise(
          'Compare the 1647 Westminster Confession with the 1690 Westminster Confession');
      expect(found.sourceIds, {ratified, withProofs});
      expect(library.comparesEditions(found), isTrue);
    });

    test('with one of them on the device nothing changes', () {
      final older = EntityRecogniser.build(
          sources: rows.where((row) => row['id'] != withProofs).toList(),
          traditions: const []);
      expect(
          older
              .recognise(
                  'What does the 1647 Westminster Confession say about baptism?')
              .sourceIds,
          {ratified, directory});
    });

    test('a section is the same section in either', () {
      const titles = [
        'The Westminster Confession of Faith',
        'The Westminster Confession with Proofs',
      ];
      for (final title in titles) {
        expect(
            EntityRecogniser.confessionSection(
                title, '33.1. Of the last Judgement'),
            '33.1');
        expect(EntityRecogniser.confessionSection(title, 'Preface'), isNull);
        expect(EntityRecogniser.confessionSection(title, null), isNull);
      }
      expect(
          EntityRecogniser.confessionSection(
              'The Belgic Confession', '33.1. Of the last Judgement'),
          isNull);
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

  group('a title that is a question', () {
    final library = EntityRecogniser.build(
      sources: const [
        {'id': 1, 'title': 'Who is the Rich Man That Shall Be Saved?',
         'author': 'Clement of Alexandria'},
        {'id': 2, 'title': 'First Epistle', 'author': 'Clement of Rome'},
        {'id': 3, 'title': 'No One Can Harm the Man Who Does Not Injure Himself',
         'author': 'John Chrysostom'},
        {'id': 4, 'title': 'Concerning Free Will', 'author': 'Methodius'},
        // A second John, as in the library, so that "John" names nobody.
        {'id': 5, 'title': 'Institutes of the Christian Religion',
         'author': 'John Calvin'},
      ],
      traditions: const [],
    );

    test('is not named by another question on its subject', () {
      for (final question in [
        'Who was the rich young ruler?',
        'What does the parable of the rich man and Lazarus mean?',
        'What must a rich man do to be saved?',
        'How shall a man be saved?',
      ]) {
        expect(library.recognise(question).sourceIds, isEmpty,
            reason: question);
      }
    });

    test('is named by most of its words, or some and its author', () {
      for (final question in [
        'Who is the Rich Man That Shall Be Saved?',
        "Summarise Clement's Rich Man",
        'Did Clement think a rich man can be saved?',
      ]) {
        expect(library.recognise(question).sourceIds, {1}, reason: question);
      }
    });

    test('nor is any title named by the words a question is put in', () {
      for (final question in [
        'What does John not say about grace?',
        'What does John say about grace?',
        'Who can harm the church?',
        'What does it mean to be a man?',
      ]) {
        expect(library.recognise(question).sourceIds, isEmpty,
            reason: question);
      }
      expect(library.recognise('Concerning Free Will').sourceIds, {4});
    });
  });

  group('false positives', () {
    test('a question about prophecy does not name Clement\'s Eclogues', () {
      // Titled "Excerpts (Prophetic Eclogues)", the work was named by "prophetic"
      // and the "Alexandria" of its author, and Ask looked nowhere else. The
      // title comes from tools/data/newadvent_credits.json.
      EntityRecogniser titled(String title) => EntityRecogniser.build(
            sources: [
              {'id': 1, 'title': title, 'author': 'Clement of Alexandria'},
              {'id': 2, 'title': 'The Instructor', 'author': 'Clement of Alexandria'},
              {'id': 3, 'title': 'First Epistle', 'author': 'Clement of Rome'},
              {'id': 4, 'title': 'Catholic Epistle', 'author': 'Alexander of Alexandria'},
              {'id': 5, 'title': 'Canonical Epistle', 'author': 'Peter of Alexandria'},
            ],
            traditions: const [],
          );
      const question = 'Did the church at Alexandria accept prophetic books?';
      final credits =
          jsonDecode(File('tools/data/newadvent_credits.json').readAsStringSync());
      final title = (credits['corrected'] as List)
          .firstWhere((entry) => entry['id'] == '0802')['now']['title'] as String;

      expect(titled('Excerpts (Prophetic Eclogues)').recognise(question).sourceIds, {1});
      expect(titled(title).recognise(question).sourceIds, isEmpty);
      expect(titled(title).recognise("What do Clement's Eclogues say of fire?").sourceIds,
          contains(1));
    });

    test('a request for excerpts does not name the Excerpts', () {
      // Against every work the library has, with the credit as it is corrected.
      final entry = (jsonDecode(File('tools/data/newadvent_credits.json')
              .readAsStringSync())['corrected'] as List)
          .firstWhere((entry) => entry['id'] == '0802');
      final was = entry['was'], now = entry['now'];
      final fragments = jsonDecode(File('assets/pack_catalogue.json')
          .readAsStringSync())['fragments'] as Map<String, dynamic>;
      final sources = <Map<String, Object?>>[];
      for (final fragment in fragments.values) {
        for (final work in fragment['works'] as List) {
          final isIt = work['title'] == was['title'] && work['author'] == was['author'];
          sources.add({
            'id': sources.length + 1,
            'title': isIt ? now['title'] : work['title'],
            'author': isIt ? now['author'] : work['author'],
          });
        }
      }
      int idOf(String title, String author) => sources.singleWhere(
          (s) => s['title'] == title && s['author'] == author)['id'] as int;
      final excerpts = idOf(now['title'] as String, now['author'] as String);
      final library =
          EntityRecogniser.build(sources: sources, traditions: const []);

      final roman = library
          .recognise('Can you give excerpts from Clement of Rome about baptism?')
          .sourceIds;
      expect(roman, contains(idOf('First Epistle', 'Clement of Rome')));
      expect(roman, isNot(contains(excerpts)));
      for (final question in [
        'Show excerpts from the prophetic Scriptures about baptism',
        'Show me excerpts from the bishops of Alexandria',
        'Find excerpts from Peter of Alexandria on repentance',
        'Excerpts from the letter of Clement to the Corinthians',
      ]) {
        expect(library.recognise(question).sourceIds, isNot(contains(excerpts)),
            reason: question);
      }
      for (final question in [
        "What do Clement's Eclogues say of fire?",
        'Summarise the Excerpts (Eclogues) of Clement of Alexandria',
      ]) {
        expect(library.recognise(question).sourceIds, contains(excerpts),
            reason: question);
      }
    });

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
            // "Luther's view of grace and Augustine's view of free will with
            // Calvin's" is as good as three sides.
            final isThree = topic == "grace and Augustine's view of free will" &&
                RegExp("^(Compare|How does) \\{A\\}['’]s (view|teaching|use) ")
                    .hasMatch(shape);
            only(
                shape
                    .replaceAll('{A}', a)
                    .replaceAll('{B}', b)
                    .replaceAll('{T}', topic),
                isThree ? {...sources, 3, 4} : sources);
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
          {1}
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

    test('somebody joined to a church, a council or a confession answers too',
        () {
      const shapes = [
        'What did {a} and {b} teach about grace?',
        'What do {a} and {b} believe about baptism?',
        'How did {a} and {b} disagree on justification?',
        'How do {a} and {b} view good works?',
        'Where do {a} and {b} agree?',
        'Do {a} and {b} agree on baptism?',
        'Why did {a} and {b} disagree?',
        'Compare {a} and {b} on grace.',
        'Compare {a} with {b} on grace.',
        'Compare what {a} and {b} say about grace.',
        'What is the difference between {a} and {b} on grace?',
        'Explain what {a} and {b} teach about grace.',
        'What do both {a} and {b} say about sin?',
        "Summarise {a} and {b} on the Lord's Supper.",
        '{a} and {b} on baptism',
        '{a} versus {b} on justification',
        'How does {a} differ from {b} on grace?',
        'According to {a} and {b}, what is grace?',
        'What did {a} teach about grace, and what did {b} teach?',
        'What does {a} say about grace? And {b}?',
        'Who was right about justification, {a} or {b}?',
        'What did {a} or {b} teach about purgatory?',
        'Show me passages from {a} and {b} on hope.',
        'What did {a}, {b} and Aquinas teach about communion?',
      ];
      for (final (source, sourceIds, traditionIds) in [
        ('the Catholic Church', <int>{}, {1}),
        ('Catholics', <int>{}, {1}),
        ('the Council of Trent', {18}, <int>{}),
        ('the Westminster Confession', {7}, <int>{}),
      ]) {
        for (final (person, theirs) in [
          ('Luther', {1, 2}),
          ('Martin Luther', {1, 2}),
          ('Calvin', {16}),
        ]) {
          for (final shape in shapes) {
            for (final (a, b) in [(source, person), (person, source)]) {
              final question =
                  shape.replaceAll('{a}', a).replaceAll('{b}', b);
              final found = shelf.recognise(question);
              expect(
                  found.sourceIds,
                  {
                    ...sourceIds,
                    ...theirs,
                    if (shape.contains('Aquinas')) 6,
                  },
                  reason: question);
              expect(found.traditionIds, traditionIds, reason: question);
            }
          }
        }
      }
    });

    test('a topic set against somebody takes them in as well', () {
      for (final (question, sources, traditions) in [
        ('What did Luther say about justification by faith versus Catholic teaching?', {1, 2}, {1}),
        ('What did Luther say about the gospel versus the Catholic tradition?', {1, 2}, {1}),
        ('What did Luther say about how grace differs from Catholic teaching?', {1, 2}, {1}),
        ('Luther on grace versus the Catholic church', {1, 2}, {1}),
        ('What did Luther teach about grace versus the Westminster Confession?', {1, 2, 7}, <int>{}),
        ('What does Luther say about grace compared with Augustine?', {1, 2, 3, 4}, <int>{}),
      ]) {
        final found = shelf.recognise(question);
        expect(found.sourceIds, sources, reason: question);
        expect(found.traditionIds, traditions, reason: question);
      }
    });

    test('not only somebody is not without them', () {
      const more = [
        "Don't just quote Luther",
        "Don't only quote Luther",
        "Don't only ask Luther",
        'Do not just quote Luther',
        'Do not only use Luther',
        "Please don't just quote Luther",
        'Please do not only quote Luther',
        "Don't merely quote Luther",
        "Don't simply quote Luther",
        "Don't solely quote Luther",
        "Don't quote only Luther",
        "Don't quote just Luther",
        "Don't quote Luther only",
        "Don't quote Luther alone",
        "Don't rely on Luther alone",
        "Don't rely only on Luther",
        "Don't stop at Luther",
        "Don't stop with Luther",
        "Don't limit it to Luther",
        "Don't limit yourself to Luther",
        "Don't restrict it to Luther",
        "Don't confine yourself to Luther",
        "Don't stick to Luther",
        "Don't end with Luther",
        "Don't leave Luther out",
        "Don't leave out Luther",
        "Don't forget Luther",
        "Don't skip Luther",
        "Don't ignore Luther",
        "Don't omit Luther",
        "Please don't exclude Luther",
        'Do not drop Luther',
        'Can we not just quote Luther',
        'Can you not just quote Luther?',
        'Could you not only use Luther?',
        'Can we not stop at Luther?',
        "Let's not just quote Luther",
        "Let's not stop at Luther",
        "I don't just want Luther",
        "I don't want only Luther",
        "I don't want just Luther's view",
        "I don't only want Luther's view",
        'Not just Luther',
        'Not only Luther',
        'Not Luther alone',
        'Not Luther only',
        'Not merely Luther',
        'No, not just Luther',
        'Never just quote Luther',
        'Stop just quoting Luther',
        'Stop quoting only Luther',
        "You don't need to stick to Luther",
        "It shouldn't be only Luther",
        "This isn't just about Luther",
        "Don't just give me Luther's view",
        "Don't give me Luther's view only",
        "Don't just tell me what Luther says",
        'Go beyond Luther',
        'More than Luther, please',
        'More than just Luther',
        'Look beyond Luther',
        "Don't let it be all Luther",
        'Use more than Luther',
        "Don't use Luther exclusively",
        "Don't use nothing but Luther",
      ];
      const without = [
        "Don't quote Luther",
        'Do not quote Luther',
        "Please don't quote Luther",
        "Don't use Luther",
        "Don't ask Luther",
        "Don't include Luther's view",
        'Can we not quote Luther',
        'Can you not quote Luther?',
        "Let's not use Luther",
        "Let's not include Luther",
        "I don't want Luther",
        "I don't want Luther's view",
        "Just don't quote Luther",
        "Only don't quote Luther",
        "Please just don't use Luther",
        'Simply leave Luther out',
        'Just leave Luther out',
        'Just skip Luther',
        'Not Luther',
        'Never quote Luther',
        'Stop quoting Luther',
        'No Luther',
        'No more Luther',
        'Leave Luther out',
        'Forget Luther',
        'Ignore Luther',
        'Skip Luther',
        "Don't bring up Luther at all",
        "Don't quote Luther again",
        "Don't even quote Luther",
        "Don't bother with Luther",
        "Don't mention Luther",
        "Don't just now quote Luther",
      ];
      for (final (sayings, sources) in [
        (more, {1, 2, 16}),
        (without, {16}),
      ]) {
        for (final saying in sayings) {
          final isQuestion = saying.endsWith('?');
          for (final question in [
            '$saying${isQuestion ? '' : '.'} What does Calvin say about grace?',
            '$saying${isQuestion ? '' : ';'} include Calvin on grace.',
            '$saying${isQuestion ? '' : '.'} Ask Calvin too.',
            'What does Calvin say about grace? $saying${isQuestion ? '' : '.'}',
            // Beside a comma it is one sentence, that may take in one more.
            if (sayings == more && !isQuestion)
              '$saying, include Calvin on grace.',
          ]) {
            only(question, sources);
            only(question.replaceAll("'", '’'), sources);
          }
        }
      }
    });

    test('nobody the reader asks for is left out, and nobody else let in', () {
      for (final (question, sources, traditions) in [
        (
          'You keep quoting Luther. I want Calvin too, not just Luther.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't make it only about Luther. What does Calvin say?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "I'd rather not hear only from Luther; what does Calvin say about grace?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "We can't only read Luther. What does Calvin say about grace?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Please don't focus only on Luther. Calvin on grace?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't focus solely on Luther; add Calvin.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't just summarise Luther. Summarise Calvin as well.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't use Luther by himself; bring in Calvin.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't use Luther on his own; bring in Calvin.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Could you quote more people than just Luther? Calvin on grace, say.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Isn't there more than Luther? Show me Calvin.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'There must be more than Luther here. Show me Calvin.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't only cite Luther's catechism; cite Calvin's too.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't just cite the Catholic Church. What does Luther say?",
          {1, 2},
          {1}
        ),
        (
          "Don't only use the Westminster Confession; what does Calvin say?",
          {7, 16},
          <int>{}
        ),
        (
          "Don't stop at the Council of Trent. What does Luther say on merit?",
          {1, 2, 18},
          <int>{}
        ),
        (
          "Don't just quote Luther and Calvin; include Aquinas on grace.",
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "Don't only ask Luther or Calvin. Ask Aquinas too.",
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "Don't just quote Luther on grace; quote Calvin on grace and Aquinas on grace.",
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "What does Calvin say about grace? And don't just quote Calvin.",
          {16},
          <int>{}
        ),
        (
          "What does Luther say about grace? Don't just give his view; what about Calvin?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther alone won't do; include Calvin on grace.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Include Calvin on grace, and don't just quote Luther.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Explain grace from Calvin but don't leave out Luther.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Explain grace from Calvin without leaving out Luther.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Do not merely repeat Luther. What does Calvin add?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Don't cite Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "Don't bring Luther into it; what does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "Don't tell me about Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "I just don't want Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "I only want Calvin on grace. Don't quote Luther.",
          {16},
          <int>{}
        ),
        (
          "Just Calvin on grace please. Don't quote Luther.",
          {16},
          <int>{}
        ),
        (
          "Only quote Calvin on grace. Don't quote Luther.",
          {16},
          <int>{}
        ),
        (
          "Don't quote Luther because he's not relevant. What does Calvin say?",
          {16},
          <int>{}
        ),
        (
          "Don't quote Luther just yet. What does Calvin say?",
          {16},
          <int>{}
        ),
        (
          "We don't need Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "I'm not asking about Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          'Stop using Luther; what does Calvin say about grace?',
          {16},
          <int>{}
        ),
        (
          "Can't you stop quoting Luther? What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          'Enough Luther. What does Calvin say about grace?',
          {16},
          <int>{}
        ),
        (
          'Enough of Luther. What does Calvin say about grace?',
          {16},
          <int>{}
        ),
        (
          "Don't rely on Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          "Don't explain it with Luther; use Calvin.",
          {16},
          <int>{}
        ),
        (
          "Explain Calvin on grace and don't quote Luther.",
          {16},
          <int>{}
        ),
        (
          'Explain Calvin on grace without Luther.',
          {16},
          <int>{}
        ),
        (
          'Explain Calvin on grace without quoting Luther.',
          {16},
          <int>{}
        ),
        (
          "My pastor doesn't just quote Luther. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          'My pastor only quotes Luther. What does Calvin say about grace?',
          {16},
          <int>{}
        ),
        (
          "Don't quote Luther or Aquinas. What does Calvin say about grace?",
          {16},
          <int>{}
        ),
        (
          'Not Luther, only Calvin: what is grace?',
          {16},
          <int>{}
        ),
        (
          'What did the Catholic Church and Luther teach about grace?',
          {1, 2},
          {1}
        ),
        (
          'What did the Catholic Church and Luther say about grace?',
          {1, 2},
          {1}
        ),
        (
          'How did the Catholic Church and Luther disagree on justification?',
          {1, 2},
          {1}
        ),
        (
          'How do the Catholic Church and Calvin differ on grace?',
          {16},
          {1}
        ),
        (
          'What did Luther and the Catholic Church teach about grace?',
          {1, 2},
          {1}
        ),
        (
          'Compare what Luther says about grace and how Calvin views faith with what Aquinas says about hope.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare how Luther explains grace and what Calvin says about grace, with what Aquinas says.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare where Luther sees grace and why Calvin believes it with what Aquinas writes about it.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, how Calvin views faith, and what Aquinas says about hope.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'In simple terms explain Augustine’s view of the soul. What about Aquinas?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'In simple terms, explain Augustine’s view of the soul. What about Aquinas?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'In brief explain Luther’s view on grace. What about Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Start with Luther’s view of grace. Then Calvin’s.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'In a few words give me Luther’s view of grace. What does Calvin say?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Keep it simple and explain Luther’s view of grace. What about Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Read Luther’s view of grace to me. And Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s view of free will. What does Calvin teach on grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s view of predestination. What does Calvin teach on grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s position on predestination. What does Calvin teach on grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s view of free will. Calvin’s view of grace.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Calvin say about grace? Let’s leave Luther’s view out.',
          {16},
          <int>{}
        ),
        (
          'What does Calvin say about grace? Can we dispense with Luther’s view?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin say about grace? Please skip Luther’s view.',
          {16},
          <int>{}
        ),
        (
          'What does Calvin say about grace? Could you leave Luther out?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin say about grace? Please don’t include Luther’s view.',
          {16},
          <int>{}
        ),
        (
          'Luther’s theology changed the Reformation. What does Calvin teach?',
          {16},
          <int>{}
        ),
        (
          'The pastor cited Luther’s view. What does Calvin say?',
          {16},
          <int>{}
        ),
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
          'Compare what Luther says about grace and what Augustine says about it with what Calvin says about it.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'What did Augustine and the Catholic Church teach about original sin?',
          {3, 4},
          {1}
        ),
        (
          'Where did the Council of Trent and Luther part ways?',
          {1, 2, 18},
          <int>{}
        ),
        (
          'How did the Council of Trent answer Luther?',
          {18},
          <int>{}
        ),
        (
          'What do the Westminster Confession and Calvin say about assurance?',
          {7, 16},
          <int>{}
        ),
        (
          'Is Calvin or the Westminster Confession stricter on the Sabbath?',
          {7, 16},
          <int>{}
        ),
        (
          'Did Luther or the Catholic Church first use that phrase?',
          {1, 2},
          {1}
        ),
        (
          "Explain the Catholic Church's and Luther's views of penance.",
          {1, 2},
          {1}
        ),
        (
          "Explain Luther's and the Catholic Church's views of penance.",
          {1, 2},
          {1}
        ),
        (
          "Why couldn't Luther and the Catholic Church agree?",
          {1, 2},
          {1}
        ),
        (
          "Why couldn't the Catholic Church and Luther agree?",
          {1, 2},
          {1}
        ),
        (
          'Did the Catholic Church condemn Luther?',
          <int>{},
          {1}
        ),
        (
          'How did Rome and Luther differ?',
          {1, 2},
          <int>{}
        ),
        (
          'What have the Catholic Church, Luther and Calvin said about Mary?',
          {1, 2, 16},
          {1}
        ),
        (
          'Compare how Luther prays and why Calvin fasts with what Augustine says about both.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          "Compare Luther's view of grace and how Calvin views faith with what Aquinas says about hope.",
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare what Luther says about grace, and why Calvin disagrees, with what Aquinas says.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Tell me how Luther explains faith and where Calvin goes further.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Explain why Luther rejected indulgences and how Calvin treated them.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Show how Augustine defines love, how Aquinas builds on it, and what Luther changes.',
          {1, 2, 3, 4, 6},
          <int>{}
        ),
        (
          'Contrast how Calvin reads Romans 9 with how Luther and Augustine read it.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Compare when Luther fasted and how Calvin fasted.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Set out what Luther taught on vows and whether Aquinas would agree.',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Compare Luther on prayer, Calvin on fasting and how Augustine did both.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          "In plain English explain Calvin's view of providence. What about Luther?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "For a school essay give me Luther's view of works. And Aquinas?",
          {1, 2, 6},
          <int>{}
        ),
        (
          "Begin with Augustine's view of time. Then Aquinas's.",
          {3, 4, 6},
          <int>{}
        ),
        (
          "Keep it short and tell me Luther's view of music. What did Calvin say?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Without jargon explain Luther's view of faith. And Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Unpick Calvin's argument about idols. What does Luther say?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "As simply as you can explain Aquinas's view of law. And Luther's?",
          {1, 2, 6},
          <int>{}
        ),
        (
          "To start with, Luther's view of baptism. What did Calvin teach?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "In your own words describe Luther's view of prayer. What about Augustine?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "In two sentences sum up Calvin's teaching on work. Does Luther agree?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's stance on usury. What does Aquinas say?",
          {1, 2, 6},
          <int>{}
        ),
        (
          "Calvin's idea of free will. How does Luther see it?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Augustine's take on lying. Aquinas's take on lying.",
          {3, 4, 6},
          <int>{}
        ),
        (
          "Luther's hymns. Calvin's psalms.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Aquinas on angels. What does Augustine teach about them?',
          {3, 4, 6},
          <int>{}
        ),
        (
          "Luther's position on the free will debate. Now Augustine's.",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Calvin's use of the law. What did Luther write?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's belief about purgatory. What do Catholics say?",
          {1, 2},
          {1}
        ),
        (
          "Calvin's doctrine of the will. Is Luther's the same?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's thoughts on marriage. What would Augustine say?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? Let's skip Luther for now.",
          {6},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? Let's not bring Luther's view into it.",
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting? Can we leave Luther aside?',
          {6},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? We can do without Luther's view.",
          {6},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? I'd rather not hear Luther's view.",
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting? Keep Luther out of it.',
          {6},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? Luther's view isn't needed.",
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting? No quotes from Luther.',
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting? Set Luther aside.',
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting, leaving Luther out of it?',
          {6},
          <int>{}
        ),
        (
          'What does Aquinas say about fasting? Luther can wait.',
          {6},
          <int>{}
        ),
        (
          "What does Aquinas say about fasting? Put Luther's view to one side.",
          {6},
          <int>{}
        ),
        (
          "My sister thinks Luther's view is harsh. What does Calvin say about mercy?",
          {16},
          <int>{}
        ),
        (
          "We sang Luther's hymn today. What does Calvin say about music?",
          {16},
          <int>{}
        ),
        (
          "Luther's Bible shaped German. What does Calvin say about translation?",
          {16},
          <int>{}
        ),
        (
          "Last night I finished Augustine's Confessions. What does Aquinas say about memory?",
          {6},
          <int>{}
        ),
        (
          "Our church follows Calvin's order of worship. What did Luther say about worship?",
          {1, 2},
          <int>{}
        ),
        (
          "The film about Luther's life was good. What does Augustine say about courage?",
          {3, 4},
          <int>{}
        ),
        (
          "Having read Luther's sermon, what does Calvin say about it?",
          {16},
          <int>{}
        ),
        (
          "I agree with Luther's view of faith. What does Aquinas say about faith?",
          {6},
          <int>{}
        ),
        (
          "Luther's opponents were many. What did Calvin say about enemies?",
          {16},
          <int>{}
        ),
        (
          "Somebody told me Calvin's view was strict. What did Luther teach about dancing?",
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther think of Aquinas?',
          {1, 2},
          <int>{}
        ),
        (
          'Did Calvin ever quote Augustine?',
          {16},
          <int>{}
        ),
        (
          "What does Augustine say about Paul's thorn?",
          {3, 4},
          <int>{}
        ),
        (
          "How did Calvin use Augustine's writings?",
          {16},
          <int>{}
        ),
        (
          "What was Luther's opinion of Aquinas?",
          {1, 2},
          <int>{}
        ),
        (
          "What is Calvin's reply to the Council of Trent?",
          {16},
          <int>{}
        ),
        (
          'What did Luther write to Erasmus?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say against the pope?',
          {1, 2},
          <int>{}
        ),
        (
          'Does Luther mention Aquinas in his sermons?',
          {1, 2},
          <int>{}
        ),
        (
          'What does Calvin say in answer to Luther about communion?',
          {16},
          <int>{}
        ),
        (
          'Which passages of Augustine does Calvin quote?',
          {16},
          <int>{}
        ),
        (
          "What did Aquinas teach about Augustine's doctrine of grace?",
          {6},
          <int>{}
        ),
        (
          'Has the Catholic Church changed its view of Luther?',
          <int>{},
          {1}
        ),
        (
          'What would Luther say to Aquinas about merit?',
          {1, 2},
          <int>{}
        ),
        (
          'Between Luther and the Council of Trent, who had the better argument on works?',
          {1, 2, 18},
          <int>{}
        ),
        (
          "Give me the Catholic Church's position on indulgences and Luther's response.",
          {1, 2},
          {1}
        ),
        (
          "Give me Luther's response to indulgences and the Catholic Church's position.",
          {1, 2},
          {1}
        ),
        (
          'What did both the Council of Trent and Calvin mean by grace?',
          {16, 18},
          <int>{}
        ),
        (
          'Would the Catholic Church and Augustine give the same answer on original sin?',
          {3, 4},
          {1}
        ),
        (
          'Contrast the Westminster Confession and Luther on law and gospel.',
          {1, 2, 7},
          <int>{}
        ),
        (
          'Contrast Luther and the Westminster Confession on law and gospel.',
          {1, 2, 7},
          <int>{}
        ),
        (
          "Put Luther and Calvin side by side on the Lord's Supper.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Is there anything Luther and Aquinas agree on?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Explain predestination the way Calvin does, then the way Augustine does.',
          {3, 4, 16},
          <int>{}
        ),
        (
          'How does Aquinas prove God exists, and would Luther accept that?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Did Luther believe in purgatory, and did Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther say about prayer and how is that different from Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Augustine say about evil, and where does Aquinas pick it up?',
          {3, 4, 6},
          <int>{}
        ),
        (
          "Outline Calvin's teaching on election, noting where Luther differs.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'List three things Augustine says about grace and three things Luther says about it.',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Tell me Luther's best argument for infant baptism and Calvin's.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Summarise Augustine's City of God. How would Calvin respond?",
          {3, 4, 16},
          <int>{}
        ),
        (
          'Summarise what Luther says about marriage, and add what Calvin says.',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Describe Luther's conversion. How does he describe it himself?",
          {1, 2},
          <int>{}
        ),
        (
          'What is grace? Use Luther and Calvin.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What is grace? Answer from Augustine.',
          {3, 4},
          <int>{}
        ),
        (
          'What is grace? I want to hear from Aquinas and Luther.',
          {1, 2, 6},
          <int>{}
        ),
        (
          "I want both Luther's and Calvin's views on images.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "I'm writing about Luther and Calvin. What do they say about law?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "I'm studying Aquinas. What does he say about virtue?",
          {6},
          <int>{}
        ),
        (
          'Tell me about Augustine. What did he believe about time?',
          {3, 4},
          <int>{}
        ),
        (
          'Luther and Calvin both wrote on Romans. What do they say about chapter 9?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Augustine or Aquinas: who says more about angels?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Luther. What did he say about death?',
          {1, 2},
          <int>{}
        ),
        (
          'Calvin, Luther, Augustine: how do they read Genesis 1?',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Can you find where Calvin talks about Augustine?',
          {16},
          <int>{}
        ),
        (
          "Where does Aquinas talk about Augustine's view of lying?",
          {6},
          <int>{}
        ),
        (
          "How do Luther's and Aquinas's ideas of faith relate?",
          {1, 2, 6},
          <int>{}
        ),
        (
          'Does what Calvin says about providence fit with what Luther says?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "What would Calvin make of Aquinas's proofs?",
          {16},
          <int>{}
        ),
        (
          'How did Luther respond to Aquinas on transubstantiation?',
          {1, 2},
          <int>{}
        ),
        (
          "What does Calvin's commentary say about Romans 5? Does Augustine's reading differ?",
          {3, 4, 16},
          <int>{}
        ),
        (
          'Quote Luther on faith. Quote Aquinas on faith.',
          {1, 2, 6},
          <int>{}
        ),
        (
          'First tell me what Luther says about hope, then what Augustine says.',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'On the question of images, did Luther and Calvin see eye to eye?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Why does Calvin reject the Catholic view of the Mass?',
          {16},
          <int>{}
        ),
        (
          'Why did Luther leave the Catholic Church?',
          {1, 2},
          <int>{}
        ),
        (
          "Does the Catholic Church accept Augustine's view of predestination?",
          <int>{},
          {1}
        ),
        (
          'What do Catholics make of Luther today?',
          <int>{},
          {1}
        ),
        (
          'How does the Council of Trent respond to Calvin on justification?',
          {18},
          <int>{}
        ),
        (
          'What do Luther and Augustine have in common with Calvin?',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Who explains the Trinity better, Augustine or Aquinas?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Which of Luther or Calvin says more about assurance?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther said we are beggars. What did he mean?',
          {1, 2},
          <int>{}
        ),
        (
          'Calvin called the heart an idol factory. Where?',
          {16},
          <int>{}
        ),
        (
          '"Our heart is restless" - is that Augustine?',
          {3, 4},
          <int>{}
        ),
        (
          'What about Aquinas?',
          {6},
          <int>{}
        ),
        (
          'Aquinas',
          {6},
          <int>{}
        ),
        (
          'Luther and Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          'luther vs calvin predestination',
          {1, 2, 16},
          <int>{}
        ),
        (
          'luther calvin aquinas on free will',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'augustine grace',
          {3, 4},
          <int>{}
        ),
        (
          'calvin institutes prayer',
          {16},
          <int>{}
        ),
        (
          'what luther thinks about calvin',
          {1, 2},
          <int>{}
        ),
        (
          'aquinas view on lying vs augustine',
          {3, 4, 6},
          <int>{}
        ),
        (
          'catholic vs luther on justification',
          {1, 2},
          {1}
        ),
        (
          'difference luther calvin communion',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What do Catholics and Luther mean by the word faith?',
          {1, 2},
          {1}
        ),
        (
          'Where does the Council of Trent part from Calvin?',
          {16, 18},
          <int>{}
        ),
        (
          'How far apart are Luther and the Council of Trent on merit?',
          {1, 2, 18},
          <int>{}
        ),
        (
          'Did Augustine or the Council of Trent say more about concupiscence?',
          {3, 4, 18},
          <int>{}
        ),
        (
          'What would the Westminster Confession and Aquinas say about the Trinity?',
          {6, 7},
          <int>{}
        ),
        (
          'Have Luther and Catholics ever agreed about confession?',
          {1, 2},
          {1}
        ),
        (
          'Could the Catholic Church and Calvin have reconciled?',
          {16},
          {1}
        ),
        (
          "Which came first, Luther's view of the Mass or the Council of Trent's?",
          {1, 2, 18},
          <int>{}
        ),
        (
          "I'd like to compare the Catholic Church with Calvin on saints.",
          {16},
          {1}
        ),
        (
          'Help me see where the Westminster Confession and Augustine overlap on grace.',
          {3, 4, 7},
          <int>{}
        ),
        (
          'How do Calvin and the Westminster Confession treat the law?',
          {7, 16},
          <int>{}
        ),
        (
          'What did Aquinas and the Council of Trent say about penance?',
          {6, 18},
          <int>{}
        ),
        (
          'Tell me about the quarrel between Luther and the Catholic Church.',
          {1, 2},
          {1}
        ),
        (
          'Compare how Luther reads James, what Calvin makes of it, and where Aquinas lands.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'What does Luther say on vows, what does Aquinas say, and who is right?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Compare why Luther hated relics and where Calvin mocked them with how Aquinas defended them.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          "Compare Augustine's idea of time and how Aquinas uses time with what Calvin says about eternity.",
          {3, 4, 6, 16},
          <int>{}
        ),
        (
          'Show me Luther, Calvin and Augustine on the Psalms.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Compare what Augustine wrote about marriage and what Luther preached about it with Calvin.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'What do Luther, Calvin, Augustine and Aquinas each say about anger?',
          {1, 2, 3, 4, 6, 16},
          <int>{}
        ),
        (
          'Compare Luther and Calvin, then bring in Aquinas.',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Compare how Luther sings and how Calvin sings to how Augustine sings.',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          "In a paragraph describe Luther's view of angels. How about Calvin?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'In everyday words what did Aquinas mean by virtue? And Augustine?',
          {3, 4, 6},
          <int>{}
        ),
        (
          "At a high level explain Calvin's view of the church. Compare Luther's.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "For my sermon explain Luther's view of Easter. Add Augustine's.",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Quickly run through Aquinas's five ways. What did Calvin think of proofs?",
          {6, 16},
          <int>{}
        ),
        (
          "Take me through Augustine's view of memory. What of Aquinas's?",
          {3, 4, 6},
          <int>{}
        ),
        (
          "Just Luther's view of confession. And Calvin's.",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Back to Luther's view of vows. What did Calvin say?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's reading of Galatians. How did Calvin read it?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's reasons for rejecting purgatory. What are Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Calvin's prayer before study. Aquinas's prayer before study.",
          {6, 16},
          <int>{}
        ),
        (
          "What did Luther say about work? I also want Calvin's view.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about work? Calvin too, please.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about work? Include Aquinas.',
          {1, 2, 6},
          <int>{}
        ),
        (
          "What did Luther say about work? Don't forget Calvin.",
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about work? Not just Luther, Calvin as well.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about work? I know what Calvin thinks.',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about work? Leave Calvin for another time.',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about work? No Calvin, please.',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about work, but not Calvin?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther, not Calvin, say about work?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about work? Please exclude anything by Calvin.',
          {1, 2},
          <int>{}
        ),
        (
          "What did Luther say about work? I don't need Calvin.",
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther say about work? Do it without Calvin.',
          {1, 2},
          <int>{}
        ),
        (
          'Calvin was a lawyer first. What did Luther study?',
          {1, 2},
          <int>{}
        ),
        (
          'Luther died in 1546. What did Calvin say about death?',
          {16},
          <int>{}
        ),
        (
          'I read that Luther liked beer. What does Augustine say about wine?',
          {3, 4},
          <int>{}
        ),
        (
          'Someone at work quoted Aquinas. What does Augustine say about work?',
          {3, 4},
          <int>{}
        ),
        (
          'The sermon was on Luther. What does Calvin say about sermons?',
          {16},
          <int>{}
        ),
        (
          "We're reading Calvin this month. What does Luther say about reading Scripture?",
          {1, 2},
          <int>{}
        ),
        (
          "Augustine's mother prayed for him. What does Luther say about prayer for children?",
          {1, 2},
          <int>{}
        ),
        (
          "My pastor prefers Calvin's commentary. What does Luther say about Genesis 3?",
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther think Paul meant by law?',
          {1, 2},
          <int>{}
        ),
        (
          'Why did Calvin write the Institutes?',
          {16},
          <int>{}
        ),
        (
          'How does Aquinas answer the problem of evil?',
          {6},
          <int>{}
        ),
        (
          'Does Augustine think babies are guilty?',
          {3, 4},
          <int>{}
        ),
        (
          "What does Calvin say about Luther's temper?",
          {16},
          <int>{}
        ),
        (
          'How did Luther defend himself against the pope?',
          {1, 2},
          <int>{}
        ),
        (
          'What does Aquinas say about the Catholic Church?',
          {6},
          <int>{}
        ),
        (
          'What did Augustine say to the Donatists?',
          {3, 4},
          <int>{}
        ),
        (
          "What does Calvin add to Augustine's account of sin?",
          {16},
          <int>{}
        ),
        (
          "How is Aquinas's view of the soul different from Plato's?",
          {6},
          <int>{}
        ),
        (
          'Does Luther agree with Paul about circumcision?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Calvin say about the Council of Trent?',
          {16},
          <int>{}
        ),
        (
          'What does Luther say about Augustine and Aquinas?',
          {1, 2},
          <int>{}
        ),
        (
          'Is it true that Luther threw an inkpot at the devil?',
          {1, 2},
          <int>{}
        ),
        (
          'Where does Calvin discuss Augustine and Luther on the Supper?',
          {16},
          <int>{}
        ),
        (
          'How did the Council of Trent describe Luther?',
          {18},
          <int>{}
        ),
        (
          'Explain to a child what Luther meant by grace.',
          {1, 2},
          <int>{}
        ),
        (
          'Please find Calvin on usury.',
          {16},
          <int>{}
        ),
        (
          'Were the Catholic Church and Luther both wrong about vows?',
          {1, 2},
          {1}
        ),
        (
          'Weigh up Luther and the Council of Trent on faith alone.',
          {1, 2, 18},
          <int>{}
        ),
        (
          'Give both sides: Luther and the Catholic Church on the papacy.',
          {1, 2},
          {1}
        ),
        (
          'Sketch how Augustine sees the will, and how Luther sharpens it.',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'What did Luther preach on Christmas? What did Augustine preach?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Whose view of the sacraments is stricter, Calvin’s or Luther’s?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'From Calvin’s sermons and Luther’s, what is prayer?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s advice on doubt. Calvin’s too.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther’s best lines on fear, and Calvin’s.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'I need Aquinas’s five ways explained. Then Augustine’s proof.',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Talk me through Calvin’s third use of the law. Is it in Luther?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Augustine’s rule for monks. Did Aquinas keep it?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Why does Calvin sound harsher than Luther on reprobation?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Does Luther’s catechism teach what Calvin’s teaches?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Explain how Luther, unlike Calvin, saw the bread.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Calvin says the law has three uses. Does Luther say that too?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What do Augustine’s Confessions and Luther’s letters show about guilt?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Where do we see Luther borrow from Augustine?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Can Aquinas’s view of nature live beside Luther’s view of sin?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'What do Calvin and, before him, Augustine say about election?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'What has Luther got to say about dying well, and has Calvin anything to add?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Read me something by Augustine and something by Aquinas on joy.',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Two quotes please: one from Luther, one from Calvin.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Between them, what do Luther and Calvin leave unanswered about hell?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Short answer from Aquinas, long answer from Augustine: what is sin?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'What does Calvin teach on oaths? Never mind Luther.',
          {16},
          <int>{}
        ),
        (
          'What does Calvin teach on oaths? Other than Luther, who agrees?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin teach on oaths? Luther isn’t relevant here.',
          {16},
          <int>{}
        ),
        (
          'What does Calvin teach on oaths? This isn’t about Luther.',
          {16},
          <int>{}
        ),
        (
          'Setting Luther aside, what does Calvin teach on oaths?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin teach on oaths? My professor only ever cites Luther.',
          {16},
          <int>{}
        ),
        (
          'Everyone talks about Luther. What does Calvin teach on oaths?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin say about Luther’s marriage?',
          {16},
          <int>{}
        ),
        (
          'What does Calvin think Augustine got wrong?',
          {16},
          <int>{}
        ),
        (
          'What did Luther write in his letters to his wife?',
          {1, 2},
          <int>{}
        ),
        (
          'How did Aquinas interpret Augustine on the Trinity?',
          {6},
          <int>{}
        ),
        (
          'Which psalm does Luther call his favourite?',
          {1, 2},
          <int>{}
        ),
        (
          'What is Calvin’s quarrel with the Council of Trent?',
          {16},
          <int>{}
        ),
        (
          'In which book does Augustine confess stealing pears?',
          {3, 4},
          <int>{}
        ),
        (
          'How did Calvin’s view of Augustine change?',
          {16},
          <int>{}
        ),
        (
          'Why did Augustine leave the Manichees?',
          {3, 4},
          <int>{}
        ),
        (
          'Help me understand why Luther rejected transubstantiation but Aquinas defended it',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Help me understand why Luther rejected transubstantiation and Aquinas defended it',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Why did Luther reject transubstantiation when Aquinas defended it?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Why did Luther reject transubstantiation while Aquinas defended it?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Why did Luther reject transubstantiation, whereas Aquinas defended it?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Why does Calvin deny it if Aquinas affirms it?',
          {6, 16},
          <int>{}
        ),
        (
          'Why did Luther reject the Mass though Augustine accepted it?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Why did Luther reject the Mass even though Augustine accepted it?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Luther rejected transubstantiation but Aquinas defended it. Why?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Luther rejected transubstantiation, but what did Aquinas say?',
          {6},
          <int>{}
        ),
        (
          'Explain why Luther keeps two sacraments and the Catholic Church keeps seven',
          {1, 2},
          {1}
        ),
        (
          'Explain why Luther keeps two sacraments but the Catholic Church keeps seven',
          {1, 2},
          {1}
        ),
        (
          'Why does the Catholic Church have seven sacraments but Luther two?',
          {1, 2},
          {1}
        ),
        (
          'My pastor loves Calvin but I want to know what Aquinas says about grace',
          {6, 16},
          <int>{}
        ),
        (
          'My pastor loves Calvin and I want to know what Aquinas says about grace',
          {6, 16},
          <int>{}
        ),
        (
          'My pastor loves Calvin so I want to know what Aquinas says about grace',
          {6, 16},
          <int>{}
        ),
        (
          "I grew up on Luther but I'd like to see what Calvin says about baptism",
          {1, 2, 16},
          <int>{}
        ),
        (
          'I grew up on Luther but what does Calvin say about baptism?',
          {16},
          <int>{}
        ),
        (
          'I know Luther, tell me what Calvin says about baptism',
          {1, 2, 16},
          <int>{}
        ),
        (
          "I usually read Augustine but now I'd like Aquinas's view of grace",
          {3, 4, 6},
          <int>{}
        ),
        (
          'We are studying Luther and I need to know what Calvin taught about prayer',
          {1, 2, 16},
          <int>{}
        ),
        (
          "We're studying Calvin in small group and I want to know how Luther reads Romans 9",
          {1, 2, 16},
          <int>{}
        ),
        (
          'My friend is reading Calvin and asked me what Augustine says about sin',
          {3, 4, 16},
          <int>{}
        ),
        (
          "I've read Luther on grace but not what Calvin says",
          {1, 2},
          <int>{}
        ),
        (
          'Everyone quotes Luther on this but what did Augustine actually teach?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Calvin is famous for predestination but did Augustine teach it first?',
          {3, 4},
          <int>{}
        ),
        (
          'Calvin gets the credit for predestination but Augustine taught it first, right?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Does Luther agree with Calvin but not Aquinas on grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Calvin say about grace but not about Augustine?',
          {16},
          <int>{}
        ),
        (
          "What does Luther teach about faith that Aquinas doesn't?",
          {1, 2, 6},
          <int>{}
        ),
        (
          'What did Luther see in Paul that Augustine missed?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'What does Augustine say about nothing but grace?',
          {3, 4},
          <int>{}
        ),
        (
          'Luther thought reason was a whore but how did Aquinas view reason?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'What does Luther say about grace, but also Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther say about grace but more importantly Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Is Calvin's doctrine of election in Augustine?",
          {3, 4, 16},
          <int>{}
        ),
        (
          "Is Luther's view of the Supper found in Augustine?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Can I find Calvin's idea of election in Augustine?",
          {3, 4, 16},
          <int>{}
        ),
        (
          'Is predestination in Augustine or did Calvin invent it?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Did Augustine really teach that or did Calvin make it up?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'What did Calvin say about Augustine but in simple words?',
          {16},
          <int>{}
        ),
        (
          'Why did Luther admire Augustine but attack Aquinas?',
          {1, 2},
          <int>{}
        ),
        (
          'Why did Calvin quote Augustine but criticise the Catholic Church?',
          {16},
          <int>{}
        ),
        (
          'How could Luther praise Augustine while attacking Aquinas?',
          {1, 2},
          <int>{}
        ),
        (
          'Give me Luther on grace plus Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Give me Luther's view of grace plus Calvin's",
          {1, 2, 16},
          <int>{}
        ),
        (
          'What do Luther plus Calvin say about grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther say about grace, as well as Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther, as well as Calvin, say about grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Luther along with Calvin say about grace?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Show me Luther on prayer followed by Calvin on prayer',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Show me Luther on prayer, followed by Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Did Luther reject the Mass as Calvin did?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Did Luther see the Supper the way Calvin did?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Did Luther go further than Calvin did on images?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What does Calvin say about the sacraments that Aquinas would reject?',
          {6, 16},
          <int>{}
        ),
        (
          'What did Luther say about the books that Augustine wrote?',
          {1, 2},
          <int>{}
        ),
        (
          'What did Luther think of the doctrine that Aquinas taught?',
          {1, 2},
          <int>{}
        ),
        (
          'Who wrote more on prayer, because I like Luther and Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther say about the Pope and Augustine say about Peter?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'What does Luther say about baptism, and Calvin about the Supper?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'How did Luther view reason and Aquinas view faith?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Did Calvin believe in free will or did Augustine reject it as well?',
          {3, 4, 16},
          <int>{}
        ),
        (
          "What does Luther teach that the Catholic Church doesn't?",
          {1, 2},
          {1}
        ),
        (
          "What does the Catholic Church teach that Calvin doesn't?",
          {16},
          {1}
        ),
        (
          'What does the Council of Trent teach that Luther denied?',
          {18},
          <int>{}
        ),
        (
          'What did Luther say about the Pelagians when Augustine had already refuted them?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Do the Catholics believe in purgatory because Augustine did?',
          {3, 4},
          {1}
        ),
        (
          'What does Calvin say in the Institutes about Augustine when he discusses grace?',
          {16},
          <int>{}
        ),
        (
          'If I like Augustine will I like Calvin?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'If Luther was right, was Aquinas wrong?',
          {6},
          <int>{}
        ),
        (
          'Since Luther denied free will, did Calvin?',
          {16},
          <int>{}
        ),
        (
          'did luther believe in purgatory',
          {1, 2},
          <int>{}
        ),
        (
          "what is calvin's take on the sabbath",
          {16},
          <int>{}
        ),
        (
          "i'm reading augustine's confessions, what does he say about friendship",
          {3, 4},
          <int>{}
        ),
        (
          'where does aquinas talk about angels',
          {6},
          <int>{}
        ),
        (
          'what would calvin tell someone who doubts their salvation',
          {16},
          <int>{}
        ),
        (
          'Luther and Calvin on images in church',
          {1, 2, 16},
          <int>{}
        ),
        (
          'does the westminster confession teach limited atonement',
          {7},
          <int>{}
        ),
        (
          'Who was harsher on the Anabaptists, Luther or Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther think Paul meant by faith?',
          {1, 2},
          <int>{}
        ),
        (
          'Where did Calvin get his view of predestination, Augustine?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Give me Aquinas’s five ways in plain English',
          {6},
          <int>{}
        ),
        (
          'What does the Council of Trent say against Luther?',
          {18},
          <int>{}
        ),
        (
          'What do Catholics and Calvin agree on?',
          {16},
          {1}
        ),
        (
          'Not Calvin, but what did Luther say on usury?',
          {1, 2},
          <int>{}
        ),
        (
          'Is there anything from Augustine on lying?',
          {3, 4},
          <int>{}
        ),
        (
          'what luther said about marriage and what calvin said about marriage',
          {1, 2, 16},
          <int>{}
        ),
        (
          'How did Luther change his mind about the Jews?',
          {1, 2},
          <int>{}
        ),
        (
          'Would Calvin have signed the Westminster Confession?',
          {7, 16},
          <int>{}
        ),
        (
          'What did Calvin’s followers get wrong about Calvin?',
          {16},
          <int>{}
        ),
        (
          'Why does Aquinas cite Augustine so often?',
          {6},
          <int>{}
        ),
        (
          'How does Aquinas use Augustine on grace?',
          {6},
          <int>{}
        ),
        (
          'According to both Augustine and Aquinas, what is evil?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Find something by Luther about prayer',
          {1, 2},
          <int>{}
        ),
        (
          'Quote Calvin on prayer and then Luther on prayer.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Did Luther like Augustine?',
          {1, 2},
          <int>{}
        ),
        (
          'I disagree with Calvin on baptism. What does Luther say?',
          {1, 2},
          <int>{}
        ),
        (
          'Luther says faith alone saves. Does Aquinas agree?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Calvin taught double predestination. Did Augustine?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Summarise Luther on the law, then tell me what Calvin adds.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What about Augustine?',
          {3, 4},
          <int>{}
        ),
        (
          'And how would Aquinas answer that?',
          {6},
          <int>{}
        ),
        (
          'Between Aquinas and Augustine, who has more to say about angels?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Is grace resistible? Ask Calvin and Aquinas.',
          {6, 16},
          <int>{}
        ),
        (
          'What do the Catholic Church, Luther and Calvin say about Mary?',
          {1, 2, 16},
          {1}
        ),
        (
          'How do Calvin’s Institutes treat prayer?',
          {16},
          <int>{}
        ),
        (
          'Did the Council of Trent get Luther wrong?',
          {18},
          <int>{}
        ),
        (
          'Why did Luther and the Catholic Church split?',
          {1, 2},
          {1}
        ),
        (
          'Can I read Calvin on Job?',
          {16},
          <int>{}
        ),
        (
          'If Augustine is right about original sin, what does Aquinas do with it?',
          {6},
          <int>{}
        ),
        (
          'How Luther differs from Calvin about the Lord’s Supper in one paragraph please',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Explain Calvin’s view of prayer the way Augustine would.',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Was it Luther or Augustine who said love God and do what you will?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Thanks! Now the same for Calvin.',
          {16},
          <int>{}
        ),
        (
          'Did Luther ever change his view after reading Augustine?',
          {1, 2},
          <int>{}
        ),
        (
          'Where would Luther and I disagree, and where would Calvin side with me?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther kept images. Calvin threw them out. Who was right?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther kept images, Calvin threw them out, who was right?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther kept images and Calvin threw them out. Why?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Aquinas needs reason, Luther distrusts it: explain',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Explain to me how come Luther keeps the crucifix yet Calvin bans it',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Why is Calvin so strict on images compared to Luther?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Why is Aquinas longer than Augustine on angels?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Is it Luther or is it Calvin who calls the pope antichrist?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "One paragraph on Luther's view of vocation, one on Calvin's",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Two sentences each from Luther, Calvin and Aquinas on hope',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Pick a passage from Augustine and one from Calvin about pride',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Start with Augustine on pride and end with Aquinas',
          {3, 4, 6},
          <int>{}
        ),
        (
          'Take me from Augustine to Calvin on original sin',
          {3, 4, 16},
          <int>{}
        ),
        (
          'From Augustine through Aquinas to Luther, how did the idea of merit change?',
          {1, 2, 3, 4, 6},
          <int>{}
        ),
        (
          'How did the idea of merit change between Augustine and Luther?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'What changed about merit after Augustine, once Luther came along?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'How do I reconcile Luther on works with Aquinas on works?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'How can both Luther and the Council of Trent claim Augustine?',
          {1, 2, 18},
          <int>{}
        ),
        (
          'Would Aquinas and Luther have got along on the Eucharist?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'If Luther met Aquinas what would they argue about?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Put Luther and Aquinas in a room to talk about free will',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Which of them prays more, Luther, or Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Calvin or Luther on usury?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Usury: Luther? Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Usury in Aquinas, Luther and Calvin',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'Usury according to Aquinas and in Calvin',
          {6, 16},
          <int>{}
        ),
        (
          'Why Aquinas allows no usury while Calvin allows a little',
          {6, 16},
          <int>{}
        ),
        (
          'Did Calvin borrow his view of the law from Luther?',
          {16},
          <int>{}
        ),
        (
          'What did Calvin learn from Luther?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Can Calvin's teaching on election be traced to Augustine?",
          {3, 4, 16},
          <int>{}
        ),
        (
          "Does Luther's view of grace come from Augustine?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Does Luther's view of the law go back to Augustine?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "How much does Luther's view of grace depend on Augustine?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Can Calvin's teaching on election be traced to Augustine's teaching?",
          {3, 4, 16},
          <int>{}
        ),
        (
          "Does Luther's view of grace come from Augustine's?",
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Does Calvin's view of prayer come from Luther's Large Catechism?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Can Calvin’s letters be traced to Luther’s house?",
          {16},
          <int>{}
        ),
        (
          "Can Calvin's visit to Basel be traced to Luther's trial?",
          {16},
          <int>{}
        ),
        (
          "What is Luther's view of the works taken from Augustine?",
          {1, 2},
          <int>{}
        ),
        (
          "What does Luther's catechism say about teaching that comes from Augustine?",
          {1, 2},
          <int>{}
        ),
        (
          "What would Calvin have thought of Luther's hymns?",
          {16},
          <int>{}
        ),
        (
          'How did the Westminster Assembly use Calvin?',
          {7},
          <int>{}
        ),
        (
          'Is the Westminster Confession closer to Calvin than Luther is?',
          {1, 2, 7, 16},
          <int>{}
        ),
        (
          "Does Luther's Large Catechism say more on prayer than Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Can you find where Luther agrees with the Catholic Church about Mary?',
          {1, 2},
          {1}
        ),
        (
          'Do Catholics today accept anything Luther said?',
          <int>{},
          {1}
        ),
        (
          'Is Luther quoted in the Westminster Confession?',
          {1, 2, 7},
          <int>{}
        ),
        (
          "What are Luther's best pages on prayer? And Calvin's best?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'I want Luther on prayer. Calvin too.',
          {1, 2, 16},
          <int>{}
        ),
        (
          'I want Luther on prayer. Not Calvin.',
          {1, 2},
          <int>{}
        ),
        (
          'Only Luther please, no Calvin: what is faith?',
          {1, 2},
          <int>{}
        ),
        (
          'Luther only: what is faith?',
          {1, 2},
          <int>{}
        ),
        (
          'Forget Luther for now. What is faith to Calvin?',
          {16},
          <int>{}
        ),
        (
          'Rather than quoting Luther, quote Calvin on faith',
          {16},
          <int>{}
        ),
        (
          'Using only Augustine, explain evil',
          {3, 4},
          <int>{}
        ),
        (
          'Use Augustine and Aquinas to explain evil',
          {3, 4, 6},
          <int>{}
        ),
        (
          "With Luther's help, explain Romans 3",
          {1, 2},
          <int>{}
        ),
        (
          'Read Romans 3 with Luther and then with Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Let Luther and Calvin each answer: why pray?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Pray like Luther, or like Calvin?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'My son asked if Luther hated Calvin. Did he?',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Which came first, Luther's catechism or Calvin's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Summarise what Luther wrote against the Mass and whether Aquinas has an answer',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Luther calls James an epistle of straw, does Calvin defend James?',
          {16},
          <int>{}
        ),
        (
          'I read that Augustine disliked Greek. Does Calvin mention it?',
          {16},
          <int>{}
        ),
        (
          'Tell me how Augustine prays',
          {3, 4},
          <int>{}
        ),
        (
          'Could you walk me through Calvin on assurance, then Luther?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Could you walk me through Calvin on assurance, with Luther as a foil?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Do Calvin and I agree if I think grace can be lost?',
          {16},
          <int>{}
        ),
        (
          'Do Luther and the Westminster Confession both keep Sunday?',
          {1, 2, 7},
          <int>{}
        ),
        (
          'Where do the Westminster Confession and the Council of Trent flatly contradict each other?',
          {7, 18},
          <int>{}
        ),
        (
          'Is the Council of Trent fair to Luther?',
          {1, 2, 18},
          <int>{}
        ),
        (
          'Is Luther fair to the Council of Trent?',
          {1, 2, 18},
          <int>{}
        ),
        (
          'What do you get if you cross Luther with Aquinas on faith and love?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'What does Aquinas add to Augustine on the Trinity?',
          {6},
          <int>{}
        ),
        (
          'What does Aquinas take from Augustine on the Trinity?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'How much of Calvin is just Augustine?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'How much Augustine is in Calvin?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Is there more Augustine in Luther or in Calvin?',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'Luther, in a nutshell, on good works',
          {1, 2},
          <int>{}
        ),
        (
          'In a nutshell: Luther on good works and Calvin on good works',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Good works in Luther vs good works in Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          "Luther's best argument for infant baptism and Calvin's best argument",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Calvin's Geneva, was it a theocracy?",
          {16},
          <int>{}
        ),
        (
          'What would Luther say to Calvin?',
          {1, 2},
          <int>{}
        ),
        (
          "How do Luther's and Calvin's catechisms explain the Lord's Prayer?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "How do Luther's and Calvin's catechisms explain \"hallowed be thy name\"?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Compare the Lord's Prayer in Luther's catechism with the Westminster one",
          {1, 2, 7},
          <int>{}
        ),
        (
          "Compare Aquinas, who trusts reason, with Luther, who doesn't",
          {1, 2, 6},
          <int>{}
        ),
        (
          'When Calvin says "sacrament", does he mean what Augustine meant?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'When Luther and Calvin say "church", do they mean the same thing?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'By faith alone: Luther. By grace alone: Calvin. Did they differ?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Did Augustine or anyone before Luther teach faith alone?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          "Which of Luther's ninety-five theses did the Council of Trent reject?",
          {1, 2, 18},
          <int>{}
        ),
        (
          'Why should I trust Calvin over Aquinas on free will?',
          {6, 16},
          <int>{}
        ),
        (
          'Why should I trust Calvin rather than Aquinas on free will?',
          {16},
          <int>{}
        ),
        (
          "I'm torn between Calvin and Aquinas on free will",
          {6, 16},
          <int>{}
        ),
        (
          "Convince me of Calvin's view, then of Aquinas's",
          {6, 16},
          <int>{}
        ),
        (
          'Argue like Luther against Aquinas',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Write a prayer in the style of Augustine',
          {3, 4},
          <int>{}
        ),
        (
          'Luther. Romans 7. Go.',
          {1, 2},
          <int>{}
        ),
        (
          'luther calvin augustine on romans 7',
          {1, 2, 3, 4, 16},
          <int>{}
        ),
        (
          'luther vs calvin vs aquinas free will',
          {1, 2, 6, 16},
          <int>{}
        ),
        (
          'does aquinas or does calvin say faith comes first',
          {6, 16},
          <int>{}
        ),
        (
          'was luther more like augustine or more like aquinas on sin',
          {1, 2, 3, 4, 6},
          <int>{}
        ),
        (
          'why did aquinas say one thing about grace and luther another',
          {1, 2, 6},
          <int>{}
        ),
        (
          "What is Luther's advice for someone afraid of dying?",
          {1, 2},
          <int>{}
        ),
        (
          'Does Calvin allow Christians to go to war?',
          {16},
          <int>{}
        ),
        (
          'How would Augustine explain a miracle?',
          {3, 4},
          <int>{}
        ),
        (
          'Has the Council of Trent anything on indulgences?',
          {18},
          <int>{}
        ),
        (
          'How did Aquinas and Augustine picture heaven?',
          {3, 4, 6},
          <int>{}
        ),
        (
          "What makes Calvin's idea of worship stricter than Luther's?",
          {1, 2, 16},
          <int>{}
        ),
        (
          'Luther said to sin boldly. What did he mean?',
          {1, 2},
          <int>{}
        ),
        (
          'Calvin seems cold to me. Is Luther warmer on prayer?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Do I need to read Augustine before Calvin?',
          {3, 4, 16},
          <int>{}
        ),
        (
          'Should I begin with Augustine or with Aquinas?',
          {3, 4, 6},
          <int>{}
        ),
        (
          'I liked Augustine on time. Who else, maybe Aquinas, writes on it?',
          {6},
          <int>{}
        ),
        (
          'Tell me one thing Luther got right and one thing Aquinas got right',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Name three places where Calvin differs from the Catholic Church',
          {16},
          {1}
        ),
        (
          'If Calvin denies free will how can he preach repentance?',
          {16},
          <int>{}
        ),
        (
          'Both Luther and Aquinas quote Paul on love. How do they read him?',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Is the Westminster Confession stricter than Luther on the Sabbath?',
          {1, 2, 7},
          <int>{}
        ),
        (
          'Does the Council of Trent condemn what Calvin says about assurance?',
          {18},
          <int>{}
        ),
        (
          'Which one would tell me to fast, Calvin or the Catholic Church?',
          {16},
          {1}
        ),
        (
          "Explain election like I'm twelve, using Calvin",
          {16},
          <int>{}
        ),
        (
          'Explain election the way Calvin would to Aquinas',
          {6, 16},
          <int>{}
        ),
        (
          'Did Luther write hymns, and what did Calvin think about singing them?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'What did Luther write to his wife?',
          {1, 2},
          <int>{}
        ),
        (
          'My wife is Catholic and I follow Calvin. What do we share on baptism?',
          {16},
          {1}
        ),
        (
          'My wife is Catholic and I follow Calvin, so what do we share on baptism?',
          {16},
          {1}
        ),
        (
          "Lord's Supper: is Calvin nearer Luther or the Catholic Church?",
          {1, 2, 16},
          {1}
        ),
        (
          'Can Augustine be blamed for what Calvin taught on election?',
          {3, 4, 16},
          <int>{}
        ),
        (
          "What's the oldest prayer that Luther and Calvin share?",
          {1, 2, 16},
          <int>{}
        ),
        (
          "Would Aquinas pass Luther's test for a true theologian?",
          {6},
          <int>{}
        ),
        (
          "Are Luther's reasons the same as Aquinas's for loving the poor?",
          {1, 2, 6},
          <int>{}
        ),
        (
          'Aquinas on law, in ten lines, and Luther on law, in ten lines',
          {1, 2, 6},
          <int>{}
        ),
        (
          'Quiz me on Luther and Calvin',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Help me prepare a debate: Luther for, Aquinas against, topic good works',
          {1, 2, 6},
          <int>{}
        ),
        (
          'What questions would Calvin put to Luther about the Supper?',
          {16},
          <int>{}
        ),
        (
          'Where did Luther learn about grace, was it Augustine?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'I heard Luther threw an inkwell at the devil, is it in his works?',
          {1, 2},
          <int>{}
        ),
        (
          'What does Calvin say in answer to the Council of Trent?',
          {16},
          <int>{}
        ),
        (
          "Take Luther's side against Calvin on the Supper",
          {1, 2},
          <int>{}
        ),
        (
          'Tell me why Calvin might be wrong and Aquinas right about free will',
          {6, 16},
          <int>{}
        ),
        (
          "Give the Catholic view and Luther's view of confession",
          {1, 2},
          {1}
        ),
        (
          "Give Luther's view of confession and the Catholic one",
          {1, 2},
          {1}
        ),
        (
          'Who first said the church is always reforming? Calvin? Luther?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Augustine wrote that our hearts are restless; does Luther say anything like it?',
          {1, 2, 3, 4},
          <int>{}
        ),
        (
          'Is it true Calvin had Servetus burned, and did Luther approve?',
          {1, 2, 16},
          <int>{}
        ),
        (
          'Leave the reformers aside, what does Aquinas say on grace?',
          {6},
          <int>{}
        ),
        (
          'What would change if I read Romans with Augustine instead of Luther?',
          {3, 4},
          <int>{}
        ),
        (
          'Did Calvin ever admit Luther was right?',
          {16},
          <int>{}
        ),
        (
          'Aquinas: can God lie? Same question to Calvin.',
          {6, 16},
          <int>{}
        ),
        (
          'So Luther yes and Calvin no on images?',
          {1, 2, 16},
          <int>{}
        ),
      ]) {
        // However the reader's phone types the apostrophe.
        for (final asked in {
          question.replaceAll('’', "'"),
          question.replaceAll("'", '’'),
        }) {
          final found = shelf.recognise(asked);
          expect(found.sourceIds, sources, reason: asked);
          expect(found.traditionIds, traditions, reason: asked);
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
          {1, 2, 3, 4, 6},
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
        'Who was the first king in the Bible?',
        'Who was the last king? Bible names are hard.',
        'Is the Bible for the young, literal or not?',
        'What did Calvin preach in Geneva? Bible study matters.',
        'What is the American standard of preaching?',
        "What does Webster's dictionary say about grace?",
        'What does the New King James Version say about grace?',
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
      expect(library.recognise('grace in the King James Bible').nameWords,
          {'king', 'james', 'bible'});
    });

    test('and the subject of the question still is', () {
      final library = of(all);
      const left = {
        "Is Noah in Webster's Bible?": ['Noah'],
        "Where is Noah in Noah Webster's Bible?": ['Noah', 'Noah'],
        'Is Noah in the Geneva Bible?': ['Noah'],
        'Does the King James Bible name a king?': ['King', 'name', 'king'],
        "Is faith in Young's Literal Translation?": ['faith'],
      };
      for (final MapEntry(key: question, value: words) in left.entries) {
        for (final typed in [question, question.replaceAll("'", '\u2019')]) {
          expect(DatabaseService.scopedTerms(typed, library.recognise(typed)),
              words, reason: typed);
        }
      }
    });

    test('a translator with other works is still their author', () {
      final library = of([
        ...all,
        {'id': 5, 'title': 'Synopsis', 'author': 'John Nelson Darby'},
        {'id': 6, 'title': 'Sermons', 'author': 'Daniel Webster'},
      ]);
      expect(library.recognise('What did Darby say?').sourceIds, {5, 1802});
      // His Bible, and not the rest of his works.
      expect(library.recognise("What does Darby's Bible say?").sourceIds, {1802});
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
