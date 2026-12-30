import 'package:council/src/reader/passage_action_bar.dart';
import 'package:council/src/reader/passage_reader.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/screens/content_detail_screen.dart';
import 'package:council/src/screens/source_reader_screen.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/proof_texts.dart';
import 'package:council/src/speech/read_aloud_player.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/widgets/proof_text_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Proof texts on the page: what a tap, a long press, a selection, a screen
/// reader and Read Aloud do with one. Which words are citations is held by
/// `proof_texts_golden_test.dart`.
void main() {
  late Database corpus;
  late Database user;
  late DatabaseService db;

  const article = 'We are justified by faith alone. (Romans 3:28; John 16:13, '
      '16) It is not of ourselves.\n\n'
      '( Romans 3:28; Romans 5:1 )';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> memory() => databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    corpus = await memory();
    user = await memory();
    await UserDatabase.useForTesting(user);
    await corpus.execute('CREATE TABLE source_types '
        '(id INTEGER PRIMARY KEY, slug TEXT, name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'slug TEXT, title TEXT, author TEXT, date_composed TEXT, '
        'source_url TEXT, license TEXT, tradition_id INTEGER, '
        'source_type_id INTEGER)');
    await corpus.execute(
        'CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, unit_number INTEGER, '
        'title TEXT, content TEXT, unit_type TEXT)');
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'name TEXT, slug TEXT, category TEXT)');
    await corpus.execute(
        'CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER)');
    await corpus.insert(
        'source_types', {'id': 1, 'slug': 'scripture', 'name': 'Scripture'});
    await corpus.insert(
        'source_types', {'id': 2, 'slug': 'confession', 'name': 'Confession'});
    await corpus.insert('sources', {
      'id': 1,
      'slug': 'the-holy-bible-king-james-version',
      'title': 'The Holy Bible: King James Version',
      'source_type_id': 1,
    });
    await corpus.insert('sources', {
      'id': 2,
      'slug': 'a-confession',
      'title': 'A Confession',
      'source_type_id': 2,
    });
    for (final (id, work, title, content) in [
      (
        10,
        1,
        'Romans 3',
        '27. Where is boasting then?\n28. Therefore we conclude that a man is '
            'justified by faith.\n29. Is he the God of the Jews only?\n'
      ),
      (
        11,
        1,
        'John 16',
        '13. Howbeit when he, the Spirit of truth, is come.\n14. He shall '
            'glorify me.\n15. All things that the Father hath are mine.\n'
            '16. A little while.\n'
      ),
      (20, 2, 'Of Justification', article),
    ]) {
      await corpus.insert('content_units', {
        'id': id,
        'source_id': work,
        'sequence': id,
        'title': title,
        'content': content,
        'unit_type': 'chapter',
      });
    }
    db = DatabaseService()..useForTesting(corpus);
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await user.close();
  });

  /// Lets the database, which runs on the real clock, answer.
  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 8; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<DatabaseService>.value(value: db),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => ReadAloudPlayer(engines: [])),
      ],
      child: MaterialApp(home: home),
    ));
    await settle(tester);
  }

  Future<void> open(WidgetTester tester,
          {String content = article,
          ProofTextStyle? style = const ProofTextStyle(),
          int? speakingStart,
          int? speakingEnd}) =>
      show(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: PassageReader(
              contentUnitId: 20,
              content: content,
              unitTitle: 'Of Justification',
              sourceTitle: 'A Confession',
              proofTexts: style,
              speakingStart: speakingStart,
              speakingEnd: speakingEnd,
            ),
          ),
        ),
      );

  /// The passage's own text. (`find.textRange` looks at what a screen reader
  /// is told, which isn't the words of a citation.)
  RenderParagraph page(WidgetTester tester) => tester
      .renderObjectList<RenderParagraph>(find.descendant(
          of: find.byType(PassageReader), matching: find.byType(RichText)))
      .first;

  Offset placeOf(WidgetTester tester, String words, {bool last = false}) {
    final paragraph = page(tester);
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final at = last ? text.lastIndexOf(words) : text.indexOf(words);
    expect(at, isNonNegative, reason: words);
    final box = paragraph.getBoxesForSelection(TextSelection(
        baseOffset: at, extentOffset: at + words.length));
    return paragraph.localToGlobal(box.first.toRect().center);
  }

  Future<void> tapWords(WidgetTester tester, String words) async {
    await tester.tapAt(placeOf(tester, words));
    await settle(tester);
  }

  /// The runs of the passage's text, as they are painted.
  List<TextSpan> runs(WidgetTester tester) {
    final found = <TextSpan>[];
    page(tester).text.visitChildren((span) {
      if (span is TextSpan && (span.text ?? '').isNotEmpty) found.add(span);
      return true;
    });
    return found;
  }

  testWidgets('a tap opens the verse and leaves the page as it was',
      (tester) async {
    await open(tester);
    await tapWords(tester, 'Romans 3:28');

    expect(find.byType(ProofTextSheet), findsOneWidget);
    expect(find.text('Romans 3:28'), findsOneWidget);
    expect(find.textContaining('Therefore we conclude'), findsOneWidget);
    expect(find.textContaining('Where is boasting'), findsNothing);
    expect(find.text('The Holy Bible: King James Version'), findsOneWidget);
    expect(find.byType(PassageActionBar), findsNothing);

    await tester.tapAt(const Offset(400, 20));
    await settle(tester);
    expect(find.byType(ProofTextSheet), findsNothing);
    expect(find.byType(PassageReader), findsOneWidget);
  });

  testWidgets('verses apart are both shown, numbered', (tester) async {
    await open(tester);
    await tapWords(tester, 'John 16:13');

    expect(find.text('John 16:13, 16'), findsOneWidget);
    expect(find.textContaining('Howbeit when he'), findsOneWidget);
    expect(find.textContaining('A little while'), findsOneWidget);
    expect(find.textContaining('He shall glorify'), findsNothing);
    expect(find.textContaining('verse 13. '), findsOneWidget);
  });

  testWidgets('a verse the chapter hasn\'t got says so', (tester) async {
    await open(tester, content: 'It is written, Romans 3:99.');
    await tapWords(tester, 'Romans 3:99');
    expect(find.textContaining('has no Romans 3:99'), findsOneWidget);
    expect(find.text('Read in context'), findsOneWidget);
  });

  testWidgets('a book no Bible here has says which would', (tester) async {
    await open(tester, content: 'It is written, Sirach 15:14.');
    await tapWords(tester, 'Sirach 15:14');
    expect(find.textContaining('Sirach isn\u2019t in the King James Version'),
        findsOneWidget);
    expect(find.textContaining('The World English Bible, '), findsOneWidget);
    expect(find.text('Read in context'), findsNothing);
  });

  testWidgets('the words around still select', (tester) async {
    await open(tester);
    await tapWords(tester, 'justified by faith');
    expect(find.byType(PassageActionBar), findsOneWidget);
    expect(find.byType(ProofTextSheet), findsNothing);
  });

  testWidgets('while something is selected, a citation selects too',
      (tester) async {
    await open(tester);
    await tapWords(tester, 'justified by faith');
    await tapWords(tester, 'Romans 5:1');
    expect(find.byType(ProofTextSheet), findsNothing);
    expect(
        tester.widget<PassageActionBar>(find.byType(PassageActionBar)).count,
        2);
  });

  testWidgets('a long press selects a paragraph that is all citations',
      (tester) async {
    await open(tester);
    await tester.longPressAt(placeOf(tester, 'Romans 3:28', last: true));
    await settle(tester);
    expect(
        tester.widget<PassageActionBar>(find.byType(PassageActionBar)).count,
        1);
    // The paragraph pressed, not the first.
    await tester.tap(find.byIcon(Icons.palette_outlined));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
    await settle(tester);
    final saved = await tester.runAsync(() => user.query('highlights'));
    expect(saved!.single['quote'], '( Romans 3:28; Romans 5:1 )');
    expect(find.byType(ProofTextSheet), findsNothing);
  });

  testWidgets('a highlight over a citation keeps the offsets it always had',
      (tester) async {
    await open(tester);
    await tapWords(tester, 'justified by faith');
    await tapWords(tester, 'Romans 5:1');
    await tester.tap(find.byIcon(Icons.palette_outlined));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
    await settle(tester);

    final saved = await tester.runAsync(() => user.query('highlights'));
    await open(tester, style: null);
    expect(saved, hasLength(1));
    final row = saved!.single;
    final (start, end) = (row['char_start'] as int, row['char_end'] as int);
    expect(start, 0);
    expect(end, article.length);
  });

  testWidgets('citations are in the accent, and nothing else is',
      (tester) async {
    await open(tester);
    final accent = Theme.of(tester.element(find.byType(PassageReader)))
        .colorScheme
        .primary;
    expect([
      for (final run in runs(tester))
        if (run.style?.color == accent) run.text
    ], [
      'Romans 3:28',
      'John 16:13, 16',
      'Romans 3:28',
      'Romans 5:1',
    ]);
    // The text itself is untouched: offsets are counted in it.
    expect(runs(tester).map((r) => r.text).join(),
        contains('(Romans 3:28; John 16:13, 16)'));
  });

  testWidgets('without a style nothing opens', (tester) async {
    await open(tester, style: null);
    await tapWords(tester, 'Romans 3:28');
    expect(find.byType(ProofTextSheet), findsNothing);
    expect(find.byType(PassageActionBar), findsOneWidget);
  });

  testWidgets('Read Aloud marks its words across a citation', (tester) async {
    const text = 'As it is said, Rom. iii. 28. By faith.';
    await open(tester,
        content: text,
        speakingStart: text.indexOf('said'),
        speakingEnd: text.indexOf('iii'));
    expect(
        runs(tester)
            .where((r) => r.style?.background != null)
            .map((r) => r.text)
            .join(),
        'said, Rom. ');
    await tapWords(tester, 'Rom. ');
    expect(find.byType(ProofTextSheet), findsOneWidget);
  });

  testWidgets('a screen reader hears each citation in full, and can open it',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    await open(tester, content: 'By faith, Rom. iii. 28; v. 1. And so on.');

    expect(find.semantics.byLabel('Romans 3:28'), findsOne);
    expect(find.semantics.byLabel('Romans 5:1'), findsOne);

    tester.semantics.tap(find.semantics.byLabel('Romans 3:28'));
    await settle(tester);
    expect(find.byType(ProofTextSheet), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a citation in two sentences is read out once, whole',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    // A long paragraph is cut at its sentences, and "Rom. XII" looks like the
    // end of one.
    final text = '${'We are members one of another. ' * 30}'
        'Paul says so, Rom. XII. 3. By faith.';
    await open(tester, content: text);
    final proof = ProofTexts.find(text, const ProofTextStyle()).single;
    expect(
        segmentPassage(text)
            .segments
            .where((s) => s.overlaps(proof.start, proof.end)),
        hasLength(2));
    expect(find.semantics.byLabel('Romans 12:3'), findsOne);
    expect(
        find.semantics.byPredicate((node) =>
            node.label.trim().isEmpty &&
            node.getSemanticsData().hasAction(SemanticsAction.tap)),
        findsNothing);
    semantics.dispose();
  });

  testWidgets('the work\'s own page opens them, and comes back to its place',
      (tester) async {
    // The reader left the Bible at its second chapter, John 16.
    SharedPreferences.setMockInitialValues({'reading_position_1': 1});
    await show(tester,
        const SourceReaderScreen(sourceId: 2, title: 'A Confession'));
    await tapWords(tester, 'Romans 3:28');
    expect(find.byType(ProofTextSheet), findsOneWidget);

    await tester.tap(find.text('Read in context'));
    await settle(tester);
    expect(find.byType(ProofTextSheet), findsNothing);
    expect(find.textContaining('Where is boasting'), findsOneWidget);

    // The Bible's own place isn't moved by a look at one verse.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('reading_position_1'), 1);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    expect(find.textContaining('not of ourselves'), findsOneWidget);
  });

  testWidgets('the passage on its own opens them too', (tester) async {
    await show(tester, const ContentDetailScreen(contentId: 20));
    await tapWords(tester, 'Romans 3:28');
    expect(find.byType(ProofTextSheet), findsOneWidget);
  });
}
