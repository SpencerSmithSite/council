import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_gemma_litertlm/flutter_gemma_litertlm.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'src/widgets/cloud_consent_dialog.dart';
import 'src/services/database_service.dart';
import 'src/services/unit_id_migrations.dart';
import 'src/services/reading_plans.dart';
import 'src/services/reading_log.dart';
import 'src/services/reading_reminders.dart';
import 'src/services/reading_widgets.dart';
import 'src/services/recent_reading.dart';
import 'src/services/settings_provider.dart';
import 'src/services/widget_link.dart';
import 'src/services/inference/inference_provider.dart';
import 'src/services/inference/local_model_backend.dart';
import 'src/services/inference/local_model_catalogue.dart';
import 'src/services/search/search_requests.dart';
import 'src/services/search/semantic_search.dart';
import 'src/services/packs/pack_catalogue.dart';
import 'src/services/packs/pack_provider.dart';
import 'src/services/packs/pack_service.dart';
import 'src/services/updates/update_provider.dart';
import 'src/speech/read_aloud_player.dart';
import 'src/screens/bookmarks_screen.dart';
import 'src/screens/chat_history_screen.dart';
import 'src/screens/chat_screen.dart';
import 'src/screens/home_screen.dart';
import 'src/screens/notes_screen.dart';
import 'src/screens/read_screen.dart';
import 'src/screens/browse_screen.dart';
import 'src/screens/settings_screen.dart';
import 'src/screens/source_reader_screen.dart';
import 'src/screens/onboarding_screen.dart';
import 'src/theme/app_theme.dart';
import 'src/theme/floating_controls.dart';
import 'src/theme/window_translucency.dart';
import 'src/widgets/brand_loader.dart';
import 'src/widgets/update_sheet.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Route every database through the FFI factory backed by a bundled,
  // FTS5-enabled SQLite (sqlite3_flutter_libs). Without this the app opens the
  // platform's system SQLite, and Android's build has no FTS5 module — so the
  // lexical half of hybrid search threw `no such module: fts5` and the whole
  // Ask flow failed on Android while working on Apple. Must run before any
  // database is opened.
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // Show a first frame immediately (the branded splash) and do the heavy
  // startup work behind it, rather than blocking on a blank native splash. On
  // a fast device this barely flashes; on a slow one — or a slow first network
  // call — the reader sees the mark breathing instead of a frozen screen.
  runApp(const _CouncilBootstrap());
}

/// Runs the app's asynchronous startup, showing [BrandSplash] until it finishes.
///
/// Kept out of `main()` so the framework is already mounted and painting the
/// splash while the database decompresses, the embedding model loads (~20 MB),
/// and the installed library is read. There is deliberately no minimum splash
/// time: if startup is instant the reader should not be made to wait.
class _CouncilBootstrap extends StatefulWidget {
  const _CouncilBootstrap();

  @override
  State<_CouncilBootstrap> createState() => _CouncilBootstrapState();
}

class _CouncilBootstrapState extends State<_CouncilBootstrap> {
  late final Future<TheologyApp> _app = _bootstrap();

