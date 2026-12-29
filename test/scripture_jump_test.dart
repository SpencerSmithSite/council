import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/screens/read_screen.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:council/src/services/packs/pack_provider.dart';
import 'package:council/src/services/packs/pack_service.dart';
import 'package:council/src/services/scripture_reference.dart';
import 'package:council/src/services/search/library_scope.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/inference/chat_prompt.dart';
import 'package:council/src/services/search/ask_quote_check.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/speech/read_aloud_player.dart';

/// Going straight to a verse: a reference typed into Search opens its
/// chapter at the verse, and one named in a question to Ask leads the
/// passages the answer is drawn from.
void main() {
  late Database corpus;
  late Database userDb;
  late DatabaseService db;
  late PackProvider packs;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    corpus = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await corpus.execute('CREATE TABLE branches (id INTEGER PRIMARY KEY, '
        'name TEXT, sort_order INTEGER)');
    await corpus.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT, branch_id INTEGER, sort_order INTEGER)');
    await corpus.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'slug TEXT, title TEXT, author TEXT, date_composed TEXT, '
        'source_url TEXT, license TEXT, tradition_id INTEGER, '
        'source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await corpus.execute("CREATE VIRTUAL TABLE content_fts USING fts5(content, "
        "title, content='content_units', content_rowid='id')");
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'slug TEXT, name TEXT)');
    await corpus.execute('CREATE TABLE content_tags (content_unit_id INTEGER, '
        'tag_id INTEGER)');
    await corpus.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
        'content_unit_id INTEGER, sequence INTEGER, char_start INTEGER, '
        'char_end INTEGER)');
    await PackService.createTables(corpus);

    await corpus.insert('traditions', {'id': 1, 'name': 'Scripture'});
    await corpus.insert('traditions', {'id': 2, 'name': 'Reformed'});
    await corpus.insert('sources', {
      'id': 970,
      'slug': kjvSourceSlug,
      'title': 'The Holy Bible: King James Version',
      'tradition_id': 1,
    });
    await corpus.insert('sources', {
      'id': 5,
      'slug': 'institutes',
      'title': 'Institutes',
      'author': 'John Calvin',
      'tradition_id': 2,
    });
    const units = [
      (101, 970, 1, 'Romans 2', '1. Therefore thou art inexcusable, O man.'),
      (
        102,
        970,
        2,
        'Romans 3',
        '1. What advantage then hath the Jew?\n'
            '27. Where is boasting then? It is excluded.\n'
            '28. Therefore we conclude that a man is justified by faith '
            'without the deeds of the law.\n'
            '29. Is he the God of the Jews only?'
      ),
      (103, 970, 3, 'Romans 4', '1. What shall we say then that Abraham.'),
      (
        201,
        5,
        1,
        'Book III',
        'Justified by faith alone, a man is justified by faith and grace, '
            'faith and grace, without works of the law.'
      ),
    ];
    for (final (id, source, sequence, title, content) in units) {
      await corpus.insert('content_units', {
        'id': id,
        'source_id': source,
        'sequence': sequence,
        'title': title,
        'unit_type': 'chapter',
        'content': content,
      });
    }
    await corpus
        .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");

    userDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await UserDatabase.useForTesting(userDb);
    db = DatabaseService()..useForTesting(corpus);
    packs = PackProvider(PackService(corpus), await PackCatalogue.load());
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await userDb.close();
  });

  group('the lookup', () {
    test('finds the chapter and the verses cited', () async {
      final passage =
          (await db.scripturePassage(ScriptureReference.parse('Rom 3:28')!))!;
      expect(passage.unitId, 102);
      expect(passage.verseLines,
          startsWith('28. Therefore we conclude that a man is justified'));
      expect(passage.quote(), startsWith('Therefore we conclude'));
      expect(passage.quote(), isNot(contains('28.')));

      final run =
          (await db.scripturePassage(ScriptureReference.parse('Rom 3:27-28')!))!;
      expect(run.verseLines!.split('\n'), hasLength(2));

      final chapter =
          (await db.scripturePassage(ScriptureReference.parse('Romans 3')!))!;
      expect(chapter.verseLines, isNull);
      expect(chapter.quote(maxLength: 30), endsWith('…'));
    });

    test('a verse the chapter lacks, or a chapter the corpus lacks, is none',
        () async {
      expect(
          await db.scripturePassage(ScriptureReference.parse('Romans 3:99')!),
          isNull);
      expect(await db.scripturePassage(ScriptureReference.parse('Romans 8')!),
          isNull);
    });
  });

  group('Ask', () {
    List<int> ids(List<Map<String, Object?>> rows) =>
        [for (final r in rows) r['id'] as int];

    test('a chapter the question names leads, cut to the verse', () async {
      final rows = await db.searchForRAG(
          'What does Romans 3:28 mean by justified by faith?',
          limit: 3);
      expect(ids(rows).first, 102);
      expect(rows.first['content'],
          startsWith('28. Therefore we conclude that a man'));
      expect(ids(rows).where((id) => id == 102), hasLength(1));
    });

    group('asked of a named author', () {
      const question = 'What did Calvin say about Romans 3:28 and grace?';

      test('comes as well as their passages, never in place of one',
          () async {
        // At a limit of one the verse used to be the whole answer.
        final rows = await db.searchForRAG(question, limit: 1);
        expect(ids(rows), [102, 201]);
        expect(rows.first['content'], startsWith('28. Therefore'));
        expect([for (final r in rows) r[DatabaseService.askedAbout] == true],
            [true, false]);
        expect([for (final c in ChatPrompt.citationsFor(rows)) c.askedAbout],
            [true, false]);
      });

      test('is no answer when they have none', () async {
        expect(
            await db.searchForRAG('What did Calvin say about Genesis 1:1?',
                limit: 3),
            isEmpty);
        expect(await db.searchForRAG('Calvin electricity Romans 3:28', limit: 3),
            isEmpty);
      });

      test('keeps its place when a quotation is looked up', () async {
        final rows = await db.searchForRAG(question, limit: 1);
        final plan = AskQuoteCheck.plan(
          question: 'Did Calvin say "a man is justified by faith and grace" '
              'about Romans 3:28?',
          retrieved: [rows.first, {...rows.last, 'content': 'Another part.'}],
          lookup: await db.search('"a man is justified by faith and grace"'),
          limit: 1,
        );
        expect(ids(plan.retrieved), unorderedEquals([102, 201]));
        expect(
            plan.retrieved.singleWhere(
                (r) => r['id'] == 102)[DatabaseService.askedAbout],
            isTrue);
      });

      test('asked of nobody, it leads as before', () async {
        final rows = await db.searchForRAG('Romans 3:28 and grace', limit: 1);
        expect(ids(rows), [102]);
        expect(rows.single.containsKey(DatabaseService.askedAbout), isFalse);
      });
    });

    group('of a named Bible', () {
      setUp(() async {
        await corpus.insert('sources', {
          'id': 1803,
          'slug': 'the-holy-bible-webster-s-revision',
          'title': "The Holy Bible: Webster's Revision",
          'author': 'Noah Webster',
          'tradition_id': 1,
        });
        for (final (id, source, title, content) in [
          (301, 1803, 'Romans 3', '28. Therefore we conclude, that a man.'),
          (302, 1803, 'Genesis 6', '8. But Noah found grace.'),
          (303, 1803, 'Genesis 1', '1. In the beginning.'),
          (104, 970, 'Genesis 6', '8. But Noah found grace. Noah was just.'),
        ]) {
          await corpus.insert('content_units', {
            'id': id,
            'source_id': source,
            'sequence': id,
            'title': title,
            'unit_type': 'chapter',
            'content': content,
          });
        }
        await corpus
            .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
      });

      test('the passage is that Bible\'s', () async {
        final rows = await db
            .searchForRAG("What does Webster's Bible say in Romans 3:28?");
        expect(ids(rows).first, 301);
        expect(ids(rows), isNot(contains(102)));
      });

      group('that hasn\'t got it', () {
        const question = "What does Webster's Bible say in John 3:16?";

        setUp(() async {
          // Words of the question, in the Bible it names and in the King James.
          for (final (id, source, title, content) in [
            (305, 1803, 'Genesis 7', '1. And John. 16. John 3.'),
            (105, 970, 'John 3', '16. For God so loved the world.'),
          ]) {
            await corpus.insert('content_units', {
              'id': id,
              'source_id': source,
              'sequence': id,
              'title': title,
              'unit_type': 'chapter',
              'content': content,
            });
          }
          await corpus
              .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
        });

        test('nothing else is shown, and Ask can say so', () async {
          expect(await db.searchForRAG(question), isEmpty);
          final absent = await db.passageNotFound(question);
          expect(absent!.passages, ['John 3:16']);
          expect(absent.bibles, ["Webster's Revision"]);
          expect(ChatPrompt.passageNotFound(absent.passages, absent.bibles),
              "I couldn't find John 3:16 in Webster's Revision. Try another passage, or another Bible.");
          expect(ChatPrompt.passageNotFound(['John 3:16', 'Acts 2'], ['the Darby Translation', 'the Septuagint']),
              "I couldn't find John 3:16 or Acts 2 in the Darby Translation or the Septuagint. "
              'Try another passage, or another Bible.');
        });

        test('one it has is still shown', () async {
          const both = "What does Webster's Bible say in John 3:16 and Romans 3:28?";
          final rows = ids(await db.searchForRAG(both));
          expect(rows.first, 301);
          expect(rows, isNot(contains(105)));
          expect(await db.passageNotFound(both), isNull);
        });

        test('the other Bible named still answers', () async {
          const two = "Compare John 3:16 in the King James and Webster's Bible";
          expect(ids(await db.searchForRAG(two)).first, 105);
          expect(await db.passageNotFound(two), isNull);
        });

        test('an author asked about it still answers', () async {
          const asked =
              "What did Calvin say about grace and John 3:16 in Webster's Bible?";
          expect(ids(await db.searchForRAG(asked)), [201]);
          expect(await db.passageNotFound(asked), isNull);
        });

        test('words found in another Bible are not shown for it', () async {
          const words = '“For God so loved the world”';
          Future<int?> held(String question) async {
            final rows = await AskQuoteCheck.lookup(db, question);
            return rows == null ? null : ids(rows).first;
          }

          expect(await held("John 3:16 in Webster's Bible; $words"), isNull);
          expect(
              await held("John 3:16 and Romans 3:28 in Webster's Bible; $words"),
              isNull);
          // Where that Bible, or none, is named, it is.
          expect(
              await held("John 3:16, King James and Webster's Bible; $words"),
              105);
          expect(await held('Is $words in John 3:16?'), 105);
          // And an author's are still found.
          await corpus.update('content_units',
              {'content': 'Grace. For God so loved the world, he says.'},
              where: 'id = 201');
          await corpus
              .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
          expect(
              await held('What did Calvin say about $words in '
                  "John 3:16 in Webster's Bible?"),
              201);
        });

        test('the King James answers for a Bible not on the device', () async {
          await corpus.delete('content_units', where: 'source_id = 1803');
          expect(ids(await db.searchForRAG(question)).first, 105);
          expect(await db.passageNotFound(question), isNull);
        });
      });

      test('two are set side by side', () async {
        final rows = await db.searchForRAG(
            "Compare Romans 3:28 in the King James and Webster's Bible");
        expect(ids(rows).take(2), [102, 301]);
      });

      test('the answer comes from it, on what was asked', () async {
        for (final question in [
          "Is Noah in Webster's Bible?",
          'Is Noah in Webster\u2019s Bible?',
        ]) {
          expect(ids(await db.searchForRAG(question)), [302], reason: question);
        }
      });

      test('a verse asked of an author is taken from it', () async {
        final rows = await db.searchForRAG(
            "What did Calvin say about grace and Romans 3:28 in Webster's Bible?");
        expect(ids(rows), [301, 201]);
        expect(rows.first[DatabaseService.askedAbout], isTrue);
      });
    });

    test('kept to one author, Scripture outside it is not added', () async {
      final calvin = LibraryScope.work({
        'id': 5,
        'title': 'Institutes',
        'author': 'John Calvin',
      });
      final rows = await db.searchForRAG('Romans 3:28 and faith',
          limit: 3, within: calvin);
      expect(ids(rows), isNot(contains(102)));
    });
  });

  group('Search', () {
    Future<void> settle(WidgetTester tester) async {
      for (var round = 0; round < 10; round++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 600));
    }

    Future<void> search(WidgetTester tester, String query) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<DatabaseService>.value(value: db),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(),
          ),
          ChangeNotifierProvider<PackProvider>.value(value: packs),
          ChangeNotifierProvider<ReadAloudPlayer>(
            create: (_) => ReadAloudPlayer(engines: []),
          ),
        ],
        child: const MaterialApp(home: ReadScreen()),
      ));
      await settle(tester);
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
    }

    testWidgets('a reference opens its chapter at the verse', (tester) async {
      await search(tester, 'rom 3:28');

      // The reader, on Romans 3, with the verse there to read.
      expect(find.text('Romans 3'), findsOneWidget);
      expect(find.textContaining('Therefore we conclude', findRichText: true),
          findsOneWidget);

      // Back in Search, the verse leads the results.
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Romans 3:28'), findsOneWidget);
      expect(find.text('Therefore we conclude that a man is justified by '
          'faith without the deeds of the law.'), findsOneWidget);
    });

    testWidgets('words are searched as words', (tester) async {
      await search(tester, 'justified by faith');
      expect(find.text('Romans 3:28'), findsNothing);
      expect(find.text('Romans 3'), findsOneWidget);
    });
  });
}
