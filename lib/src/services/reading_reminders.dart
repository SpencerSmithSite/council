import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'reading_plans.dart';

/// The daily reading-plan reminder: whether it is on and when it comes.
///
/// `reading_reminder` (a bool, off until the reader turns it on) and
/// `reading_reminder_minutes` (minutes after midnight, 7:00 unless changed),
/// the keys the native Apple app reads (`ReadingReminderSettings`).
class ReadingReminderSettings {
  static const enabledKey = 'reading_reminder';
  static const minutesKey = 'reading_reminder_minutes';

  /// 7:00 in the morning.
  static const defaultMinutes = 7 * 60;

  final bool enabled;

  /// Minutes after midnight.
  final int minutes;

  const ReadingReminderSettings(
      {this.enabled = false, this.minutes = defaultMinutes});

  static Future<ReadingReminderSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ReadingReminderSettings(
      enabled: prefs.getBool(enabledKey) ?? false,
      minutes:
          (prefs.getInt(minutesKey) ?? defaultMinutes).clamp(0, 24 * 60 - 1),
    );
  }

  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, enabled);
  }

  static Future<void> setMinutes(int minutes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(minutesKey, minutes.clamp(0, 24 * 60 - 1));
  }
}

/// What a tapped reminder opens: one plan's portion, at its first section.
class ReminderOpening {
  final String planId;
  final int sourceId;

  /// The work's title, for the reader.
  final String title;

  /// The portion's first section, as an index in the work's running order.
  final int section;

  const ReminderOpening({
    required this.planId,
    required this.sourceId,
    required this.title,
    required this.section,
  });

  Map<String, Object> toJson() => {
        'planId': planId,
        'sourceId': sourceId,
        'title': title,
        'section': section,
      };

  /// Nil for a payload that names no portion (several plans: Home opens).
  static ReminderOpening? fromPayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final raw = jsonDecode(payload);
      if (raw is! Map) return null;
      final planId = raw['planId'];
      final sourceId = raw['sourceId'];
      final title = raw['title'];
      final section = raw['section'];
      if (planId is! String ||
          sourceId is! int ||
          title is! String ||
          section is! int) {
        return null;
      }
      return ReminderOpening(
          planId: planId, sourceId: sourceId, title: title, section: section);
    } on FormatException {
      return null;
    }
  }
}

/// One plan in a reminder: which of its days is due, where that starts in the
/// work, and what it is called.
typedef ReminderPart = ({String planId, int day, int section, String name});

/// One day's reminder: when it comes, what it says, which plans it is of, and
/// what a tap opens.
class ReadingReminder {
  /// The local time it comes.
  final DateTime when;
  final String title;
  final String body;

  /// The portion to open, or null when several plans are due that day: then
  /// a tap opens Home, which lists them all.
  final ReminderOpening? opening;

  /// The plans it names. One due that day whose work isn't installed isn't
  /// among them.
  final List<ReminderPart> parts;

  const ReadingReminder({
    required this.when,
    required this.title,
    required this.body,
    this.opening,
    this.parts = const [],
  });

  /// What the notification carries: the portion a tap opens, if there is one,
  /// and the plans it names. A widget that marks a day with the app closed
  /// rewords the reminder from those (PlanReminders.kt).
  String get payload => jsonEncode({
        ...?opening?.toJson(),
        'plans': [
          for (final p in parts)
            {
              'planId': p.planId,
              'day': p.day,
              'section': p.section,
              'name': p.name,
            }
        ],
      });

  /// The plans again, as the notification's group. That is the one thing it
  /// carries that can be read back once it is showing, when they decide whether
  /// it stays ([ReadingReminderSchedule.staysShown]).
  String get group => jsonEncode([for (final p in parts) p.planId]);

  /// The ids in a shown reminder's [group], or null for one that doesn't say:
  /// set by an older version.
  static Set<String>? plansIn(String? group) {
    try {
      final raw = jsonDecode(group ?? '');
      return raw is List ? {...raw.whereType<String>()} : null;
    } on FormatException {
      return null;
    }
  }

  /// Unique per day (20261213), so the day's reminder can be replaced.
  int get id => when.year * 10000 + when.month * 100 + when.day;
}

