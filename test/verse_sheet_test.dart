import 'package:council/src/reader/passage_reader.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/scripture_index.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/services/verse_numbers.dart';
import 'package:council/src/widgets/verse_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The verse sheet: when the reader offers it, and what it shows.
void main() {
  late Database corpus;
  late Database refs;
  late Database userDb;
  late DatabaseService db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> memory() => databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );

  setUp(() async {
    corpus = await memory();
    refs = await memory();
    userDb = await memory();
    await UserDatabase.useForTesting(userDb);
    await corpus.execute(
        'CREATE TABLE source_types (id INTEGER PRIMARY KEY, slug TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, content TEXT)');
    await refs.execute('CREATE TABLE passage_refs (chapter INTEGER, '
        'first INTEGER, last INTEGER, kind INTEGER, unit_id INTEGER, '
        'at INTEGER)');
    await refs.execute('CREATE TABLE verse_links (verse INTEGER, '
        'rank INTEGER, first INTEGER, last INTEGER)');
    await corpus.insert('source_types', {'id': 1, 'slug': 'sermon'});
    db = DatabaseService()..useForTesting(corpus);
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await refs.close();
    await userDb.close();
  });

  Future<void> work(int id, String title, int kind, {int sections = 1}) async {
    await corpus.insert('sources',
        {'id': id, 'title': title, 'author': 'A. Writer', 'source_type_id': 1});
    for (var i = 0; i < sections; i++) {
      final unit = id * 100 + i;
      await corpus.insert('content_units', {
        'id': unit,
        'source_id': id,
        'sequence': i,
        'title': '$title part $i',
        'content': 'Words of $title on the verse.',
      });
      await refs.rawInsert('INSERT INTO passage_refs VALUES (?,?,?,?,?,?)',
          [45003, 28, 28, kind, unit, 0]);
    }
  }

  Future<List<(int, int)>> pump(WidgetTester tester,
      {VerseKey verse = const VerseKey(45, 3, 28),
      VerseNumbers numbers = VerseNumbers.kingJames}) async {
    final opened = <(int, int)>[];
    await tester.pumpWidget(Provider<DatabaseService>.value(
      value: db,
      child: MaterialApp(
        home: Scaffold(
          body: VerseSheet(
            verse: verse,
            numbers: numbers,
            words: 'Therefore we conclude that a man is justified by faith.',
            bible: (id: 90, title: 'The Holy Bible'),
            onOpenVerse: (verse) => opened.add((90, verse.unitId)),
            index: Future.value(ScriptureIndex(refs)),
            onOpen: (work, section) =>
                opened.add((work.sourceId, section.unitId)),
          ),
        ),
      ),
    ));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('shows the verse, its commentaries and the works that cite it',
      (tester) async {
    await tester.runAsync(() async {
      await work(1, 'Exposition', 0);
      await work(2, 'Sermons', 1, sections: 3);
    });
    final opened = await pump(tester);
    expect(find.text('Romans 3:28'), findsOneWidget);
    expect(find.textContaining('in the King James Version'), findsNothing);
    expect(find.text('COMMENTARIES'), findsOneWidget);
    expect(find.text('OTHER WORKS'), findsOneWidget);
    expect(find.text('CHURCH FATHERS'), findsNothing);

    await tester.tap(find.text('Exposition'));
    expect(opened, [(1, 100)]);

    await tester.tap(find.text('2 more places'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sermons part 2'));
    expect(opened.last, (2, 202));
  });

  testWidgets('shows the related verses, with their credit', (tester) async {
    await tester.runAsync(() async {
      await corpus.insert('sources', {'id': 90, 'title': 'The Holy Bible'});
      await corpus.insert('content_units', {
        'id': 9000,
        'source_id': 90,
        'sequence': 1,
        'title': 'Galatians 2',
        'content': '16. Knowing that a man is not justified by the works.',
      });
      await refs.rawInsert('INSERT INTO verse_links VALUES (?,?,?,?)',
          [45003028, 0, 48002016, 48002016]);
    });
    final opened = await pump(tester);
    expect(find.text('RELATED VERSES'), findsOneWidget);
    expect(find.textContaining('OpenBible.info (CC BY)'), findsOneWidget);
    await tester.tap(find.text('Galatians 2:16'));
    expect(opened, [(90, 9000)]);
  });

  testWidgets('a verse numbered otherwise is looked up by its words',
      (tester) async {
    await tester.runAsync(() async {
      await work(1, 'On the doxology', 0);
      await work(2, 'On another verse', 0);
      await refs.execute('UPDATE passage_refs SET chapter = 45016, '
          'first = 25, last = 25 WHERE unit_id = 100');
      await refs.execute('UPDATE passage_refs SET chapter = 45014, '
          'first = 24, last = 24 WHERE unit_id = 200');
    });
    await pump(tester,
        verse: const VerseKey(45, 14, 24),
        numbers: VerseNumbers.of('the-holy-bible-world-english-bible')!);
    expect(find.text('Romans 14:24'), findsOneWidget);
    expect(
        find.text('Romans 16:25 in the King James Version'), findsOneWidget);
    expect(find.text('On the doxology'), findsOneWidget);
    expect(find.text('On another verse'), findsNothing);
  });

  testWidgets('a psalm the Greek way has its own commentary', (tester) async {
    await tester.runAsync(() async {
      await work(1, 'On the shepherd', 0);
      await work(2, 'On the cross', 0);
      await refs.execute('UPDATE passage_refs SET chapter = 19023, '
          'first = 1, last = 3 WHERE unit_id = 100');
      await refs.execute('UPDATE passage_refs SET chapter = 19022, '
          'first = 1, last = 3 WHERE unit_id = 200');
    });
    for (final slug in [
      'the-holy-bible-douay-rheims-challoner-revision',
      'the-septuagint-brenton-s-english-translation',
    ]) {
      await tester.pumpWidget(const SizedBox());
      await pump(tester,
          verse: const VerseKey(19, 22, 1), numbers: VerseNumbers.of(slug)!);
      expect(find.text('Psalm 22:1'), findsOneWidget);
      expect(
          find.text('Psalm 23:1 in the King James Version'), findsOneWidget);
      expect(find.text('On the shepherd'), findsOneWidget);
      expect(find.text('On the cross'), findsNothing);
    }
  });

  testWidgets('a title, and a verse the King James has not got, say so',
      (tester) async {
    await tester.runAsync(() async {
      await work(1, 'On the whole psalm', 0);
      await work(2, 'On the furnace', 0);
      await refs.execute('UPDATE passage_refs SET chapter = 19051, '
          'first = 0, last = 0 WHERE unit_id = 100');
      await refs.execute('UPDATE passage_refs SET chapter = 27003, '
          'first = 24, last = 24 WHERE unit_id = 200');
    });
    final douay =
        VerseNumbers.of('the-holy-bible-douay-rheims-challoner-revision')!;
    await pump(tester, verse: const VerseKey(19, 50, 1), numbers: douay);
    expect(find.text('The title of Psalm 51 in the King James Version'),
        findsOneWidget);
    expect(find.text('On the whole psalm'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, verse: const VerseKey(27, 3, 24), numbers: douay);
    expect(find.text('Not in the King James Version'), findsOneWidget);
    expect(find.text('On the furnace'), findsNothing);
    expect(find.textContaining('Nothing in the works you have downloaded'),
        findsOneWidget);
  });

  testWidgets('a long group is cut until asked for', (tester) async {
    await tester.runAsync(() async {
      for (var i = 1; i <= 7; i++) {
        await work(i, 'Work $i', 0);
      }
    });
    await tester.binding.setSurfaceSize(const Size(500, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester);
    expect(find.text('Work 4'), findsOneWidget);
    expect(find.text('Work 5'), findsNothing);
    await tester.tap(find.text('Show all 7'));
    await tester.pumpAndSettle();
    expect(find.text('Work 7'), findsOneWidget);
  });

  testWidgets('says so when nothing downloaded is on the verse',
      (tester) async {
    await pump(tester);
    expect(find.textContaining('Nothing in the works you have downloaded'),
        findsOneWidget);
  });

  testWidgets('the reader offers it for one verse, not for two',
      (tester) async {
    final asked = <(int, String)>[];
    Widget reader(bool bible) => MaterialApp(
          home: Scaffold(
            body: PassageReader(
              key: ValueKey(bible),
              contentUnitId: 1,
              content: '1. In the beginning.\n2. And the earth.',
              unitTitle: 'Genesis 1',
              onStudyVerse: bible
                  ? (verse, words) async => asked.add((verse, words))
                  : null,
            ),
          ),
        );
    Future<void> tapVerse(String words) async {
      await tester.tapOnText(find.textRange.ofSubstring(words));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(reader(true));
    await tapVerse('In the beginning');
    expect(find.byTooltip('About this verse'), findsOneWidget);
    await tapVerse('And the earth');
    expect(find.byTooltip('About this verse'), findsNothing);
    await tapVerse('And the earth');
    // Every action fits the narrowest phone.
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byTooltip('Clear selection')).left,
        greaterThanOrEqualTo(0));
    expect(tester.getRect(find.byTooltip('Ask about this passage')).right,
        lessThanOrEqualTo(320));
    await tester.tap(find.byTooltip('About this verse'));
    await tester.pumpAndSettle();
    expect(asked, [(1, 'In the beginning.')]);
    expect(find.byTooltip('Copy'), findsNothing);

    await tester.pumpWidget(reader(false));
    await tapVerse('In the beginning');
    expect(find.byTooltip('Copy'), findsOneWidget);
    expect(find.byTooltip('About this verse'), findsNothing);
    // The reader's highlights load from a real database, which holds a timer
    // until it answers.
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 11));
  });
}
