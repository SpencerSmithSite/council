import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:council/src/services/daily_catechism.dart';
import 'package:council/src/services/daily_verse.dart';
import 'package:council/src/services/recent_reading.dart';

/// Home's data: the recent-reading list (shared with the native Apple app
/// under `recent_reading`), the verse of the day and the catechism question.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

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
    ]));
    expect(entries.length, 1);
    expect(entries.single.at,
        DateTime.fromMillisecondsSinceEpoch(1765238400000));
    expect(RecentReadingStore.decode('not json'), isEmpty);
  });

  test('the day of the year counts from 1 January', () {
    expect(DailyVerses.dayOfYear(DateTime(2026, 1, 1)), 1);
    expect(DailyVerses.dayOfYear(DateTime(2026, 6, 1)), 152);
    expect(DailyVerses.dayOfYear(DateTime(2026, 12, 31)), 365);
    expect(DailyVerses.dayOfYear(DateTime(2028, 12, 31)), 366);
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
}
