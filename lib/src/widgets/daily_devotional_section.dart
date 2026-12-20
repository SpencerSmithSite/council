import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/daily_devotional.dart';
import '../services/database_service.dart';
import '../services/packs/pack_manifest.dart';
import '../services/packs/pack_provider.dart';
import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';

/// Home's devotional: today's reading from Spurgeon's *Morning and Evening*
/// (the morning's until 5 PM, then the evening's) or *Faith's Checkbook*,
/// chosen from a menu at the label's right or in Settings, or hidden.
///
/// The Scripture is set in the display serif like the catechism's question,
/// then the reading's opening lines and its reference after an accent rule.
/// The books are in the Charles Spurgeon pack: with it installed the reading
/// opens in full ([onOpen]); without it the section offers the download in
/// place. Page content, not a card. Its own widget, with its own loading, so
/// Home only places it.
class DailyDevotionalSection extends StatefulWidget {
  final DateTime now;

  /// Opens the whole reading, as Home opens everything else.
  final Future<void> Function(DevotionalReading reading) onOpen;

  /// Space above the label, when the section shows.
  final double spacing;

  const DailyDevotionalSection({
    super.key,
    required this.now,
    required this.onOpen,
    this.spacing = 52,
  });

  @override
  State<DailyDevotionalSection> createState() => _DailyDevotionalSectionState();
}

class _DailyDevotionalSectionState extends State<DailyDevotionalSection> {
  DailyDevotionals? _devotionals;

  /// Which of the books' sources the library holds; null until looked up.
  Set<int>? _installed;

  /// The other reading of *Morning and Evening*, when the reader turned to
  /// it; null follows the time of day. Forgotten with the day.
  bool? _evening;
  String? _eveningDay;

  bool _fetching = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DailyDevotionalSection old) {
    super.didUpdateWidget(old);
    // Home refreshes on coming back from the reader or Browse: the pack may
    // have been installed or removed there.
    _checkInstalled();
  }

  Future<void> _load() async {
    final devotionals = await DailyDevotionals.load();
    if (!mounted) return;
    setState(() => _devotionals = devotionals);
    await _checkInstalled();
  }

  Future<void> _checkInstalled() async {
    final devotionals = _devotionals;
    if (devotionals == null) return;
    final DatabaseService db;
    try {
      db = context.read<DatabaseService>();
    } on ProviderNotFoundException {
      return;
    }
    final installed = <int>{};
    try {
      for (final s in devotionals.sources.values) {
        if (await db.hasSource(s.sourceId)) installed.add(s.sourceId);
      }
    } catch (_) {
      return; // The library isn't open yet.
    }
    if (!mounted) return;
    if (_installed == null || !_sameSet(_installed!, installed)) {
      setState(() => _installed = installed);
    }
  }

  static bool _sameSet(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  /// Downloads the pack holding both books, fetching the list of packs
  /// first if Browse hasn't yet.
  Future<void> _download(PackProvider packs, String packId) async {
    setState(() {
      _fetching = true;
      _problem = null;
    });
    if (packs.manifest == null) await packs.refresh();
    final collection = _collection(packs, packId);
    if (!mounted) return;
    setState(() => _fetching = false);
    if (collection == null) {
      setState(() => _problem = packs.error == null
          ? 'Spurgeon’s works aren’t on offer just now.'
          : 'Couldn’t reach the library. Try again later.');
      return;
    }
    final failed = await packs.install(collection) != null;
    if (!mounted) return;
    if (failed) {
      setState(() => _problem = 'The download didn’t finish. Try again.');
    }
    await _checkInstalled();
  }

  static Collection? _collection(PackProvider packs, String packId) {
    for (final c in packs.manifest?.collections ?? const <Collection>[]) {
      if (c.id == packId) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final devotionals = _devotionals;
    SettingsProvider? settings;
    try {
      settings = context.watch<SettingsProvider>();
    } on ProviderNotFoundException {
      settings = null;
    }
    final choice = settings?.dailyDevotional;
    final book = DailyDevotionals.bookFor(choice);
    if (devotionals == null || book == null) return const SizedBox.shrink();

    final dayKey =
        DailyDevotionals.dateKey(DailyDevotionals.readingDay(widget.now));
    if (_eveningDay != dayKey) _evening = null;
    final reading = devotionals.forTime(widget.now, choice, evening: _evening);
    if (reading == null) return const SizedBox.shrink();

    PackProvider? packs;
    try {
      packs = context.watch<PackProvider>();
    } on ProviderNotFoundException {
      packs = null;
    }
    // A download finishing elsewhere (Browse) shows here on the next look.
    if (packs != null &&
        !packs.isBusy(devotionals.pack) &&
        _installed != null &&
        !_installed!.contains(reading.sourceId) &&
        packs.isInstalled(devotionals.pack)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkInstalled());
    }
    final installed = _installed?.contains(reading.sourceId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: widget.spacing),
        QuietLabel(
          'Devotional',
          trailing: _DevotionalMenu(
            current: book,
            onChanged: (id) => settings?.setDailyDevotional(id),
          ),
        ),
        _Reading(
          reading: reading,
          onOpen: installed == true ? () => widget.onOpen(reading) : null,
        ),
        const SizedBox(height: 4),
        _Actions(
          primary: switch (installed) {
            true => _Link(
                'Read on',
                chevron: true,
                onTap: () => widget.onOpen(reading),
              ),
            false when packs != null => _DownloadOffer(
                packs: packs,
                packId: devotionals.pack,
                fetching: _fetching,
                problem: _problem,
                onDownload: () => _download(packs!, devotionals.pack),
              ),
            _ => null,
          },
          secondary: reading.evening == null
              ? null
              : _Link(
                  reading.evening! ? 'Morning reading' : 'Evening reading',
                  muted: true,
                  onTap: () => setState(() {
                    _evening = !reading.evening!;
                    _eveningDay = dayKey;
                  }),
                ),
        ),
      ],
    );
  }
}

