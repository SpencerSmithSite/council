import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/screens/chat_screen.dart';
import 'package:council/src/services/chat_history_service.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/inference/inference_backend.dart';
import 'package:council/src/services/inference/inference_provider.dart';
import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:council/src/services/packs/pack_provider.dart';
import 'package:council/src/services/packs/pack_service.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/theme/floating_controls.dart';
import 'package:council/src/services/user_database.dart';

/// Ask answers "is this quote real?" above the answer and labels each
/// citation Exact or Close, as Search does (AskQuoteCheck has the rules).
///
/// A line pinned on Luther that the library holds word for word in Augustine
/// and in a later sermon quoting him: the card says it is Augustine's, and
/// his passage is among what the model is given.
class _ScriptedBackend implements InferenceBackend {
  _ScriptedBackend(this.controller, this.prompts);

  final StreamController<String> controller;
  final List<String> prompts;

  @override
  String get id => 'scripted';
  @override
  String get displayName => 'Scripted';
  @override
  String get description => 'A backend a test drives by hand.';
  @override
  bool get isPrivate => true;
  @override
  int get contextBudgetChars => 4000;
  @override
  Future<BackendStatus> checkStatus() async => const BackendStatus.available();
  @override
  Stream<String> generate({required String prompt, String? system}) {
    prompts.add(prompt);
    return controller.stream;
  }

  @override
  Future<List<String>> availableModels() async => const [];
  @override
  void dispose() {}
}

void main() {
  late Database corpus;
  late Database userDb;
  late DatabaseService db;
  late PackProvider packs;
  late StreamController<String> tokens;
  late InferenceProvider inference;
  late List<String> prompts;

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
    await corpus.execute('CREATE VIRTUAL TABLE content_fts USING fts5('
        'content, title, content=content_units, content_rowid=id)');
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'slug TEXT, name TEXT)');
    await corpus.execute('CREATE TABLE content_tags ('
        'content_unit_id INTEGER, tag_id INTEGER)');
    await corpus.execute('CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, '
        'content_unit_id INTEGER, sequence INTEGER, char_start INTEGER, '
        'char_end INTEGER)');
    await corpus.execute('CREATE TABLE chunk_embeddings ('
        'chunk_id INTEGER PRIMARY KEY, vector BLOB)');
    await PackService.createTables(corpus);

    const sources = [
      (1, 'Sermons', 'Charles Spurgeon', '1880'),
      (2, 'The Confessions', 'Augustine of Hippo', 'c. 397'),
      (3, 'Table Talk', 'Martin Luther', '1566'),
    ];
    for (final (id, title, author, date) in sources) {
      await corpus.insert('sources', {
        'id': id,
        'title': title,
        'author': author,
        'date_composed': date,
        'source_url': 'https://example.org/$id',
      });
    }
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
        'The heart is never restless where the Word is heard.'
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

    tokens = StreamController<String>();
    prompts = [];
    inference = InferenceProvider()
      ..useBackendForTesting(_ScriptedBackend(tokens, prompts));
  });

  tearDown(() async {
    if (!tokens.isClosed) await tokens.close();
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

  Future<void> ask(WidgetTester tester, String question) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<DatabaseService>.value(value: db),
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(),
        ),
        ChangeNotifierProvider<InferenceProvider>.value(value: inference),
        ChangeNotifierProvider<PackProvider>.value(value: packs),
      ],
      child: const MaterialApp(home: ChatScreen()),
    ));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, question);
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    await settle(tester);
    // The search takes as long as the computer it is on, and closing a stream
    // nobody listens to never ends.
    for (var round = 0; round < 60 && !tokens.hasListener; round++) {
      await settle(tester);
    }
    tokens.add('It is from the Confessions [1].');
    await tokens.close();
    await settle(tester);
  }

  testWidgets('a quoted line: the verdict above the answer, labels below',
      (tester) async {
    await ask(tester,
        'Did Luther really say "our heart is restless until it repose in Thee"?');

    expect(find.text('Is this quote real?'.toUpperCase()), findsOneWidget);
    expect(find.text('Word for word'), findsOneWidget);
    expect(find.text('Found in Augustine of Hippo, not Martin Luther.'),
        findsOneWidget);
    expect(find.text('Augustine of Hippo · The Confessions'), findsOneWidget);
    // The question names Luther, so the rest is his, and his doesn't hold it.
    // Augustine's is there because the line was looked for everywhere.
    expect(find.text('Exact'), findsOneWidget);
    expect(find.text('Sermons'), findsNothing);
    expect(find.text('Close'), findsNothing);

    // The model was given Augustine's words.
    expect(prompts.single,
        contains('The Confessions — Augustine of Hippo\nGreat art Thou'));

    // Stored with the answer, so the thread reopens the same.
    final stored = (await tester.runAsync(() async {
      final history = ChatHistoryService();
      final threads = await history.conversations();
      final messages = await history.messages(threads.single.id);
      return messages.where((m) => !m.isUser).single;
    }))!;
    final first = stored.citations.first;
    expect(first['match'], 'exact');
    expect((first['quoteCheck'] as Map)['kind'], 'exact');
    expect((first['quoteCheck'] as Map)['namedAuthor'], 'Martin Luther');
    final reopened = ChatMessage.fromStored(stored);
    expect(reopened.citations!.first.quoteCheck!.headline, 'Word for word');
    expect(jsonEncode(stored.citations), contains('"match":"exact"'));
  });

  testWidgets('a line pinned on an author who is not installed',
      (tester) async {
    // Luther's works aren't on the shelf, but the collections hold him, so
    // the line can still be said not to be his.
    await tester.runAsync(() async {
      await corpus.delete('content_units', where: 'source_id = 3');
      await corpus.delete('sources', where: 'id = 3');
      await corpus
          .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    });
    await ask(tester,
        'Did Luther really say "our heart is restless until it repose in Thee"?');

    expect(find.text('Found in Augustine of Hippo, not Martin Luther.'),
        findsOneWidget);
  });

  testWidgets('a question about a topic gets neither', (tester) async {
    await ask(tester, 'Why is the heart restless?');

    expect(find.text('Is this quote real?'.toUpperCase()), findsNothing);
    expect(find.text('Exact'), findsNothing);
    expect(find.text('Close'), findsNothing);
  });
}
