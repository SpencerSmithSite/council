import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'reading_log.dart';
import 'reading_widgets.dart';

/// A reading plan: a stretch of one work's sections, read a portion a day.
///
/// The Bible in a year is the KJV's 1,189 chapters over 365 days; a
/// confession is its chapters a few a day; any work in the library can be
/// read the same way. Any day can be marked read, in any order, from the list
/// of every day. By default the plan is self-paced: the day on Home is the
/// first one not yet read, so a missed day waits rather than piling up. Gone
/// by the date ([dayOne] set), the day on Home is the date's, and the days
/// missed before it show as "3 days behind".
///
/// Stored under `reading_plans` as a JSON array in a string, the same key and
/// shape the native Apple app uses (`ReadingPlanStore`).
class ReadingPlan {
  /// Unique among the plans: the time it was begun, in milliseconds.
  final String id;

  /// What Home calls it: "The Bible in a year", or the work's title.
  final String name;

  final int sourceId;

  /// The work's title, to open it in the reader.
  final String title;

  /// The first section in the plan (an index in the work's running order)
  /// and how many sections it runs to.
  final int first;
  final int count;

  /// How many days the sections are spread over. Never more than [count], so
  /// no day is empty.
  final int days;

  /// The days marked read (0 for the first), in any order.
  final Set<int> readDays;

  final DateTime started;

  /// When a portion was last marked read, to tell whether today's is.
  final DateTime? lastDone;

  /// The day marked read last, to take back a mistaken tap.
  final int? lastDay;

  /// The start of the plan's first day when it goes by the date; null when
  /// it is self-paced.
  final DateTime? dayOne;

  /// The calendar the plan follows when it isn't one stretch of the work
  /// ([ReadingSchedule.id], "mcheyne"); null for a stretch. Such a plan
  /// stores [first] and [count] as 0, so an app from before calendars skips
  /// it rather than reading it as a stretch.
  final String? schedule;

  ReadingPlan({
    required this.id,
    required this.name,
    required this.sourceId,
    required this.title,
    required this.first,
    required this.count,
    required this.days,
    int done = 0,
    Set<int>? readDays,
    required this.started,
    this.lastDone,
    this.lastDay,
    this.dayOne,
    this.schedule,
  }) : readDays = {
          for (final d
              in readDays ?? {for (var i = 0; i < done.clamp(0, days); i++) i})
            if (d >= 0 && d < days) d
        };

  /// How many days have been marked read.
  int get done => readDays.length;

  bool get isFinished => readDays.length >= days;

  /// Whether the plan goes by the date rather than at the reader's pace.
  bool get byDate => dayOne != null;

  bool isRead(int day) => readDays.contains(day);

  /// The first day not yet read, or null once every day is.
  int? get nextUnread {
    for (var d = 0; d < days; d++) {
      if (!readDays.contains(d)) return d;
    }
    return null;
  }

  /// What to read on day [day]: the day's portion for a stretch, or the
  /// calendar's readings found among the work's section [titles].
  List<PlanReading> readings(
      int day, List<String?> titles, ReadingSchedule? calendar) {
    if (schedule == null) {
      final p = portion(day);
      return [PlanReading(p.start, p.end)];
    }
    if (calendar == null ||
        calendar.id != schedule ||
        day < 0 ||
        day >= calendar.days.length) {
      return const [];
    }
    return [
      for (final r in calendar.days[day])
        if (r.sectionsIn(titles) case final s?)
          PlanReading(s.start, s.end, label: r.label),
    ];
  }

  /// The portion for day [day] (0 for the first): sections spread evenly, so
  /// 1,189 chapters over 365 days are three or four a day, never one and
  /// then seven. Integer division, the same in both apps.
  ({int start, int end}) portion(int day) {
    final d = day.clamp(0, days - 1);
    return (
      start: first + d * count ~/ days,
      end: first + (d + 1) * count ~/ days,
    );
  }

