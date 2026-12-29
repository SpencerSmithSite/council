import 'dart:convert';

import 'package:council/src/services/reading_plans.dart';
import 'package:council/src/services/reading_reminders.dart';
import 'package:council/src/widgets/reading_reminder_tiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The daily reading-plan reminder: which days get one, what it says and
/// what a tap opens. The Apple app's ReadingReminderTests check the same
/// cases.
void main() {
  final genesis = <String?>[
    for (var i = 1; i <= 50; i++) 'Genesis $i',
    for (var i = 1; i <= 40; i++) 'Exodus $i',
  ];
  final psalms = <String?>[for (var i = 1; i <= 150; i++) 'Psalms $i'];

  /// 13 Dec 2026 at [hour]:[minute], local time.
  DateTime at(int hour, [int minute = 0, int day = 13]) =>
      DateTime(2026, 12, day, hour, minute);

  ReadingPlan bible({int done = 1, DateTime? lastDone}) => ReadingPlan(
        id: '1',
        name: 'The Bible in a year',
        sourceId: 970,
        title: 'The Holy Bible',
        first: 0,
        count: 90,
        days: 30,
        done: done,
        started: DateTime(2026),
        lastDone: lastDone,
      );

  ReadingPlan psalter() => ReadingPlan(
        id: '2',
        name: 'The Psalms in a month',
        sourceId: 971,
        title: 'Psalms',
        first: 0,
        count: 150,
        days: 30,
        started: DateTime(2026),
      );

  test('one reminder a day at the reader’s time, naming the next portion', () {
    final reminders = ReadingReminderSchedule.reminders(
        plans: [bible()],
        titles: {970: genesis},
        minutes: 7 * 60 + 30,
        now: at(6));
    expect(reminders, hasLength(ReadingReminderSchedule.daysAhead));
    final first = reminders.first;
    expect(first.when, at(7, 30));
    expect(first.title, 'The Bible in a year');
    expect(first.body, 'Today: Genesis 4–6');
    expect(first.opening?.sourceId, 970);
    expect(first.opening?.section, 3);
    expect(first.id, 20261213);
    // Self-paced: until it is marked read, every later day names it too.
    expect(reminders.every((r) => r.body == 'Today: Genesis 4–6'), isTrue);
    expect(reminders.last.when.day, 19);
  });

  test('no reminder for a time already past or a day already read', () {
    final late = ReadingReminderSchedule.reminders(
        plans: [bible()], titles: {970: genesis}, minutes: 7 * 60, now: at(8));
    expect(late.first.when.day, 14);
    expect(late, hasLength(ReadingReminderSchedule.daysAhead - 1));

    final read = ReadingReminderSchedule.reminders(
        plans: [bible(done: 2, lastDone: at(6))],
        titles: {970: genesis},
        minutes: 20 * 60,
        now: at(6, 30));
    expect(read.first.when.day, 14);
    expect(read.first.body, 'Today: Genesis 7–9');
  });

  test('going by the date names each date’s own day, skipping one read ahead',
      () {
    // Day one was 10 Dec, so 13 Dec is day 4 (index 3) and 14 Dec day 5,
    // already read ahead.
    final plan = ReadingPlan(
      id: '1',
      name: 'The Bible in a year',
      sourceId: 970,
      title: 'The Holy Bible',
      first: 0,
      count: 90,
      days: 30,
      readDays: {0, 4},
      started: DateTime(2026),
      dayOne: DateTime(2026, 12, 10),
    );
    final reminders = ReadingReminderSchedule.reminders(
        plans: [plan], titles: {970: genesis}, minutes: 7 * 60, now: at(6));
    expect(reminders.first.when.day, 13);
    expect(reminders.first.body, 'Today: Genesis 10–12');
    expect(reminders.first.opening?.section, 9);
    expect(reminders[1].when.day, 15);
    expect(reminders[1].body, 'Today: Genesis 16–18');
  });

  test('a calendar plan names each of the day’s readings', () {
    final calendar = ReadingSchedule.parse(jsonEncode({
      'id': 'test',
      'name': 'A test calendar',
      'detail': 'Two readings a day',
      'days': [
        ['Genesis 1', 'Exodus 2'],
        ['Genesis 2-3', 'Exodus 3:1-10'],
      ],
    }));
    final plan = ReadingPlan(
      id: '1',
      name: 'A test calendar',
      sourceId: 970,
      title: 'The Holy Bible',
      first: 0,
      count: 0,
      days: 2,
      started: DateTime(2026),
      schedule: 'test',
    );
    final reminders = ReadingReminderSchedule.reminders(
        plans: [plan],
        titles: {970: genesis},
        minutes: 7 * 60,
        now: at(6),
        calendars: {'test': calendar});
    expect(reminders.first.title, 'A test calendar');
    expect(reminders.first.body, 'Today: Genesis 1 and Exodus 2');
    expect(reminders.first.opening?.section, 0);
    // Without its calendar there is nothing to name.
    expect(
        ReadingReminderSchedule.reminders(
            plans: [plan], titles: {970: genesis}, minutes: 7 * 60, now: at(6)),
        isEmpty);
  });

  test('several plans due share one reminder that opens Home', () {
    final first = ReadingReminderSchedule.reminders(
            plans: [bible(), psalter()],
            titles: {970: genesis, 971: psalms},
            minutes: 7 * 60,
            now: at(6))
        .first;
    expect(first.title, 'Today’s reading');
    expect(first.body, 'Genesis 4–6 and Psalms 1–5');
    expect(first.opening, isNull);
  });

  test('finished plans and works not installed are left out', () {
    final finished = ReadingPlan(
        id: '3',
        name: 'Done',
        sourceId: 970,
        title: 'The Holy Bible',
        first: 0,
        count: 90,
        days: 30,
        done: 30,
        started: DateTime(2026));
    expect(
        ReadingReminderSchedule.reminders(
            plans: [finished],
            titles: {970: genesis},
            minutes: 420,
            now: at(6)),
        isEmpty);
    final reminders = ReadingReminderSchedule.reminders(
        plans: [bible(), psalter()],
        titles: {971: psalms},
        minutes: 420,
        now: at(6));
    expect(reminders.first.title, 'The Psalms in a month');
    expect(reminders.first.body, 'Today: Psalms 1–5');
  });

  ReadingReminderOutlook outlook(List<ReadingPlan> plans,
          {Map<int, List<String?>>? titles,
          int minutes = 420,
          DateTime? now}) =>
      ReadingReminderOutlook.of(
        reminders: ReadingReminderSchedule.reminders(
            plans: plans,
            titles: titles ?? {970: genesis},
            minutes: minutes,
            now: now ?? at(6)),
        plans: plans,
        installed: (titles ?? {970: genesis}).keys.toSet(),
      );

  test('on with nothing to remind of, it says so', () {
    const none = 'Reminds you of the day’s reading in a reading plan. Begin a '
        'plan on Home first.';
    expect(outlook([]).line(at(6)), none);
    expect(outlook([bible(done: 30)]).line(at(6)), none);
    expect(outlook([bible()], titles: {}).line(at(6)),
        'Install your reading plan’s work again to be reminded of it.');
  });

  test('off, it says it is for a reading plan, begun or not', () {
    String? off(List<ReadingPlan> plans) =>
        ReadingReminderOutlook.whenOff(plans).line(at(6));
    const none = 'Reminds you of the day’s reading in a reading plan. Begin a '
        'plan on Home first.';
    expect(off([]), none);
    expect(off([bible(done: 30)]), none);
    expect(off([bible(done: 30), psalter()]),
        'Reminds you of the day’s reading in your reading plan.');
  });

  test('it says when the next comes, unless that is today', () {
    expect(outlook([bible()]).line(at(6)), isNull);
    // The time has gone by today, or today's reading is done.
    expect(outlook([bible()], now: at(8)).line(at(8)),
        'The next reminder comes tomorrow.');
    expect(outlook([bible(done: 2, lastDone: at(5))]).line(at(6)),
        'The next reminder comes tomorrow.');
    // By the date, with today and tomorrow read ahead: 15 Dec, a Tuesday.
    ReadingPlan ahead(Set<int> read) => ReadingPlan(
          id: '1',
          name: 'The Bible in a year',
          sourceId: 970,
          title: 'The Holy Bible',
          first: 0,
          count: 90,
          days: 30,
          readDays: read,
          started: DateTime(2026),
          dayOne: DateTime(2026, 12, 13),
        );
    expect(
        outlook([
          ahead({0, 1})
        ]).line(at(6)),
        'The next reminder comes on Tuesday.');
    expect(
        outlook([
          ahead({for (var i = 0; i < 7; i++) i})
        ]).line(at(6)),
        'You’ve read ahead. The reminder comes back when a day is unread.');
  });

  test('today’s reading is unread until it is marked, whatever the hour', () {
    expect(ReadingReminderSchedule.isUnread([bible()], at(23)), isTrue);
    expect(
        ReadingReminderSchedule.isUnread(
            [bible(done: 2, lastDone: at(9))], at(23)),
        isFalse);
    expect(ReadingReminderSchedule.isUnread([], at(6)), isFalse);
  });

  test('a reminder shown stays until its own day is read', () {
    // By the date, days 1 to 3 being 11 to 13 December.
    List<int> kept(ReadingPlan plan) => [
          for (final id in [20261211, 20261212, 20261213])
            if (ReadingReminderSchedule.staysShown(id, [plan], at(8))) id % 100,
        ];
    ReadingPlan dated(Set<int> read) => ReadingPlan(
          id: '1',
          name: 'The Bible in a year',
          sourceId: 970,
          title: 'The Holy Bible',
          first: 0,
          count: 90,
          days: 30,
          readDays: read,
          started: DateTime(2026),
          dayOne: DateTime(2026, 12, 11),
        );
    expect(kept(dated({})), [11, 12, 13]);
    // Caught up on the 12th, with today's still to do.
    expect(kept(dated({1})), [11, 13]);
    expect(kept(dated({1, 2})), isEmpty);
    // At the reader's own pace an earlier one names the same reading.
    expect(kept(bible()), [11, 12, 13]);
    expect(kept(bible(done: 2, lastDone: at(7))), isEmpty);
  });

  testWidgets('the line shows under the switch', (tester) async {
    addTearDown(() => ReadingReminders.instance.outlook.value = null);
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ReadingReminderOutlookLine())));
    expect(find.byType(Text), findsNothing);
    ReadingReminders.instance.outlook.value = const NoPlanToRemindOf();
    await tester.pump();
    expect(find.textContaining('Begin a plan on Home'), findsOneWidget);
  });

  testWidgets('off, the switch has the line under it and no time',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    ReadingReminders.instance.outlook.value = const NoPlanToRemindOf();
    addTearDown(() => ReadingReminders.instance.outlook.value = null);
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ReadingReminderTiles())));
    await tester.pumpAndSettle();
    expect(find.text('Reading Plan Reminder'), findsOneWidget);
    expect(find.textContaining('in a reading plan'), findsOneWidget);
    expect(find.text('Time'), findsNothing);
  });

  test('portions without numbers say how many more', () {
    expect(
        ReadingReminderSchedule.portionName(
            PortionTitle.of(['A', 'B', 'C'], 0, 3)),
        'A and 2 more sections');
    expect(
        ReadingReminderSchedule.portionName(PortionTitle.of(['A', 'B'], 0, 2)),
        'A and the next section');
    expect(ReadingReminderSchedule.list(['A', 'B', 'C']), 'A, B and C');
  });

  test('a reminder carries which plans it names', () {
    ReadingReminder of(ReminderOpening? opening, List<ReminderPart> parts) =>
        ReadingReminder(
            when: DateTime(2026, 12, 17, 7),
            title: '',
            body: '',
            opening: opening,
            parts: parts);
    const ReminderPart p =
        (planId: 'p', day: 1, section: 3, name: 'Genesis 4–6');
    const ReminderPart q = (planId: 'q', day: 0, section: 0, name: 'Psalms 1');
    // PlanRemindersTest.kt reads these very words.
    final several = of(null, [p, q]);
    expect(
        several.payload,
        '{"plans":[{"planId":"p","day":1,"section":3,"name":"Genesis 4–6"},'
        '{"planId":"q","day":0,"section":0,"name":"Psalms 1"}]}');
    expect(several.group, '["p","q"]');
    expect(ReadingReminder.plansIn(several.group), {'p', 'q'});
    // A tap on it opens Home, and on one plan's opens its portion.
    expect(ReminderOpening.fromPayload(several.payload), isNull);
    const opening = ReminderOpening(
        planId: 'p', sourceId: 970, title: 'The Holy Bible', section: 3);
    final one = of(opening, [p]).payload;
    expect(ReminderOpening.fromPayload(one)?.section, 3);
    expect(jsonDecode(one)['plans'], hasLength(1));
    // Set by a version that didn't say.
    expect(ReadingReminder.plansIn(null), isNull);
    expect(ReadingReminder.plansIn('plans'), isNull);
  });

  test('a shown reminder stays only for the plans it named', () {
    final now = at(8);
    final read = bible(done: 2, lastDone: now);
    final other = ReadingPlan(
        id: 'q',
        name: 'Psalms',
        sourceId: 971,
        title: 'Psalms',
        first: 0,
        count: 10,
        days: 5,
        started: DateTime(2026, 12, 1));
    bool stays(Set<String>? named) =>
        ReadingReminderSchedule.staysShown(20261213, [read, other], now,
            named: named);
    expect(stays({read.id}), isFalse);
    expect(stays({read.id, 'q'}), isTrue);
    expect(stays(null), isTrue);
  });

  test('a tap’s payload carries the portion there and back', () {
    const opening = ReminderOpening(
        planId: '1', sourceId: 970, title: 'The Holy Bible', section: 3);
    final back = ReminderOpening.fromPayload(jsonEncode(opening.toJson()));
    expect(back?.planId, '1');
    expect(back?.sourceId, 970);
    expect(back?.title, 'The Holy Bible');
    expect(back?.section, 3);
    expect(ReminderOpening.fromPayload(null), isNull);
    expect(ReminderOpening.fromPayload('junk'), isNull);
  });

  test('the setting is stored under the keys the Apple app reads', () async {
    SharedPreferences.setMockInitialValues({});
    var settings = await ReadingReminderSettings.load();
    expect(settings.enabled, isFalse);
    expect(settings.minutes, 420);
    await ReadingReminderSettings.setEnabled(true);
    await ReadingReminderSettings.setMinutes(21 * 60 + 15);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('reading_reminder'), isTrue);
    expect(prefs.getInt('reading_reminder_minutes'), 1275);
    settings = await ReadingReminderSettings.load();
    expect(settings.enabled, isTrue);
    expect(settings.minutes, 1275);
  });

  test('a write to the plans tells the reminders', () async {
    SharedPreferences.setMockInitialValues({});
    var told = 0;
    ReadingPlanStore.onChanged = () => told++;
    await ReadingPlanStore().add(bible());
    await ReadingPlanStore().markRead('1', at(9));
    expect(told, 2);
    ReadingPlanStore.onChanged = null;
  });
}
