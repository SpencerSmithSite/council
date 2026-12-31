import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/daily_catechism.dart';
import '../services/daily_devotional.dart';
import '../services/daily_verse.dart';
import '../services/database_service.dart';
import '../services/packs/pack_provider.dart';
import '../services/reading_plans.dart';
import '../services/reading_reminders.dart';
import '../services/recent_reading.dart';
import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import '../widgets/daily_devotional_section.dart';
import '../widgets/reading_plan_days.dart';
import '../widgets/plan_change.dart';
import '../widgets/reading_plan_picker.dart';
import '../widgets/reading_reminder_tiles.dart';
import 'settings_screen.dart';
import 'source_reader_screen.dart';

/// Home: the day, a verse set large, where the reader left off, today's
/// reading from any plan, a catechism question, Spurgeon's reading for the
/// day, and what they have been reading lately.
///
/// The Quiet design's front page. Nothing on it is a control panel: one verse
/// to read, one place to pick up, one question to learn, a short list.
/// Everything else is a tab away.
class HomeScreen extends StatefulWidget {
  /// Opens the Library tab, for a reader with nothing to continue.
  final VoidCallback? onOpenLibrary;

  const HomeScreen({super.key, this.onOpenLibrary});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  DailyVerse? _verse;
  DailyCatechisms? _catechisms;

  /// Which catechisms' sources the library holds, so their questions open.
  Set<int> _installedCatechisms = const {};
  List<RecentReading>? _recent;
  ReadingProgress? _progress;
  Map<int, String> _authors = const {};

  /// The reading plans, and their works' section titles (by source id) to
  /// name each day's portion: null for a work that isn't installed, and no
  /// entry until it has been looked for.
  List<ReadingPlan> _plans = const [];
  Map<int, List<String?>?> _planTitles = const {};

  /// M'Cheyne's calendar, for plans that follow it.
  ReadingSchedule? _mcheyne;

  /// Watched so that a collection removed or updated (including works
  /// withdrawn from the library, which goes at launch) shows here without
  /// waiting for Home to be shown again.
  PackProvider? _packs;
  Map<String, String?> _knownChecksums = const {};

