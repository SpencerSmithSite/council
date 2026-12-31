import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'daily_catechism.dart';
import 'daily_devotional.dart';
import 'database_service.dart';
import 'preference_writes.dart';
import 'reading_plans.dart';
import 'recent_reading.dart';
import 'widget_link.dart';

/// The app's side of the Android Home screen widgets, which are drawn by
/// Kotlin (android/app/src/main/kotlin/.../widgets) without Dart running.
///
/// They read the plans, the reading log and the settings from the shared
/// preferences for themselves. This writes what only the app can work out,
/// since the library is in its database ([WidgetMirror]), asks for them to be
/// drawn again when something they show changes, and hears their taps and the
/// day they mark read. The native Apple app's `WidgetBridge`.
class ReadingWidgets {
  ReadingWidgets._();

  static final instance = ReadingWidgets._();

  static bool get supported =>
      supportedInTest || (!kIsWeb && Platform.isAndroid);

  @visibleForTesting
  static bool supportedInTest = false;

  static const _channel = MethodChannel('site.spencersmith.council/widgets');

  DatabaseService? _library;
  Timer? _pending;
  bool _redraw = false;

  /// A widget tapped, for the app's shell to open and clear.
  final taps = ValueNotifier<WidgetLink?>(null);

  /// Moves on each time a widget has changed the plans (a day marked read in
  /// place), once this side has read them again ([catchUp]).
  final changes = ValueNotifier<int>(0);

  /// Begins once the library is open, and takes the tap that launched the
  /// app, if one did.
  Future<void> initialise(DatabaseService library) async {
    if (!supported) return;
    _library = library;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'tapped':
          await _takeTap();
        case 'changed':
          await catchUp();
      }
    });
    await _takeTap();
    // A day marked while the app was starting, before it could hear of it.
    await catchUp();
    refresh(redraw: true);
  }

  Future<void> _takeTap() async {
    try {
      final link =
          WidgetLink.parse(await _channel.invokeMethod<String>('takeLink'));
      if (link != null) taps.value = link;
    } catch (e) {
      debugPrint('A widget’s tap was lost: $e');
    }
  }

  /// Reads the preferences again, and says so if a widget has changed the
  /// plans. It writes them behind this side's back, and a change built on the
  /// copy held here would undo its own. Called whenever a widget says it has,
  /// and at launch and on coming back to the front in case it went unheard.
  Future<void> catchUp() async {
    if (!supported) return;
    await _reload(await SharedPreferences.getInstance());
  }

  /// [beside] is what this side has just written, which is no news.
  Future<void> _reload(SharedPreferences prefs,
      {(String, String)? beside}) async {
    try {
      final known = beside?.$1 == ReadingPlanStore.key
          ? beside!.$2
          : prefs.getString(ReadingPlanStore.key);
      await prefs.reload();
      if (prefs.getString(ReadingPlanStore.key) != known) changes.value++;
    } catch (e) {
      debugPrint('The preferences could not be read again: $e');
    }
  }

  /// Changes the preference [key], one of those the widgets write as well:
  /// the plans, the log of days read and what the reminders name
  /// ([ReminderRecord]). [change] is given what is stored and
  /// returns what to store instead, or null to leave it; it may be asked more
  /// than once, and only its last answer counts. Returns whether anything was
  /// written.
  ///
  /// A widget can mark a day at any moment, and this side hears of it only
  /// afterwards, so a list worked out from the copy held here could write over
  /// that day. On Android the write therefore goes through the store the widgets
  /// use (`WidgetStore.replace`), which refuses it if the list has moved on and
  /// says what is there now, for the change to be made again to that. There is
  /// no other way to write it: if that store can't be asked this throws, and the
  /// list stays as it was.
  static Future<bool> edit(
      String key, String? Function(String? stored) change) async {
    final prefs = await SharedPreferences.getInstance();
    if (!supported) {
      // Nothing waits between reading and writing, so two changes made here at
      // once both count.
      final value = change(prefs.getString(key));
      if (value == null) return false;
      await prefs.store((p) => p.setString(key, value));
      return true;
    }
    try {
      return await instance._editBesideWidgets(prefs, key, change);
    } catch (_) {
      // Whatever became of it, the pages show what is stored.
      await instance._reload(prefs);
      rethrow;
    }
  }

  Future<bool> _editBesideWidgets(SharedPreferences prefs, String key,
      String? Function(String? stored) change) async {
    var stored = prefs.getString(key);
    var refused = false;
    // Each refusal is a day marked on a widget, or a change made here, since
    // the last try. So many can only be a fault, and not a reason to write
    // over them.
    for (var tries = 0; tries < 100; tries++) {
      final value = change(stored);
      if (value == null) {
        if (refused) await _reload(prefs);
        return false;
      }
      final answer = await _channel.invokeMapMethod<String, Object?>(
          'replace', {'key': key, 'expected': stored, 'value': value});
      if (answer == null) break;
      if (answer['replaced'] == true) {
        // The copy here is behind, and any page showing a day a widget marked
        // meanwhile is told of it.
        await _reload(prefs, beside: refused ? null : (key, value));
        return true;
      }
      refused = true;
      stored = answer['stored'] as String?;
    }
    throw StateError('$key could not be changed beside the widgets');
  }

  /// Writes the mirror again, and has the widgets drawn if it changed or if
  /// [redraw] says something they read for themselves has. A burst of changes
  /// counts once, half a second after the last.
  void refresh({bool redraw = false}) {
    if (!supported || _library == null) return;
    _redraw = _redraw || redraw;
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 500), _write);
  }

  Future<void> _write() async {
    final library = _library;
    if (library == null) return;
    try {
      final mirror = jsonEncode((await WidgetMirror.of(library)).toJson());
      final prefs = await SharedPreferences.getInstance();
      final changed = prefs.getString(WidgetMirror.key) != mirror;
      if (changed) await prefs.setString(WidgetMirror.key, mirror);
      if (!changed && !_redraw) return;
      _redraw = false;
      await _channel.invokeMethod<void>('refresh');
    } catch (e) {
      // The library may be closed for a moment while a collection changes;
      // the widgets keep what they last showed.
      debugPrint('The widgets were not refreshed: $e');
    }
  }
}

