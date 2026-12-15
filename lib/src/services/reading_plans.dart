import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A reading plan: a stretch of one work's sections, read a portion a day.
///
/// The Bible in a year is the KJV's 1,189 chapters over 365 days; a
/// confession is its chapters a few a day; any work in the library can be
/// read the same way. The plan is self-paced: a day's portion moves on when
/// the reader marks it read, not when the calendar turns, so a missed day
/// waits rather than piling up.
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

  /// How many days' portions have been marked read.
  final int done;

  final DateTime started;

  /// When the last portion was marked read, to tell whether today's is.
  final DateTime? lastDone;

  const ReadingPlan({
    required this.id,
    required this.name,
    required this.sourceId,
    required this.title,
    required this.first,
    required this.count,
    required this.days,
    this.done = 0,
    required this.started,
    this.lastDone,
  });

  bool get isFinished => done >= days;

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

  /// The portion to read next, or null once the plan is finished.
  ({int start, int end})? get current => isFinished ? null : portion(done);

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

  ReadingPlan copyWith(
          {int? done, DateTime? lastDone, bool clearLastDone = false}) =>
      ReadingPlan(
        id: id,
        name: name,
        sourceId: sourceId,
        title: title,
        first: first,
        count: count,
        days: days,
        done: done ?? this.done,
        started: started,
        lastDone: clearLastDone ? null : lastDone ?? this.lastDone,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'sourceId': sourceId,
        'title': title,
        'first': first,
        'count': count,
        'days': days,
        'done': done,
        'started': started.millisecondsSinceEpoch,
        if (lastDone != null) 'lastDone': lastDone!.millisecondsSinceEpoch,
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
    if (first < 0 || count < 1 || days < 1 || days > count || done < 0) {
      return null;
    }
    return ReadingPlan(
      id: id,
      name: name,
      sourceId: sourceId,
      title: title,
      first: first,
      count: count,
      days: days,
      done: done > days ? days : done,
      started: DateTime.fromMillisecondsSinceEpoch(started),
      lastDone: lastDone is int
          ? DateTime.fromMillisecondsSinceEpoch(lastDone)
          : null,
    );
  }
}

/// The reader's plans, oldest first. Malformed entries are skipped rather than
/// failing the list.
class ReadingPlanStore {
  static const key = 'reading_plans';

  /// Told after every write, so the reading-plan reminders
  /// (`ReadingReminders.reschedule`) follow the plans. Set once by the app.
  static void Function()? onChanged;

  Future<List<ReadingPlan>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return decode(prefs.getString(key));
  }

  Future<void> _save(List<ReadingPlan> plans) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode([for (final p in plans) p.toJson()]));
    onChanged?.call();
  }

  /// Adds [plan] at the end.
  Future<void> add(ReadingPlan plan) async {
    final plans = await load();
    await _save([...plans.where((p) => p.id != plan.id), plan]);
  }

  Future<void> remove(String id) async {
    final plans = await load();
    await _save([
      for (final p in plans)
        if (p.id != id) p
    ]);
  }

  /// Marks the plan's next portion read, at [now].
  Future<void> markRead(String id, DateTime now) => _update(id,
      (p) => p.isFinished ? p : p.copyWith(done: p.done + 1, lastDone: now));

  /// Takes back the last portion marked read: a tap that was meant for
  /// something else. Today no longer counts as read.
  Future<void> markUnread(String id) => _update(
      id,
      (p) =>
          p.done == 0 ? p : p.copyWith(done: p.done - 1, clearLastDone: true));

  /// Begins the plan again from its first day.
  Future<void> restart(String id) =>
      _update(id, (p) => p.copyWith(done: 0, clearLastDone: true));

  Future<void> _update(
      String id, ReadingPlan Function(ReadingPlan) change) async {
    final plans = await load();
    await _save([for (final p in plans) p.id == id ? change(p) : p]);
  }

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
  /// The portion a reminder on [date] names, or null when there is none to
  /// name: the plan is finished, or [date] is a day already marked read. The
  /// plan is self-paced, so any later day names the portion to read next
  /// ([ReadingPlan.current]); a missed day's portion waits for the next
  /// reminder. The Apple app's `ReadingPlan.reminderPortion(on:)`.
  ({int start, int end})? reminderPortion(DateTime date) =>
      readOn(date) ? null : current;
}