  /// The first unread day's portion, or null once the plan is finished.
  ({int start, int end})? get current {
    final d = nextUnread;
    return d == null ? null : portion(d);
  }

  /// Which day of the plan [date] falls on when it goes by the date (0 on
  /// day one, negative before it, [days] or more after the last), or null
  /// when it is self-paced. Counted in calendar days, so a clock change
  /// doesn't shift it.
  int? dateDay(DateTime date) {
    final one = dayOne;
    if (one == null) return null;
    final a = DateTime.utc(one.year, one.month, one.day);
    final b = DateTime.utc(date.year, date.month, date.day);
    return b.difference(a).inDays;
  }

  /// The day Home shows on [date], or null once every day is read. Gone by
  /// the date, it is the date's own day, read or not (the first day before
  /// day one; the first unread day once the dates run past the last);
  /// self-paced, the first day not yet read.
  int? dayOn(DateTime date) {
    final d = dateDay(date);
    if (d != null && d < days) return d < 0 ? 0 : d;
    return nextUnread;
  }

  /// How many days before [date]'s are still unread when the plan goes by
  /// the date: "3 days behind". 0 when self-paced.
  int behindOn(DateTime date) {
    final d = dateDay(date);
    if (d == null || d <= 0) return 0;
    var behind = 0;
    for (var i = 0; i < d && i < days; i++) {
      if (!readDays.contains(i)) behind++;
    }
    return behind;
  }

  /// The date day [day] falls on when the plan goes by the date.
  DateTime? dateOf(int day) {
    final one = dayOne;
    if (one == null) return null;
    return DateTime(one.year, one.month, one.day + day);
  }

  /// Whether a portion was marked read on [now]'s calendar day.
  bool readOn(DateTime now) {
    final last = lastDone;
    return last != null &&
        last.year == now.year &&
        last.month == now.month &&
        last.day == now.day;
  }

  /// How far through the plan the reader is, 0 to 1.
  double get fraction => days == 0 ? 0 : (done / days).clamp(0, 1).toDouble();

  /// How many days from the first are read without a gap: what an older
  /// app, which only knew a count, takes `done` to mean.
  int get _readRun => nextUnread ?? days;

  ReadingPlan copyWith({
    Set<int>? readDays,
    DateTime? lastDone,
    bool clearLastDone = false,
    int? lastDay,
    bool clearLastDay = false,
    DateTime? dayOne,
    bool clearDayOne = false,
  }) =>
      ReadingPlan(
        id: id,
        name: name,
        sourceId: sourceId,
        title: title,
        first: first,
        count: count,
        days: days,
        readDays: readDays ?? this.readDays,
        started: started,
        lastDone: clearLastDone ? null : lastDone ?? this.lastDone,
        lastDay: clearLastDay ? null : lastDay ?? this.lastDay,
        dayOne: clearDayOne ? null : dayOne ?? this.dayOne,
        schedule: schedule,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'sourceId': sourceId,
        'title': title,
        'first': first,
        'count': count,
        'days': days,
        'done': _readRun,
        'read': readDays.toList()..sort(),
        'started': started.millisecondsSinceEpoch,
        if (lastDone != null) 'lastDone': lastDone!.millisecondsSinceEpoch,
        if (lastDay != null) 'lastDay': lastDay,
        if (dayOne != null) 'dayOne': dayOne!.millisecondsSinceEpoch,
        if (schedule != null) 'schedule': schedule,
      };