  @override
  void initState() {
    super.initState();
    refresh();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _packs = context.read<PackProvider>();
      } on ProviderNotFoundException {
        return;
      }
      _knownChecksums = Map.of(_packs!.installedChecksums);
      _packs!.addListener(_onPacksChanged);
    });
  }

  @override
  void dispose() {
    _packs?.removeListener(_onPacksChanged);
    super.dispose();
  }

  void _onPacksChanged() {
    final current = _packs?.installedChecksums;
    if (current == null || mapEquals(current, _knownChecksums)) return;
    _knownChecksums = Map.of(current);
    refresh();
  }

  /// Reloads the verse (the date may have changed) and the recent list. The
  /// shell calls this whenever Home is shown again.
  Future<void> refresh() async {
    final verses = await DailyVerses.load();
    final catechisms = await DailyCatechisms.load();
    final recent = await _inLibrary(await RecentReadingStore().load());
    final plans = await ReadingPlanStore().load();
    final mcheyne = plans.any((p) => p.schedule != null)
        ? await ReadingSchedule.loadMcheyne()
        : null;
    if (!mounted) return;
    setState(() {
      _mcheyne = mcheyne;
      _verse = verses.forDate(DateTime.now());
      _catechisms = catechisms;
      _recent = recent;
      _plans = plans;
    });
    await _loadDetails(recent);
  }

  /// [recent] less the works the library no longer holds
  /// ([RecentReadingStore.held]).
  Future<List<RecentReading>> _inLibrary(List<RecentReading> recent) async {
    if (recent.isEmpty || !mounted) return recent;
    try {
      return await RecentReadingStore.held(
          recent, context.read<DatabaseService>().hasSource);
    } catch (_) {
      // No library to ask yet (or no provider, in some tests): show the
      // history as stored.
      return recent;
    }
  }

  /// Applies a change to the plans, then shows them as stored.
  Future<void> _changePlans(
      Future<void> Function(ReadingPlanStore) change) async {
    final store = ReadingPlanStore();
    await keepPlanChange(mounted ? ScaffoldMessenger.maybeOf(context) : null,
        () => change(store));
    final plans = await store.load();
    // A plan just begun may be the first to follow the calendar, which isn't
    // read until one does.
    final mcheyne = plans.any((p) => p.schedule != null)
        ? await ReadingSchedule.loadMcheyne()
        : null;
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _mcheyne = mcheyne;
    });
    await _loadDetails(_recent ?? const []);
  }

  /// Opens every day of plan [id], for a widget's tap; Home stays as it is if
  /// the plan has been stopped since.
  Future<void> openPlanDays(String id) async {
    // At launch the plans, and the titles that name their days, may not have
    // been read yet.
    await refresh();
    final plan = _plans.where((p) => p.id == id).firstOrNull;
    if (plan != null && mounted) await _showDays(plan);
  }

  /// Opens day [day] of plan [id] at its first reading, for a reminder that
  /// couldn't say where that is; every day of the plan if it can't be found,
  /// the work not being installed.
  Future<void> openPlanDay(String id, int day) async {
    await refresh();
    final plan = _plans.where((p) => p.id == id).firstOrNull;
    if (plan == null || !mounted) return;
    final titles = _planTitles[plan.sourceId] ?? const [];
    final reading = plan
        .readings(day, titles, plan.schedule == null ? null : _mcheyne)
        .firstOrNull;
    if (reading == null || reading.start >= titles.length) {
      await _showDays(plan);
    } else {
      await _open(plan.sourceId, plan.title, index: reading.start);
    }
  }

  /// Opens a work by its id, for a widget's tap, if the library holds it.
  Future<void> openWork(int sourceId, {int? unitId}) async {
    final title =
        await context.read<DatabaseService>().getSourceTitle(sourceId);
    if (title != null && mounted) await _open(sourceId, title, unitId: unitId);
  }

  /// Opens the devotional for the hour, for a widget's tap, if its book is
  /// installed. The widget shows Spurgeon even with Home's turned off.
  Future<void> openDevotional() async {
    final db = context.read<DatabaseService>();
    final choice = context.read<SettingsProvider>().dailyDevotional;
    final reading = (await DailyDevotionals.load()).forTime(
        DateTime.now(), choice == DailyDevotionals.off ? null : choice);
    if (reading == null || !await db.hasSource(reading.sourceId)) return;
    if (!mounted) return;
    await _open(reading.sourceId, reading.sourceTitle,
        unitId: reading.unitId, find: reading.find);
  }

  /// Shows today's catechism answer and scrolls to it, for a widget's tap.
  Future<void> revealAnswer() async {
    await refresh();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final catechism = _catechismKey.currentState;
      if (catechism == null) return; // Turned off on Home.
      catechism.reveal();
      Scrollable.ensureVisible(catechism.context,
          alignment: 0.3, duration: const Duration(milliseconds: 300));
    });
  }

  final _catechismKey = GlobalKey<_CatechismOfTheDayState>();

  /// Every day of [plan], to tick any of them or go by the date.
  Future<void> _showDays(ReadingPlan plan) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReadingPlanDaysScreen(
          planId: plan.id,
          titles: _planTitles[plan.sourceId],
          calendar: plan.schedule == null ? null : _mcheyne,
          onOpen: (index) => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SourceReaderScreen(
                sourceId: plan.sourceId,
                title: plan.title,
                initialIndex: index,
              ),
            ),
          ),
        ),
      ),
    );
    await refresh();
  }

  /// Stopping throws away the plan's place, and the menu item sits by the
  /// menu's button, where a second quick tap lands: so it asks first.
  Future<void> _confirmStop(ReadingPlan plan) async {
    final stop = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop this reading plan?'),
        content: Text(plan.done == 0 || plan.isFinished
            ? '${plan.name} will be removed from Home.'
            : 'Your place in ${plan.name}, day ${plan.done + 1} of '
                '${plan.days}, will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Stop plan'),
          ),
        ],
      ),
    );
    if (stop ?? false) await _changePlans((s) => s.remove(plan.id));
  }

  Future<void> _beginPlan() async {
    final plan = await showReadingPlanPicker(context);
    if (plan == null) return;
    await _changePlans((store) => store.add(plan));
  }

  /// The Continue reading work's place in it, and the authors of the works
  /// in Recently, from the library.
  Future<void> _loadDetails(List<RecentReading> recent) async {
    final DatabaseService db;
    try {
      db = context.read<DatabaseService>();
    } on ProviderNotFoundException {
      return;
    }
    ReadingProgress? progress;
    var authors = const <int, String>{};
    final installed = <int>{};
    final planTitles = <int, List<String?>?>{};
    try {
      for (final plan in _plans) {
        if (planTitles.containsKey(plan.sourceId)) continue;
        final titles = await db.getSectionTitles(plan.sourceId);
        planTitles[plan.sourceId] = titles.isEmpty ? null : titles;
      }
      for (final c in _catechisms?.catechisms ?? const <Catechism>[]) {
        if (await db.hasSource(c.sourceId)) installed.add(c.sourceId);
      }
      final reading = readingBesides(recent, _plans);
      if (reading.isNotEmpty) {
        final titles = await db.getSectionTitles(reading.first.sourceId);
        progress = ReadingProgress.of(titles, reading.first.index);
      }
      // History records the author now; entries written before it did are
      // looked up.
      authors = await db.getAuthors([
        for (final r in reading.skip(1).take(4))
          if (r.author == null) r.sourceId,
      ]);
    } catch (_) {
      // The library isn't open yet: the rows show without these.
    }
    if (!mounted) return;
    setState(() {
      _progress = progress;
      _authors = authors;
      _installedCatechisms = installed;
      _planTitles = {..._planTitles, ...planTitles};
    });
  }

  /// The works read lately, less any an unfinished plan is reading
  /// through, whose place shows with the plan: what Continue reading and
  /// Recently list. Two rows of the same Bible a chapter apart only confused.
  static List<RecentReading> readingBesides(
      List<RecentReading> recent, List<ReadingPlan> plans) {
    final planned = {
      for (final p in plans)
        if (!p.isFinished) p.sourceId,
    };
    return [
      for (final r in recent)
        if (!planned.contains(r.sourceId)) r
    ];
  }

  Future<void> _open(int sourceId, String title,
      {int? unitId, int? index, String? find}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderScreen(
          sourceId: sourceId,
          title: title,
          initialUnitId: unitId,
          initialIndex: index,
          initialFind: find,
        ),
      ),
    );
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();
    final recent = readingBesides(_recent ?? const <RecentReading>[], _plans);
    final verse = _verse;
    // Nothing to continue but a work a plan is reading through: the plan
    // shows the place, so Continue reading steps aside.
    final bibleInPlan = verse != null &&
        _plans.any((p) => p.sourceId == verse.sourceId && !p.isFinished);
    final showContinue = _recent == null || recent.isNotEmpty || !bibleInPlan;
    SettingsProvider? settings;
    try {
      settings = context.watch<SettingsProvider>();
    } on ProviderNotFoundException {
      settings = null;
    }
    final choice = settings?.dailyCatechism;
    final catechisms = _catechisms;
    final catechism = catechisms?.catechismFor(choice);
    final question = catechisms?.forDate(now, choice);

    return ListView(
      padding: EdgeInsets.fromLTRB(
        24,
        floatingTopInset(context) + 8,
        24,
        32 + MediaQuery.of(context).padding.bottom,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _dateLine(now).toUpperCase(),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              letterSpacing: 1.6,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _greeting(now),
                            style: theme.textTheme.headlineLarge
                                ?.copyWith(fontSize: 44),
                          ),
                        ],
                      ),
                    ),
                    // Settings, beside the greeting rather than floating
                    // over it, as in the Quiet design.
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: IconButton(
                        tooltip: 'Settings',
                        icon: Icon(AppIcons.settings,
                            size: 22, color: scheme.onSurface),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const SettingsScreen()),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 48),
                if (verse != null)
                  _VerseOfTheDay(
                    verse: verse,
                    onTap: () => _open(verse.sourceId, 'The Holy Bible',
                        unitId: verse.unitId),
                  ),
                const SizedBox(height: 56),
                if (showContinue) const QuietLabel('Continue reading'),
                if (!showContinue)
                  const SizedBox.shrink()
                else if (_recent == null)
                  const SizedBox(height: 72)
                else if (recent.isEmpty)
                  _ContinueReading(
                    title: 'Genesis 1',
                    detail: 'The Holy Bible',
                    progress: null,
                    onTap: () => verse == null
                        ? widget.onOpenLibrary?.call()
                        : _open(verse.sourceId, 'The Holy Bible'),
                  )
                else
                  _ContinueReading(
                    title: recent.first.section ?? recent.first.title,
                    detail: recent.first.section == null ||
                            _progress?.grouped == true
                        ? null
                        : recent.first.title,
                    progress: _progress,
                    onTap: () =>
                        _open(recent.first.sourceId, recent.first.title),
                  ),
                for (final plan in _plans) ...[
                  SizedBox(
                      height: !showContinue && plan == _plans.first ? 0 : 52),
                  QuietLabel(
                    plan.name,
                    trailing: _PlanMenu(
                      plan: plan,
                      onMarkUnread: () =>
                          _changePlans((s) => s.markUnread(plan.id)),
                      onShowDays: () => _showDays(plan),
                      onByDate: (on) => _changePlans(
                          (s) => s.goByDate(plan.id, on, DateTime.now())),
                      onRestart: () => _changePlans((s) => s.restart(plan.id)),
                      onStop: () => _confirmStop(plan),
                      onBeginAnother: _beginPlan,
                      onReminder: () => showReadingReminderSheet(context),
                    ),
                  ),
                  _PlanToday(
                    plan: plan,
                    titles: _planTitles[plan.sourceId],
                    loading: !_planTitles.containsKey(plan.sourceId),
                    calendar: plan.schedule == null ? null : _mcheyne,
                    now: now,
                    onOpen: (index) =>
                        _open(plan.sourceId, plan.title, index: index),
                    onMarkRead: (day) => _changePlans(
                        (s) => s.markRead(plan.id, DateTime.now(), day: day)),
                    onShowDays: () => _showDays(plan),
                  ),
                ],
                if (_plans.isEmpty && _recent != null)
                  _BeginPlanLink(onTap: _beginPlan),
                if (catechisms != null &&
                    catechism != null &&
                    question != null) ...[
                  const SizedBox(height: 52),
                  QuietLabel(
                    'Catechism',
                    trailing: _CatechismMenu(
                      catechisms: catechisms,
                      current: catechism,
                      onChanged: (id) => settings?.setDailyCatechism(id),
                    ),
                  ),
                  _CatechismOfTheDay(
                    key: _catechismKey,
                    question: question,
                    onOpen: _installedCatechisms.contains(question.sourceId)
                        ? () => _open(
                            question.sourceId, question.catechismTitle,
                            unitId: question.unitId)
                        : null,
                  ),
                ],
                DailyDevotionalSection(
                  now: now,
                  onOpen: (reading) => _open(
                      reading.sourceId, reading.sourceTitle,
                      unitId: reading.unitId, find: reading.find),
                ),
                if (recent.length > 1) ...[
                  const SizedBox(height: 52),
                  const QuietLabel('Recently'),
                  for (final r in recent.skip(1).take(4)) ...[
                    Divider(height: 1, color: theme.dividerColor),
                    _RecentRow(
                      entry: r,
                      author: r.author ?? _authors[r.sourceId],
                      onTap: () => _open(r.sourceId, r.title),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static String _dateLine(DateTime d) =>
      '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';

  static String _greeting(DateTime d) => switch (d.hour) {
        < 5 => 'Good evening',
        < 12 => 'Good morning',
        < 18 => 'Good afternoon',
        _ => 'Good evening',
      };
}

// Keep the pastel tint in step with SwiftUI's homeGlowTint. Capping the RGB
// range preserves the accent's hue even when the accent is already saturated.
Color _lightHomeGlowTint(Color accent) {
  final lowest = math.min(accent.r, math.min(accent.g, accent.b));
  final highest = math.max(accent.r, math.max(accent.g, accent.b));
  final midpoint = (highest + lowest) / 2;
  final chromaScale = 0.46 / math.max(highest - lowest, 0.36);
  double tint(double channel) => 0.76 + (channel - midpoint) * chromaScale;
  return Color.from(
    alpha: 1,
    red: tint(accent.r),
    green: tint(accent.g),
    blue: tint(accent.b),
  );
}

/// The day's verse, set large in italic Instrument Serif over a faint glow of
/// the accent, with its reference beneath. Tapping it opens the chapter.
class _VerseOfTheDay extends StatelessWidget {
  final DailyVerse verse;
  final VoidCallback onTap;

  const _VerseOfTheDay({required this.verse, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final glowTint = dark ? scheme.primary : _lightHomeGlowTint(scheme.primary);
    // Longer verses step down a size so a phone shows them whole.
    final size = verse.text.length > 160
        ? 28.0
        : verse.text.length > 90
            ? 32.0
            : 38.0;
    // 560 on a phone (any screen up to 746 wide), wide enough to reach down
    // past Continue reading, then three quarters of the window's width, up
    // to 1200, so a desktop window isn't a small light in a wide page.
    final glowDiameter =
        (MediaQuery.sizeOf(context).width * 0.75).clamp(560.0, 1200.0);
    final glowScale = glowDiameter / 560;
    return Semantics(
      button: true,
      label: '${verse.text} ${verse.reference}. Open the chapter.',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // A square, so the circle fades out wholly inside it and no edge
            // of the box ever shows.
            Positioned(
              left: -150 * glowScale,
              top: -190 * glowScale,
              width: glowDiameter,
              height: glowDiameter,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.5,
                      colors: [
                        glowTint.withValues(alpha: dark ? 0.18 : 0.40),
                        glowTint.withValues(alpha: dark ? 0.07 : 0.16),
                        glowTint.withValues(alpha: 0),
                      ],
                      stops: const [0, 0.45, 1],
                    ),
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // A narrow column, as in the design: the verse is a few
                // short lines set large, not a paragraph.
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: 320 * glowScale.clamp(1.0, 4.0).toDouble()),
                  child: Text(
                    verse.text,
                    style: TextStyle(
                      fontFamily: kDisplayFontFamily,
                      fontStyle: FontStyle.italic,
                      fontSize: size,
                      height: 1.2,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Container(width: 24, height: 1, color: scheme.primary),
                    const SizedBox(width: 12),
                    Text(
                      verse.reference,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The day's catechism question in the display serif, its answer one tap
/// away: "Show answer" beneath it at first, so it can be answered from
/// memory, then the answer in the reading face and the question's number
/// after an accent rule, as the verse has its reference. Once shown, the
/// answer opens the catechism at the question when its pack is installed
/// ([onOpen]); otherwise the whole answer shows, as there is nowhere to read
/// on. Page content, not a card.
class _CatechismOfTheDay extends StatefulWidget {
  final CatechismQuestion question;
  final VoidCallback? onOpen;

  const _CatechismOfTheDay(
      {super.key, required this.question, required this.onOpen});

  @override
  State<_CatechismOfTheDay> createState() => _CatechismOfTheDayState();
}

class _CatechismOfTheDayState extends State<_CatechismOfTheDay> {
  bool _revealed = false;

  void reveal() => setState(() => _revealed = true);

  @override
  void didUpdateWidget(_CatechismOfTheDay old) {
    super.didUpdateWidget(old);
    // A new day or another catechism: the new question comes on its own.
    if (old.question.question != widget.question.question ||
        old.question.catechismTitle != widget.question.catechismTitle) {
      _revealed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final question = widget.question;
    final onOpen = widget.onOpen;
    final questionText = Text(
      question.question,
      style: theme.textTheme.headlineLarge?.copyWith(fontSize: 28, height: 1.2),
    );

    if (!_revealed) {
      return Semantics(
        button: true,
        label: question.question,
        hint: 'Shows the answer',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => setState(() => _revealed = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                questionText,
                const SizedBox(height: 16),
                Text(
                  'Show answer',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final answered = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          questionText,
          const SizedBox(height: 12),
          Text(
            question.answer,
            maxLines: onOpen == null ? null : 8,
            overflow: onOpen == null ? null : TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontFamily: kReadingFontFamily,
              fontSize: 17,
              height: 1.5,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(width: 24, height: 1, color: scheme.primary),
              const SizedBox(width: 12),
              Text(
                question.label,
                style:
                    theme.textTheme.bodyMedium?.copyWith(color: scheme.primary),
              ),
            ],
          ),
        ],
      ),
    );
    if (onOpen == null) return answered;
    return Semantics(
      button: true,
      hint: 'Opens the catechism',
      child: InkWell(onTap: onOpen, child: answered),
    );
  }
}

/// Which catechism Home asks from, or none: the catechism's short name and a
/// small chevron, opening a menu. Hiding it here is undone in Settings.
class _CatechismMenu extends StatelessWidget {
  final DailyCatechisms catechisms;
  final Catechism current;
  final ValueChanged<String> onChanged;

  const _CatechismMenu({
    required this.catechisms,
    required this.current,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopupMenuButton<String>(
      tooltip: 'Choose the catechism',
      initialValue: current.id,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final c in catechisms.catechisms)
          CheckedPopupMenuItem(
            value: c.id,
            checked: c.id == current.id,
            child: Text(c.shortTitle),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: DailyCatechisms.off,
          child: Text('Hide from Home'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              current.shortTitle,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 2),
            Icon(Icons.unfold_more, size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// A plan's reading for today: the portion in the display serif ("Genesis
/// 1–3"), which day of the plan it is, a hairline of the plan's progress,
/// and "Mark as read" ("Done for today" in its place once today's reading is
/// marked; self-paced, what then shows is the next, to read ahead), with
/// "Every day" beside it for the list of days. Going by the date, the days
/// missed show as "3 days behind", which opens the list. Tapping the portion
/// opens the work at its first section. A plan whose work isn't installed
/// says so; a finished one says when.
class _PlanToday extends StatelessWidget {
  final ReadingPlan plan;

  /// The work's section titles, or null when the work isn't installed.
  final List<String?>? titles;

  /// The work hasn't been looked for yet, so nothing is said of it.
  final bool loading;
  final DateTime now;
  final ValueChanged<int> onOpen;
  final ValueChanged<int> onMarkRead;
  final VoidCallback onShowDays;

  /// The calendar the plan follows, when it follows one.
  final ReadingSchedule? calendar;

  const _PlanToday({
    required this.plan,
    required this.titles,
    required this.loading,
    required this.calendar,
    required this.now,
    required this.onOpen,
    required this.onMarkRead,
    required this.onShowDays,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final titles = this.titles;
    final day = plan.dayOn(now);
    final portion = day == null ? null : plan.portion(day);
    final meta = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final heading =
        theme.textTheme.headlineLarge?.copyWith(fontSize: 28, height: 1.2);

    if (day == null || portion == null) {
      final last = plan.lastDone;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Read through', style: heading),
            const SizedBox(height: 6),
            Text(
              last == null
                  ? 'All ${plan.days} days'
                  : 'All ${plan.days} days, finished ${_shortDate(last)}',
              style: meta,
            ),
          ],
        ),
      );
    }

    final read = plan.byDate ? plan.isRead(day) : plan.readOn(now);
    final behind = plan.behindOn(now);
    final name = titles == null || plan.schedule != null
        ? null
        : PortionTitle.of(titles, portion.start, portion.end);
    final dayLine = 'Day ${day + 1} of ${plan.days}';

    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  name?.title ?? plan.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: heading,
                ),
              ),
              const SizedBox(width: 12),
              Text(dayLine, style: meta),
            ],
          ),
          if (!loading && (titles == null || plan.schedule != null)) ...[
            const SizedBox(height: 4),
            Text('Install this work again to carry on.', style: meta),
          ] else if (name != null && name.more > 0) ...[
            const SizedBox(height: 4),
            Text(
                name.more == 1
                    ? 'and the next section'
                    : 'and ${name.more} more sections',
                style: meta),
          ],
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(1),
            child: LinearProgressIndicator(
              value: plan.fraction,
              minHeight: 2,
              color: scheme.primary,
              backgroundColor: theme.dividerColor,
            ),
          ),
        ],
      ),
    );

    // A calendar plan's day is a few readings from across the Bible, each
    // its own line that opens where it starts.
    final readings = plan.schedule == null || titles == null
        ? null
        : plan.readings(day, titles, calendar);
    final calendarBody = readings == null || readings.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, r) in readings.indexed)
                  Semantics(
                    button: true,
                    label: i == 0 ? '${r.label}. $dayLine' : r.label,
                    hint: 'Opens this reading',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => onOpen(r.start),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Expanded(
                              child: Text(r.label ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: heading?.copyWith(fontSize: 22)),
                            ),
                            if (i == 0) ...[
                              const SizedBox(width: 12),
                              Text(dayLine, style: meta),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(1),
                  child: LinearProgressIndicator(
                    value: plan.fraction,
                    minHeight: 2,
                    color: scheme.primary,
                    backgroundColor: theme.dividerColor,
                  ),
                ),
              ],
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (calendarBody != null)
          calendarBody
        else if (titles == null || plan.schedule != null)
          body
        else
          Semantics(
            button: true,
            label: '${name?.title ?? plan.title}. $dayLine',
            hint: 'Opens today\'s reading',
            excludeSemantics: true,
            child: InkWell(onTap: () => onOpen(portion.start), child: body),
          ),
        if (behind > 0)
          InkWell(
            onTap: onShowDays,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                behind == 1 ? '1 day behind' : '$behind days behind',
                style: meta?.copyWith(color: scheme.primary),
              ),
            ),
          ),
        const SizedBox(height: 4),
        Row(
          children: [
            // Once today's reading is marked, Home says so rather than
            // inviting another mark. Self-paced, what shows is then the next
            // day's, to read ahead (the reader still offers Mark as read at
            // its end).
            if (read)
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    Icon(AppIcons.check,
                        size: 16, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text('Done for today', style: meta),
                  ],
                ),
              )
            else
              TextButton(
                onPressed: () => onMarkRead(day),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  minimumSize: const Size(0, 40),
                  alignment: Alignment.centerLeft,
                  foregroundColor: scheme.primary,
                ),
                child: Text('Mark as read',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: scheme.primary)),
              ),
            const Spacer(),
            TextButton(
              onPressed: onShowDays,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 8),
                minimumSize: const Size(0, 40),
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Every day', style: meta),
                  const SizedBox(width: 2),
                  Icon(AppIcons.chevronRight,
                      size: 16, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _shortDate(DateTime d) =>
      '${d.day} ${HomeScreenState._months[d.month - 1]}';
}

