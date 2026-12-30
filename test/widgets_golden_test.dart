import 'dart:convert';
import 'dart:io';

import 'package:council/src/services/daily_catechism.dart';
import 'package:council/src/services/daily_devotional.dart';
import 'package:council/src/services/daily_verse.dart';
import 'package:council/src/services/reading_log.dart';
import 'package:council/src/services/reading_plans.dart';
import 'package:council/src/services/reading_reminders.dart';
import 'package:council/src/services/widget_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

/// What the app and its Android widgets must agree on, against
/// `shared/golden/widgets/widgets.json`: the day of a plan Home shows and what
/// is read on it, what marking it read writes, the day's words, the links a tap
/// carries, and what a day's reminder says.
///
/// The widgets draw without Dart running, so the rules only they have (the
/// streak, the season's grid, the church year, when they change) are in
/// Kotlin, whose WidgetGoldenTest.kt writes the file; the Apple app's
/// WidgetGoldenTests.swift is held to all of it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();

  final golden =
      jsonDecode(File('shared/golden/widgets/widgets.json').readAsStringSync())
          as Map<String, dynamic>;
  List<Map<String, dynamic>> cases(String name) =>
      (golden[name] as List).cast<Map<String, dynamic>>();

  final kingJames = [
    for (final [book as String, chapters as int]
        in (golden['books'] as List).cast<List<dynamic>>())
      for (var c = 1; c <= chapters; c++) '$book $c',
  ];
  final mcheyne = ReadingSchedule.parse(
      File('assets/reading_mcheyne.json').readAsStringSync());

  /// The case's plan with its moments as the clock in the case's zone had
  /// them, so that it says the same whatever zone the test runs in.
  Map<String, dynamic> localised(Map<String, dynamic> given, String zoneName) {
    final zone = tz.getLocation(zoneName);
    final plan = {...given};
    for (final key in ['started', 'lastDone', 'dayOne']) {
      if (plan[key] case final int ms) {
        final t = tz.TZDateTime.fromMillisecondsSinceEpoch(zone, ms);
        plan[key] = DateTime(t.year, t.month, t.day, t.hour, t.minute)
            .millisecondsSinceEpoch;
      }
    }
    return plan;
  }

  Map<String, dynamic> planOf(Map<String, dynamic> c) =>
      localised(c['plan'] as Map<String, dynamic>, c['zone'] as String);

  group('a plan on a day', () {
    for (final c in cases('plans')) {
      test(c['id'], () {
        final plan = ReadingPlan.fromJson(planOf(c))!;
        final now = DateTime.parse(c['now'] as String);
        final expected = c['expect'] as Map<String, dynamic>;
        final titles = (c['titles'] as List?)
                ?.map((t) => t == '' ? null : t as String)
                .toList() ??
            kingJames;

        expect(plan.done, expected['done']);
        final showing = plan.dayOn(now);
        final done = plan.byDate && showing != null
            ? plan.isRead(showing)
            : plan.readOn(now);
        expect(done, expected['doneToday']);
        expect(done ? null : showing, expected['dayToMark']);
        // At the reader's own pace Home moves on once the day is marked,
        // while a widget keeps the day just read until tomorrow.
        final day = done && !plan.byDate && showing != null
            ? plan.lastDay ?? showing
            : showing;
        expect(day, expected['day']);
        if (day == null) return;
        expect('Day ${day + 1} of ${plan.days}', expected['label']);

        final readings = expected['readings'] as List;
        final schedule = plan.schedule == null ? null : mcheyne;
        expect([
          for (final r in plan.readings(day, titles, schedule))
            [
              r.label ?? _label(PortionTitle.of(titles, r.start, r.end)),
              r.start
            ]
        ], [
          for (final r in readings.cast<List<dynamic>>()) [r[0], r[1]]
        ]);
      });
    }
  });

  group('marking a day read, as a widget does', () {
    // The rest are marks a widget refuses because its picture was out of date.
    // The app makes none of those: it marks the plan it has just read.
    for (final c in cases('marks').where((c) => c['expect'] != null)) {
      final expected = c['expect'] as Map<String, dynamic>;
      test(c['id'], () async {
        final now = DateTime.parse(c['now'] as String);
        final plan = planOf(c);
        SharedPreferences.setMockInitialValues({
          ReadingPlanStore.key: jsonEncode([plan]),
          ReadingLogStore.key: jsonEncode(c['log']),
        });
        final day = c['day'] as int;
        await ReadingPlanStore().markRead(c['planId'] as String, now, day: day);

        final prefs = await SharedPreferences.getInstance();
        final marked =
            (jsonDecode(prefs.getString(ReadingPlanStore.key)!) as List).single
                as Map<String, dynamic>;
        expect(marked['read'], expected['read']);
        expect(marked['done'], expected['done']);
        expect(marked['lastDay'], expected['lastDay']);
        expect(marked['lastDone'], now.millisecondsSinceEpoch);
        expect(
            jsonDecode(prefs.getString(ReadingLogStore.key)!), expected['log']);
      });
    }
  });

  group('the day’s words', () {
    for (final c in cases('words')) {
      test('${c['now']} ${c['catechism'] ?? ''}', () async {
        final now = DateTime.parse(c['now'] as String);
        final expected = c['expect'] as Map<String, dynamic>;
        final verse = (await DailyVerses.load()).forDate(now);
        expect([verse.reference, verse.unitId], expected['verse']);
        final question = (await DailyCatechisms.load())
            .forDate(now, c['catechism'] as String?);
        expect(
            question == null
                ? null
                : [question.catechismTitle, question.label, question.unitId],
            expected['question']);
        final devotional = (await DailyDevotionals.load())
            .forTime(now, c['devotional'] as String?);
        expect(
            devotional == null
                ? null
                : [devotional.evening, devotional.reference, devotional.unitId],
            expected['devotional']);
      });
    }
  });

  // A widget rewords the reminders ahead once it marks a day, with the app
  // closed, so it has to word them as the app would.
  group('the day’s reminder', () {
    for (final c in cases('reminders')) {
      test(c['id'], () {
        final on = DateTime.parse(c['on'] as String);
        final works = c['works'] as Map<String, dynamic>? ?? const {};
        final plans = [
          for (final p in (c['plans'] as List).cast<Map<String, dynamic>>())
            ReadingPlan.fromJson(localised(p, c['zone'] as String))!
        ];
        final titles = {
          970: kingJames,
          for (final MapEntry(:key, :value) in works.entries)
            int.parse(key): [
              for (final t in (value as List)) t == '' ? null : t as String
            ],
        };
        final reminder = ReadingReminderSchedule.reminders(
          plans: plans,
          titles: titles,
          minutes: ReadingReminderSettings.defaultMinutes,
          now: on,
          calendars: {'mcheyne': mcheyne},
        ).where((r) => r.when.day == on.day).firstOrNull;
        final expected = c['expect'] as Map<String, dynamic>;
        expect(reminder?.title, expected['title']);
        expect(reminder?.body, expected['body']);
        final opening = reminder?.opening;
        expect(
            opening == null
                ? null
                : [opening.planId, opening.sourceId, opening.section],
            expected['opening']);
        expect(
            reminder?.parts
                .map((p) => [p.planId, p.day, p.section, p.name])
                .toList(),
            expected['plans']);
        if (c['shown'] case final String shown) {
          expect(
              ReadingReminderSchedule.stillShown(
                    int.parse(shown.replaceAll('-', '')),
                    named: null,
                    body: '',
                    plans: plans,
                    titles: titles,
                    now: on,
                    calendars: {'mcheyne': mcheyne},
                  ) !=
                  null,
              expected['stays']);
        }
      });
    }
  });

  test('a tap’s link opens what the widget meant', () {
    for (final c in cases('links')) {
      final link = WidgetLink.parse(c['expect'] as String);
      switch (c['to']) {
        case 'home':
          expect(link, isA<HomeLink>());
        case 'plan':
          expect((link as PlanLink).planId, c['id']);
        case 'plan-days':
          expect((link as PlanDaysLink).planId, c['id']);
        case 'reader':
          expect((link as ReaderLink).sourceId, c['source']);
          expect(link.unitId, c['unit']);
        case 'catechism-answer':
          expect(link, isA<CatechismAnswerLink>());
        case 'devotional':
          expect(link, isA<DevotionalLink>());
        default:
          fail('No such link: ${c['to']}');
      }
    }
  });

  test('other links are not the widgets’', () {
    for (final link in [
      null,
      '',
      'https://spencersmith.site/council',
      'council://open/elsewhere',
      'council://elsewhere/home',
      'council://open/plan',
      'council://open/reader?title=x',
      'council://open/reader?source=x',
      'council://open/plan?id=%FF',
    ]) {
      expect(WidgetLink.parse(link), isNull, reason: '$link');
    }
  });
}

String _label(PortionTitle title) =>
    title.more > 0 ? '${title.title} +${title.more}' : title.title;