/// The reminders to schedule: one a day at the reader's time, for the days
/// ahead ([daysAhead]), each naming the portion due then. The native Apple
/// app's `ReadingReminderSchedule`; test/reading_reminders_test.dart checks
/// the cases its tests check.
///
/// Single notifications rather than one that repeats, because a repeating
/// notification can't change what it says from day to day. The app
/// schedules the days ahead again whenever it opens and whenever a plan
/// changes, so the text follows the reader; someone who doesn't open the app
/// for a week stops being reminded, which is kinder than nagging.
class ReadingReminderSchedule {
  static const daysAhead = 7;

  /// [titles] are each plan's work's section titles, by source id; a plan
  /// whose work isn't installed has none, and isn't reminded of. [minutes]
  /// is the time of day, in minutes after midnight.
  ///
  /// [calendars] are the reading calendars by id (`mcheyne`), for plans that
  /// follow one; such a plan is left out when its calendar isn't given.
  static List<ReadingReminder> reminders({
    required List<ReadingPlan> plans,
    required Map<int, List<String?>> titles,
    required int minutes,
    required DateTime now,
    Map<String, ReadingSchedule> calendars = const {},
  }) {
    final out = <ReadingReminder>[];
    for (var offset = 0; offset < daysAhead; offset++) {
      // Calendar arithmetic on the parts, so a clock change between now and
      // then still lands on the reader's time.
      final fire = DateTime(
          now.year, now.month, now.day + offset, minutes ~/ 60, minutes % 60);
      if (!fire.isAfter(now)) continue;
      final due = <(ReadingPlan, ReminderPart)>[];
      for (final plan in plans) {
        final names = titles[plan.sourceId];
        final day = plan.reminderDay(fire);
        if (names == null || day == null) continue;
        final calendar =
            plan.schedule == null ? null : calendars[plan.schedule];
        final readings = plan.readings(day, names, calendar);
        if (readings.isEmpty || readings.any((r) => r.end > names.length)) {
          continue;
        }
        // A calendar's day is a few readings, named one by one ("Genesis 1,
        // Matthew 1, Ezra 1 and Acts 1"); a stretch's is one portion.
        final name = plan.schedule != null
            ? list([for (final r in readings) r.label ?? ''])
            : portionName(PortionTitle.of(
                names, readings.first.start, readings.first.end));
        due.add((
          plan,
          (planId: plan.id, day: day, section: readings.first.start, name: name)
        ));
      }
      if (due.isEmpty) continue;
      if (due.length == 1) {
        final (plan, part) = due.first;
        out.add(ReadingReminder(
          when: fire,
          title: plan.name,
          body: 'Today: ${part.name}',
          opening: ReminderOpening(
            planId: plan.id,
            sourceId: plan.sourceId,
            title: plan.title,
            section: part.section,
          ),
          parts: [part],
        ));
      } else {
        out.add(ReadingReminder(
          when: fire,
          title: 'Today’s reading',
          body: list([for (final (_, part) in due) part.name]),
          parts: [for (final (_, part) in due) part],
        ));
      }
    }
    return out;
  }

  /// Whether any plan's reading for [now]'s day is still to do, so a
  /// reminder already shown for it should stay.
  static bool isUnread(List<ReadingPlan> plans, DateTime now) =>
      plans.any((p) => p.reminderDay(now) != null);

  /// Whether the reminder shown as [id] ([ReadingReminder.id]) should stay:
  /// until the day it named is read. Going by the date, an earlier day can have
  /// been caught up on while today's waits, and that day's reminder goes; at the
  /// reader's own pace, an earlier one still names the reading that is next.
  /// Only the plans it [named] count, where that is known: another still to be
  /// read is no reason to keep it.
  static bool staysShown(int id, List<ReadingPlan> plans, DateTime now,
      {Set<String>? named}) {
    final shown = DateTime(id ~/ 10000, id ~/ 100 % 100, id % 100);
    final its = [
      for (final p in plans)
        if (named?.contains(p.id) ?? true) p
    ];
    return isUnread(its, now) &&
        its.any((p) => p.reminderDay(p.byDate ? shown : now) != null);
  }

  /// "Genesis 4–6", or "Chapter I. Of the Holy Scripture and 2 more sections".
  static String portionName(PortionTitle title) => switch (title.more) {
        0 => title.title,
        1 => '${title.title} and the next section',
        _ => '${title.title} and ${title.more} more sections',
      };

  /// "Genesis 4–6 and Psalms 12"; "A, B and C".
  static String list(List<String> names) {
    if (names.length < 2) return names.isEmpty ? '' : names.first;
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }
}