  Future<TheologyApp> _bootstrap() async {
    await _initialiseLocalModelRuntime();

    await _dropRecentlyViewed();

    // Initialize database
    final dbService = DatabaseService();
    final migrations = await UnitIdMigrations.load(DatabaseService.idSpace);
    await migrations.apply();
    await dbService.initialize(migrationIdSpace: migrations.corpusIdSpace);

    // Load persisted preferences before the first frame so the app doesn't
    // flash the wrong theme on launch.
    final settings = SettingsProvider();
    await settings.load();

    // The published model list kept at the last launch, before anything asks
    // which models exist; then a check for a newer one, kept for next launch.
    await LocalModelCatalogue.loadCached();
    unawaited(LocalModelCatalogue.refresh());

    final inference = InferenceProvider();
    await inference.load();

    // Semantic retrieval is loaded after the database and treated as optional:
    // it costs ~20 MB and a moment of startup, and a device that cannot run the
    // model should still get a searchable library rather than a failed launch.
    dbService.semantic = await SemanticSearch.tryLoad(dbService.database);

    // Reloading the vector index after a pack changes is not optional: it is a
    // snapshot taken at startup, so without it newly installed text is found by
    // lexical search and ignored by semantic search.
    final packs = PackProvider(
      PackService(
        dbService.database,
        onContentChanged: () async {
          // Both caches, not just the vectors. The recogniser holds a snapshot
          // of the sources table, and a scoped question asked after an install
          // was answered against the library as it was before it.
          dbService.invalidateRecogniser();
          await dbService.semantic?.reload();
          // A plan's work may have come or gone, and its reminders with it.
          unawaited(ReadingReminders.instance.reschedule());
          ReadingWidgets.instance.refresh(redraw: true);
        },
      ),
      await PackCatalogue.load(),
    );
    await packs.loadInstalled();

    // The daily reading-plan reminders (Android): they name each day's
    // portion from the library, follow every change to the plans, and are
    // moved on to the days ahead at each launch. Taps are carried out by
    // MainScreen.
    final reminders = ReadingReminders.instance;
    reminders.sectionTitles = dbService.getSectionTitles;
    final widgets = ReadingWidgets.instance;
    ReadingPlanStore.onChanged = () {
      unawaited(reminders.reschedule());
      widgets.refresh(redraw: true);
    };
    await reminders.initialise();

    // The Home screen widgets (Android): they show the plans, the days read
    // and the work last open, in the accent and with the catechism and the
    // devotional chosen in Settings.
    ReadingLogStore.onChanged = () => widgets.refresh(redraw: true);
    RecentReadingStore.onChanged = widgets.refresh;
    (Object?, String?, String?) shown() => (
          settings.quietAccent,
          settings.dailyCatechism,
          settings.dailyDevotional,
        );
    var showing = shown();
    settings.addListener(() {
      if (shown() == showing) return;
      showing = shown();
      widgets.refresh(redraw: true);
    });
    await widgets.initialise(dbService);
    // Now, with any day a widget marked while the app was starting.
    unawaited(reminders.reschedule());
    // Fetched at startup rather than when Browse is first opened. It is
    // 1.4 KB, and without it the coverage notice can name a collection but not
    // say what it costs. Not awaited, so a slow network never holds up launch.
    unawaited(packs.refresh());

    return TheologyApp(
      dbService: dbService,
      packs: packs,
      settings: settings,
      inference: inference,
    );
  }

  /// Throw away the reading history of a screen that no longer exists.
  ///
  /// Recently Viewed was reachable only from a home screen that the Read tab
  /// replaced, so for some time the app went on recording up to fifty passages
  /// to disk that nothing could ever display. The screen and its service are
  /// gone; this clears what they left on devices that ran those builds, rather
  /// than leaving a reader's history sitting there unread and unreachable.
  ///
  /// Cheap and idempotent — a key that is not there is not an error — so it
  /// stays rather than needing a migration number to retire it.
  Future<void> _dropRecentlyViewed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('recently_viewed');
  }

  /// Registers the engine that runs a downloaded model.
  ///
  /// `flutter_gemma` has been a core package with no engine of its own since
  /// 1.0: without both this call and an engine package, the first download
  /// fails with "FlutterGemma not initialized" and the downloadable-model
  /// backend is dead on arrival.
  ///
  /// LiteRT-LM rather than MediaPipe, because it is the only one of the two
  /// that runs on desktop as well as phones. That is what lets one engine and
  /// one model cover all five platforms instead of a mobile pair and a desktop
  /// pair drifting apart.
  ///
  /// Cheap — it wires up a registry and touches no weights — but deliberately
  /// awaited before anything else, because it must be in place before any
  /// screen can reach the model settings.
  Future<void> _initialiseLocalModelRuntime() async {
    if (!LocalModelChoice.runsHere) return;
    try {
      await FlutterGemma.initialize(
        inferenceEngines: const [LiteRtLmEngine()],
      );
    } catch (e) {
      // A reader who is not using a downloaded model should still get a
      // working library, so this must not be able to fail the launch. The
      // backend's own checkStatus reports the problem if they do try to use it.
      debugPrint('Local model runtime unavailable: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TheologyApp>(
      future: _app,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.data!;

        // The splash needs the basic app scaffolding (Directionality, a media
        // query) around it, but not a theme — it paints Quiet's page itself.
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: snapshot.hasError
              ? _BootstrapError(error: snapshot.error!)
              : const BrandSplash(message: 'Preparing your library…'),
        );
      },
    );
  }
}

