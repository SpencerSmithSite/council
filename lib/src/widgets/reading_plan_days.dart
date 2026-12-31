import 'package:flutter/material.dart';

import '../services/reading_plans.dart';
import '../services/reading_widgets.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import 'plan_change.dart';

/// Every day of a reading plan, each with its portion and a check box, so a
/// day can be ticked or unticked in any order; and whether the plan goes by
/// the date. Opened from the plan on Home. The native Apple app's
/// `ReadingPlanDaysView` (HomeView.swift) is the same page.
class ReadingPlanDaysScreen extends StatefulWidget {
  final String planId;

  /// The work's section titles, to name each day; null when the work isn't
  /// installed.
  final List<String?>? titles;

  /// The calendar the plan follows, when it follows one.
  final ReadingSchedule? calendar;

  /// Opens the work at section [index].
  final Future<void> Function(int index) onOpen;

  const ReadingPlanDaysScreen({
    super.key,
    required this.planId,
    required this.titles,
    this.calendar,
    required this.onOpen,
  });

  @override
  State<ReadingPlanDaysScreen> createState() => _ReadingPlanDaysScreenState();
}

class _ReadingPlanDaysScreenState extends State<ReadingPlanDaysScreen> {
  static const _rowHeight = 64.0;
  // Calendar days list four readings, so their rows wrap to two lines.
  static const _calendarRowHeight = 84.0;

  double _heightOf(ReadingPlan plan) =>
      plan.schedule != null ? _calendarRowHeight : _rowHeight;
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  final _store = ReadingPlanStore();
  ReadingPlan? _plan;
  ScrollController? _scroll;

  @override
  void initState() {
    super.initState();
    _load();
    // A day marked read on a Home screen widget meanwhile.
    ReadingWidgets.instance.changes.addListener(_load);
  }

  @override
  void dispose() {
    ReadingWidgets.instance.changes.removeListener(_load);
    _scroll?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final plans = await _store.load();
    final plan = plans.where((p) => p.id == widget.planId).firstOrNull;
    if (!mounted) return;
    setState(() {
      _plan = plan;
      // Opens with today's day (or the next to read) near the top.
      if (_scroll == null && plan != null) {
        final focus = plan.dayOn(DateTime.now()) ?? plan.days - 1;
        _scroll = ScrollController(
            initialScrollOffset:
                ((focus - 2) * _heightOf(plan)).clamp(0, double.infinity));
      }
    });
  }

  Future<void> _change(Future<void> Function() change) async {
    await keepPlanChange(
        mounted ? ScaffoldMessenger.maybeOf(context) : null, change);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(title: Text(plan?.name ?? '')),
      body: plan == null ? const SizedBox.shrink() : _content(context, plan),
    );
  }

  Widget _content(BuildContext context, ReadingPlan plan) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();
    final today = plan.byDate ? plan.dateDay(now) : null;
    final behind = plan.behindOn(now);
    final extra = quietExtraInset(MediaQuery.sizeOf(context).width);
    final meta = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16 + extra, 8, 16 + extra, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Go by the date'),
                subtitle: Text(
                  plan.byDate
                      ? 'Each day\'s reading has its date. Missed days wait '
                          'here to catch up on.'
                      : 'Home shows the first day not yet read, so a missed '
                          'day waits for you.',
                  style: meta,
                ),
                value: plan.byDate,
                onChanged: (on) =>
                    _change(() => _store.goByDate(plan.id, on, DateTime.now())),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 12),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '${plan.done} of ${plan.days} days read'),
                    if (behind > 0)
                      TextSpan(
                        text: behind == 1
                            ? '  ·  1 day behind'
                            : '  ·  $behind days behind',
                        style: TextStyle(color: scheme.primary),
                      ),
                  ]),
                  style: meta,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 0.5, thickness: 0.5, color: theme.dividerColor),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(16 + extra, 0, 16 + extra, 32),
            itemExtent: _heightOf(plan),
            itemCount: plan.days,
            itemBuilder: (context, day) =>
                _row(context, plan, day, isToday: today == day, meta: meta),
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, ReadingPlan plan, int day,
      {required bool isToday, required TextStyle? meta}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final titles = widget.titles;
    final readings = titles == null
        ? const <PlanReading>[]
        : plan.readings(day, titles, widget.calendar);
    final opens = readings.isEmpty ? null : readings.first.start;
    final String title;
    if (readings.isEmpty) {
      title = 'Day ${day + 1}';
    } else if (plan.schedule != null) {
      title = readings.map((r) => r.label).join(' · ');
    } else {
      final name =
          PortionTitle.of(titles!, readings.first.start, readings.first.end);
      title =
          name.more == 0 ? name.title : '${name.title} and ${name.more} more';
    }
    final date = plan.dateOf(day);
    final read = plan.isRead(day);
    final detail = [
      'Day ${day + 1}',
      if (date != null)
        '${_weekdays[date.weekday - 1]} ${date.day} ${_months[date.month - 1]}',
    ].join(' · ');

    return Row(
      children: [
        Semantics(
          checked: read,
          label: 'Day ${day + 1}, $title',
          child: IconButton(
            tooltip: read ? 'Mark unread' : 'Mark read',
            onPressed: () => _change(
                () => _store.setRead(plan.id, day, !read, DateTime.now())),
            icon: Icon(
              read ? Icons.check_circle : Icons.radio_button_unchecked,
              color: read ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: InkWell(
            onTap: opens == null
                ? null
                : () async {
                    await widget.onOpen(opens);
                    await _load();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: plan.schedule != null ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: read ? scheme.onSurfaceVariant : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: detail),
                      if (isToday)
                        TextSpan(
                          text: '  ·  Today',
                          style: TextStyle(color: scheme.primary),
                        ),
                    ]),
                    style: meta,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (opens != null)
          Icon(AppIcons.chevronRight, size: 18, color: scheme.onSurfaceVariant),
      ],
    );
  }
}