  static ReadingPlan? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final sourceId = raw['sourceId'];
    final title = raw['title'];
    final first = raw['first'];
    final count = raw['count'];
    final days = raw['days'];
    final done = raw['done'];
    final started = raw['started'];
    final lastDone = raw['lastDone'];
    final read = raw['read'];
    final lastDay = raw['lastDay'];
    final dayOne = raw['dayOne'];
    final schedule = raw['schedule'];
    if (id is! String ||
        name is! String ||
        sourceId is! int ||
        title is! String ||
        first is! int ||
        count is! int ||
        days is! int ||
        done is! int ||
        started is! int) {
      return null;
    }
    if (first < 0 || days < 1 || done < 0) return null;
    if (schedule is! String && (count < 1 || days > count)) return null;
    DateTime? date(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    return ReadingPlan(
      id: id,
      name: name,
      sourceId: sourceId,
      title: title,
      first: first,
      count: count,
      days: days,
      // Plans written before days could be read out of order have only the
      // count: the first `done` days.
      done: done,
      readDays: read is List ? {...read.whereType<int>()} : null,
      started: DateTime.fromMillisecondsSinceEpoch(started),
      lastDone: date(lastDone),
      lastDay:
          lastDay is int && lastDay >= 0 && lastDay < days ? lastDay : null,
      dayOne: date(dayOne),
      schedule: schedule is String ? schedule : null,
    );
  }
}

/// The reader's plans, oldest first. Malformed entries are skipped rather than
/// failing the list.
class ReadingPlanStore {
  static const key = 'reading_plans';

  /// Told after every write, so the reading-plan reminders
  /// (`ReadingReminders.reschedule`) and the widgets follow the plans. Set
  /// once by the app.
  static void Function()? onChanged;

  Future<List<ReadingPlan>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getString(key));
  }

  /// Makes [change] to the plans as they are stored at that moment: a widget
  /// may have marked a day since they were last read ([ReadingWidgets.edit]).
  Future<void> _edit(
      List<ReadingPlan> Function(List<ReadingPlan> plans) change) async {
    await ReadingWidgets.edit(
        key,
        (stored) =>
            jsonEncode([for (final p in change(decode(stored))) p.toJson()]));
    onChanged?.call();
  }

  /// Adds [plan] at the end.
  Future<void> add(ReadingPlan plan) =>
      _edit((plans) => [...plans.where((p) => p.id != plan.id), plan]);

  Future<void> remove(String id) => _edit((plans) => [
        for (final p in plans)
          if (p.id != id) p
      ]);

  /// Marks day [day] read at [now], or the first unread day when null. A day
  /// newly marked logs today as a day read ([ReadingLogStore]). Returns the
  /// plan as it was stored with the day read, or null if there was none to
  /// mark: it may have been stopped a moment before.
  Future<ReadingPlan?> markRead(String id, DateTime now, {int? day}) async {
    var newly = false;
    ReadingPlan? kept;
    ReadingPlan marked(ReadingPlan p) {
      final d = day ?? p.nextUnread;
      if (d == null || d < 0 || d >= p.days) return p;
      newly = !p.isRead(d);
      return kept =
          p.copyWith(readDays: {...p.readDays, d}, lastDone: now, lastDay: d);
    }

    await _edit((plans) {
      // This is asked again if the plans have moved on, and by then the plan
      // may have gone or its day been read.
      newly = false;
      kept = null;
      return [for (final p in plans) p.id == id ? marked(p) : p];
    });
    if (newly) await ReadingLogStore().record(now);
    return kept;
  }

  /// Ticks or unticks day [day], from the list of every day.
  Future<void> setRead(String id, int day, bool read, DateTime now) {
    if (read) return markRead(id, now, day: day);
    return _update(id, (p) {
      final wasLast = p.lastDay == day;
      return p.copyWith(
        readDays: {...p.readDays}..remove(day),
        clearLastDay: wasLast,
        clearLastDone: wasLast,
      );
    });
  }

  /// Takes back the day marked read last: a tap that was meant for
  /// something else. Today no longer counts as read.
  Future<void> markUnread(String id) => _update(id, (p) {
        final day = p.lastDay ??
            (p.readDays.isEmpty
                ? null
                : p.readDays.reduce((a, b) => a > b ? a : b));
        if (day == null) return p;
        return p.copyWith(
          readDays: {...p.readDays}..remove(day),
          clearLastDay: true,
          clearLastDone: true,
        );
      });

  /// Goes by the date from [now] on, or back to the reader's own pace. The
  /// first unread day becomes today's, so nothing is behind at the switch.
  Future<void> goByDate(String id, bool byDate, DateTime now) =>
      _update(id, (p) {
        if (!byDate) return p.copyWith(clearDayOne: true);
        return p.copyWith(
            dayOne:
                DateTime(now.year, now.month, now.day - (p.nextUnread ?? 0)));
      });

  /// Begins the plan again from its first day (today's, by the date).
  Future<void> restart(String id, [DateTime? now]) => _update(id, (p) {
        final today = now ?? DateTime.now();
        return p.copyWith(
          readDays: const {},
          clearLastDone: true,
          clearLastDay: true,
          dayOne:
              p.byDate ? DateTime(today.year, today.month, today.day) : null,
        );
      });

  Future<void> _update(String id, ReadingPlan Function(ReadingPlan) change) =>
      _edit((plans) => [for (final p in plans) p.id == id ? change(p) : p]);

  static List<ReadingPlan> decode(String? stored) {
    if (stored == null) return const [];
    try {
      final raw = jsonDecode(stored);
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (ReadingPlan.fromJson(item) case final p?) p,
      ];
    } on FormatException {
      return const [];
    }
  }
}