/// Shown if startup itself fails — rare, but better than a splash that never
/// resolves.
class _BootstrapError extends StatelessWidget {
  final Object error;

  const _BootstrapError({required this.error});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 40),
              const SizedBox(height: 16),
              const Text(
                'Council could not start.',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text('$error', textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

class TheologyApp extends StatelessWidget {
  final DatabaseService dbService;
  final PackProvider packs;
  final SettingsProvider settings;
  final InferenceProvider inference;

  const TheologyApp({
    super.key,
    required this.dbService,
    required this.packs,
    required this.settings,
    required this.inference,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<DatabaseService>.value(value: dbService),
        ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ChangeNotifierProvider<InferenceProvider>.value(value: inference),
        ChangeNotifierProvider<PackProvider>.value(value: packs),
        // Constructed here rather than in the bootstrap because it must not
        // touch the network before the first frame: the launch check is
        // deliberately something that happens *behind* a usable app.
        ChangeNotifierProvider<UpdateProvider>(
          create: (_) => UpdateProvider(),
        ),
        // One for the app, so listening carries on past the reader.
        ChangeNotifierProvider<ReadAloudPlayer>(
          create: (_) => ReadAloudPlayer(),
        ),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          final themes =
              resolveThemes(settings.themeId, accent: settings.quietAccent);
          final translucency = settings.translucency;
          // A see-through window needs a see-through page. The opaque themes
          // stay on as the high-contrast pair, so asking the system for more
          // contrast turns the page solid again.
          final seeThrough = translucency.windowIsTranslucent;
          final opacity = translucency.surfaceOpacity;
          return MaterialApp(
            title: 'Council',
            theme: seeThrough
                ? seeThroughTheme(themes.light, opacity)
                : themes.light,
            darkTheme: seeThrough
                ? seeThroughTheme(themes.dark, opacity)
                : themes.dark,
            highContrastTheme: themes.light,
            highContrastDarkTheme: themes.dark,
            themeMode: settings.themeMode,
            // Apply the font-size preference app-wide rather than per-screen.
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return WindowBackdropSync(
                translucency: translucency,
                child: MediaQuery(
                  data: media.copyWith(
                    textScaler: TextScaler.linear(settings.fontScale),
                  ),
                  // Tapping away from a field dismisses the keyboard, on every
                  // screen including pushed ones.
                  //
                  // iOS gives a text field no escape of its own: a multi-line
                  // composer's return key inserts a newline, and a form field
                  // behind the keyboard cannot be scrolled if its screen does not
                  // scroll — so the keyboard could take half the display with
                  // nothing on screen able to close it. Translucent, so buttons
                  // and list rows still receive their own taps; the arena gives
                  // the tap to the innermost recognizer and this only fires when
                  // nothing else claims it.
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              );
            },
            // First run goes to setup. Gated on a stored flag rather than on an
            // empty library, so someone who deliberately removed everything is
            // not walked through setup again on every launch.
            home: settings.hasOnboarded
                ? const VoiceConsentAsker(child: MainScreen())
                : const OnboardingScreen(),
          );
        },
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

/// The three primary areas.
///
/// Asking is what the app is for, so Ask is first. Browse, Search and Bookmarks
/// collapsed into Read — three routes into one act. Settings is not one of
/// these: it sits at the foot of the drawer and behind the floating gear,
/// not in the primary navigation.
enum _Area {
  home('Home'),
  read('Library'),
  ask('Ask'),
  notes('Notes');

  const _Area(this.title);
  final String title;

  IconData get icon => switch (this) {
        _Area.home => AppIcons.home,
        _Area.ask => AppIcons.ask,
        _Area.read => AppIcons.read,
        _Area.notes => AppIcons.notes,
      };
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  _Area _area = _Area.home;

  @override
  void initState() {
    super.initState();
    // A search asked for by a screen over this one.
    SearchRequests.asked.addListener(_runSearch);
    WidgetsBinding.instance.addObserver(this);
    // A reading-plan reminder tapped, now or to launch the app.
    ReadingReminders.instance.taps.addListener(_openReminder);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openReminder());
    // A Home screen widget tapped, likewise, or a day marked read on one.
    ReadingWidgets.instance.taps.addListener(_openWidgetLink);
    ReadingWidgets.instance.changes.addListener(_widgetChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openWidgetLink());
    // After the first frame, not during it: this is a network call, and the
    // reader is here to read rather than to wait for one. It says nothing at
    // all unless a newer build exists — no spinner, no error on a device with
    // no connection.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdate());
  }

  @override
  void dispose() {
    SearchRequests.asked.removeListener(_runSearch);
    WidgetsBinding.instance.removeObserver(this);
    ReadingReminders.instance.taps.removeListener(_openReminder);
    ReadingWidgets.instance.taps.removeListener(_openWidgetLink);
    ReadingWidgets.instance.changes.removeListener(_widgetChanged);
    super.dispose();
  }

  /// Back in front, perhaps on another day: the reminders ahead move on,
  /// from the plans as a widget may have left them.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ReadingWidgets.instance
          .catchUp()
          .then((_) => ReadingReminders.instance.reschedule()));
    }
  }

  /// A widget marked a day read: Home shows it, and the reminders move on.
  void _widgetChanged() {
    _homeKey.currentState?.refresh();
    unawaited(ReadingReminders.instance.reschedule());
  }

  /// A tapped widget: Home, with what the widget showed opened over it.
  Future<void> _openWidgetLink() async {
    final link = ReadingWidgets.instance.taps.value;
    if (link == null || !mounted) return;
    ReadingWidgets.instance.taps.value = null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(_Area.home);
    final home = _homeKey.currentState;
    switch (link) {
      case HomeLink() || PlanLink():
        break;
      case PlanDaysLink(:final planId):
        await home?.openPlanDays(planId);
      case ReaderLink(:final sourceId, :final unitId):
        await home?.openWork(sourceId, unitId: unitId);
      case CatechismAnswerLink():
        home?.revealAnswer();
      case DevotionalLink():
        await home?.openDevotional();
    }
  }

  /// A tapped reading-plan reminder: Home, with the day's reading opened
  /// over it when the reminder named one plan's (several plans' open Home,
  /// which lists them).
  Future<void> _openReminder() async {
    final tap = ReadingReminders.instance.taps.value;
    if (tap == null || !mounted) return;
    ReadingReminders.instance.taps.value = null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(_Area.home);
    final opening = tap.opening;
    if (opening == null) return;
    if (opening
        case ReminderOpening(section: null, :final planId, :final day?)) {
      await _homeKey.currentState?.openPlanDay(planId, day);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderScreen(
          sourceId: opening.sourceId,
          title: opening.title,
          initialIndex: opening.section,
        ),
      ),
    );
    _homeKey.currentState?.refresh();
  }

  Future<void> _checkForUpdate() async {
    final updates = context.read<UpdateProvider>();
    await updates.checkOnLaunch(
      enabled: context.read<SettingsProvider>().autoCheckUpdates,
    );
    if (!mounted || updates.release == null) return;
    await UpdateSheet.show(context);
  }

  final _scaffoldKey = GlobalKey<ScaffoldState>();

  /// Reaches into the Ask tab so the compose button can start a new thread,
  /// and so a conversation chosen in the history list can be opened *there*
  /// rather than in a second screen showing the same thread.
  final _chatKey = GlobalKey<ChatScreenState>();
  final _homeKey = GlobalKey<HomeScreenState>();
  final _readKey = GlobalKey<ReadScreenState>();
  final _notesKey = GlobalKey<NotesScreenState>();

  Widget _screenFor(_Area area) => switch (area) {
        _Area.home => HomeScreen(
            key: _homeKey,
            onOpenLibrary: () => _select(_Area.read),
          ),
        _Area.ask => ChatScreen(key: _chatKey),
        _Area.read => ReadScreen(
            key: _readKey,
            onAskWithin: (scope) {
              _select(_Area.ask);
              _chatKey.currentState?.keepWithin(scope);
            },
          ),
        _Area.notes => NotesScreen(key: _notesKey, embedded: true),
      };

  void _select(_Area area) {
    setState(() => _area = area);
    // Home lists what was read lately, which changes in the other areas.
    if (area == _Area.home) _homeKey.currentState?.refresh();
    if (area == _Area.notes) _notesKey.currentState?.reload();
  }

  /// A search from a screen over this one, an author's page: back to the
  /// Library, with its results.
  void _runSearch() {
    final request = SearchRequests.asked.value;
    if (request == null || !mounted) return;
    SearchRequests.asked.value = null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(_Area.read);
    _readKey.currentState?.searchWithin(request.scope, request.text);
  }

  Future<void> _openHistory() async {
    final id = await Navigator.push<int>(
      context,
      MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
    );
    if (!mounted) return;
    if (id == null) {
      // Nothing chosen, but the open thread may have been deleted there.
      await _chatKey.currentState?.leaveIfDeleted();
      return;
    }
    setState(() => _area = _Area.ask);
    await _chatKey.currentState?.openConversation(id);
  }

  @override
  Widget build(BuildContext context) {
    // The navigation is a left drawer opened from a floating bubble, with
    // settings floating top-right and the content full-bleed behind both, so
    // the chrome hovers over the content rather than sitting in solid bars.
    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _NavigationDrawer(
        current: _area,
        onSelect: (area) {
          _select(area);
          Navigator.pop(context);
        },
        onOpenBookmarks: () {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BookmarksScreen()),
          );
        },
        onOpenCollections: () {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BrowseScreen()),
          );
        },
        onOpenHistory: () {
          Navigator.pop(context);
          _openHistory();
        },
        onOpenSettings: () {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SettingsScreen()),
          );
        },
      ),
      // Full-bleed: the content paints edge to edge, so a list scrolls under
      // the floating controls rather than stopping at a bar.
      body: Stack(
        children: [
          Positioned.fill(
            child: IndexedStack(
              index: _area.index,
              children: [for (final a in _Area.values) _screenFor(a)],
            ),
          ),

          // Under a phone's status bar, the page itself, fading out across
          // the floating bubbles: content scrolls away beneath them rather
          // than running through the clock. Phones only (a desktop window
          // has no status bar, and a see-through one would show a band).
          if (top > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: top + 60,
              child: IgnorePointer(
                child: _TopScrim(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  solid: top / (top + 60),
                ),
              ),
            ),

          // Top-left: open the navigation drawer.
          Positioned(
            top: top + 8,
            left: ChromeMetrics.edgeInset,
            child: FloatingBubble(
              icon: AppIcons.menu,
              tooltip: 'Menu',
              onTap: () => _scaffoldKey.currentState?.openDrawer(),
            ),
          ),

          // Top-right: settings, and — on Ask only — a compose button. Launch
          // already lands on an empty thread, so this is for putting the
          // current one away mid-session and starting over.
          Positioned(
            top: top + 8,
            right: ChromeMetrics.edgeInset,
            child: Row(
              children: [
                if (_area == _Area.ask) ...[
                  FloatingBubble(
                    icon: AppIcons.newChat,
                    tooltip: 'New conversation',
                    onTap: () => _chatKey.currentState?.startNewConversation(),
                  ),
                  const SizedBox(width: 8),
                ],
                // Home has Settings beside its greeting instead.
                if (_area != _Area.home)
                  FloatingBubble(
                    icon: AppIcons.settings,
                    tooltip: 'Settings',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SettingsScreen()),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The page's colour under a phone's status bar, solid there so the clock
/// reads, then easing out across the floating bubbles on a smooth curve (no
/// step for the eye to catch). A wash, not a blur: a blur ends in a hard line
/// and smears the bubbles' shadows, and a long wash lets Home's verse glow
/// run on beneath it rather than cutting it off with a darker bar.
class _TopScrim extends StatelessWidget {
  final Color color;

  /// Where the status bar ends, as a fraction of the height.
  final double solid;

  const _TopScrim({required this.color, required this.solid});

  @override
  Widget build(BuildContext context) {
    // An ease-out from solid to nothing: alpha (1 - t)^2 at a few points.
    const steps = [0.0, 0.15, 0.35, 0.6, 1.0];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color,
            for (final t in steps)
              color.withValues(alpha: color.a * (1 - t) * (1 - t)),
          ],
          stops: [0, for (final t in steps) solid + (1 - solid) * t],
        ),
      ),
    );
  }
}

/// The navigation sidebar: the three primary areas, then the reader's own
/// material below a rule, and Settings pinned to the foot.
///
/// Bookmarks, Notes and Chat history are deliberately *not* areas. An area is a
/// place the app can sit in; these three are lists you go into, take something
/// out of, and come back from — a bookmark opens the passage it marks, Notes
/// opens an editor, and picking a conversation puts it in the Ask tab rather
/// than becoming a fourth destination of its own.
///
/// Bookmarks sits with them rather than in the Read tab's header, where it used
/// to live. Read is a shelf of *works*; a bookmark points at a passage inside
/// one. Putting the list of saved passages behind a button on the shelf made it
/// look like a way to filter the shelf, which it never was — that button is now
/// the starred-works filter, which is what readers were reaching for.
class _NavigationDrawer extends StatelessWidget {
  final _Area current;
  final ValueChanged<_Area> onSelect;
  final VoidCallback onOpenBookmarks;
  final VoidCallback onOpenCollections;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenSettings;

  const _NavigationDrawer({
    required this.current,
    required this.onSelect,
    required this.onOpenBookmarks,
    required this.onOpenCollections,
    required this.onOpenHistory,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final translucency = context.watch<SettingsProvider>().translucency;

    // The drawer's own Material is left clear and the panel inside paints the
    // surface, so the panel can frost the page behind it when the reader has
    // asked for that. With translucency off it paints the same solid surface
    // the drawer always had.
    return Drawer(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      child: TranslucentPanel(
        translucency: translucency,
        color: scheme.surface,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Scrolls if a short window can't fit every row, so Settings
              // below stays pinned to the foot.
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                      child: Text('Council',
                          style: Theme.of(context).textTheme.headlineSmall),
                    ),
                    const SizedBox(height: 8),
                    for (final area in _Area.values)
                      _DrawerRow(
                        icon: area.icon,
                        title: area.title,
                        selected: area == current,
                        onTap: () => onSelect(area),
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Divider(height: 1),
                    ),
                    _DrawerRow(
                      icon: AppIcons.bookmark,
                      title: 'Bookmarks',
                      selected: false,
                      onTap: onOpenBookmarks,
                    ),
                    _DrawerRow(
                      icon: AppIcons.browse,
                      title: 'Collections',
                      selected: false,
                      onTap: onOpenCollections,
                    ),
                    _DrawerRow(
                      icon: AppIcons.history,
                      title: 'Chat history',
                      selected: false,
                      onTap: onOpenHistory,
                    ),
                  ],
                ),
              ),
              // Settings at the foot of the sidebar, as on the Mac, so it is
              // always one place away whatever screen is showing.
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _DrawerRow(
                  icon: AppIcons.settings,
                  title: 'Settings',
                  selected: false,
                  onTap: onOpenSettings,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawerRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  const _DrawerRow({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        shape: squircle(12),
        child: InkWell(
          customBorder: squircle(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 14),
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 17,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
