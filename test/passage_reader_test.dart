import 'package:council/src/reader/passage_action_bar.dart';
import 'package:council/src/reader/passage_reader.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/screens/chat_history_screen.dart';
import 'package:council/src/screens/notes_screen.dart';
import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/bookmark_service.dart';
import 'package:council/src/services/chat_history_service.dart';
import 'package:council/src/services/user_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Selecting verses and acting on them, driven through the real widget.
///
/// The interesting failures here are not in the segmentation — that has its
/// own suite — but in the wiring: that a tap reaches the right verse, that the
/// toolbar appears and goes away again, and that choosing a colour writes
/// something that is still there when the passage is opened next.
void main() {
  late Database db;
  late AnnotationService annotations;

  const genesis = '1. In the beginning God created the heaven and the earth.\n'
      '2. And the earth was without form, and void.\n'
      '3. And God said, Let there be light: and there was light.\n';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await UserDatabase.useForTesting(db);
    annotations = AnnotationService();
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await db.close();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PassageReader(
            contentUnitId: 23558,
            content: genesis,
            unitTitle: 'Genesis 1',
            sourceTitle: 'The Holy Bible: King James Version',
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tapVerse(WidgetTester tester, String fragment) async {
    await tester.tapOnText(find.textRange.ofSubstring(fragment));
    await tester.pumpAndSettle();
  }

  /// Let a database read or write that the widget started actually run.
  ///
  /// `testWidgets` drives a fake clock, and sqflite's work completes on the
  /// real event loop — so without turning the real loop here, every query the
  /// UI kicks off simply never finishes and the test hangs rather than fails.
  ///
  /// Alternated rather than done once, because a screen typically issues
  /// several queries in turn and each one's `setState` only lands on the next
  /// pump — and pumped a fixed number of frames rather than settled, because a
  /// screen that is still loading is showing a spinner, and a spinner never
  /// settles.
  Future<void> settleDatabase(WidgetTester tester) async {
    for (var round = 0; round < 6; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('no toolbar until something is selected', (tester) async {
    await open(tester);
    expect(find.byType(PassageActionBar), findsNothing);
  });

  testWidgets('tapping a verse raises the toolbar', (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');

    expect(find.byType(PassageActionBar), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('tapping a second verse extends the selection', (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');
    await tapVerse(tester, 'without form');

    expect(
      tester.widget<PassageActionBar>(find.byType(PassageActionBar)).count,
      2,
    );
    expect(
      tester.widget<PassageActionBar>(find.byType(PassageActionBar)).noun,
      'verses',
    );
  });

  testWidgets('tapping a selected verse again deselects it', (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');
    await tapVerse(tester, 'In the beginning');

    expect(find.byType(PassageActionBar), findsNothing);
  });

  testWidgets('dismissing clears the selection', (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(PassageActionBar), findsNothing);
  });

  testWidgets('the toolbar gets out of the way of the colour sheet',
      (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');

    await tester.tap(find.byIcon(Icons.palette_outlined));
    await tester.pumpAndSettle();

    // The toolbar lives in the overlay, above every route, so if it is still
    // built while the sheet is up it is sitting on top of the swatches.
    expect(find.text('Highlight 1 verse'), findsOneWidget);
    expect(find.byType(PassageActionBar), findsNothing);

    // Backing out of the sheet leaves the selection, so the toolbar returns.
    await tester.tapAt(const Offset(400, 40));
    await tester.pumpAndSettle();
    expect(find.byType(PassageActionBar), findsOneWidget);
  });

  testWidgets('choosing a colour writes a highlight over what was picked',
      (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');
    await tapVerse(tester, 'without form');

    await tester.tap(find.byIcon(Icons.palette_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
    await settleDatabase(tester);

    final stored =
        await tester.runAsync(() => annotations.highlightsFor(23558));
    expect(stored, hasLength(1));
    expect(stored!.single.colour, 'yellow');
    expect(stored.single.reference, 'Genesis 1:1, 2');
    expect(
      stored.single.quote,
      'In the beginning God created the heaven and the earth. '
      'And the earth was without form, and void.',
    );

    // Acting on the selection also ends it.
    expect(find.byType(PassageActionBar), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('a mark whose words have gone is left alone', (tester) async {
    // Its old offsets fall on verse 1, which it was never made on.
    final lost = await tester.runAsync(() => annotations.addHighlight(
        contentUnitId: 23558,
        charStart: 0,
        charEnd: 40,
        colour: 'green',
        quote: 'Words that a correction took out of the passage altogether.'));
    await open(tester);
    await settleDatabase(tester);
    await tapVerse(tester, 'In the beginning');
    await tester.tap(find.byIcon(Icons.palette_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
    await settleDatabase(tester);

    final stored =
        await tester.runAsync(() => annotations.highlightsFor(23558));
    expect(stored!.map((h) => h.colour).toSet(), {'green', 'yellow'});
    expect(stored.map((h) => h.id), contains(lost!.id));
  }, timeout: const Timeout(Duration(seconds: 60)));

  group('marks made before a correction, recoloured after it', () {
    // Lines of the Geneva Bible as readers marked them and as corrected. The
    // quote alone takes the first mark for verses 20 and 21 together, and
    // finds the second nowhere: only the reference says where they are.
    const altar = '20. Then Noah built an altar to the Lord and tooke of euery '
        'cleane beast, and of euery cleane foule, and offered burnt offerings '
        'vpon the altar.\n';
    const sauour = '21. And the Lord smelled a sauour of rest, and the Lord '
        'said in his heart, I will hencefoorth curse the ground no more for '
        'mans cause: for the imagination of mans heart is euill, euen from his '
        'youth: neither will I smite any more all things liuing, as I haue '
        'done.';
    const colossians = '2. Continue in prayer, and watch in the same with '
        'thankesgiuing,\n'
        '3. Praying also for vs, that God may open vnto vs the doore of '
        'vtterance, to speake ye mysterie of Christ: wherefore I am also in '
        'bonds,\n'
        '18. The salutation by the hand of me Paul. Remember my bands. Grace '
        'be with you, Amen.';

    /// Marks [verses] of [before] green, opens [after] and colours the verse
    /// that [tapped] is in yellow. Returns the marks stored then.
    Future<List<Highlight>> recolour(
      WidgetTester tester, {
      required String title,
      required String before,
      required String after,
      required List<int> verses,
      required String tapped,
    }) async {
      final segments = segmentPassage(before).segments;
      final marked = [for (final index in verses) segments[index]];
      await tester.runAsync(() => annotations.addHighlight(
          contentUnitId: 23558,
          charStart: marked.first.start,
          charEnd: marked.last.end,
          colour: 'green',
          quote: marked.map((s) => s.text).join(' '),
          unitTitle: title,
          reference: '$title:${marked.map((s) => s.number).join(', ')}'));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PassageReader(
                contentUnitId: 23558, content: after, unitTitle: title),
          ),
        ),
      ));
      await settleDatabase(tester);
      await tapVerse(tester, tapped);
      await tester.tap(find.byIcon(Icons.palette_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
      await settleDatabase(tester);
      return (await tester.runAsync(() => annotations.highlightsFor(23558)))!;
    }

    testWidgets('leaves the mark on the next verse alone', (tester) async {
      final stored = await recolour(tester,
          title: 'Genesis 8',
          before: altar + sauour.replaceFirst('smelled', 'smellled'),
          after: altar + sauour,
          verses: [1],
          tapped: 'Noah built an altar');
      expect(stored.map((h) => (h.colour, h.reference)),
          [('yellow', 'Genesis 8:20'), ('green', 'Genesis 8:21')]);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testWidgets('replaces the mark the page shows there', (tester) async {
      final stored = await recolour(tester,
          title: 'Colossians 4',
          before: '${colossians.replaceFirst('same', 'fame')} ‘Written from '
              'Rome to the Colossians, and sent by Tychicus, and Onesimus.’',
          after: colossians,
          verses: [0, 2],
          tapped: 'Continue in prayer');
      expect(stored.map((h) => (h.colour, h.reference)),
          [('yellow', 'Colossians 4:2')]);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  testWidgets('a highlight that can\'t be saved says so and keeps the verse',
      (tester) async {
    await tester.runAsync(() => db.execute(
        "CREATE TRIGGER full BEFORE INSERT ON highlights "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END"));
    await open(tester);
    await tapVerse(tester, 'In the beginning');
    await tester.tap(find.byIcon(Icons.palette_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('highlight-swatch-yellow')));
    await settleDatabase(tester);

    expect(find.text('The highlight couldn’t be saved.'), findsOneWidget);
    expect(find.byType(PassageActionBar), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('the toolbar stands down for what opens over the page',
      (tester) async {
    await open(tester);
    await tapVerse(tester, 'In the beginning');
    final context = tester.element(find.byType(PassageReader));
    showModalBottomSheet<void>(
        context: context, builder: (_) => const Text('Contents'));
    await tester.pumpAndSettle();
    expect(find.text('Contents'), findsOneWidget);
    expect(find.byType(PassageActionBar), findsNothing);

    Navigator.pop(context);
    await tester.pumpAndSettle();
    expect(find.byType(PassageActionBar), findsOneWidget);
  });

  testWidgets('the note button stores the quotation with its reference',
      (tester) async {
    await open(tester);
    await tapVerse(tester, 'Let there be light');

    await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
    await settleDatabase(tester);

    final notes = await tester.runAsync(() => annotations.allNotes());
    expect(notes, hasLength(1));
    expect(notes!.single.reference, 'Genesis 1:3');
    expect(notes.single.quote, startsWith('And God said'));
    expect(notes.single.sourceTitle, 'The Holy Bible: King James Version');
    // Opened straight into the editor, ready to be written in.
    expect(find.text('Your thoughts on this passage…'), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 60)));

  group('the lists these feed', () {
    testWidgets('Notes shows both kinds, newest first', (tester) async {
      await tester.runAsync(() async {
        await annotations.createNote(
          contentUnitId: 546,
          quote: 'We believe and confess…',
          body: 'Compare with Trent, session VI.',
          reference: 'Of the Holy Scripture',
          sourceTitle: 'Second Helvetic Confession',
        );
        await annotations.addHighlight(
          contentUnitId: 23558,
          charStart: 0,
          charEnd: 57,
          colour: 'green',
          quote: 'In the beginning God created the heaven and the earth.',
          reference: 'Genesis 1:1',
        );
      });

      await tester.pumpWidget(const MaterialApp(home: NotesScreen()));
      await settleDatabase(tester);

      expect(find.text('Compare with Trent, session VI.'), findsOneWidget);
      expect(find.textContaining('Of the Holy Scripture'), findsWidgets);

      await tester.tap(find.text('Highlights'));
      await tester.pumpAndSettle();
      expect(find.textContaining('In the beginning'), findsOneWidget);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testWidgets('Notes says what to do when there is nothing in it',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: NotesScreen()));
      await settleDatabase(tester);
      expect(find.text('No notes yet'), findsOneWidget);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testWidgets(
        'Unplaced highlights and bookmarks can be deleted after confirmation',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final bookmarks = BookmarkService();
      final highlightId = await tester.runAsync(() async {
        final highlight = await annotations.addHighlight(
          contentUnitId: 11,
          charStart: 0,
          charEnd: 14,
          colour: 'yellow',
          quote: 'A lost passage',
          sourceTitle: 'A work',
        );
        await db.update('highlights', {'unplaced': 1},
            where: 'id = ?', whereArgs: [highlight.id]);
        await db.insert('unplaced_bookmarks', {
          'content_unit_id': 11,
          'title': 'An archived bookmark',
          'source_title': 'A work',
          'added_at': '2026-12-20T12:00:00.000',
        });
        await bookmarks.addBookmark(
            contentId: 11, title: 'Active bookmark', source: 'Another work');
        return highlight.id;
      });

      await tester.pumpWidget(const MaterialApp(home: NotesScreen()));
      await settleDatabase(tester);
      await tester.tap(find.text('Unplaced'));
      await tester.pumpAndSettle();

      final highlight = find.byKey(ValueKey('unplaced-highlight-$highlightId'));
      final bookmark = find.byKey(const ValueKey('unplaced-bookmark-11'));
      expect(highlight, findsOneWidget);
      expect(bookmark, findsOneWidget);

      Future<void> swipe(Finder row) async {
        await tester.drag(row, const Offset(-520, 0));
        await tester.pumpAndSettle();
        expect(find.text('Delete?'), findsOneWidget);
      }

      await swipe(highlight);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(highlight, findsOneWidget);

      await swipe(highlight);
      await tester.tap(find.text('Delete'));
      await settleDatabase(tester);
      expect(highlight, findsNothing);
      expect(bookmark, findsOneWidget);

      await swipe(bookmark);
      await tester.tap(find.text('Delete'));
      await settleDatabase(tester);

      expect(find.text('No unplaced entries'), findsOneWidget);
      await tester.runAsync(() async {
        expect(await annotations.allHighlights(unplaced: true), isEmpty);
        expect(await bookmarks.unplacedBookmarks(), isEmpty);
        expect(await bookmarks.isBookmarked(11), isTrue);
      });
    });

    testWidgets('Chat history lists a thread and hands its id back',
        (tester) async {
      final history = ChatHistoryService();
      final conversation = await tester.runAsync(() async {
        final created =
            await history.createConversation(title: 'What is grace?');
        await history.addMessage(
            conversationId: created.id, isUser: true, text: 'What is grace?');
        await history.addMessage(
            conversationId: created.id,
            isUser: false,
            text: 'Augustine calls it prevenient.');
        return created;
      });

      int? chosen;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              chosen = await Navigator.push<int>(
                context,
                MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
              );
            },
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await settleDatabase(tester);

      expect(find.text('What is grace?'), findsOneWidget);
      expect(find.text('Augustine calls it prevenient.'), findsOneWidget);

      await tester.tap(find.text('What is grace?'));
      await tester.pumpAndSettle();
      // Handed back rather than opened here, so the Ask tab owns the thread.
      expect(chosen, conversation!.id);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  testWidgets('marks the words being read aloud, and a tap still selects',
      (tester) async {
    // "God created the heaven" in verse 1, by offset into the content.
    final start = genesis.indexOf('God created');
    final end = genesis.indexOf(' and the earth.');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PassageReader(
            contentUnitId: 23558,
            content: genesis,
            unitTitle: 'Genesis 1',
            sourceTitle: 'The Holy Bible: King James Version',
            speakingStart: start,
            speakingEnd: end,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final rich = tester.widget<RichText>(find.byType(RichText).first);
    final marked = <String>[];
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.style?.background != null) {
        marked.add(span.text ?? '');
      }
      return true;
    });
    expect(marked, ['God created the heaven']);

    // The marked words still belong to verse 1: a tap on them selects it.
    await tapVerse(tester, 'created the heaven');
    expect(find.byType(PassageActionBar), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });
}