/// One thing to read on a plan's day: a stretch of the work's sections
/// ([start] to before [end]), and for a calendar's reading its own name
/// ("Luke 1:1–38"), since part of a chapter opens as the whole chapter.
class PlanReading {
  final int start;
  final int end;
  final String? label;

  const PlanReading(this.start, this.end, {this.label});

  @override
  bool operator ==(Object other) =>
      other is PlanReading &&
      other.start == start &&
      other.end == end &&
      other.label == label;

  @override
  int get hashCode => Object.hash(start, end, label);

  @override
  String toString() => 'PlanReading($start, $end, $label)';
}

/// A reading calendar: for each day, a few readings from across the Bible,
/// as M'Cheyne's 1842 calendar gives Old and New Testament each day. Read
/// from a bundled JSON file (assets/reading_mcheyne.json), the same file the
/// native Apple app reads.
class ReadingSchedule {
  /// What a plan stores to name it: "mcheyne".
  final String id;
  final String name;

  /// One line for the chooser.
  final String detail;
  final List<List<ScheduledReading>> days;

  const ReadingSchedule(this.id, this.name, this.detail, this.days);

  static const mcheyneAsset = 'assets/reading_mcheyne.json';

  static ReadingSchedule? _mcheyne;

  /// M'Cheyne's calendar, read once from the app's assets; null when it
  /// can't be read.
  static Future<ReadingSchedule?> loadMcheyne() async {
    try {
      return _mcheyne ??=
          ReadingSchedule.parse(await rootBundle.loadString(mcheyneAsset));
    } catch (_) {
      return null;
    }
  }

  /// The calendar a plan follows, if it follows one this app has.
  static Future<ReadingSchedule?> forPlan(ReadingPlan plan) async =>
      plan.schedule == 'mcheyne' ? loadMcheyne() : null;

  /// Reads the JSON file's text; throws [FormatException] when it can't.
  factory ReadingSchedule.parse(String text) {
    final raw = jsonDecode(text);
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['name'] is! String ||
        raw['detail'] is! String ||
        raw['days'] is! List) {
      throw const FormatException('Not a reading calendar');
    }
    return ReadingSchedule(
      raw['id'] as String,
      raw['name'] as String,
      raw['detail'] as String,
      [
        for (final day in raw['days'] as List)
          [
            for (final text in day as List)
              ScheduledReading.parse(text as String) ??
                  (throw FormatException('Unreadable reading', text)),
          ],
      ],
    );
  }

  /// Whether every reading is in a work with these section titles.
  bool fits(List<String?> titles) =>
      days.isNotEmpty &&
      days.every((d) => d.every((r) => r.sectionsIn(titles) != null));
}

/// One reading in a calendar: chapters of a book ("Genesis 9–10"), or a run
/// of verses ("Luke 1:1–38", "Exodus 11:1–12:21"), which opens its chapters
/// whole. Books by their KJV section titles' names, so "Psalms 46" is found
/// as the title "Psalms 46".
class ScheduledReading {
  final String book;
  final int firstChapter;
  final int lastChapter;

