import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/screens/note_editor_screen.dart';
import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/user_database.dart';

/// What a reader writes about a passage has to outlast everything they can do
/// while writing it: going to look at the passage, going back, and a database
/// that will not take it.
void main() {
  late Database corpus;
  late Database userDb;
  late AnnotationService annotations;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    corpus = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    // Enough of the corpus for the passage screen to look and find nothing.
    await corpus.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT, branch_id INTEGER, sort_order INTEGER)');
    await corpus.execute(
        'CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    userDb = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    await UserDatabase.useForTesting(userDb);
    annotations = AnnotationService();
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await userDb.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 8; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the editor over a plain screen, as a new note from a selection.
  Future<void> openNew(WidgetTester tester) async {
    final note = (await tester.runAsync(() => annotations.createNote(
        contentUnitId: 90,
        charStart: 0,
        charEnd: 7,
        quote: 'Baptism',
        reference: 'Book I')))!;
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<DatabaseService>.value(
            value: DatabaseService()..useForTesting(corpus)),
        ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => NoteEditorScreen(note: note))),
            child: const Text('Write'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Write'));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Future<List<Note>> stored(WidgetTester tester) async =>
      (await tester.runAsync(annotations.allNotes))!;

  testWidgets('a note never written in is not kept', (tester) async {
    await openNew(tester);
    await back(tester);
    expect(find.text('Write'), findsOneWidget);
    expect(await stored(tester), isEmpty);
  });

  testWidgets('looking at the passage first does not lose the note',
      (tester) async {
    await openNew(tester);
    await tester.tap(find.text('Open passage'));
    await settle(tester);
    await back(tester);
    expect(find.byType(NoteEditorScreen), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Compare with Trent.');
    await tester.pump();
    await back(tester);
    expect(find.text('Write'), findsOneWidget);
    expect((await stored(tester)).single.body, 'Compare with Trent.');
  });

  testWidgets('a note that cannot be saved stays open', (tester) async {
    await openNew(tester);
    await tester.enterText(find.byType(TextField), 'Compare with Trent.');
    await tester.pump();
    await tester.runAsync(() => userDb.execute(
        "CREATE TRIGGER full BEFORE UPDATE ON notes "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END"));
    await back(tester);
    expect(find.text('This note could not be saved'), findsOneWidget);

    await tester.tap(find.text('Keep editing'));
    await settle(tester);
    expect(find.text('Compare with Trent.'), findsOneWidget);

    await tester.runAsync(() => userDb.execute('DROP TRIGGER full'));
    await back(tester);
    expect(find.text('Write'), findsOneWidget);
    expect((await stored(tester)).single.body, 'Compare with Trent.');
  });

  testWidgets('a note put back keeps where it stood', (tester) async {
    final note = (await tester.runAsync(() => annotations.createNote(
        contentUnitId: 90, quote: 'Baptism', unplaced: true)))!;
    expect(note.unplaced, isTrue);
    final waiting = (await tester.runAsync(() => annotations.createNote(
        contentUnitId: 90, quote: 'Baptism', needsPlacement: true)))!;
    expect((waiting.unplaced, waiting.needsPlacement), (false, true));
  });
}
