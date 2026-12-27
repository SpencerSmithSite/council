import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/source_reader_screen.dart';
import '../services/database_service.dart';
import '../services/scripture_index.dart';
import '../services/verse_numbers.dart';
import '../theme/app_theme.dart';
import '../theme/quiet_widgets.dart';

/// The Bible the reader is in, which related verses are shown from.
typedef BibleWork = ({int id, String title});

/// Opens the verse sheet over the reader: [verse], its [words], the verses
/// related to it, and what the library says about it. A tap on any of them
/// closes the sheet and opens the work there; the system's back returns to
/// the verse.
Future<void> showVerseSheet(
  BuildContext context, {
  required VerseKey verse,
  VerseNumbers numbers = VerseNumbers.kingJames,
  required String words,
  required BibleWork bible,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 1,
      builder: (_, controller) => VerseSheet(
        verse: verse,
        numbers: numbers,
        words: words,
        bible: bible,
        onOpenVerse: (related) {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SourceReaderScreen(
                sourceId: bible.id,
                title: bible.title,
                initialUnitId: related.unitId,
                initialVerses: related.reference.versesInFirstChapter,
                keepsPlace: false,
              ),
            ),
          );
        },
        controller: controller,
        onOpen: (work, section) {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => VerseMentionReader(work: work, section: section),
            ),
          );
        },
      ),
    ),
  );
}

/// The work a mention is in, open at the words.
class VerseMentionReader extends StatelessWidget {
  final WorkMentions work;
  final VerseMention section;

  const VerseMentionReader(
      {super.key, required this.work, required this.section});

  @override
  Widget build(BuildContext context) => SourceReaderScreen(
        sourceId: work.sourceId,
        title: work.title,
        initialUnitId: section.unitId,
        initialOffset: section.at,
        keepsPlace: false,
      );
}

class VerseSheet extends StatefulWidget {
  /// The verse as the Bible being read numbers it, by [numbers].
  final VerseKey verse;
  final VerseNumbers numbers;
  final String words;
  final BibleWork bible;
  final void Function(RelatedVerse verse) onOpenVerse;
  final ScrollController? controller;
  final void Function(WorkMentions work, VerseMention section) onOpen;

  /// The index to look in; the bundled one unless a test brings its own.
  final Future<ScriptureIndex>? index;

  const VerseSheet({
    super.key,
    required this.verse,
    this.numbers = VerseNumbers.kingJames,
    required this.words,
    required this.bible,
    required this.onOpenVerse,
    required this.onOpen,
    this.controller,
    this.index,
  });

  @override
  State<VerseSheet> createState() => _VerseSheetState();
}

class _VerseSheetState extends State<VerseSheet> {
  /// How many works a group shows before "Show all": enough to see what is
  /// there without John 3:16's hundred burying the group below.
  static const int _shown = 4;

  List<WorkMentions>? _works;
  List<RelatedVerse> _related = const [];
  bool _allRelated = false;
  bool _failed = false;
  final Set<MentionGroup> _open = {};
  final Set<int> _openWorks = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = context.read<DatabaseService>();
    try {
      final index = await (widget.index ?? ScriptureIndex.bundled());
      final related = await index.related(db.database, widget.verse,
          bible: widget.bible.id, numbers: widget.numbers);
      final works = await index.lookUp(db.database, widget.verse,
          numbers: widget.numbers);
      if (!mounted) return;
      setState(() {
        _related = related;
        _works = works;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final works = _works;
    final kingJames = widget.numbers.kingJamesDisplay(widget.verse);
    final notThere = widget.numbers.toKingJames(widget.verse).isEmpty;
    return ListView(
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        Semantics(
          header: true,
          child: Text(widget.verse.display,
              style: theme.textTheme.headlineMedium),
        ),
        // The works below cite it by this number.
        if (kingJames != null || notThere) ...[
          const SizedBox(height: 4),
          Text(
            notThere
                ? 'Not in the King James Version'
                : '$kingJames in the King James Version',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          widget.words,
          style: theme.textTheme.bodyLarge
              ?.copyWith(fontFamily: kReadingFontFamily, height: 1.5),
        ),
        const SizedBox(height: 28),
        if (_failed)
          const _Quiet('Council couldn\u2019t look this verse up.')
        else if (works == null)
          const Center(
              child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          ))
        else ...[
          ..._relatedVerses(theme),
          if (works.isEmpty)
            const _Quiet('Nothing in the works you have downloaded comments '
                'on this verse or cites it. More collections are in Library.')
          else
            for (final group in MentionGroup.values)
              ..._group(theme, group,
                  [for (final w in works) if (w.group == group) w]),
        ],
      ],
    );
  }

  List<Widget> _relatedVerses(ThemeData theme) {
    if (_related.isEmpty) return const [];
    final all = _allRelated || _related.length <= _shown + 1;
    return [
      const QuietLabel('Related verses'),
      for (final verse in all ? _related : _related.take(_shown)) ...[
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => widget.onOpenVerse(verse),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(verse.reference.display,
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  verse.words,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: kReadingFontFamily, height: 1.45),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 0.5, thickness: 0.5),
      ],
      if (!all) _showAll(_related.length, () => _allRelated = true),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        // The licence asks for the credit wherever they are shown.
        child: Text('Related verses from OpenBible.info (CC BY)',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
      const SizedBox(height: 24),
    ];
  }

  Widget _showAll(int count, VoidCallback open) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => setState(open),
          child: Text('Show all $count'),
        ),
      );

  List<Widget> _group(
      ThemeData theme, MentionGroup group, List<WorkMentions> works) {
    if (works.isEmpty) return const [];
    final all = _open.contains(group) || works.length <= _shown + 1;
    return [
      QuietLabel(group.heading),
      for (final work in all ? works : works.take(_shown)) _work(theme, work),
      if (!all) _showAll(works.length, () => _open.add(group)),
      const SizedBox(height: 24),
    ];
  }

  Widget _work(ThemeData theme, WorkMentions work) {
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final others = [
      for (final s in work.sections)
        if (s.unitId != work.best.unitId) s,
    ];
    final open = _openWorks.contains(work.sourceId);
    final author = work.author ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => widget.onOpen(work, work.best),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(work.title,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                if (author.isNotEmpty || (work.best.unitTitle ?? '').isNotEmpty)
                  Text(
                    [
                      if (author.isNotEmpty) author,
                      if ((work.best.unitTitle ?? '').isNotEmpty)
                        work.best.unitTitle!,
                    ].join(' \u00b7 '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                const SizedBox(height: 4),
                Text(
                  work.excerpt,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: kReadingFontFamily, height: 1.45),
                ),
              ],
            ),
          ),
        ),
        if (others.isNotEmpty)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => open
                ? _openWorks.remove(work.sourceId)
                : _openWorks.add(work.sourceId)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10, top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    others.length == 1
                        ? '1 more place'
                        : '${others.length} more places',
                    style: muted?.copyWith(color: theme.colorScheme.primary),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more,
                      size: 18, color: theme.colorScheme.primary),
                ],
              ),
            ),
          ),
        if (open)
          for (final section in others)
            InkWell(
              onTap: () => widget.onOpen(work, section),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
                child: Text(section.unitTitle ?? work.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium),
              ),
            ),
        const Divider(height: 0.5, thickness: 0.5),
      ],
    );
  }
}

class _Quiet extends StatelessWidget {
  final String text;

  const _Quiet(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}