  /// The verse it starts at in its first chapter and ends at in its last, or
  /// null for whole chapters.
  final int? firstVerse;
  final int? lastVerse;

  const ScheduledReading(this.book, this.firstChapter, this.lastChapter,
      {this.firstVerse, this.lastVerse});

  static final _pattern =
      RegExp(r'^(.+?)\s+(\d+)(?::(\d+))?(?:[-–](?:(\d+):)?(\d+))?$');

  /// "Genesis 1", "Genesis 9-10", "Luke 1:1-38", "Exodus 11:1-12:21"; null
  /// for anything else.
  static ScheduledReading? parse(String text) {
    final m = _pattern.firstMatch(text.trim());
    if (m == null) return null;
    final book = m.group(1)!;
    final chapter = int.parse(m.group(2)!);
    final firstVerse = int.tryParse(m.group(3) ?? '');
    final lastChapter = int.tryParse(m.group(4) ?? '');
    final end = int.tryParse(m.group(5) ?? '');
    if (firstVerse != null) {
      // A run of verses: "1:1-38" in one chapter, "11:1-12:21" across.
      if (end == null) return null;
      final last = lastChapter ?? chapter;
      if (last < chapter || (last == chapter && end < firstVerse)) return null;
      return ScheduledReading(book, chapter, last,
          firstVerse: firstVerse, lastVerse: end);
    }
    if (lastChapter != null) return null;
    if (end != null && end <= chapter) return null;
    return ScheduledReading(book, chapter, end ?? chapter);
  }

  /// "Genesis 9–10", "Luke 1:1–38", "Exodus 11:1–12:21".
  String get label {
    final (a, b) = (firstVerse, lastVerse);
    if (a != null && b != null) {
      return firstChapter == lastChapter
          ? '$book $firstChapter:$a–$b'
          : '$book $firstChapter:$a–$lastChapter:$b';
    }
    if (lastChapter > firstChapter) return '$book $firstChapter–$lastChapter';
    return '$book $firstChapter';
  }

  /// The sections it opens, found by title ("Genesis 9" through
  /// "Genesis 10"), or null when the work lacks them.
  ({int start, int end})? sectionsIn(List<String?> titles) {
    final start = titles.indexOf('$book $firstChapter');
    if (start < 0) return null;
    final end = start + lastChapter - firstChapter;
    if (end >= titles.length || titles[end] != '$book $lastChapter') {
      return null;
    }
    return (start: start, end: end + 1);
  }
}

/// A plan ready to begin: what the chooser lists for the Bible.
class ReadingPlanPreset {
  final String name;

  /// Where the stretch starts and ends, by section title in the KJV
  /// ("Matthew 1"), so a corpus that orders the books differently still
  /// starts in the right place. Null for the work's first or last section.
  final String? from;
  final String? through;
  final int days;

  const ReadingPlanPreset(this.name,
      {this.from, this.through, required this.days});

  /// The Bible plans: the whole Bible in a year, the New Testament in three
  /// months, the Psalms in a month.
  static const bible = [
    ReadingPlanPreset('The Bible in a year', days: 365),
    ReadingPlanPreset('The New Testament in 90 days',
        from: 'Matthew 1', days: 90),
    ReadingPlanPreset('The Psalms in a month',
        from: 'Psalms 1', through: 'Psalms 150', days: 30),
  ];

  /// The stretch this preset covers in a work with these section titles, or
  /// null when the work lacks a section it names.
  ({int first, int count})? rangeIn(List<String?> titles) {
    if (titles.isEmpty) return null;
    final start = from == null ? 0 : titles.indexOf(from);
    final end = through == null ? titles.length - 1 : titles.indexOf(through);
    if (start < 0 || end < start) return null;
    final count = end - start + 1;
    if (count < days) return null;
    return (first: start, count: count);
  }
}

