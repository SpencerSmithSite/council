import 'dart:async';
import 'dart:convert';

import 'package:council/src/screens/home_screen.dart';
import 'package:council/src/widgets/reading_plan_days.dart';
import 'package:council/src/screens/source_reader_screen.dart';
import 'package:council/src/services/daily_catechism.dart';
import 'package:council/src/services/daily_devotional.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/reading_log.dart';
import 'package:council/src/services/reading_plans.dart';
import 'package:council/src/services/reading_widgets.dart';
import 'package:council/src/services/recent_reading.dart';
import 'package:council/src/services/settings_provider.dart';
import 'package:council/src/services/user_database.dart';
import 'package:council/src/speech/read_aloud_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What the app tells the Android widgets of the library, and where Home
/// takes their taps.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database corpus;
  late Database userDb;
  late DatabaseService db;

  Future<void> work(
      int id, String title, String? author, List<String?> sections) async {
    await corpus
        .insert('sources', {'id': id, 'title': title, 'author': author});
    for (final (i, section) in sections.indexed) {
      await corpus.insert('content_units', {
        'id': id * 1000 + i,
        'source_id': id,
        'sequence': i + 1,
        'title': section,
        'unit_type': 'chapter',
        'content': 'Words of $section.',
      });
    }
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    corpus = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    await corpus.execute('CREATE TABLE traditions (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE source_types (id INTEGER PRIMARY KEY, '
        'name TEXT)');
    await corpus.execute('CREATE TABLE sources (id INTEGER PRIMARY KEY, '
        'slug TEXT, title TEXT, author TEXT, date_composed TEXT, source_url TEXT, '
        'license TEXT, tradition_id INTEGER, source_type_id INTEGER)');
    await corpus.execute('CREATE TABLE content_units (id INTEGER PRIMARY KEY, '
        'source_id INTEGER, sequence INTEGER, title TEXT, unit_number INTEGER, '
        'unit_type TEXT, content TEXT)');
    await corpus.execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, '
        'name TEXT, slug TEXT, category TEXT)');
    await corpus.execute('CREATE TABLE content_tags (content_unit_id INTEGER, '
        'tag_id INTEGER)');
    await work(1, 'The Holy Bible', null,
        [for (var c = 1; c <= 10; c++) 'Genesis $c']);
    await work(2, 'The Pilgrim’s Progress', 'John Bunyan',
        ['The first part', null, 'The second part']);
    userDb = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    await UserDatabase.useForTesting(userDb);
    db = DatabaseService()..useForTesting(corpus);
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await corpus.close();
    await userDb.close();
  });

  ReadingPlan plan({Set<int> read = const {}, String id = 'p'}) => ReadingPlan(
      id: id,
      name: 'Genesis in a week',
      sourceId: 1,
      title: 'The Holy Bible',
      first: 0,
      count: 10,
      days: 5,
      readDays: read,
      started: DateTime(2026, 12, 1));

  RecentReading recent(int id, String title, int index) => RecentReading(
      sourceId: id,
      title: title,
      section: null,
      index: index,
      at: DateTime(2026, 12, 17));

  Future<Map<String, dynamic>> mirror() async =>
      jsonDecode(jsonEncode((await WidgetMirror.of(db)).toJson()))
          as Map<String, dynamic>;

  group('the mirror', () {
    test('names a plan’s sections, and the work open besides it', () async {
      await ReadingPlanStore().add(plan());
      await RecentReadingStore().note(recent(2, 'The Pilgrim’s Progress', 1));
      await RecentReadingStore().note(recent(1, 'The Holy Bible', 4));
      final m = await mirror();
      expect(m['sectionTitles'], {
        '1': [for (var c = 1; c <= 10; c++) 'Genesis $c']
      });
      expect(m['sectionIds'], {
        '1': [for (var i = 0; i < 10; i++) 1000 + i]
      });
      // The Bible is read by the plan, so the other work is the one to
      // continue; its author was looked up.
      expect(m['continueReading'], {
        'sourceId': 2,
        'title': 'The Pilgrim’s Progress',
        'author': 'John Bunyan',
        'index': 1,
        'count': 3,
      });
    });

    test('falls back to the plan’s own work, and stays inside it', () async {
      await ReadingPlanStore().add(plan());
      // A place past the end, from an edition that ran longer; and a work
      // since removed, which is not offered.
      await RecentReadingStore().note(recent(1, 'The Holy Bible', 40));
      await RecentReadingStore().note(recent(9, 'Gone', 0));
      final reading = (await mirror())['continueReading'] as Map;
      expect(reading['sourceId'], 1);
      expect(reading['index'], 9);
      expect(reading['count'], 10);
    });

    test('names no sections of a plan’s work that isn’t installed', () async {
      await ReadingPlanStore().add(plan());
      await corpus.delete('content_units', where: 'source_id = 1');
      expect((await mirror())['sectionTitles'], isEmpty);
    });

    test('says nothing of a library with nothing read', () async {
      final m = await mirror();
      expect(m['sectionTitles'], isEmpty);
      expect(m.containsKey('continueReading'), isFalse);
      expect(m['installedSources'], isEmpty);
    });

    test('says which of the works a widget opens are here', () async {
      final shorter = (await DailyCatechisms.load()).catechismFor(null)!;
      final spurgeon = (await DailyDevotionals.load())
          .sources[DevotionalBook.morningEvening]!;
      await work(shorter.sourceId, shorter.title, null, ['Q. 1']);
      await work(spurgeon.sourceId, spurgeon.title, null, ['January 1']);
      expect((await mirror())['installedSources'],
          [shorter.sourceId, spurgeon.sourceId]..sort());
    });
  });

  group('a day marked on a widget', () {
    const channel = MethodChannel('site.spencersmith.council/widgets');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final widgets = ReadingWidgets.instance;

    /// Android's store, which the widgets write too: it takes the app's
    /// change only over what the app worked it out from, one at a time, and
    /// says what is stored.
    var turn = Future<Object?>.value();
    Future<Object?> kotlin(MethodCall call) => turn = turn.then((_) async {
          if (call.method != 'replace') return null;
          final {'key': String key, 'value': String value} =
              call.arguments as Map;
          final store = SharedPreferencesStorePlatform.instance;
          final stored = (await store.getAll())['flutter.$key'];
          if (stored != call.arguments['expected']) {
            return {'replaced': false, 'stored': stored};
          }
          await store.setValue('String', 'flutter.$key', value);
          return {'replaced': true, 'stored': value};
        });

    setUp(() {
      ReadingWidgets.supportedInTest = true;
      messenger.setMockMethodCallHandler(channel, kotlin);
    });

    tearDown(() {
      ReadingWidgets.supportedInTest = false;
      messenger.setMockMethodCallHandler(channel, null);
    });

    /// Written as a widget does: to the store, behind the copy held here.
    Future<void> markOnWidget(Set<int> read,
            {List<ReadingPlan> beside = const []}) =>
        SharedPreferencesStorePlatform.instance.setValue(
            'String',
            'flutter.${ReadingPlanStore.key}',
            jsonEncode([plan(read: read), ...beside]));

    Future<Set<int>> read() async =>
        (await ReadingPlanStore().load()).first.readDays;

    /// What Kotlin tells the app, when it is there to hear.
    Future<void> tell(String method) => messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
        (_) {});

    test('while the app was starting is known by the time it has', () async {
      await ReadingPlanStore().add(plan());
      await markOnWidget({0});
      expect(await read(), isEmpty);
      final before = widgets.changes.value;
      await widgets.initialise(db);
      expect(await read(), {0});
      expect(widgets.changes.value, before + 1);
    });

    test('before the app hears of it is kept by the app’s next change',
        () async {
      await ReadingPlanStore().add(plan());
      await ReadingPlanStore().add(plan(id: 'q'));
      await widgets.initialise(db);
      final before = widgets.changes.value;
      await markOnWidget({0}, beside: [plan(id: 'q')]);
      // Not yet told.
      await ReadingPlanStore().markRead('p', DateTime.now(), day: 1);
      expect(await read(), {0, 1});
      expect(widgets.changes.value, before + 1);
      await tell('changed');
      expect(await read(), {0, 1});
      expect(widgets.changes.value, before + 1);
      // A change to another plan writes them all, so it matters there too.
      await markOnWidget({0, 1, 2}, beside: [plan(id: 'q')]);
      await ReadingPlanStore().remove('q');
      expect(await read(), {0, 1, 2});
    });

    test('at the very moment of the app’s change is kept', () async {
      await ReadingPlanStore().add(plan());
      await widgets.initialise(db);
      var asked = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        // Widgets get in first, more often than the app once tried.
        if (call.method == 'replace' && ++asked <= 20) {
          await markOnWidget({asked.isEven ? 0 : 1, 2});
        }
        return kotlin(call);
      });
      await ReadingPlanStore().markRead('p', DateTime.now(), day: 4);
      expect(await read(), {0, 2, 4});
      expect(await ReadingLogStore().load(), hasLength(1));
    });

    test('is kept when the app’s change is never taken', () async {
      await ReadingPlanStore().add(plan());
      messenger.setMockMethodCallHandler(channel, (call) async {
        await markOnWidget({0});
        return {'replaced': false, 'stored': null};
      });
      await expectLater(
          ReadingPlanStore().markRead('p', DateTime.now(), day: 1),
          throwsStateError);
      expect(await read(), {0});
      expect(await ReadingLogStore().load(), isEmpty);
    });

    test('logs nothing more if its plan is deleted first', () async {
      await ReadingPlanStore().add(plan());
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.arguments case {'key': ReadingPlanStore.key}
            when (await ReadingPlanStore().load()).isNotEmpty) {
          await SharedPreferencesStorePlatform.instance
              .setValue('String', 'flutter.${ReadingPlanStore.key}', '[]');
        }
        return kotlin(call);
      });
      await ReadingPlanStore().markRead('p', DateTime.now(), day: 0);
      expect(await ReadingPlanStore().load(), isEmpty);
      expect(await ReadingLogStore().load(), isEmpty);
    });

    test('two changes the app makes at once both count', () async {
      await ReadingPlanStore().add(plan());
      final now = DateTime.now();
      await Future.wait([
        for (var d = 0; d < 4; d++)
          ReadingPlanStore().markRead('p', now, day: d),
      ]);
      expect(await read(), {0, 1, 2, 3});
    });

    test('logs its day beside those the app logs', () async {
      await ReadingLogStore().record(DateTime(2026, 12, 1));
      await SharedPreferencesStorePlatform.instance.setValue('String',
          'flutter.${ReadingLogStore.key}', '["2026-12-01","2026-12-02"]');
      expect(await ReadingLogStore().record(DateTime(2026, 12, 3)), isTrue);
      expect(await ReadingLogStore().load(),
          {'2026-12-01', '2026-12-02', '2026-12-03'});
      expect(await ReadingLogStore().record(DateTime(2026, 12, 3)), isFalse);
    });

    test('is kept, and shown, when the widgets’ store can’t be asked',
        () async {
      await ReadingPlanStore().add(plan());
      await ReadingLogStore().record(DateTime(2026, 12, 1));
      messenger.setMockMethodCallHandler(channel, (_) async {
        // The widget gets in as the app’s change fails.
        await markOnWidget({0});
        throw PlatformException(code: 'gone');
      });
      final before = widgets.changes.value;
      await expectLater(
          ReadingPlanStore().markRead('p', DateTime.now(), day: 1),
          throwsA(isA<PlatformException>()));
      expect(await read(), {0});
      expect(widgets.changes.value, before + 1);
      // Reading on in a work isn’t stopped by a day that can’t be logged.
      expect(await ReadingLogStore().record(DateTime(2026, 12, 3)), isFalse);
      expect(await ReadingLogStore().load(), {'2026-12-01'});
    });

    test('is kept, and shown, when the widgets’ store doesn’t answer',
        () async {
      await ReadingPlanStore().add(plan());
      await markOnWidget({0});
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      final before = widgets.changes.value;
      await expectLater(
          ReadingPlanStore().markRead('p', DateTime.now(), day: 1),
          throwsStateError);
      expect(await read(), {0});
      expect(widgets.changes.value, before + 1);
    });

    test('is not undone by the app’s next change', () async {
      await ReadingPlanStore().add(plan());
      await widgets.initialise(db);
      await markOnWidget({0});
      await tell('changed');
      await ReadingPlanStore().markRead('p', DateTime.now(), day: 1);
      expect(await read(), {0, 1});
    });

    test('unheard, is caught up on when the app is next in front', () async {
      await ReadingPlanStore().add(plan());
      await widgets.initialise(db);
      final before = widgets.changes.value;
      await markOnWidget({0});
      await widgets.catchUp();
      expect(await read(), {0});
      expect(widgets.changes.value, before + 1);
      // Nothing new, nothing said.
      await widgets.catchUp();
      expect(widgets.changes.value, before + 1);
    });
  });

  group('a tap', () {
    final key = GlobalKey<HomeScreenState>();

    Future<void> settle(WidgetTester tester) async {
      for (var round = 0; round < 6; round++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> home(WidgetTester tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<DatabaseService>.value(value: db),
          ChangeNotifierProvider<SettingsProvider>(
              create: (_) => SettingsProvider()),
          ChangeNotifierProvider<ReadAloudPlayer>(
              create: (_) => ReadAloudPlayer(engines: [])),
        ],
        child: MaterialApp(home: Scaffold(body: HomeScreen(key: key))),
      ));
      await settle(tester);
    }

    testWidgets('on a reading opens it at its section', (tester) async {
      await home(tester);
      unawaited(key.currentState!.openWork(2, unitId: 2002));
      await settle(tester);
      expect(find.text('3 of 3'), findsOneWidget);
    });

    testWidgets('that marks the open reading read is shown by the reader',
        (tester) async {
      await ReadingPlanStore().add(plan());
      await home(tester);
      unawaited(key.currentState!.openWork(1, unitId: 1001));
      await settle(tester);
      expect(find.text('Mark as read'), findsOneWidget);
      await ReadingPlanStore().markRead('p', DateTime.now(), day: 0);
      ReadingWidgets.instance.changes.value++;
      await settle(tester);
      expect(find.text('Mark as read'), findsNothing);
    });

    testWidgets('of the reader’s own that can’t be kept is not shown as kept',
        (tester) async {
      await ReadingPlanStore().add(plan());
      await home(tester);
      unawaited(key.currentState!.openWork(1, unitId: 1001));
      await settle(tester);
      const channel = MethodChannel('site.spencersmith.council/widgets');
      ReadingWidgets.supportedInTest = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel, (_) async => throw PlatformException(code: 'gone'));
      addTearDown(() {
        ReadingWidgets.supportedInTest = false;
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      expect(find.text('Mark as read'), findsOneWidget);
      expect(find.text('Day 1 of 5 read'), findsNothing);
      expect(find.textContaining('couldn’t be saved'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('of the reader’s own on a plan since stopped marks nothing',
        (tester) async {
      await ReadingPlanStore().add(plan());
      await home(tester);
      unawaited(key.currentState!.openWork(1, unitId: 1001));
      await settle(tester);
      const channel = MethodChannel('site.spencersmith.council/widgets');
      ReadingWidgets.supportedInTest = true;
      // The plan goes as the mark is on its way, which is made again to what is
      // stored by then.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        final platform = SharedPreferencesStorePlatform.instance;
        const stored = 'flutter.${ReadingPlanStore.key}';
        if (call.arguments['expected'] != '[]') {
          await platform.setValue('String', stored, '[]');
          return {'replaced': false, 'stored': '[]'};
        }
        await platform.setValue(
            'String', stored, call.arguments['value'] as String);
        return {'replaced': true, 'stored': call.arguments['value']};
      });
      addTearDown(() {
        ReadingWidgets.supportedInTest = false;
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      expect(await tester.runAsync(ReadingPlanStore().load), isEmpty);
      expect(find.text('Day 1 of 5 read'), findsNothing);
      expect(find.text('Mark as read'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a reminder with only its day opens that day’s reading',
        (tester) async {
      await ReadingPlanStore().add(plan());
      await home(tester);
      unawaited(key.currentState!.openPlanDay('p', 1));
      await settle(tester);
      expect(find.text('3 of 10'), findsOneWidget);
      Navigator.of(key.currentContext!).pop();
      await settle(tester);
      // Its work isn't here: the plan's days are.
      await ReadingPlanStore().add(ReadingPlan(
          id: 'gone',
          name: 'Gone',
          sourceId: 9,
          title: 'Gone',
          first: 0,
          count: 5,
          days: 5,
          started: DateTime(2026)));
      unawaited(key.currentState!.openPlanDay('gone', 1));
      await settle(tester);
      expect(find.byType(ReadingPlanDaysScreen), findsOneWidget);
      expect(find.byType(SourceReaderScreen), findsNothing);
    });

    testWidgets('on a work since removed stays on Home', (tester) async {
      await home(tester);
      unawaited(key.currentState!.openWork(9, unitId: 9000));
      await settle(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('on the season opens every day of the plan', (tester) async {
      await ReadingPlanStore().add(plan(read: {0}));
      await home(tester);
      unawaited(key.currentState!.openPlanDays('p'));
      await settle(tester);
      expect(find.text('1 of 5 days read'), findsOneWidget);
      expect(find.text('Genesis 3–4'), findsWidgets);
    });

    testWidgets('on the catechism shows the answer', (tester) async {
      final question = (await tester.runAsync(DailyCatechisms.load))!
          .forDate(DateTime.now(), null)!;
      await home(tester);
      expect(find.textContaining(question.answer), findsNothing);
      unawaited(key.currentState!.revealAnswer());
      await settle(tester);
      expect(find.textContaining(question.answer), findsOneWidget);
    });
  });
}
