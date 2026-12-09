import 'package:flutter/material.dart';

import '../services/daily_verse.dart';
import '../services/recent_reading.dart';
import '../theme/app_theme.dart';
import '../theme/glass.dart';
import '../theme/glass_controls.dart';
import 'source_reader_screen.dart';

/// Home: the day, a verse set large, where the reader left off, and what they
/// have been reading lately.
///
/// The Quiet design's front page. Nothing on it is a control panel: one verse
/// to read, one place to pick up, a short list. Everything else is a tab away.
class HomeScreen extends StatefulWidget {
  /// Opens the Library tab, for a reader with nothing to continue.
  final VoidCallback? onOpenLibrary;

  const HomeScreen({super.key, this.onOpenLibrary});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  DailyVerse? _verse;
  List<RecentReading>? _recent;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Reloads the verse (the date may have changed) and the recent list. The
  /// shell calls this whenever Home is shown again.
  Future<void> refresh() async {
    final verses = await DailyVerses.load();
    final recent = await RecentReadingStore().load();
    if (!mounted) return;
    setState(() {
      _verse = verses.forDate(DateTime.now());
      _recent = recent;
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
                Text(
                  _dateLine(now).toUpperCase(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: 1.6,
                  ),
                ),
                const SizedBox(height: 6),
                Text(_greeting(now), style: theme.textTheme.headlineLarge),
                const SizedBox(height: 36),
                if (verse != null)
                  _VerseOfTheDay(
                    verse: verse,
                    onTap: () => _open(verse.sourceId, 'The Holy Bible',
                        unitId: verse.unitId),
                  ),
                const SizedBox(height: 40),
                const _Label('Continue reading'),
                if (_recent == null)
                  const SizedBox(height: 72)
                else if (recent.isEmpty)
                  _ContinueCard(
                    title: 'Genesis 1',
                    detail: 'The Holy Bible',
                    onTap: () => verse == null
                        ? widget.onOpenLibrary?.call()
                        : _open(verse.sourceId, 'The Holy Bible'),
                  )
                else
                  _ContinueCard(
                    title: recent.first.section ?? recent.first.title,
                    detail: recent.first.section == null
                        ? null
                        : recent.first.title,
                    onTap: () =>
                        _open(recent.first.sourceId, recent.first.title),
                  ),
                if (recent.length > 1) ...[
                  const SizedBox(height: 36),
                  const _Label('Recently'),
                  for (final (i, r) in recent.skip(1).take(4).indexed) ...[
                    if (i > 0) Divider(height: 1, color: theme.dividerColor),
                    _RecentRow(
                      entry: r,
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
class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 1.6,
        ),
      ),
    );
  }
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
    // Longer verses step down a size so a phone shows them whole.
    final size = verse.text.length > 160
        ? 26.0
        : verse.text.length > 90
            ? 30.0
            : 34.0;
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
              left: -140,
              top: -150,
              width: 460,
              height: 460,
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
                Text(
                  verse.text,
                  style: TextStyle(
                    fontFamily: kDisplayFontFamily,
                    fontStyle: FontStyle.italic,
                    fontSize: size,
                    height: 1.2,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  verse.reference.toUpperCase(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    letterSpacing: 1.6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the reader left off: a cell with the section in the reading face, the
/// work beneath, and a chevron.
class _ContinueCard extends StatelessWidget {
  final String title;
  final String? detail;
  final VoidCallback onTap;

  const _ContinueCard({
    required this.title,
    required this.detail,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(16);
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: theme.dividerColor, width: 0.5),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 14, 18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: kReadingFontFamily,
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        detail!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(AppIcons.chevronRight, color: scheme.primary, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// One work read lately: its title and the section it was left at.
class _RecentRow extends StatelessWidget {
  final RecentReading entry;
  final VoidCallback onTap;

  const _RecentRow({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontFamily: kReadingFontFamily,
                      fontSize: 17,
                      color: scheme.onSurface,
                    ),
                  ),
                  if (entry.section != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      entry.section!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