/// What the widgets need from the library, stored under `widget_mirror`
/// (WidgetMirror.kt; the native Apple app's `WidgetMirror`): the section
/// titles of each plan's work, which name a day's portion, the work last
/// open, and which of the works a widget may open are installed.
class WidgetMirror {
  static const key = 'widget_mirror';

  final Map<int, List<({int id, String title})>> sections;
  final RecentReading? last;

  /// The author of [last]'s work, and how many sections it has.
  final String? author;
  final int count;
  final List<int> installed;

  const WidgetMirror({
    this.sections = const {},
    this.last,
    this.author,
    this.count = 0,
    this.installed = const [],
  });

  static Future<WidgetMirror> of(DatabaseService library) async {
    final plans = await ReadingPlanStore().load();
    final sections = <int, List<({int id, String title})>>{};
    for (final id in {for (final p in plans) p.sourceId}) {
      final found = await library.getSections(id);
      if (found.isNotEmpty) sections[id] = found;
    }

    // As Home's Continue reading: not a work a plan is reading through.
    final recent = await RecentReadingStore.held(
        await RecentReadingStore().load(), library.hasSource);
    final planned = {
      for (final p in plans)
        if (!p.isFinished) p.sourceId,
    };
    final last =
        recent.where((r) => !planned.contains(r.sourceId)).firstOrNull ??
            recent.firstOrNull;
    final count =
        last == null ? 0 : (await library.getSections(last.sourceId)).length;

    // The works a widget may open, so that a tap goes to the reader only
    // where there is something to read.
    final openable = {
      for (final c in (await DailyCatechisms.load()).catechisms) c.sourceId,
      for (final s in (await DailyDevotionals.load()).sources.values)
        s.sourceId,
      ...await _quotedSources(),
    }.toList()
      ..sort();
    return WidgetMirror(
      sections: sections,
      last: count == 0 ? null : last,
      author: last == null
          ? null
          : last.author ??
              (await library.getAuthors([last.sourceId])).values.firstOrNull,
      count: count,
      installed: [
        for (final id in openable)
          if (await library.hasSource(id)) id,
      ],
    );
  }

  /// The works assets/daily_quotes.json quotes. Only the widgets show the
  /// quotes, so the app reads no more of the file than this.
  static Future<Iterable<int>> _quotedSources() async {
    final doc =
        jsonDecode(await rootBundle.loadString('assets/daily_quotes.json'))
            as Map<String, dynamic>;
    return {
      for (final q in (doc['quotes'] as List).cast<Map<String, dynamic>>())
        q['sourceId'] as int,
    };
  }

  Map<String, Object?> toJson() => {
        'sectionTitles': {
          for (final MapEntry(:key, :value) in sections.entries)
            '$key': [for (final s in value) s.title],
        },
        'sectionIds': {
          for (final MapEntry(:key, :value) in sections.entries)
            '$key': [for (final s in value) s.id],
        },
        if (last case final last?)
          'continueReading': {
            'sourceId': last.sourceId,
            'title': last.title,
            if (author != null) 'author': author,
            if (last.section != null) 'section': last.section,
            'index': last.index.clamp(0, count - 1),
            'count': count,
          },
        'installedSources': installed,
      };
}