/// What the reminder is for, or whether and when the next one comes, for the
/// line under the switch. The switch sits in Settings beside the catechism
/// and the devotional, so without the line it reads as a reminder of those
/// too; and on with nothing to say it looks broken. The Apple app's
/// `ReadingReminderOutlook`.
sealed class ReadingReminderOutlook {
  const ReadingReminderOutlook();

  /// [reminders] is what [ReadingReminderSchedule.reminders] gave, and
  /// [installed] the source ids of the plans' works that are installed.
  factory ReadingReminderOutlook.of({
    required List<ReadingReminder> reminders,
    required List<ReadingPlan> plans,
    required Set<int> installed,
  }) {
    if (reminders.isNotEmpty) return NextReminder(reminders.first.when);
    final going = plans.where((p) => !p.isFinished);
    if (going.isEmpty) return const NoPlanToRemindOf();
    return going.any((p) => installed.contains(p.sourceId))
        ? const NothingDue()
        : const PlanWorkMissing();
  }

  /// The outlook while the reminder is off.
  factory ReadingReminderOutlook.whenOff(List<ReadingPlan> plans) =>
      plans.any((p) => !p.isFinished)
          ? const ReminderOff()
          : const NoPlanToRemindOf();

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  /// What to say under the switch, or null when there is nothing to add to
  /// the time shown there: the reminder comes today.
  String? line(DateTime now) {
    switch (this) {
      case NoPlanToRemindOf():
        return 'Reminds you of the day’s reading in a reading plan. Begin a '
            'plan on Home first.';
      case ReminderOff():
        return 'Reminds you of the day’s reading in your reading plan.';
      case PlanWorkMissing():
        return 'Install your reading plan’s work again to be reminded of it.';
      case NothingDue():
        return 'You’ve read ahead. The reminder comes back when a day is '
            'unread.';
      case NextReminder(when: final next):
        // In UTC, so a day with a clock change in it still counts as one.
        final days = DateTime.utc(next.year, next.month, next.day)
            .difference(DateTime.utc(now.year, now.month, now.day))
            .inDays;
        if (days <= 0) return null;
        if (days == 1) return 'The next reminder comes tomorrow.';
        return 'The next reminder comes on ${_weekdays[next.weekday - 1]}.';
    }
  }
}

/// Off, with a plan to remind of.
class ReminderOff extends ReadingReminderOutlook {
  const ReminderOff();
}

/// On or off, no plan has a day left to read, so no reminder will come.
class NoPlanToRemindOf extends ReadingReminderOutlook {
  const NoPlanToRemindOf();
}

/// The plans' works aren't installed, so their days can't be named.
class PlanWorkMissing extends ReadingReminderOutlook {
  const PlanWorkMissing();
}

/// Every day ahead has been read already.
class NothingDue extends ReadingReminderOutlook {
  const NothingDue();
}

class NextReminder extends ReadingReminderOutlook {
  final DateTime when;

  const NextReminder(this.when);
}

/// Puts the reminders in the notification shade and hears their taps.
///
/// Android only for now: Windows and Linux are to follow, and the Apple apps
/// are native (apple/CouncilCore ReadingReminders.swift). Elsewhere
/// [supported] is false and Settings and Home don't offer the reminder.
class ReadingReminders {
  ReadingReminders._();

  static final instance = ReadingReminders._();

  static bool get supported => !kIsWeb && Platform.isAndroid;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Each plan's work's section titles, from the library. Set by the app
  /// once the library is open.
  Future<List<String?>> Function(int sourceId)? sectionTitles;

  /// A tapped reminder, for the app's shell to carry out and clear: Home,
  /// and the portion it named opened there.
  final taps = ValueNotifier<ReminderTap?>(null);

  /// What the reminder is for, or when the next comes, for the line under
  /// its switch; null until it is worked out.
  final outlook = ValueNotifier<ReadingReminderOutlook?>(null);

  static AndroidNotificationDetails _details(ReadingReminder reminder) =>
      AndroidNotificationDetails(
        'reading_plan',
        'Reading plan reminder',
        channelDescription: 'Each day’s reading from your reading plans',
        icon: 'ic_stat_reading',
        category: AndroidNotificationCategory.reminder,
        groupKey: reminder.group,
      );