/// The reading itself: for the Checkbook its title in the display serif and
/// the promise beneath in the reading face's italic; for *Morning and
/// Evening* the text in the display serif. Then the opening sentences and,
/// after an accent rule, the reference ("Ezra 7:22 · Morning").
class _Reading extends StatelessWidget {
  final DevotionalReading reading;
  final VoidCallback? onOpen;

  const _Reading({required this.reading, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = reading.title;
    final heading =
        theme.textTheme.headlineLarge?.copyWith(fontSize: 28, height: 1.2);
    final readingFace = TextStyle(
      fontFamily: kReadingFontFamily,
      fontSize: 17,
      height: 1.5,
      color: scheme.onSurface,
    );
    final when = switch (reading.evening) {
      true => 'Evening',
      false => 'Morning',
      null => null,
    };
    final open = onOpen;

    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(title, style: heading),
            const SizedBox(height: 10),
            Text(
              reading.text,
              style: readingFace.copyWith(
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else
            Text(reading.text, style: heading),
          const SizedBox(height: 12),
          Text(
            reading.excerpt,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: readingFace,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(width: 24, height: 1, color: scheme.primary),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  when == null
                      ? reading.reference
                      : '${reading.reference}  ·  $when',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.primary),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (open == null) return body;
    return Semantics(
      button: true,
      hint: 'Opens the whole reading',
      child: InkWell(onTap: open, child: body),
    );
  }
}

/// The line under the reading: what to do with it at the left (read on, or
/// fetch the pack), the day's other reading at the right.
class _Actions extends StatelessWidget {
  final Widget? primary;
  final Widget? secondary;

  const _Actions({required this.primary, required this.secondary});

  @override
  Widget build(BuildContext context) {
    final primary = this.primary;
    final secondary = this.secondary;
    if (primary == null && secondary == null) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: primary ?? const SizedBox.shrink(),
          ),
        ),
        if (secondary != null) ...[const SizedBox(width: 16), secondary],
      ],
    );
  }
}

/// A quiet text link, 40 high: in the accent, or grey when [muted].
class _Link extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool muted;
  final bool chevron;

  const _Link(this.text,
      {required this.onTap, this.muted = false, this.chevron = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colour = muted ? scheme.onSurfaceVariant : scheme.primary;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 8),
        minimumSize: const Size(0, 40),
        alignment: Alignment.centerLeft,
        foregroundColor: colour,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(text,
                style: theme.textTheme.bodyMedium?.copyWith(
                    color: onTap == null ? theme.disabledColor : colour)),
          ),
          if (chevron) ...[
            const SizedBox(width: 2),
            Icon(AppIcons.chevronRight, size: 16, color: colour),
          ],
        ],
      ),
    );
  }
}

/// Without the pack: the download of Spurgeon's works, with its size, and
/// its progress while it runs.
class _DownloadOffer extends StatelessWidget {
  final PackProvider packs;
  final String packId;
  final bool fetching;
  final String? problem;
  final VoidCallback onDownload;

  const _DownloadOffer({
    required this.packs,
    required this.packId,
    required this.fetching,
    required this.problem,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final meta =
        theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final busy = packs.isBusy(packId);

    if (busy || fetching) {
      final progress = busy ? packs.progressOf(packId) : 0.0;
      return Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Downloading Spurgeon\u2019s works', style: meta),
            const SizedBox(height: 10),
            // The percentage beside the bar, where it can't wrap.
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: LinearProgressIndicator(
                      value: busy && progress > 0 ? progress : null,
                      minHeight: 2,
                      color: scheme.primary,
                      backgroundColor: theme.dividerColor,
                    ),
                  ),
                ),
                if (busy && progress > 0) ...[
                  const SizedBox(width: 12),
                  Text(
                    '${(progress * 100).round()}%',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    Collection? collection;
    for (final c in packs.manifest?.collections ?? const <Collection>[]) {
      if (c.id == packId) collection = c;
    }
    final bytes = collection == null ? 0 : packs.bytesToInstall(collection);
    final problem = this.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The size goes under the link, not on it: beside Evening reading
        // on a phone the link would break onto two lines.
        _Link(
          'Get the whole reading',
          onTap: packs.removing ? null : onDownload,
        ),
        Text(
            problem ??
                (bytes > 0
                    ? 'It comes with Spurgeon\u2019s works, for the library  '
                        '\u00b7  ${formatBytes(bytes)}'
                    : 'It comes with Spurgeon\u2019s works, for the library.'),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Which book Home reads from, or none: the book's short name and a small
/// chevron, opening a menu. Hiding it here is undone in Settings.
class _DevotionalMenu extends StatelessWidget {
  final DevotionalBook current;
  final ValueChanged<String> onChanged;

  const _DevotionalMenu({required this.current, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopupMenuButton<String>(
      tooltip: 'Choose the devotional',
      initialValue: current.id,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final b in DevotionalBook.values)
          CheckedPopupMenuItem(
            value: b.id,
            checked: b == current,
            child: Text(b.shortTitle),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: DailyDevotionals.off,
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