/// A plan's menu, at its label's right: every day of it, going by the date
/// or at the reader's own pace, taking back the last mark, starting over,
/// stopping, or beginning another plan.
class _PlanMenu extends StatelessWidget {
  final ReadingPlan plan;
  final VoidCallback onMarkUnread;
  final VoidCallback onShowDays;
  final ValueChanged<bool> onByDate;
  final VoidCallback onRestart;
  final VoidCallback onStop;
  final VoidCallback onBeginAnother;

  /// The daily reminder, which every plan shares (Android only for now).
  final VoidCallback onReminder;

  const _PlanMenu({
    required this.plan,
    required this.onMarkUnread,
    required this.onShowDays,
    required this.onByDate,
    required this.onRestart,
    required this.onStop,
    required this.onBeginAnother,
    required this.onReminder,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopupMenuButton<String>(
      tooltip: 'Plan options',
      position: PopupMenuPosition.under,
      onSelected: (value) => switch (value) {
        'unread' => onMarkUnread(),
        'days' => onShowDays(),
        'bydate' => onByDate(!plan.byDate),
        'restart' => onRestart(),
        'stop' => onStop(),
        'reminder' => onReminder(),
        _ => onBeginAnother(),
      },
      itemBuilder: (context) => [
        const PopupMenuItem(value: 'days', child: Text('Every day')),
        CheckedPopupMenuItem(
          value: 'bydate',
          checked: plan.byDate,
          child: const Text('Go by the date'),
        ),
        const PopupMenuDivider(),
        if (plan.lastDay case final last?)
          PopupMenuItem(
            value: 'unread',
            child: Text('Mark day ${last + 1} unread'),
          ),
        if (plan.done > 0)
          const PopupMenuItem(value: 'restart', child: Text('Start over')),
        if (ReadingReminders.supported)
          const PopupMenuItem(
              value: 'reminder', child: Text('Reading plan reminder…')),
        const PopupMenuItem(
            value: 'another', child: Text('Begin another plan')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'stop', child: Text('Stop this plan…')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Icon(Icons.more_horiz, size: 18, color: scheme.onSurfaceVariant),
      ),
    );
  }
}

/// The way into reading plans while there are none: one quiet line in the
/// accent under Continue reading.
class _BeginPlanLink extends StatelessWidget {
  final VoidCallback onTap;

  const _BeginPlanLink({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Begin a reading plan',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.primary)),
              const SizedBox(width: 4),
              Icon(AppIcons.chevronRight, size: 16, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

/// How far through its work a section is: "8 of 16", the eighth chapter of
/// its book where the work groups its sections into books (a Bible), else
/// the section's place in the whole work. The grouping is the contents
/// sheet's (`_ContentsSheetState` in source_reader_screen.dart).
class ReadingProgress {
  final int position;
  final int count;

  /// Whether the count is of a book's chapters rather than the whole work.
  final bool grouped;

  const ReadingProgress(this.position, this.count, {required this.grouped});

  static ReadingProgress? of(List<String?> titles, int index) {
    if (index < 0 || index >= titles.length) return null;
    final stems = [for (final t in titles) _stemOf(t ?? '')];
    final groups =
        titles.length > 30 && stems.toSet().length <= titles.length * 0.5;
    if (!groups) {
      return ReadingProgress(index + 1, titles.length, grouped: false);
    }
    final members = [
      for (var i = 0; i < stems.length; i++)
        if (stems[i] == stems[index]) i,
    ];
    return ReadingProgress(members.indexOf(index) + 1, members.length,
        grouped: true);
  }

  static String _stemOf(String title) =>
      title.replaceFirst(RegExp(r'\s+\d+\s*$'), '').trim();

  double get fraction => count == 0 ? 0 : position / count;
}

/// Where the reader left off: the section in the display serif, how far
/// through it they are, and a hairline of progress beneath.
class _ContinueReading extends StatelessWidget {
  final String title;
  final String? detail;
  final ReadingProgress? progress;
  final VoidCallback onTap;

  const _ContinueReading({
    required this.title,
    required this.detail,
    required this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = this.progress;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      style:
                          theme.textTheme.headlineLarge?.copyWith(fontSize: 34),
                    ),
                  ),
                  if (progress != null)
                    Semantics(
                      label: progress.grouped
                          ? 'Chapter ${progress.position} of ${progress.count}'
                          : 'Section ${progress.position} of ${progress.count}',
                      excludeSemantics: true,
                      child: Text(
                        '${progress.position} of ${progress.count}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
              if (detail != null) ...[
                const SizedBox(height: 4),
                Text(
                  detail!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(1),
                child: LinearProgressIndicator(
                  value: progress?.fraction ?? 0,
                  minHeight: 2,
                  color: scheme.primary,
                  backgroundColor: theme.dividerColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One work read lately: its title in the display serif, its author and the
/// section it was left at, and a chevron.
class _RecentRow extends StatelessWidget {
  final RecentReading entry;
  final String? author;
  final VoidCallback onTap;

  const _RecentRow({
    required this.entry,
    required this.author,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = [
      if (author != null) author!,
      if (entry.section != null) entry.section!,
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style:
                        theme.textTheme.headlineLarge?.copyWith(fontSize: 22),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(AppIcons.chevronRight,
                size: 18, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
