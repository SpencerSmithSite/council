import 'dart:convert';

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
      'started': DateTime(2026, 12, 12).millisecondsSinceEpoch,
      'lastDone': 1765526400000,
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
}
