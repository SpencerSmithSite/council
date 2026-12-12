import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/daily_catechism.dart';
import '../services/daily_verse.dart';
import '../services/database_service.dart';
import '../services/recent_reading.dart';
import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import 'settings_screen.dart';
import 'source_reader_screen.dart';

/// Home: the day, a verse set large, where the reader left off, a catechism
/// question, and what they have been reading lately.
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

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Reloads the verse (the date may have changed) and the recent list. The
  /// shell calls this whenever Home is shown again.
  Future<void> refresh() async {
    final verses = await DailyVerses.load();
    final catechisms = await DailyCatechisms.load();
    final recent = await RecentReadingStore().load();
    if (!mounted) return;
    setState(() {
      _verse = verses.forDate(DateTime.now());
      _catechisms = catechisms;
      _recent = recent;
    });
    await _loadDetails(recent);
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
    try {
      for (final c in _catechisms?.catechisms ?? const <Catechism>[]) {
        if (await db.hasSource(c.sourceId)) installed.add(c.sourceId);
      }
      if (recent.isNotEmpty) {
        final titles = await db.getSectionTitles(recent.first.sourceId);
        progress = ReadingProgress.of(titles, recent.first.index);
      }
      // History records the author now; entries written before it did are
      // looked up.
      authors = await db.getAuthors([
        for (final r in recent.skip(1).take(4))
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
    });
  }

  Future<void> _open(int sourceId, String title, {int? unitId}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderScreen(
          sourceId: sourceId,
          title: title,
          initialUnitId: unitId,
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
    final recent = _recent ?? const <RecentReading>[];
    final verse = _verse;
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
                const QuietLabel('Continue reading'),
                if (_recent == null)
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
                    question: question,
                    onOpen: _installedCatechisms.contains(question.sourceId)
                        ? () => _open(
                            question.sourceId, question.catechismTitle,
                            unitId: question.unitId)
                        : null,
                  ),
                ],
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

/// A section's name: small, grey, spaced capitals.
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
            // The glow: the accent at a whisper, falling off to nothing.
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
                        scheme.primary.withValues(alpha: dark ? 0.18 : 0.11),
                        scheme.primary.withValues(alpha: dark ? 0.07 : 0.04),
                        scheme.primary.withValues(alpha: 0),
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

  const _CatechismOfTheDay({required this.question, required this.onOpen});

  @override
  State<_CatechismOfTheDay> createState() => _CatechismOfTheDayState();
}

class _CatechismOfTheDayState extends State<_CatechismOfTheDay> {
  bool _revealed = false;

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
                      style: theme.textTheme.headlineLarge
                          ?.copyWith(fontSize: 34),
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
                    style: theme.textTheme.headlineLarge
                        ?.copyWith(fontSize: 22),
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
