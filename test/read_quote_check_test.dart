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
import 'package:council/src/services/search/quote_check.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/user_database.dart';

/// Search answers "is this quote real?" and labels each result Exact or
/// Close (the same rules as `QuoteCheck`, which has its own tests).
///
/// A line pinned on Luther that the library holds, word for word, in
/// Augustine and in a later sermon quoting him: the card says it is
/// Augustine's (the earlier work), not Luther's, and his passage leads.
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
        'title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await corpus.execute("CREATE VIRTUAL TABLE content_fts USING fts5(content, "
        "title, content='content_units', content_rowid='id')");
    await PackService.createTables(corpus);
    await corpus.insert('sources', {
      'id': 1,
      'title': 'Sermons',
      'author': 'Charles Spurgeon',
      'date_composed': '1880',
    });
    await corpus.insert('sources', {
      'id': 2,
      'title': 'The Confessions',
      'author': 'Augustine of Hippo',
      'date_composed': 'c. 397',
    });
    await corpus.insert('sources', {
      'id': 3,
      'title': 'Table Talk',
      'author': 'Martin Luther',
      'date_composed': '1566',
    });
    const units = [
      (
        1,
        1,
        'Sermon 1',
        'As the old saint said, our heart is restless until '
            'it repose in Thee, and so it is with every soul.'
      ),
      (
        2,
        2,
        'Book I',
        'Great art Thou, O Lord, and greatly to be praised. '
            'Thou hast made us for Thyself, and our heart is restless, until it '
            'repose in Thee.'
      ),
      (
        3,
        3,
        'Of the Heart',
        'The heart is never restless where the Word is '
            'heard.'
      ),
    ];
    for (final (id, source, title, content) in units) {
      await corpus.insert('content_units', {
        'id': id,
        'source_id': source,
        'sequence': id,
        'title': title,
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

  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 10; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<DatabaseService>.value(value: db),
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(),
        ),
        ChangeNotifierProvider<PackProvider>.value(value: packs),
      ],
      child: const MaterialApp(home: ReadScreen()),
    ));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, query);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
  }

  testWidgets('a quoted line: where it is, and whose it is', (tester) async {
    await search(
        tester, '"our heart is restless until it repose in Thee" Luther');

    expect(find.text('Is this quote real?'.toUpperCase()), findsOneWidget);
    expect(find.text('Word for word'), findsOneWidget);
    expect(find.text('Found in Augustine of Hippo, not Martin Luther.'),
        findsOneWidget);
    expect(find.text('Also in 1 other work.'), findsOneWidget);
    expect(find.text('Augustine of Hippo · The Confessions · Book I'),
        findsOneWidget);
    // Augustine's passage and Spurgeon's both hold it; Luther's doesn't.
    expect(find.text('Exact'), findsNWidgets(2));
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('a quoted line found nowhere says so', (tester) async {
    await search(tester, '“Here I stand, I can do no other”');

    expect(find.text('No match found'), findsOneWidget);
    expect(find.textContaining('The search did not find these words in the passages it checked'),
        findsOneWidget);
    expect(find.text('Nothing found'), findsNothing);
  });

  testWidgets('a topic search gets labels but no verdict', (tester) async {
    await search(tester, 'restless heart');

    expect(find.text('Is this quote real?'.toUpperCase()), findsNothing);
    expect(QuoteCheck.offersVerdict('restless heart', QuoteMatchKind.none),
        isFalse);
  });
}
