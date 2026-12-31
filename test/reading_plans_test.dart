import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:council/src/services/reading_plans.dart';

/// Reading plans: how a work is spread over days, what a day's portion is
/// called, the paces offered, and the store (shared with the native Apple
/// app under `reading_plans`). ReadingPlanTests.swift checks the same cases.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ReadingPlan plan(
          {int first = 0, int count = 1189, int days = 365, int done = 0}) =>
      ReadingPlan(
        id: '1',
        name: 'The Bible in a year',
        sourceId: 970,
        title: 'The Holy Bible',
        first: first,
        count: count,
        days: days,
        done: done,
        started: DateTime(2026, 12, 12),
      );

  test('the Bible in a year is three or four chapters a day, all of them once',
      () {
    final p = plan();
    var next = 0;
    for (var day = 0; day < p.days; day++) {
      final portion = p.portion(day);
      expect(portion.start, next);
      expect(portion.end - portion.start, inInclusiveRange(3, 4));
      next = portion.end;
    }
    expect(next, 1189);
    expect(p.portion(0), (start: 0, end: 3));
    expect(p.portion(1), (start: 3, end: 6));
    expect(p.portion(364), (start: 1185, end: 1189));
  });

  test('a plan over part of a work starts at its first section', () {
    final p = plan(first: 929, count: 260, days: 90);
    expect(p.portion(0), (start: 929, end: 931));
    expect(p.portion(89).end, 1189);
  });

  test('the current portion follows the days marked read, then ends', () {
    expect(plan(done: 2).current, (start: 6, end: 9));
    expect(plan(done: 365).current, isNull);
    expect(plan(done: 365).isFinished, isTrue);
    expect(plan(done: 73).fraction, closeTo(0.2, 1e-9));
  });

  test('portions are named by their numbers where the titles have them', () {
    final titles = [
      'Genesis 1',
      'Genesis 2',
      'Genesis 3',
      'Exodus 1',
      'Exodus 2'
    ];
    expect(PortionTitle.of(titles, 0, 3).title, 'Genesis 1–3');
    expect(PortionTitle.of(titles, 2, 5).title, 'Genesis 3 – Exodus 2');
    expect(PortionTitle.of(titles, 3, 4).title, 'Exodus 1');
    expect(PortionTitle.of(titles, 3, 4).more, 0);
  });

  test('portions without numbers are the first title and how many more', () {
    final titles = [
      'Chapter I. Of the Holy Scripture',
      'Chapter II. Of God',
      null,
    ];
    final p = PortionTitle.of(titles, 0, 3);
    expect(p.title, 'Chapter I. Of the Holy Scripture');
    expect(p.more, 2);
    expect(PortionTitle.of(titles, 2, 3).title, 'Section 3');
  });

  test('presets find their stretch by title, and need enough sections', () {
    final titles = [
      for (var i = 1; i <= 150; i++) 'Psalms $i',
      for (var i = 1; i <= 31; i++) 'Proverbs $i',
      for (var i = 1; i <= 28; i++) 'Matthew $i',
    ];
    final psalms = ReadingPlanPreset.bible[2].rangeIn(titles);
    expect(psalms, (first: 0, count: 150));
    final nt = ReadingPlanPreset.bible[1].rangeIn(titles);
    // 28 chapters can't fill 90 days.
    expect(nt, isNull);
    expect(ReadingPlanPreset.bible[0].rangeIn(const []), isNull);
  });

  test('paces give every day something, the longest plan first', () {
    final paces = ReadingPace.optionsFor(33, unit: 'chapter');
    expect([for (final p in paces) p.days], [33, 30, 17, 11, 7]);
    expect(paces.first.label, 'One chapter a day');
    expect(paces.first.detail, '33 days');
    expect(paces[1].label, 'In a month');
    expect(paces[1].detail, '1 or 2 chapters a day');
    expect(paces[2].label, '1 or 2 chapters a day');
    expect(ReadingPace.optionsFor(1).map((p) => p.days), [1]);
    expect(ReadingPace.describe(1189, 365), '3 or 4 chapters a day');
    expect(ReadingPace.describe(150, 30), '5 chapters a day');
  });

  test('the store adds, marks, takes back, restarts and stops', () async {
    final store = ReadingPlanStore();
    await store.add(plan());
    final at = DateTime(2026, 12, 12, 7, 30);
    await store.markRead('1', at);
    await store.markRead('1', at);
    var p = (await store.load()).single;
    expect(p.done, 2);
    expect(p.readOn(DateTime(2026, 12, 12, 23)), isTrue);
    expect(p.readOn(DateTime(2026, 12, 13)), isFalse);

    await store.markUnread('1');
    p = (await store.load()).single;
    expect(p.done, 1);
    expect(p.readOn(at), isFalse);

    await store.restart('1');
    expect((await store.load()).single.done, 0);

    await store.remove('1');
    expect(await store.load(), isEmpty);
  });

  test('marking a finished plan leaves it finished', () async {
    final store = ReadingPlanStore();
    await store.add(plan(count: 2, days: 2, done: 2));
    await store.markRead('1', DateTime(2026));
    expect((await store.load()).single.done, 2);
  });

  test('stored as the Apple app stores it, skipping what it cannot read',
      () async {
    final store = ReadingPlanStore();
    await store.add(plan());
    await store.markRead(
        '1', DateTime.fromMillisecondsSinceEpoch(1765526400000));
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonDecode(prefs.getString(ReadingPlanStore.key)!) as List;
    expect(raw.single, {
      'id': '1',
      'name': 'The Bible in a year',
      'sourceId': 970,
      'title': 'The Holy Bible',
      'first': 0,
      'count': 1189,
      'days': 365,
      'done': 1,
      'read': [0],
      'started': DateTime(2026, 12, 12).millisecondsSinceEpoch,
      'lastDone': 1765526400000,
      'lastDay': 0,
    });

    final decoded = ReadingPlanStore.decode(jsonEncode([
      raw.single,
      {'id': 2},
      {...raw.single as Map, 'id': '3', 'days': 2000},
      'nonsense',
    ]));
    expect(decoded.map((p) => p.id), ['1']);
    expect(ReadingPlanStore.decode('not json'), isEmpty);
  });

  test('any day can be ticked or unticked, in any order', () async {
    final store = ReadingPlanStore();
    await store.add(plan());
    final at = DateTime(2026, 12, 12, 7, 30);
    await store.setRead('1', 4, true, at);
    await store.setRead('1', 0, true, at);
    var p = (await store.load()).single;
    expect(p.readDays, {0, 4});
    expect(p.done, 2);
    expect(p.nextUnread, 1);
    expect(p.current, (start: 3, end: 6));
    // Self-paced, Home shows the first day not yet read.
    expect(p.dayOn(DateTime(2027, 3, 1)), 1);

    // Marking with no day marks the first unread one.
    await store.markRead('1', at);
    p = (await store.load()).single;
    expect(p.readDays, {0, 1, 4});
    expect(p.lastDay, 1);

    // Unticking the day marked last means today is no longer read.
    await store.setRead('1', 1, false, at);
    p = (await store.load()).single;
    expect(p.readDays, {0, 4});
    expect(p.readOn(at), isFalse);

    // Taking back with nothing marked last takes back the latest day.
    await store.markUnread('1');
    expect((await store.load()).single.readDays, {0});
  });

  test('an older plan reads its count as the first days', () {
    final p = ReadingPlan.fromJson({
      'id': '1',
      'name': 'x',
      'sourceId': 1,
      'title': 'x',
      'first': 0,
      'count': 10,
      'days': 5,
      'done': 3,
      'started': 0,
    })!;
    expect(p.readDays, {0, 1, 2});
    expect(p.byDate, isFalse);
  });

  test('older apps see the days read without a gap as the count', () {
    final p = plan(days: 10, count: 10).copyWith(readDays: {0, 1, 5});
    expect(p.toJson()['done'], 2);
    expect(p.toJson()['read'], [0, 1, 5]);
    final again = ReadingPlan.fromJson(p.toJson())!;
    expect(again.readDays, {0, 1, 5});
  });

  test('by the date, today is the date\'s day and missed days are behind',
      () async {
    final store = ReadingPlanStore();
    await store.add(plan());
    await store.setRead('1', 0, true, DateTime(2026, 12, 1));
    await store.setRead('1', 1, true, DateTime(2026, 12, 2));
    // Going by the date makes the first unread day today's: nothing behind.
    await store.goByDate('1', true, DateTime(2026, 12, 3, 9));
    var p = (await store.load()).single;
    expect(p.byDate, isTrue);
    expect(p.dayOne, DateTime(2026, 12, 1));
    expect(p.dayOn(DateTime(2026, 12, 3, 20)), 2);
    expect(p.behindOn(DateTime(2026, 12, 3)), 0);

    // Three days on, without reading: day 6, three behind.
    expect(p.dayOn(DateTime(2026, 12, 6)), 5);
    expect(p.behindOn(DateTime(2026, 12, 6)), 3);
    expect(p.dateOf(5), DateTime(2026, 12, 6));

    // Reading a missed day brings it down; today's own day doesn't count.
    await store.setRead('1', 3, true, DateTime(2026, 12, 6));
    await store.setRead('1', 5, true, DateTime(2026, 12, 6));
    p = (await store.load()).single;
    expect(p.behindOn(DateTime(2026, 12, 6)), 2);
    expect(p.isRead(p.dayOn(DateTime(2026, 12, 6))!), isTrue);

    // Before day one it shows the first day; past the last, the first
    // unread one.
    expect(p.dayOn(DateTime(2026, 11, 1)), 0);
    expect(p.dayOn(DateTime(2028, 1, 1)), 2);
    expect(p.behindOn(DateTime(2028, 1, 1)), 365 - 4);

    // Back to the reader's own pace.
    await store.goByDate('1', false, DateTime(2026, 12, 6));
    p = (await store.load()).single;
    expect(p.byDate, isFalse);
    expect(p.behindOn(DateTime(2026, 12, 6)), 0);
    expect(p.dayOn(DateTime(2026, 12, 6)), 2);
  });

  test('starting over by the date begins today', () async {
    final store = ReadingPlanStore();
    await store.add(plan());
    await store.goByDate('1', true, DateTime(2026, 1, 1));
    await store.restart('1', DateTime(2026, 12, 6, 15));
    final p = (await store.load()).single;
    expect(p.dayOne, DateTime(2026, 12, 6));
    expect(p.readDays, isEmpty);
  });

  group('calendars', () {
    final titles = <String?>[
      for (var i = 1; i <= 3; i++) 'Genesis $i',
      for (var i = 1; i <= 2; i++) 'Luke $i',
      'Psalms 1',
    ];
    final calendar = ReadingSchedule.parse(jsonEncode({
      'id': 'test',
      'name': 'A test calendar',
      'detail': 'Two readings a day',
      'days': [
        ['Genesis 1', 'Luke 1:1-38'],
        ['Genesis 2-3', 'Psalms 1'],
      ],
    }));

    test('readings are chapters or verses of one, found by title', () {
      expect(ScheduledReading.parse('Genesis 9-10')!.label, 'Genesis 9–10');
      expect(ScheduledReading.parse('Luke 1:39-80')!.label, 'Luke 1:39–80');
      expect(
          ScheduledReading.parse('1 Corinthians 2')!.label, '1 Corinthians 2');
      expect(ScheduledReading.parse('Exodus 11:1-12:21')!.label,
          'Exodus 11:1–12:21');
      expect(
          ScheduledReading.parse('Isaiah 9:8-10:4')!
              .sectionsIn([for (var i = 1; i <= 12; i++) 'Isaiah $i']),
          (start: 8, end: 10));
      expect(ScheduledReading.parse('Genesis 1-2:3'), isNull);
      expect(ScheduledReading.parse('Luke 1:38-1'), isNull);
      expect(ScheduledReading.parse('Genesis'), isNull);
      expect(ScheduledReading.parse('Genesis 3-2'), isNull);
      expect(ScheduledReading.parse('Genesis 2-3')!.sectionsIn(titles),
          (start: 1, end: 3));
      expect(ScheduledReading.parse('Genesis 3-4')!.sectionsIn(titles), isNull);
      expect(calendar.fits(titles), isTrue);
      expect(calendar.fits(titles.sublist(0, 3)), isFalse);
    });

    test('a calendar plan reads its day from the calendar', () {
      final plan = ReadingPlan(
        id: '1',
        name: 'A test calendar',
        sourceId: 970,
        title: 'The Holy Bible',
        first: 0,
        count: 0,
        days: 2,
        started: DateTime(2026, 12, 14),
        schedule: 'test',
      );
      expect(plan.readings(0, titles, calendar), const [
        PlanReading(0, 1, label: 'Genesis 1'),
        PlanReading(3, 4, label: 'Luke 1:1–38'),
      ]);
      expect(plan.readings(1, titles, calendar).first,
          const PlanReading(1, 3, label: 'Genesis 2–3'));
      // Without its calendar there is nothing to show.
      expect(plan.readings(0, titles, null), isEmpty);

      // Stored with a count of 0, which an older app skips.
      final json = plan.toJson();
      expect(json['schedule'], 'test');
      expect(json['count'], 0);
      expect(ReadingPlan.fromJson(json)!.schedule, 'test');
      expect(ReadingPlan.fromJson({...json}..remove('schedule')), isNull);
    });

    test('a stretch plan has one reading, its portion', () {
      expect(plan().readings(1, const [], null), const [PlanReading(3, 6)]);
    });
  });

  test('M\'Cheyne\'s calendar is all in the KJV, a year of four a day', () {
    final calendar = ReadingSchedule.parse(
        File(ReadingSchedule.mcheyneAsset).readAsStringSync());
    final units =
        (jsonDecode(File('tools/data/kjv_units.json').readAsStringSync())
                as List)
            .first['units'] as List;
    final titles = [for (final u in units) u['title'] as String?];
    expect(calendar.id, 'mcheyne');
    expect(calendar.days, hasLength(365));
    expect(calendar.fits(titles), isTrue);
    expect([for (final r in calendar.days.first) r.label],
        ['Genesis 1', 'Matthew 1', 'Ezra 1', 'Acts 1']);
    expect([for (final r in calendar.days.last) r.label],
        ['2 Chronicles 36', 'Revelation 22', 'Malachi 4', 'John 21']);
    expect(calendar.days[58].first.label, 'Exodus 11:1–12:21');
  });
}
