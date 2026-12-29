import 'dart:convert';

import 'package:council/main.dart';
import 'package:council/src/screens/author_screen.dart';
import 'package:council/src/screens/browse_screen.dart';
import 'package:council/src/screens/content_detail_screen.dart';
import 'package:council/src/screens/read_screen.dart';
import 'package:council/src/screens/source_reader_screen.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/inference/inference_provider.dart';
import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:council/src/services/packs/pack_manifest.dart';
import 'package:council/src/services/packs/pack_provider.dart';
import 'package:council/src/services/packs/pack_service.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/updates/update_provider.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/speech/read_aloud_player.dart';
import 'package:council/src/theme/floating_controls.dart';
import 'package:council/src/widgets/library_scope_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// An author's page, and the ways to it, over the catalogue the app ships and
/// a shelf with two of Wesley's works and one of Luther's.
void main() {
  late Database corpus;
  late Database userDb;
  late DatabaseService db;
  late PackCatalogue catalogue;
  late PackProvider packs;
  var online = true;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  /// The id the library gives [title], as every copy of its pack does.
  int idOf(String title, [String? author]) => catalogue.fragments.values
      .expand((f) => f.works)
      .firstWhere(
          (w) => w.title == title && (author == null || w.author == author))
      .id!;

  Future<void> work(String title, String? author, int tradition,
      String content) async {
    final id = idOf(title, (author ?? '').trim().isEmpty ? null : author);
    await corpus.insert('sources', {
      'id': id,
      'title': title,
      'author': author,
      'date_composed': '1771',
      'source_url': 'https://example.test/$id',
      'license': 'Public domain',
      'tradition_id': tradition,
    });
    await corpus.insert('content_units', {
      'id': id * 10,
      'source_id': id,
      'sequence': 1,
      'title': 'Section one of $title',
      'unit_type': 'section',
      'content': content,
    });
    await corpus.rawInsert(
        'INSERT INTO content_fts(rowid, content, title) VALUES (?, ?, ?)',
        [id * 10, content, 'Section one of $title']);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'has_onboarded': true, 'auto_check_updates': false});
    online = true;
    catalogue = await PackCatalogue.load();
    corpus = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    for (final sql in [
      'CREATE TABLE branches (id INTEGER PRIMARY KEY, name TEXT, '
          'sort_order INTEGER)',
      'CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT, '
          'branch_id INTEGER, sort_order INTEGER)',
      'CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT)',
      'CREATE TABLE sources (id INTEGER PRIMARY KEY, title TEXT, author TEXT, '
          'date_composed TEXT, source_url TEXT, license TEXT, '
          'tradition_id INTEGER, source_type_id INTEGER)',
      'CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, '
          'sequence INTEGER, title TEXT, unit_number INTEGER, unit_type TEXT, '
          'content TEXT)',
      'CREATE VIRTUAL TABLE content_fts USING fts5(content, title, '
          'content=content_units, content_rowid=id)',
      'CREATE TABLE tags (id INTEGER PRIMARY KEY, slug TEXT, name TEXT, '
          'category TEXT)',
      'CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER)',
      "INSERT INTO branches VALUES (1, 'Protestant', 1)",
      "INSERT INTO traditions VALUES (1, 'Methodist', 1, 1), "
          "(2, 'Lutheran', 1, 2)",
    ]) {
      await corpus.execute(sql);
    }
    await PackService.createTables(corpus);
    await work('The Character of a Methodist', 'John Wesley', 1,
        'Grace makes the heart glad.');
    await work('An Address to the Clergy', 'John Wesley', 1,
        'Let every shepherd search himself.');
    await work('The Large Catechism', 'Martin Luther', 2,
        'Grace is given in the word.');

    userDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await UserDatabase.useForTesting(userDb);
    db = DatabaseService()..useForTesting(corpus);
    packs = PackProvider(
      PackService(
        corpus,
        client: MockClient((_) async => online
            ? http.Response(_manifestFor(catalogue), 200)
            : throw http.ClientException('offline')),
      ),
      catalogue,
    );
    await packs.refresh();
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await userDb.close();
  });

  /// The real event loop, so the screens' queries finish.
  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 6; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }
    // A page coming or going, all the way.
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Widget screen, {
    Size size = const Size(420, 1600),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<DatabaseService>.value(value: db),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => InferenceProvider()),
        ChangeNotifierProvider<PackProvider>.value(value: packs),
        ChangeNotifierProvider(create: (_) => UpdateProvider()),
        ChangeNotifierProvider(create: (_) => ReadAloudPlayer()),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: screen,
      ),
    ));
    await settle(tester);
  }

  /// Everything of Wesley's the shelf in this test doesn't have.
  Iterable<String> missing() => {
        for (final f in catalogue.fragments.values)
          for (final w in f.works)
            if (w.author == 'John Wesley') w.title,
      }.difference({
        'The Character of a Methodist',
        'An Address to the Clergy',
      });

  testWidgets('lists the works here, and the rest with their collections',
      (tester) async {
    await show(tester, const AuthorScreen(author: 'John Wesley'),
        size: const Size(420, 4000));

    expect(find.text('John Wesley'), findsOneWidget);
    expect(find.text('Methodist · Holiness'), findsOneWidget);
    expect(find.text('${missing().length + 2} works · 2 on your shelf'),
        findsOneWidget);
    expect(find.text('ON YOUR SHELF'), findsOneWidget);
    // By title, past the article.
    expect(
        tester.getTopLeft(find.text('An Address to the Clergy')).dy,
        lessThan(
            tester.getTopLeft(find.text('The Character of a Methodist')).dy));
    for (final title in missing()) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.textContaining('In Methodist & Wesleyan'), findsOneWidget);
    expect(find.textContaining('In Holiness'), findsOneWidget);
    expect(find.text('Download'), findsNWidgets(2));
    expect(find.text('The Large Catechism'), findsNothing);
  });

  testWidgets('has the works the library records no author for',
      (tester) async {
    await tester.runAsync(() async {
      await work("Luther's Small Catechism", null, 2, 'We should fear God.');
      await work('The Smalcald Articles', ' ', 2, 'Christ alone is the Lamb.');
      await work('The Augsburg Confession', null, 2, 'Our churches teach.');
      // A copy of the pack from before or after a new title.
      await corpus.update('sources', {'title': '\tThe Small Catechism\n'},
          where: 'id = ?', whereArgs: [idOf("Luther's Small Catechism")]);
    });
    await show(tester, const AuthorScreen(author: 'Martin Luther'),
        size: const Size(420, 4000));

    expect(find.textContaining('3 on your shelf'), findsOneWidget);
    expect(find.textContaining('The Small Catechism'), findsOneWidget);
    expect(find.text("Luther's Small Catechism"), findsNothing);
    expect(find.text('The Smalcald Articles'), findsOneWidget);
    expect(find.text('The Augsburg Confession'), findsNothing);
    await tester.runAsync(() async {
      Future<Set<Object?>> ids(String author) async =>
          {for (final row in await db.worksBy(author)) row['id']};
      expect(await ids('Martin Luther'), {
        idOf('The Large Catechism'),
        idOf("Luther's Small Catechism"),
        idOf('The Smalcald Articles'),
      });
      expect(await ids('John Wesley'), {
        idOf('The Character of a Methodist'),
        idOf('An Address to the Clergy'),
      });
    });
  });

  testWidgets('a work opens in the reader, a collection on its page',
      (tester) async {
    await show(tester, const AuthorScreen(author: 'John Wesley'),
        size: const Size(420, 4000));
    await tester.tap(find.textContaining('In Holiness'));
    await settle(tester);
    expect(tester.widget<PackDetailScreen>(find.byType(PackDetailScreen)).pack.id,
        'tradition-holiness');

    await tester.tap(find.byTooltip('Back').last);
    await settle(tester);
    await tester.tap(find.text('The Character of a Methodist'));
    await settle(tester);
    expect(
        tester
            .widget<SourceReaderScreen>(find.byType(SourceReaderScreen))
            .sourceId,
        idOf('The Character of a Methodist'));
  });

  testWidgets('gives the dates the source prints, and none it does not',
      (tester) async {
    await show(tester, const AuthorScreen(author: 'Eusebius of Caesarea'));
    expect(find.text('c. 265–c. 340 · Early Church'), findsOneWidget);
    // Nothing of his is here, so there is nothing to search within.
    expect(find.text('ON YOUR SHELF'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('says briefly who the author was, as Council\'s own note',
      (tester) async {
    for (final author in ['Mathetes', 'John Wesley']) {
      await show(tester, AuthorScreen(key: ValueKey(author), author: author));
      expect(find.text(catalogue.authorDescriptions[author]!), findsOneWidget);
      expect(find.text('A note by Council'), findsOneWidget);
    }
  });

  testWidgets('offline, a missing work still shows, and leads to Collections',
      (tester) async {
    online = false;
    packs = PackProvider(
      PackService(corpus,
          client: MockClient(
              (_) async => throw http.ClientException('offline'))),
      catalogue,
    );
    await show(tester, const AuthorScreen(author: 'Eusebius of Caesarea'));
    expect(find.text('Church History'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
    await tester.tap(find.text('In ${packs.nameOf('church-fathers')}'));
    await settle(tester);
    expect(find.byType(BrowseScreen), findsOneWidget);
  });

  testWidgets('shows a pack\'s works as soon as it is installed',
      (tester) async {
    await show(tester, const AuthorScreen(author: 'Eusebius of Caesarea'));
    expect(find.text('ON YOUR SHELF'), findsNothing);
    await tester.runAsync(() async {
      for (final w in catalogue.fragments['f-fathers-rest']!.works) {
        if (w.author == 'Eusebius of Caesarea') {
          await work(w.title, w.author, 1, 'Text.');
        }
      }
      await corpus.insert('installed_fragments', {
        'id': 'f-fathers-rest',
        'bytes': 1,
        'units': 1,
        'installed_at': '2026-12-27',
        'sha256': 'x',
      });
      await packs.loadInstalled();
    });
    await settle(tester);
    expect(find.text('ON YOUR SHELF'), findsOneWidget);
    expect(find.text('NOT DOWNLOADED'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('offers an update for a work added since a pack was installed',
      (tester) async {
    await tester.runAsync(() async {
      // An older copy: another checksum, and only two of Wesley's works.
      await corpus.insert('installed_collections', {
        'id': 'tradition-methodist',
        'name': 'Methodist & Wesleyan',
        'corpus_version': DatabaseService.idSpace,
        'installed_at': '2026-12-01',
      });
      await corpus.insert('installed_fragments', {
        'id': 'f-methodist',
        'bytes': 1,
        'units': 1,
        'installed_at': '2026-12-01',
        'sha256': 'older',
      });
      await packs.loadInstalled();
    });
    await show(tester, const AuthorScreen(author: 'John Wesley'),
        size: const Size(420, 4000));
    expect(find.text('${missing().length + 2} works · 2 on your shelf'),
        findsOneWidget);
    for (final title in missing()) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.textContaining('Update · '), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
  });

  for (final scale in [1.0, 1.5]) {
    testWidgets('fits a 320 px phone at $scale', (tester) async {
      for (final author in [
        'John Wesley',
        'Caius',
        'Johann Joseph Ignaz von Döllinger',
        'Evangelical Lutheran Synod of Missouri, Ohio, and Other States',
      ]) {
        await show(tester, AuthorScreen(key: ValueKey(author), author: author),
            size: const Size(320, 568), textScale: scale);
        for (var i = 0; i < 12; i++) {
          await tester.drag(
              find.byType(Scrollable).first, const Offset(0, -400));
          await tester.pump();
        }
      }
    });
  }

  group('the way to it', () {
    testWidgets('from the Library, typing a name, on the shelf or not',
        (tester) async {
      final rows = find.widgetWithIcon(ListTile, AppIcons.scopeAuthor);
      await show(tester, const ReadScreen());
      expect(rows, findsNothing);
      // Too many Johns to list over the shelf.
      await tester.enterText(find.byType(TextField), 'john');
      await tester.pump();
      expect(rows, findsNothing);
      await tester.enterText(find.byType(TextField), 'martin luther');
      await tester.pump();
      expect(rows, findsOneWidget);
      expect(find.text('The Large Catechism'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'eusebius');
      await tester.pump();
      expect(find.text('An empty shelf'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Eusebius of Caesarea'));
      await settle(tester);
      expect(
          tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Eusebius of Caesarea');
    });

    testWidgets('from a shelf row\'s long press', (tester) async {
      await show(tester, const ReadScreen());
      await tester.enterText(find.byType(TextField), 'large catechism');
      await tester.pump();
      await tester.longPress(find.text('The Large Catechism'));
      await settle(tester);
      await tester.tap(find.text('Works by Martin Luther'));
      await settle(tester);
      expect(tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Martin Luther');
    });

    testWidgets('from a passage', (tester) async {
      await show(tester,
          ContentDetailScreen(contentId: idOf('The Large Catechism') * 10));
      await tester.tap(find.text('Works by Martin Luther'));
      await settle(tester);
      expect(tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Martin Luther');
    });

    testWidgets('from a work the library records no author for',
        (tester) async {
      const title = "Luther's Small Catechism";
      await tester.runAsync(
          () => work(title, null, 2, 'We should fear and love God.'));
      await show(tester, const ReadScreen());
      await tester.enterText(find.byType(TextField), 'small catechism');
      await tester.pump();
      await tester.longPress(find.text(title));
      await settle(tester);
      expect(find.text('Search within Martin Luther'), findsOneWidget);
      await tester.tap(find.text('Works by Martin Luther'));
      await settle(tester);
      expect(tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Martin Luther');
    });

    testWidgets('from a passage of one', (tester) async {
      const title = "Luther's Small Catechism";
      await tester.runAsync(
          () => work(title, null, 2, 'We should fear and love God.'));
      await show(tester, ContentDetailScreen(contentId: idOf(title) * 10));
      await tester.tap(find.text('Works by Martin Luther'));
      await settle(tester);
      expect(tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Martin Luther');
    });

    testWidgets('from a pack\'s page, over their works', (tester) async {
      final pack = packs.manifest!.collections
          .firstWhere((c) => c.id == 'tradition-holiness');
      await show(tester, PackDetailScreen(pack: pack));
      await tester.tap(find.text('CHARLES G. FINNEY'));
      await settle(tester);
      expect(tester.widget<AuthorScreen>(find.byType(AuthorScreen)).author,
          'Charles G. Finney');
    });
  });

  testWidgets('its search runs in the Library, kept to the author',
      (tester) async {
    await show(tester, const MainScreen());
    final context = tester.element(find.byType(MainScreen));
    openAuthor(context, 'John Wesley');
    await settle(tester);
    await tester.enterText(
        find.descendant(
            of: find.byType(AuthorScreen), matching: find.byType(TextField)),
        'grace');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);

    expect(find.byType(AuthorScreen), findsNothing);
    expect(find.text('Within John Wesley'), findsOneWidget);
    expect(
        tester.widget<LibraryScopeChip>(find.byType(LibraryScopeChip)).scope!
            .sourceIds,
        [idOf('An Address to the Clergy'), idOf('The Character of a Methodist')]);
    expect(find.textContaining('Section one of The Character of a Methodist'),
        findsOneWidget);
    expect(find.textContaining('The Large Catechism'), findsNothing);
  });
}

/// A manifest offering every collection in [catalogue], as the published one
/// does.
String _manifestFor(PackCatalogue catalogue) => jsonEncode({
      'corpusVersion': 1,
      'idSpace': DatabaseService.idSpace,
      'fragments': [
        for (final id in catalogue.fragments.keys)
          {'id': id, 'file': '$id.db.gz', 'bytes': 5300000, 'sha256': 'x'},
      ],
      'collections': [
        for (final MapEntry(key: id, value: pack) in catalogue.packs.entries)
          {
            'id': id,
            'name': pack.name,
            'description': '',
            'kind': CollectionKind.other.name,
            'fragments': pack.fragments,
          },
      ],
    });