  /// Sets the plugin up, and takes the tap that launched the app, if one
  /// did. Safe to call more than once.
  Future<void> initialise() async {
    if (!supported || _ready) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_reading'),
        ),
        onDidReceiveNotificationResponse: (response) {
          taps.value =
              ReminderTap(ReminderOpening.fromPayload(response.payload));
        },
      );
      _ready = true;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final response = launch!.notificationResponse;
        taps.value =
            ReminderTap(ReminderOpening.fromPayload(response?.payload));
      }
    } catch (e) {
      debugPrint('Reading reminders unavailable: $e');
    }
  }

  /// Asks to show notifications (Android 13 and later ask the reader once);
  /// true when allowed.
  Future<bool> requestPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;
    return await android.requestNotificationsPermission() ?? false;
  }

  /// Whether Council may show notifications.
  Future<bool> allowed() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;
    return await android.areNotificationsEnabled() ?? false;
  }

  int _runs = 0;

  /// Schedules the reminders for the days ahead, as the plans and the
  /// setting now stand, replacing those scheduled before; with the
  /// reminder off, takes them away. Called at launch, on coming back to the
  /// front, and whenever a plan or the setting changes.
  Future<void> reschedule({DateTime? now}) async {
    if (!supported || !_ready) return;
    // Every change asks again, so only the latest goes on: an older one could
    // put back reminders the reader has just turned off.
    final run = ++_runs;
    final at = now ?? DateTime.now();
    try {
      final settings = await ReadingReminderSettings.load();
      var reminders = const <ReadingReminder>[];
      var plans = const <ReadingPlan>[];
      ReadingReminderOutlook? ahead;
      final titlesOf = sectionTitles;
      if (settings.enabled && titlesOf != null) {
        plans = [
          for (final p in await ReadingPlanStore().load())
            if (!p.isFinished) p
        ];
        final titles = <int, List<String?>>{};
        for (final plan in plans) {
          if (titles.containsKey(plan.sourceId)) continue;
          final found = await titlesOf(plan.sourceId);
          if (found.isNotEmpty) titles[plan.sourceId] = found;
        }
        final calendars = <String, ReadingSchedule>{};
        for (final plan in plans) {
          final id = plan.schedule;
          if (id == null || calendars.containsKey(id)) continue;
          final found = await ReadingSchedule.forPlan(plan);
          if (found != null) calendars[id] = found;
        }
        reminders = ReadingReminderSchedule.reminders(
            plans: plans,
            titles: titles,
            minutes: settings.minutes,
            now: at,
            calendars: calendars);
        ahead = ReadingReminderOutlook.of(
            reminders: reminders, plans: plans, installed: titles.keys.toSet());
        // The rest can't be reminded of, so they keep no reminder showing.
        plans = [
          for (final p in plans)
            if (titles.containsKey(p.sourceId)) p
        ];
      } else if (settings.enabled) {
        // The library isn't open yet; the app calls again once it is.
        return;
      } else {
        ahead = ReadingReminderOutlook.whenOff(await ReadingPlanStore().load());
      }
      if (run != _runs) return;
      outlook.value = ahead;
      // Council posts no other notifications, so these are all reminders.
      // One already shown stays until its day is read; one caught up on while
      // today's waits goes at the end.
      if (ReadingReminderSchedule.isUnread(plans, at)) {
        await _plugin.cancelAllPendingNotifications();
      } else {
        await _plugin.cancelAll();
      }
      for (final r in reminders) {
        if (run != _runs) return;
        await _plugin.zonedSchedule(
          id: r.id,
          title: r.title,
          body: r.body,
          // The instant, in UTC: `when` is already the reader's local time,
          // so the timezone database isn't needed. A reader who crosses time
          // zones is put right the next time the app opens.
          scheduledDate: tz.TZDateTime.from(r.when, tz.UTC),
          notificationDetails: NotificationDetails(android: _details(r)),
          // Inexact: a reminder a few minutes late is fine, and exact alarms
          // need a permission the reader would have to grant.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: r.payload,
        );
      }
      // Last, so that failing to look can't leave none waiting.
      for (final shown in await _plugin.getActiveNotifications()) {
        if (run != _runs) return;
        final id = shown.id;
        final named = ReadingReminder.plansIn(shown.groupKey);
        if (id != null &&
            !ReadingReminderSchedule.staysShown(id, plans, at, named: named)) {
          await _plugin.cancel(id: id);
        }
      }
    } catch (e) {
      debugPrint('Reading reminders not scheduled: $e');
    }
  }
}

/// A tapped reminder ([ReadingReminders.taps]): the portion it named, or
/// null when it named several plans' and Home is what opens.
class ReminderTap {
  final ReminderOpening? opening;

  const ReminderTap(this.opening);
}
