import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/bible_layout.dart';
import 'package:council/src/reader/passage_action_bar.dart';
import 'package:council/src/reader/passage_reader.dart';
import 'package:council/src/reader/poetry_line.dart';
import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/widgets/chapter_opening.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A chapter set as a page of a Bible (issue 307), through the real widget:
/// that the same words are there, that a verse is still a verse whatever lines
/// it runs over, and that marks made before the page was set this way are
/// still on their own words.
void main() {
  late Database db;
  late AnnotationService annotations;

  final golden =
      jsonDecode(File('shared/golden/layout/layout.json').readAsStringSync())
          as Map<String, dynamic>;
  Map<String, dynamic> chapter(String id) => (golden['cases'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((c) => c['id'] == id);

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

  Future<void> open(
    WidgetTester tester,
    String id, {
    bool set = true,
    (int, int)? speaking,
    ({int first, int? last})? marked,
    double textScale = 1,
    double width = 380,
  }) async {
    final c = chapter(id);
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: PassageReader(
            contentUnitId: 1,
            content: c['content'] as String,
            unitTitle: 'Psalms 23',
            sourceTitle: 'The Holy Bible: King James Version',
            biblePage: set,
            layout: ChapterLayout(c['check'] as String, c['breaks'] as String),
            speakingStart: speaking?.$1,
            speakingEnd: speaking?.$2,
            markedVerses: marked,
          ),
        ),
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// The words on the page with a colour behind them, or all of them.
  String words(WidgetTester tester, {required bool coloured}) {
    final out = StringBuffer();
    for (final rich in tester.widgetList<RichText>(find.descendant(
        of: find.byType(PassageReader), matching: find.byType(RichText)))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text != null &&
            // Not the numbers.
            span.style?.fontWeight != FontWeight.w600 &&
            span.style?.fontWeight != FontWeight.w700 &&
            (!coloured || span.style?.background != null)) {
          out.write('${span.text} ');
        }
        return true;
      });
    }
    return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  for (final id in ['ruth-1', 'psalm-23', 'luke-2']) {
    testWidgets('$id: the same words as before, in the same order',
        (tester) async {
      await open(tester, id, set: false);
      final before = words(tester, coloured: false);
      await open(tester, id);
      expect(words(tester, coloured: false), before);
      expect(before, isNotEmpty);
    });
  }

  for (final (id, from, to, why) in [
    ('psalm-23', 3, 3, 'a verse of three lines'),
    ('psalm-23', 1, 4, 'four verses of poetry'),
    ('ruth-1', 4, 5, 'two verses with a new paragraph between them'),
    ('luke-2', 12, 14, 'prose, then a song, then prose'),
  ]) {
    testWidgets('a highlight made before covers the same words: $why',
        (tester) async {
      final content = chapter(id)['content'] as String;
      final lines = content.split('\n');
      final start = lines.take(from).fold(0, (n, l) => n + l.length + 1);
      final end = start + lines.sublist(from, to + 1).join('\n').length;
      final quote = [
        for (final l in lines.sublist(from, to + 1))
          l.substring(l.indexOf(' ') + 1)
      ].join(' ');
      await tester.runAsync(() => annotations.addHighlight(
          contentUnitId: 1,
          charStart: start,
          charEnd: end,
          colour: 'green',
          quote: quote));
      await open(tester, id, set: false);
      expect(words(tester, coloured: true), quote);
      await open(tester, id);
      expect(words(tester, coloured: true), quote);
      // And at a size and width where every line of it turns over.
      await open(tester, id, textScale: 1.4, width: 320);
      expect(words(tester, coloured: true), quote);

      final stored = await tester.runAsync(() => annotations.highlightsFor(1));
      expect((stored!.single.charStart, stored.single.charEnd), (start, end));
    });
  }

  // The lines may turn over anywhere, so a test names the words that open one.
  testWidgets('any line of a verse selects the verse', (tester) async {
    for (final line in ['Yea, though', 'I will fear', 'thy rod']) {
      await open(tester, 'psalm-23');
      await tester.tapOnText(find.textRange.ofSubstring(line));
      await tester.pumpAndSettle();
      expect(
          tester.widget<PassageActionBar>(find.byType(PassageActionBar)).count,
          1);
      expect(words(tester, coloured: true),
          startsWith('Yea, though I walk through the valley'));
      expect(words(tester, coloured: true), endsWith('they comfort me.'));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets("a verse's number selects it, hung beside poetry or in prose",
      (tester) async {
    for (final (id, number) in [('psalm-23', '4'), ('ruth-1', '4\u202F')]) {
      await open(tester, id);
      TextSpan? found;
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan && span.text == number) found = span;
          return true;
        });
      }
      (found!.recognizer! as TapGestureRecognizer).onTap!();
      await tester.pumpAndSettle();
      expect(find.byType(PassageActionBar), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a screen reader hears a verse at a time, once', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, 'psalm-23');
    final heard = <String>[];
    void listen(SemanticsNode node) {
      final label = node.label.trim();
      if (label.isNotEmpty) heard.add(label);
      node.visitChildren((child) {
        listen(child);
        return true;
      });
    }

    listen(tester.getSemantics(find.byType(PassageReader)));
    final lines = (chapter('psalm-23')['content'] as String).split('\n');
    expect(heard, [
      for (final (i, line) in lines.indexed)
        'verse ${i + 1}. ${line.substring(3)}',
    ]);
    handle.dispose();
  });

  testWidgets('a verse that runs on into a block with others is still one stop',
      (tester) async {
    final handle = tester.ensureSemantics();
    for (final id in [
      'verse-begins-in-a-carried-line',
      'mid-verse-paragraph'
    ]) {
      final lines = (chapter(id)['content'] as String).split('\n');
      for (final width in [320.0, 380.0, 1024.0]) {
        await open(tester, id, width: width);
        final stops = <SemanticsNode>[];
        void listen(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.label.trim().isNotEmpty ||
              data.hasAction(SemanticsAction.tap)) {
            stops.add(node);
          }
          node.visitChildren((child) {
            listen(child);
            return true;
          });
        }

        listen(tester.getSemantics(find.byType(PassageReader)));
        // A verse's number in prose is a stop of its own, as it always was.
        final heard = [
          for (final stop in stops)
            if (int.tryParse(stop.label.trim()) == null) stop.label.trim(),
        ];
        expect(heard, [
          for (final line in lines)
            'verse ${line.substring(0, line.indexOf('.'))}'
                '. ${line.substring(line.indexOf(' ') + 1)}',
        ]);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });

  testWidgets('the rest of a verse can be tapped where another begins',
      (tester) async {
    await open(tester, 'verse-begins-in-a-carried-line');
    await tester.tapOnText(find.textRange.ofSubstring('Jozadak'));
    await tester.pumpAndSettle();
    expect(words(tester, coloured: true), startsWith('Among the sons'));
    expect(words(tester, coloured: true), endsWith('and Gedaliah.'));
  });

  testWidgets('read-aloud marks its words, across a turned line',
      (tester) async {
    final content = chapter('psalm-23')['content'] as String;
    const phrase = 'the paths of righteousness for his';
    final at = content.indexOf(phrase);
    await open(tester, 'psalm-23', speaking: (at, at + phrase.length));
    expect(words(tester, coloured: true), phrase);
  });

  testWidgets('read-aloud keeps its words on screen', (tester) async {
    for (final (id, phrase) in [
      ('luke-2', 'increased in wisdom and stature'),
      ('psalm-23', 'and I will dwell in the house'),
    ]) {
      final content = chapter(id)['content'] as String;
      final at = content.indexOf(phrase);
      await open(tester, id, width: 320);
      await open(tester, id, width: 320, speaking: (at, at + phrase.length));
      await tester.pumpAndSettle();
      // A tap lands on them only where they can be seen.
      await tester
          .tapOnText(find.textRange.ofSubstring(phrase.substring(0, 6)));
      await tester.pumpAndSettle();
      expect(find.byType(PassageActionBar), findsOneWidget, reason: id);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a reference opens at its verse', (tester) async {
    await open(tester, 'luke-2', marked: (first: 41, last: 42));
    await tester.pumpAndSettle();
    expect(words(tester, coloured: true),
        startsWith('Now his parents went to Jerusalem'));
    final box = tester.getRect(find
        .ancestor(
            of: find.textContaining('Now his parents'),
            matching: find.byType(Padding))
        .first);
    expect(box.top, inInclusiveRange(0, 700));
  });

  testWidgets('a turned line stands further in than a new one', (tester) async {
    await open(tester, 'psalm-23');
    final line = find.widgetWithText(PoetryLine, 'shadow of death,',
        skipOffstage: false);
    final texts = tester
        .widgetList<PoetryLine>(find.byType(PoetryLine))
        .where((l) => l.runs.map((r) => r.text).join().startsWith('Yea'));
    expect(texts, hasLength(1));
    expect(line, findsNothing); // the words are split over the two texts
    final turned = find.descendant(
        of: find.byWidget(texts.single), matching: find.byType(RichText));
    expect(turned, findsNWidgets(2));
    expect(tester.getTopLeft(turned.at(1)).dx,
        greaterThan(tester.getTopLeft(turned.at(0)).dx + 10));
  });

  testWidgets('very large text gives poetry the whole width', (tester) async {
    await open(tester, 'psalm-23', textScale: 3);
    expect(find.byType(PoetryLine), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('very large text still parts its paragraphs', (tester) async {
    await open(tester, 'ruth-1', textScale: 3);
    final column = tester.widget<Column>(find
        .ancestor(of: find.byType(Padding), matching: find.byType(Column))
        .first);
    final above = [
      for (final child in column.children)
        ((child as Padding).padding as EdgeInsets).top
    ];
    expect(above, hasLength(3));
    expect(above.first, 0);
    expect(above.skip(1), everyElement(greaterThan(0)));
  });

  testWidgets('the opening is one heading, in the margin when there is room',
      (tester) async {
    final handle = tester.ensureSemantics();
    for (final (margin, width) in [(20.0, 400.0), (300.0, 1280.0)]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.symmetric(horizontal: margin, vertical: 40),
            child: ChapterHeading(
                opening: ChapterOpening.of('Psalms 119')!, margin: margin),
          ),
        ),
      ));
      expect(find.bySemanticsLabel('Psalm 119'), findsOneWidget);
      final number = tester.getRect(find.text('119'));
      expect(number.left, greaterThanOrEqualTo(0));
      expect(number.right, margin > 100 ? lessThan(margin) : lessThan(width));
    }
    tester.view.reset();
    handle.dispose();
  });
}