/// One way to pace a work: how many days, and how the chooser says it.
class ReadingPace {
  final int days;
  final String label;
  final String detail;

  const ReadingPace(this.days, this.label, this.detail);

  /// The paces offered for [count] sections: a few a day (one, two, three,
  /// five) and a few lengths (a month, three months, a year), each only where
  /// it gives every day something to read, shortest plan last. [unit] is
  /// "chapter" or "section".
  static List<ReadingPace> optionsFor(int count, {String unit = 'section'}) {
    final byDays = <int, ReadingPace>{};
    for (final perDay in const [1, 2, 3, 5]) {
      if (perDay > count) continue;
      final days = (count + perDay - 1) ~/ perDay;
      final noun = perDay == 1 ? unit : '${unit}s';
      final amount = perDay == 1 ? 'One' : '$perDay';
      byDays.putIfAbsent(days,
          () => ReadingPace(days, '$amount $noun a day', _daysLabel(days)));
    }
    for (final (days, name) in const [
      (365, 'In a year'),
      (90, 'In three months'),
      (30, 'In a month'),
    ]) {
      if (days > count || byDays.containsKey(days)) continue;
      byDays[days] = ReadingPace(days, name, _aDay(count, days, unit));
    }
    final paces = byDays.values.toList()
      ..sort((a, b) => b.days.compareTo(a.days));
    return paces;
  }

  static String _daysLabel(int days) => days == 1 ? '1 day' : '$days days';

  /// "About 3 chapters a day", or "3 or 4 chapters a day" where it varies.
  static String _aDay(int count, int days, String unit) {
    final low = count ~/ days;
    final high = (count + days - 1) ~/ days;
    if (low == high) return '$low ${low == 1 ? unit : '${unit}s'} a day';
    return '$low or $high ${unit}s a day';
  }

  /// How a preset reads in the chooser: "3 or 4 chapters a day".
  static String describe(int count, int days, {String unit = 'chapter'}) =>
      _aDay(count, days, unit);
}

/// What a day's portion is called: "Genesis 1–3", "Genesis 50 – Exodus 2",
/// or a section's own title with how many more follow it.
class PortionTitle {
  final String title;

  /// How many sections follow the first where the range can't be named by
  /// numbers ("Chapter I. Of the Holy Scripture" and two more); 0 otherwise.
  final int more;

  const PortionTitle(this.title, this.more);

  static final _numbered = RegExp(r'^(.*\S)\s+(\d+)\s*$');

  static PortionTitle of(List<String?> titles, int start, int end) {
    String name(int i) {
      final t = i >= 0 && i < titles.length ? titles[i]?.trim() : null;
      return t == null || t.isEmpty ? 'Section ${i + 1}' : t;
    }

    final first = name(start);
    if (end - start <= 1) return PortionTitle(first, 0);
    final last = name(end - 1);
    final a = _numbered.firstMatch(first);
    final b = _numbered.firstMatch(last);
    if (a != null && b != null) {
      if (a.group(1) == b.group(1)) {
        return PortionTitle('${a.group(1)} ${a.group(2)}–${b.group(2)}', 0);
      }
      return PortionTitle('$first – $last', 0);
    }
    return PortionTitle(first, end - start - 1);
  }
}

/// What the daily reminder names (lib/src/services/reading_reminders.dart).
extension ReadingPlanReminder on ReadingPlan {
  /// The day a reminder on [date] names, or null when there is none to name:
  /// the plan is finished, or that day is already read. Gone by the date, it
  /// is [date]'s own day ([dayOn]), so a day read ahead isn't reminded of.
  /// Self-paced, it is the first day not yet read, unless a day was already
  /// marked read on [date]; a missed day's reading waits for the next
  /// reminder. The Apple app's `ReadingPlan.reminderDay(on:)`.
  int? reminderDay(DateTime date) {
    final day = dayOn(date);
    if (day == null || isRead(day)) return null;
    if (!byDate && readOn(date)) return null;
    return day;
  }
}
