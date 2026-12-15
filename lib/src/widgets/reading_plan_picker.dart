import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/home_screen.dart' show ReadingProgress;
import '../services/daily_verse.dart';
import '../services/database_service.dart';
import '../services/reading_plans.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';

/// Asks which plan to begin: the Bible plans, or any work in the library at
/// a pace the reader picks. Returns the plan, not yet stored, or null when
/// the sheet was put away.
///
/// The Apple app's `ReadingPlanPicker` (HomeView.swift) is the same sheet.
Future<ReadingPlan?> showReadingPlanPicker(BuildContext context) {
  final db = context.read<DatabaseService>();
  return showModalBottomSheet<ReadingPlan>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.85,
      child: _PlanPicker(db: db),
    ),
  );
}

/// The word for a work's sections: chapters where they are grouped into
/// books (a Bible), sections otherwise.
String readingUnitFor(List<String?> titles) =>
    titles.isNotEmpty && ReadingProgress.of(titles, 0)?.grouped == true
        ? 'chapter'
        : 'section';

class _PlanPicker extends StatefulWidget {
  final DatabaseService db;

  const _PlanPicker({required this.db});

  @override
  State<_PlanPicker> createState() => _PlanPickerState();
}

/// A work chosen, waiting for its pace.
typedef _Chosen = ({int id, String title, List<String?> titles});

class _PlanPickerState extends State<_PlanPicker> {
  final _filter = TextEditingController();

  /// The KJV's id, title and section titles, for the Bible plans.
  _Chosen? _bible;
  List<Map<String, dynamic>>? _works;
  _Chosen? _chosen;
  String? _problem;

  /// M'Cheyne's calendar, offered when the Bible has all its readings.
  ReadingSchedule? _mcheyne;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final verses = await DailyVerses.load();
      final works = await widget.db.scopeSources();
      final bibleTitles = await widget.db.getSectionTitles(verses.sourceId);
      final mcheyne = await ReadingSchedule.loadMcheyne();
      String bibleTitle = 'The Holy Bible';
      for (final w in works) {
        if (w['id'] == verses.sourceId) bibleTitle = w['title'] as String;
      }
      if (!mounted) return;
      setState(() {
        _works = [...works]..sort((a, b) => (a['title'] as String? ?? '')
            .toLowerCase()
            .compareTo((b['title'] as String? ?? '').toLowerCase()));
        if (bibleTitles.isNotEmpty) {
          _bible =
              (id: verses.sourceId, title: bibleTitle, titles: bibleTitles);
          if (mcheyne != null && mcheyne.fits(bibleTitles)) _mcheyne = mcheyne;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _problem = 'The library could not be read just now.');
    }
  }

  Future<void> _choose(Map<String, dynamic> work) async {
    final id = work['id'] as int;
    final titles = await widget.db.getSectionTitles(id);
    if (!mounted || titles.isEmpty) return;
    setState(() => _chosen = (
          id: id,
          title: work['title'] as String? ?? 'Untitled',
          titles: titles
        ));
  }

  void _begin({
    required String name,
    required _Chosen work,
    required int first,
    required int count,
    required int days,
    String? schedule,
  }) {
    final now = DateTime.now();
    Navigator.pop(
      context,
      ReadingPlan(
        id: '${now.millisecondsSinceEpoch}',
        name: name,
        sourceId: work.id,
        title: work.title,
        first: first,
        count: count,
        days: days,
        started: now,
        schedule: schedule,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    return chosen == null ? _start(context) : _pace(context, chosen);
  }

  Widget _heading(BuildContext context, String title, String message,
      {VoidCallback? onBack}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(onBack == null ? 24 : 8, 0, 24, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onBack != null)
            IconButton(
              tooltip: 'Back',
              icon: Icon(AppIcons.back),
              onPressed: onBack,
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(color: scheme.onSurface)),
                const SizedBox(height: 4),
                Text(message,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context,
      {required String title,
      String? subtitle,
      required VoidCallback onTap,
      bool work = false,
      bool opens = true}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      title: Text(
        title,
        style: work
            ? quietWorkTitle(context)
            : theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
      ),
      subtitle: subtitle == null ? null : Text(subtitle),
      // A chevron only where another step follows; a Bible plan begins at
      // once.
      trailing: opens
          ? Icon(AppIcons.chevronRight,
              size: 18, color: scheme.onSurfaceVariant)
          : null,
      onTap: onTap,
    );
  }

  Widget _start(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bible = _bible;
    final text = _filter.text.trim().toLowerCase();
    final works = _works
        ?.where((w) =>
            text.isEmpty ||
            (w['title'] as String? ?? '').toLowerCase().contains(text) ||
            (w['author'] as String? ?? '').toLowerCase().contains(text))
        .toList();

    final children = <Widget>[
      if (bible != null && text.isEmpty) ...[
        const QuietLabel('The Bible',
            padding: EdgeInsets.fromLTRB(24, 8, 24, 4)),
        for (final preset in ReadingPlanPreset.bible)
          if (preset.rangeIn(bible.titles) case final range?)
            _row(
              context,
              title: preset.name,
              subtitle: ReadingPace.describe(range.count, preset.days),
              opens: false,
              onTap: () => _begin(
                name: preset.name,
                work: bible,
                first: range.first,
                count: range.count,
                days: preset.days,
              ),
            ),
        if (_mcheyne case final calendar?)
          _row(
            context,
            title: calendar.name,
            subtitle: calendar.detail,
            opens: false,
            onTap: () => _begin(
              name: calendar.name,
              work: bible,
              first: 0,
              count: 0,
              days: calendar.days.length,
              schedule: calendar.id,
            ),
          ),
      ],
      if (works != null) ...[
        QuietLabel(text.isEmpty ? 'Any work, a little a day' : 'Works',
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 4)),
        for (final work in works)
          _row(
            context,
            title: work['title'] as String? ?? 'Untitled',
            subtitle: work['author'] as String?,
            work: true,
            onTap: () => _choose(work),
          ),
        if (works.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: QuietEmptyState(
              title: 'Nothing found',
              message: 'No work matches “${_filter.text.trim()}”.',
            ),
          ),
      ],
      if (_problem != null)
        Padding(
          padding: const EdgeInsets.all(24),
          child:
              QuietEmptyState(title: 'Library unavailable', message: _problem),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, 'Begin a reading plan',
            'A portion a day, kept on Home. Miss a day and it waits for you.'),
        // At the top, as the Apple sheet has it, so the list scrolls under.
        if (_works != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: TextField(
              controller: _filter,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Catechisms, confessions, any work',
                prefixIcon: Icon(AppIcons.search, size: 20),
                isDense: true,
                filled: true,
                fillColor:
                    scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        Expanded(
          child: _works == null && _problem == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom +
                          MediaQuery.viewInsetsOf(context).bottom +
                          16),
                  children: children,
                ),
        ),
      ],
    );
  }

  Widget _pace(BuildContext context, _Chosen work) {
    final unit = readingUnitFor(work.titles);
    final count = work.titles.length;
    final paces = ReadingPace.optionsFor(count, unit: unit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          context,
          work.title,
          count == 1 ? 'One $unit.' : '$count ${unit}s. How much a day?',
          onBack: () => setState(() => _chosen = null),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16),
            children: [
              for (final pace in paces)
                _row(
                  context,
                  title: pace.label,
                  subtitle: pace.detail,
                  onTap: () => _begin(
                    name: work.title,
                    work: work,
                    first: 0,
                    count: count,
                    days: pace.days,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
