import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:council/src/services/daily_catechism.dart';
import 'package:council/src/services/daily_devotional.dart';
import 'package:council/src/services/daily_verse.dart';
import 'package:council/src/services/recent_reading.dart';

/// Home's data: the recent-reading list (shared with the native Apple app
/// under `recent_reading`), the verse of the day and the catechism question.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('recent reading leaves out works the library no longer holds',
      () async {
    final at = DateTime(2026, 12, 20);
    final recent = [
      RecentReading(
          sourceId: 7, title: 'Apology', section: null, index: 2, at: at),
      RecentReading(
          sourceId: 1, title: 'Bible', section: 'Romans 8', index: 9, at: at),
    ];
    final held = await RecentReadingStore.held(recent, (id) async => id == 1);
    expect(held.map((r) => r.sourceId), [1]);
    expect(await RecentReadingStore.held(recent, (_) async => true), recent);
  });

  test('recent reading puts the newest first, once per work', () async {
    final store = RecentReadingStore();
    final at = DateTime(2026, 12, 9);
    await store.note(RecentReading(
        sourceId: 1, title: 'Bible', section: 'Genesis 1', index: 0, at: at));
    await store.note(RecentReading(
        sourceId: 2, title: 'Confessions', section: null, index: 3, at: at));
    await store.note(RecentReading(
        sourceId: 1, title: 'Bible', section: 'Romans 8', index: 1050, at: at));
    final entries = await store.load();
    expect(entries.map((e) => e.sourceId), [1, 2]);
    expect(entries.first.section, 'Romans 8');
    expect(entries.last.section, isNull);
  });

  test('recent reading keeps at most the limit', () async {
    final store = RecentReadingStore();
    for (var id = 0; id < 20; id++) {
      await store.note(RecentReading(
          sourceId: id,
          title: '$id',
          section: null,
          index: 0,
          at: DateTime(2026)));
    }
    final entries = await store.load();
    expect(entries.length, RecentReadingStore.limit);
    expect(entries.first.sourceId, 19);
  });

  test('recent reading keeps the author, and reads entries without one',
      () async {
    final store = RecentReadingStore();
    await store.note(RecentReading(
        sourceId: 3,
        title: 'Institutes',
        author: 'John Calvin',
        section: 'Book III',
        index: 40,
        at: DateTime(2026)));
    await store.note(RecentReading(
        sourceId: 4,
        title: 'Catechism',
        author: '',
        section: null,
        index: 0,
        at: DateTime(2026)));
    final entries = await store.load();
    expect(entries.last.author, 'John Calvin');
    expect(entries.first.author, isNull);
    expect(entries.first.toJson().containsKey('author'), isFalse);
    expect(
        RecentReadingStore.decode(jsonEncode([
          {'sourceId': 970, 'title': 'The Holy Bible', 'index': 0, 'at': 0},
        ])).single.author,
        isNull);
  });

  test('recent reading skips malformed entries', () {
    final entries = RecentReadingStore.decode(jsonEncode([
      {
        'sourceId': 970,
        'title': 'The Holy Bible',
        'section': 'Psalms 23',
        'index': 500,
        'at': 1765238400000,
      },
      'junk',
      {'sourceId': 'x'},
      {
        'sourceId': 971,
        'title': 'Another work',
        'index': 0,
        'at': 9007199254740991,
      },
    ]));
    expect(entries.length, 1);
    expect(
        entries.single.at, DateTime.fromMillisecondsSinceEpoch(1765238400000));
    expect(RecentReadingStore.decode('not json'), isEmpty);
  });

  test('the day of the year counts from 1 January', () {
    expect(DailyVerses.dayOfYear(DateTime(2026, 1, 1)), 1);
    expect(DailyVerses.dayOfYear(DateTime(2026, 12, 31)), 365);
    expect(DailyVerses.dayOfYear(DateTime(2028, 12, 31)), 366);
    // The first minute of a summer day, wherever this runs.
    expect(DailyVerses.dayOfYear(DateTime(2026, 7, 1, 0, 1)), 182);
  });

  test('every bundled verse names a chapter and has text', () {
    final doc = jsonDecode(File('assets/daily_verses.json').readAsStringSync())
        as Map<String, dynamic>;
    final verses = (doc['verses'] as List).cast<Map<String, dynamic>>();
    expect(verses, isNotEmpty);
    for (final v in verses) {
      expect(v['text'], isNotEmpty, reason: v['reference'] as String);
      expect(v['unitId'], isA<int>());
    }
  });

  test('the catechism day counts on from 1 January 2000', () {
    expect(DailyCatechisms.dayNumber(DateTime(2000, 1, 1, 12)), 0);
    expect(DailyCatechisms.dayNumber(DateTime(2000, 1, 2)), 1);
    // The same count as the native app's test of the same day.
    expect(DailyCatechisms.dayNumber(DateTime(2026, 12, 11, 23)), 9841);
    // A clock change doesn't move it (8 March 2026 in the US).
    expect(DailyCatechisms.dayNumber(DateTime(2026, 3, 9)),
        DailyCatechisms.dayNumber(DateTime(2026, 3, 8)) + 1);
  });

  test('the question for a day comes from the chosen catechism', () {
    final catechisms = DailyCatechisms.fromJson({
      'default': 'b',
      'catechisms': [
        {
          'id': 'a',
          'title': 'A',
          'shortTitle': 'A',
          'sourceId': 1,
          'questions': [
            {'label': 'Q. 1', 'question': 'a?', 'answer': 'a.', 'unitId': 10},
          ],
        },
        {
          'id': 'b',
          'title': 'The B',
          'shortTitle': 'B',
          'sourceId': 2,
          'questions': [
            {
              'label': 'Q. 1',
              'question': 'one?',
              'answer': 'One.',
              'unitId': 20
            },
            {
              'label': 'Q. 2',
              'question': 'two?',
              'answer': 'Two.',
              'unitId': 21
            },
            {
              'label': 'Q. 3',
              'question': 'three?',
              'answer': 'Three.',
              'unitId': 22
            },
          ],
        },
      ],
    });
    final first = catechisms.forDate(DateTime(2000, 1, 1), null)!;
    expect(first.question, 'one?');
    expect(first.sourceId, 2);
    expect(first.catechismTitle, 'The B');
    expect(catechisms.forDate(DateTime(2000, 1, 2), null)!.unitId, 21);
    expect(catechisms.forDate(DateTime(2000, 1, 4), null)!.label, 'Q. 1');
    expect(catechisms.forDate(DateTime(2000, 1, 4), 'a')!.answer, 'a.');
    // A catechism no longer offered falls back; off hides it.
    expect(catechisms.catechismFor('retired')!.id, 'b');
    expect(catechisms.forDate(DateTime.now(), DailyCatechisms.off), isNull);
  });

  test('every bundled catechism question has a question and an answer', () {
    final catechisms = DailyCatechisms.fromJson(
        jsonDecode(File('assets/daily_catechism.json').readAsStringSync())
            as Map<String, dynamic>);
    expect(catechisms.catechismFor(null)!.id, 'westminster-shorter');
    expect(catechisms.catechismFor(null)!.questions, hasLength(107));
    for (final c in catechisms.catechisms) {
      expect(c.questions, isNotEmpty, reason: c.id);
      for (final q in c.questions) {
        expect(q.question, isNotEmpty, reason: '${c.id} ${q.label}');
        expect(q.answer, isNotEmpty, reason: '${c.id} ${q.label}');
      }
    }
  });

  group('daily devotional', () {
    late DailyDevotionals devotionals;
    setUpAll(() {
      devotionals = DailyDevotionals.fromJson(
          jsonDecode(File('assets/daily_devotional.json').readAsStringSync())
              as Map<String, dynamic>);
    });

    test('Morning and Evening by the time of day', () {
      final morning = devotionals.forTime(DateTime(2026, 1, 1, 9), null)!;
      expect(morning.book, DevotionalBook.morningEvening);
      expect(morning.evening, isFalse);
      expect(morning.reference, 'Joshua 5:12');
      expect(morning.text,
          'They did eat of the fruit of the land of Canaan that year.');
      expect(morning.sourceTitle, 'Morning and Evening: Daily Readings');

      // From 5 PM the evening's; before 5 AM still the evening before.
      final evening = devotionals.forTime(DateTime(2026, 1, 1, 17), null)!;
      expect(evening.evening, isTrue);
      expect(evening.reference, 'Song of Solomon 1:4');
      final late = devotionals.forTime(DateTime(2026, 1, 2, 1, 30), null)!;
      expect(late.unitId, evening.unitId);

      // The reader can turn to the other reading.
      final turned =
          devotionals.forTime(DateTime(2026, 1, 1, 9), null, evening: true)!;
      expect(turned.unitId, evening.unitId);
    });

    test("Faith's Checkbook by the day, 29 February in leap years", () {
      final jan1 = devotionals.forTime(DateTime(2026, 1, 1, 9), 'checkbook')!;
      expect(jan1.book, DevotionalBook.checkbook);
      expect(jan1.evening, isNull);
      expect(jan1.title, 'The Bible\u2019s First Promise');
      expect(jan1.reference, 'Gen. 3:15');
      final leap = devotionals.forTime(DateTime(2028, 2, 29, 9), 'checkbook')!;
      expect(leap.title, 'What Follows Us');
      final march = devotionals.forTime(DateTime(2027, 3, 1, 9), 'checkbook')!;
      expect(march.unitId, isNot(leap.unitId));
    });

    test('choices: default, a retired book, off', () {
      expect(DailyDevotionals.bookFor(null), DevotionalBook.morningEvening);
      expect(
          DailyDevotionals.bookFor('retired'), DevotionalBook.morningEvening);
      expect(DailyDevotionals.bookFor('checkbook'), DevotionalBook.checkbook);
      expect(DailyDevotionals.bookFor(DailyDevotionals.off), isNull);
      expect(devotionals.forTime(DateTime.now(), DailyDevotionals.off), isNull);
    });

    test('every day of a leap year has its readings', () {
      for (var d = DateTime(2028, 1, 1, 12);
          d.year == 2028;
          d = DateTime(d.year, d.month, d.day + 1, 12)) {
        for (final choice in ['morning-evening', 'checkbook']) {
          for (final evening in [false, true]) {
            final r = devotionals.forTime(d, choice, evening: evening);
            expect(r, isNotNull, reason: '$choice $d');
            expect(r!.text, isNotEmpty, reason: '$choice $d');
            expect(r.reference, isNotEmpty, reason: '$choice $d');
            expect(r.excerpt, isNotEmpty, reason: '$choice $d');
          }
        }
      }
    });
  });
}
