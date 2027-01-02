import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/inference/chat_prompt.dart';
import 'package:council/src/services/search/entity_recogniser.dart';
import 'package:council/src/services/search/library_scope.dart';
import 'package:council/src/services/search/semantic_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Ranks the units it is given, those the scope allows.
class _Meaning implements SemanticSearch {
  _Meaning(this.ranking);
  final List<int> ranking;

  @override
  Future<List<int>> rankedUnits(String query,
          {int limit = 30, Set<int>? allowedUnitIds}) async =>
      [
        for (final id in ranking)
          if (allowedUnitIds == null || allowedUnitIds.contains(id)) id,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Keeping Search and Ask inside one author or work.
///
/// The fixture gives two authors something to say about the same subject, so
/// a scope that leaks shows up as the other author's passage.
void main() {
  late Database corpus;
  late DatabaseService db;

  setUpAll(sqfliteFfiInit);

  Future<void> unit(int id, int source, String title, String content,
      {List<int> tags = const []}) async {
    await corpus.insert('content_units', {
      'id': id,
      'source_id': source,
      'sequence': id,
      'title': title,
      'content': content,
    });
    await corpus.rawInsert(
        'INSERT INTO content_fts(rowid, content, title) VALUES (?, ?, ?)',
        [id, content, title]);
    for (final tag in tags) {
      await corpus
          .insert('content_tags', {'content_unit_id': id, 'tag_id': tag});
    }
  }

  setUp(() async {
    corpus = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await corpus.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT, branch_id INTEGER, sort_order INTEGER)');
    await corpus.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await corpus.execute('CREATE VIRTUAL TABLE content_fts USING fts5('
        'content, title, content=content_units, content_rowid=id)');
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'slug TEXT, name TEXT)');
    await corpus.execute('CREATE TABLE content_tags ('
        'content_unit_id INTEGER, tag_id INTEGER)');
    await corpus.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
        'content_unit_id INTEGER, sequence INTEGER, char_start INTEGER, '
        'char_end INTEGER)');

    await corpus.insert('traditions', {'id': 1, 'name': 'Reformed'});
    await corpus.insert('traditions', {'id': 2, 'name': 'Catholic'});
    await corpus.insert('tags', {'id': 1, 'slug': 'grace', 'name': 'Grace'});

    await corpus.insert('sources', {
      'id': 10,
      'title': 'Institutes of the Christian Religion',
      'author': 'John Calvin',
      'tradition_id': 1,
    });
    await corpus.insert('sources', {
      'id': 11,
      'title': 'Commentary on Romans',
      'author': 'John Calvin',
      'tradition_id': 1,
    });
    await corpus.insert('sources', {
      'id': 20,
      'title': 'Summa Theologica',
      'author': 'Thomas Aquinas',
      'tradition_id': 2,
    });
    await corpus.insert('sources', {
      'id': 30,
      'title': 'A Gathering of Fragments',
      'author': 'Miscellaneous',
    });

    await unit(100, 10, 'Of faith', 'Grace is the free favour of God.',
        tags: [1]);
    await unit(101, 11, 'Romans 3', 'Justified freely by his grace.');
    await unit(200, 20, 'Of grace', 'Grace perfects nature, grace grace.',
        tags: [1]);
    await unit(201, 20, 'Of habits', 'Infused habits of charity.');
    await unit(300, 30, 'Fragment', 'Grace and peace.');

    db = DatabaseService()..useForTesting(corpus);
  });

  tearDown(() => corpus.close());

  List<Map<String, dynamic>> shelf() => [
        {'id': 20, 'title': 'Summa Theologica', 'author': 'Thomas Aquinas'},
        {
          'id': 30,
          'title': 'A Gathering of Fragments',
          'author': 'Miscellaneous'
        },
        {
          'id': 10,
          'title': 'Institutes of the Christian Religion',
          'author': 'John Calvin'
        },
        {'id': 11, 'title': 'Commentary on Romans', 'author': ' John Calvin '},
      ];

  group('LibraryScope', () {
    test('lists authors by name, leaving out the placeholder authors', () {
      final authors = LibraryScope.authors(shelf());
      expect(authors.map((a) => a.name), ['John Calvin', 'Thomas Aquinas']);
      expect(authors.first.sourceIds, [10, 11]);
      expect(authors.first.workCount, 2);
    });

    test('lists works by title, ignoring a leading article', () {
      final works = LibraryScope.works(shelf());
      expect(works.map((w) => w.name), [
        'Commentary on Romans',
        'A Gathering of Fragments',
        'Institutes of the Christian Religion',
        'Summa Theologica',
      ]);
      // A placeholder author is no author.
      expect(works[1].author, isNull);
      expect(works.last.author, 'Thomas Aquinas');
    });

    test('an author has the works the library records no author for', () {
      final sources = [
        {'id': 1, 'title': 'The Large Catechism', 'author': 'Martin Luther'},
        // Retitled since: it is known by its id.
        {'id': 965, 'title': 'The Small Catechism', 'author': null},
        {'id': 979, 'title': 'The Scots Confession', 'author': ''},
        {'id': 961, 'title': 'The Belgic Confession', 'author': null},
        // Another work with the title of one of Luther's.
        {'id': 4, 'title': 'The Smalcald Articles', 'author': null},
        {
          'id': 978,
          'title': 'The Westminster Confession of Faith',
          'author': 'Miscellaneous'
        },
      ];
      final authors = LibraryScope.authors(sources);
      expect(authors.map((a) => a.name), ['John Knox', 'Martin Luther']);
      expect(authors.last.sourceIds, [1, 965]);
      expect(LibraryScope.forAuthor('Martin Luther', sources)!.sourceIds,
          [1, 965]);
      expect(authors.last.refreshed(sources), authors.last);
      // Listed by itself, the work still says no author.
      expect(LibraryScope.work(sources[1]).author, isNull);
    });

    test('ids are stable and refreshing follows the shelf', () {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      expect(calvin.id, 'author:John Calvin');
      final fewer = shelf()..removeWhere((s) => s['id'] == 11);
      expect(calvin.refreshed(fewer)!.sourceIds, [10]);
      expect(calvin.refreshed([shelf().first]), isNull);

      final summa = LibraryScope.work(shelf().first);
      expect(summa.id, 'work:20');
      expect(summa.refreshed(fewer), summa);
      expect(summa.refreshed([shelf()[2]]), isNull);
    });

    test('matches the filter against name and author', () {
      final summa = LibraryScope.work(shelf().first);
      expect(summa.matches('aquin'), isTrue);
      expect(summa.matches('SUMMA'), isTrue);
      expect(summa.matches('calvin'), isFalse);
      expect(summa.matches('  '), isTrue);
    });
  });

  group('Search within a scope', () {
    test('keeps full-text search inside the author', () async {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final rows = await db.search('grace', limit: 40, within: calvin);
      expect(rows.map((r) => r['id']).toSet(), {100, 101});

      final everything = await db.search('grace', limit: 40);
      expect(everything.map((r) => r['id']).toSet(), {100, 101, 200, 300});
    });

    test('keeps the LIKE fallback inside the work too', () async {
      // FTS has no terms for a lone stopword, so this goes straight to LIKE.
      final summa = LibraryScope.work(shelf().first);
      final romans = LibraryScope.work(shelf().last);
      expect((await db.search('of', limit: 40)).map((r) => r['id']),
          containsAll([100, 201]));
      expect(
          (await db.search('of', limit: 40, within: summa)).map((r) => r['id']),
          [201]);
      expect(await db.search('of', limit: 40, within: romans), isEmpty);
    });

    test('an empty scope finds nothing rather than everything', () async {
      const nothing = LibraryScope(
          kind: LibraryScopeKind.author, name: 'Nobody', sourceIds: []);
      expect(await db.search('grace', within: nothing), isEmpty);
    });
  });

  group('Ask when the question names someone', () {
    Future<Set<String?>> authors(String question) async => {
          for (final row in await db.searchForRAG(question, limit: 6))
            row['source_author'] as String?,
        };

    test('passages on the subject come from them alone', () async {
      // Calvin's unit 100 carries the tag too, and used to come in by it.
      expect(await authors('what does Thomas Aquinas say about grace?'),
          {'Thomas Aquinas'});
      expect(await authors('what does Calvin say about grace?'),
          {'John Calvin'});
    });

    test('and from a tradition alone, when that is what is named', () async {
      expect(await authors('what do Catholics teach about grace?'),
          {'Thomas Aquinas'});
    });

    test('and what shares the meaning, not the words, does too', () async {
      db.semantic = _Meaning([100, 200, 201]);
      final rows = await db
          .searchForRAG('what does Aquinas say about habits?', limit: 6);
      expect(rows.map((r) => r['id']).toSet(), {200, 201});
    });

    test('nobody else answers when they say nothing of it', () async {
      // No semantic search on this device.
      expect(await authors('Aquinas electricity'), isEmpty);
      expect(await db.authorsAnswering('Aquinas electricity'),
          ['Thomas Aquinas']);
      // Semantic search, but nothing of his was given a vector.
      db.semantic = _Meaning([100, 101]);
      expect(await authors('Aquinas electricity'), isEmpty);
      expect(await authors('what does Aquinas say about faith?'), isEmpty);
      // And with one, the nearest of his.
      db.semantic = _Meaning([100, 201]);
      expect(await authors('Aquinas electricity'), {'Thomas Aquinas'});
    });

    test('a tradition with nothing to say still gives way', () async {
      expect(await authors('what do Catholics say about favour?'),
          {'John Calvin'});
      expect(await db.authorsAnswering('what do Catholics say?'), isEmpty);
    });

    test('a section of the Westminster Confession is given once', () async {
      const older = 'The Westminster Confession of Faith';
      const newer = 'The Westminster Confession with Proofs';
      for (final (id, title) in [(978, older), (1698, newer)]) {
        await corpus.insert(
            'sources', {'id': id, 'title': title, 'tradition_id': 1});
        final end = title == newer ? '\n\nRom. 8:30; Rom. 3:24.' : '';
        await unit(id * 10 + 1, id, '11.1. Of Justification',
            'God freely justifieth, by pardoning their sins.$end');
        await unit(id * 10 + 2, id, '11.5. Of Justification',
            'God doth continue pardoning the sins of the justified.$end');
      }
      Future<List<String>> sections(String question) async => [
            for (final row in await db.searchForRAG(question, limit: 6))
              '${row['source_title'] == newer ? 'new' : 'old'} '
                  '${(row['title'] as String).split(' ').first}',
          ];
      final open = await sections('pardoning sins');
      expect(open.map((s) => s.split(' ').last), unorderedEquals(['11.1.', '11.5.']));
      expect(
          await sections(
              'What does the Westminster Confession with Proofs say about pardoning sins?'),
          unorderedEquals(['new 11.1.', 'new 11.5.']));
      expect(
          await sections(
              'Compare the 1647 Westminster Confession with the 1690 one on pardoning sins'),
          unorderedEquals(['new 11.1.', 'new 11.5.', 'old 11.1.', 'old 11.5.']));
    });

    test('nothing else answers when a named Bible says nothing of it',
        () async {
      for (final (id, title, author, text) in [
        (50, 'The Holy Bible: Darby Translation', 'John Nelson Darby',
            'To the assembly of God in Corinth.'),
        (51, "The Holy Bible: Young's Literal Translation", 'Robert Young',
            'To the assembly of God in Corinth.'),
        (53, "The Septuagint (Brenton's English Translation)",
            'Lancelot C. L. Brenton',
            'In the beginning God made the heaven and the earth.'),
        // Known by name, with no text on the device.
        (52, 'The Holy Bible: Geneva Bible (1599)', 'Geneva Bible', null),
      ]) {
        await corpus.insert(
            'sources', {'id': id, 'title': title, 'author': author});
        if (text != null) await unit(id * 10, id, '1 Corinthians 1', text);
      }
      await unit(102, 10, 'Of the church', 'The church, grace and all.');
      db.invalidateRecogniser();
      Future<Set<Object?>> found(String question) async => {
            for (final row in await db.searchForRAG(question, limit: 6))
              row['id'],
          };

      const darby = 'What does the Darby Translation say about favour?';
      expect(await found(darby), isEmpty);
      expect(await db.biblesAnswering(darby), ['the Darby Translation']);
      expect(await db.authorsAnswering(darby), isEmpty);
      const young = "What does Young's Literal Translation say about favour?";
      expect(await found(young), isEmpty);
      expect(await db.biblesAnswering(young), ["Young's Literal Translation"]);
      // A Bible whose title doesn't say so.
      const greek =
          'What does the Septuagint say in its English translation about favour?';
      expect(await found(greek), isEmpty);
      expect(await db.biblesAnswering(greek),
          ["the Septuagint (Brenton's English Translation)"]);
      // What it does say is still found, and what is nearest in meaning.
      expect(
          await found('What does the Darby Translation say about Corinth?'),
          {500});
      db.semantic = _Meaning([102, 500]);
      expect(await found(darby), {500});
      db.semantic = null;

      // One that isn't here can't be asked, and no Bible is named here.
      const geneva = 'What does the Geneva Bible say about favour?';
      expect(await found(geneva), contains(100));
      expect(await db.biblesAnswering(geneva), isEmpty);
      expect(await db.biblesAnswering('what do Catholics say?'), isEmpty);
    });

    test('and the reply says where it looked', () {
      const rest = 'for that. Try different wording, or ask again without the '
          'name to search the whole library.';
      expect(ChatPrompt.noResultsFrom(['Thomas Aquinas'], []),
          "I couldn't find anything by Thomas Aquinas $rest");
      expect(ChatPrompt.noResultsFrom([], ['the Darby Translation']),
          "I couldn't find anything in the Darby Translation $rest");
      expect(
          ChatPrompt.noResultsFrom(['Calvin', 'Luther'], ['the Geneva Bible']),
          "I couldn't find anything by Calvin or Luther or in the Geneva Bible "
          '$rest');
    });

    test('the subject brings in nobody else', () async {
      await corpus.insert('sources', {
        'id': 41,
        'title': 'On Infused Habits',
        'author': 'Francis Turretin',
        'tradition_id': 1,
      });
      await unit(410, 41, 'Habits', 'Of infused habits and grace.');
      db.invalidateRecogniser();
      expect(await authors('what does Aquinas say about infused habits?'),
          {'Thomas Aquinas'});
      expect(
          await authors('compare Aquinas with Turretin on infused habits'),
          {'Thomas Aquinas', 'Francis Turretin'});
    });

    test('both sides of a comparison answer, not whom it is about', () async {
      await corpus.insert('sources', {
        'id': 42,
        'title': 'The City of God',
        'author': 'Augustine of Hippo',
      });
      await unit(420, 42, 'Augustine', 'Augustine on grace.');
      await unit(102, 10, 'Of Augustine', 'Augustine is wholly ours on grace.');
      await unit(202, 20, 'Of authorities', 'As Augustine says of grace.');
      db.invalidateRecogniser();
      for (final question in [
        'Compare Calvin and Aquinas on Augustine',
        'Compare what Calvin says about Augustine with what Aquinas says '
            'about him',
        'How do Calvin and Aquinas compare on Augustine?',
        'Compare Calvin and Aquinas on what Augustine taught about grace',
        'According to Calvin, what is grace? And what does Aquinas say?',
        "How does Calvin's view of Augustine differ from Aquinas's?",
        "Can you summarize Calvin's view of grace? What about Aquinas?",
        "Describe Calvin's position on grace. What about Aquinas?",
        "Compare what Calvin says about Augustine and how Augustine reads Paul "
            "with what Aquinas says about him.",
        "In simple terms explain Calvin's view of grace. What about Aquinas?",
        "Calvin's view of free will. What does Aquinas teach on grace?",
        "Don't just quote Calvin; include Aquinas on grace.",
        "Don't only ask Calvin about grace. Ask Aquinas too.",
      ]) {
        expect(await authors(question), {'John Calvin', 'Thomas Aquinas'},
            reason: question);
      }
      for (final question in [
        "What does Calvin say about grace? Please don't include Augustine's view.",
        "Augustine's theology changed the West. What does Calvin say about grace?",
        "The pastor cited Augustine's view. What does Calvin say about grace?",
        "What does Calvin say about grace? Let's leave Augustine's view out.",
        "Don't quote Augustine; include Calvin on grace.",
      ]) {
        expect(await authors(question), {'John Calvin'}, reason: question);
      }
      expect(await authors('Compare Calvin on grace with Augustine'),
          {'John Calvin', 'Augustine of Hippo'});
      expect(
          await authors('Compare what Calvin says about grace, what Augustine '
              'says about grace, and how Aquinas views grace.'),
          {'John Calvin', 'Augustine of Hippo', 'Thomas Aquinas'});
      expect(
          await authors('Compare what Calvin says about grace and how '
              'Augustine views it with what Aquinas says about grace.'),
          {'John Calvin', 'Augustine of Hippo', 'Thomas Aquinas'});
    });

    test('the whole library answers when none of theirs is on the device',
        () async {
      await corpus.insert('sources', {
        'id': 40,
        'title': 'Letters',
        'author': 'Ignatius Loyola',
        'tradition_id': 2,
      });
      db.invalidateRecogniser();
      expect(await db.authorsAnswering('what does Loyola say about grace?'),
          isEmpty);
      expect(await authors('what does Loyola say about grace?'),
          containsAll(['John Calvin', 'Thomas Aquinas']));
      // By meaning too, which the words alone would miss.
      db.semantic = _Meaning([100]);
      expect(await authors('what does Loyola say about retreats?'),
          {'John Calvin'});
    });
  });

  group('Ask within a scope', () {
    test('answers only from the chosen author', () async {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final rows =
          await db.searchForRAG('what is grace?', limit: 6, within: calvin);
      expect(rows, isNotEmpty);
      expect(rows.map((r) => r['source_author']).toSet(), {'John Calvin'});
    });

    test('never falls back to the whole library', () async {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final rows = await db.searchForRAG('infused habits of charity',
          limit: 6, within: calvin);
      expect(rows, isEmpty);

      // Unscoped, the same question finds Aquinas.
      final open = await db.searchForRAG('infused habits of charity', limit: 6);
      expect(open.map((r) => r['id']), contains(201));
    });

    test('an empty scope answers nothing rather than from everything',
        () async {
      const nothing = LibraryScope(
          kind: LibraryScopeKind.author, name: 'Nobody', sourceIds: []);
      expect(await db.searchForRAG('what is grace?', within: nothing), isEmpty);
    });

    test('a question naming another author stays inside the scope', () async {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final rows = await db.searchForRAG(
          'what did Thomas Aquinas say about grace?',
          limit: 6,
          within: calvin);
      expect(rows.map((r) => r['source_id']).toSet(),
          everyElement(isIn([10, 11])));
    });

    test('a work named inside the scope narrows it further', () {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final narrowed = DatabaseService.narrow(
          const RecognisedEntities(sourceIds: {20, 10}, traditionIds: {1}),
          calvin);
      expect(narrowed.sourceIds, {10});
      expect(narrowed.traditionIds, isEmpty);
      expect(narrowed.labels, ['John Calvin']);

      final outside = DatabaseService.narrow(
          const RecognisedEntities(sourceIds: {20}), calvin);
      expect(outside.sourceIds, {10, 11});
    });

    test('tag matches are kept inside the scope', () async {
      final calvin = LibraryScope.forAuthor('John Calvin', shelf())!;
      final rows = await db
          .searchByTags(['grace'], limit: 10, within: RecognisedEntities(sourceIds: calvin.sourceIds.toSet()));
      expect(rows.map((r) => r['id']), [100]);
      final all = await db.searchByTags(['grace'], limit: 10);
      expect(all.map((r) => r['id']), [100, 200]);
    });
  });
}
