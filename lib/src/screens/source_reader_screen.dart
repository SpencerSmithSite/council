import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../reader/bible_layout.dart';
import '../reader/passage_reader.dart';
import '../reader/passage_segments.dart';
import '../services/database_service.dart';
import '../services/proof_passages.dart';
import '../services/proof_texts.dart';
import '../services/scripture_index.dart';
import '../services/settings_provider.dart';
import '../services/settings_service.dart';
import '../services/reading_log.dart';
import '../services/reading_plans.dart';
import '../services/reading_widgets.dart';
import '../services/recent_reading.dart';
import '../services/verse_numbers.dart';
import '../speech/read_aloud_player.dart';
import '../speech/speech_voice.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../widgets/chapter_opening.dart';
import '../widgets/plan_change.dart';
import '../widgets/verse_sheet.dart';

/// Read a work straight through, one section at a time.
///
/// The app could previously only open a passage as an isolated card reached
/// from a search result, with no way to continue to the next one. For a
/// commentary that is merely awkward; for Scripture, where the whole act is
/// reading on from where you are, it is the wrong shape entirely.
class SourceReaderScreen extends StatefulWidget {
  final int sourceId;
  final String title;

  /// Which section to open at. When null, resumes where the reader stopped.
  final int? initialIndex;

  /// Open at the section holding this content unit, wherever it falls.
  ///
  /// What a citation knows is the passage's id, not its position in the work,
  /// and the position is a property of the ordering rather than of the unit —
  /// so it is resolved here, against the same list the pager walks, instead of
  /// being computed by every caller against an ordering it would have to
  /// duplicate. Takes precedence over [initialIndex] and over the saved place.
  final int? initialUnitId;

  /// Text in [initialUnitId]'s section to bring into view on opening, such
  /// as a day's title in a devotional whose sections hold several days.
  final String? initialFind;

  /// Verses of [initialUnitId] to mark and scroll to: a reference typed into
  /// Search ("Romans 3:28"). `last` null marks to the end of the section.
  final ({int first, int? last})? initialVerses;

  /// Where in [initialUnitId]'s text to open, in UTF-16 units: the place a
  /// verse sheet's entry points to.
  final int? initialOffset;

  /// Whether this visit moves the work's saved place and joins Recent. Not
  /// for a work looked up from the verse sheet: the reader is still in the
  /// Bible page underneath, and looking up Titus must not lose Romans.
  final bool keepsPlace;

  const SourceReaderScreen({
    super.key,
    required this.sourceId,
    required this.title,
    this.initialIndex,
    this.initialUnitId,
    this.initialFind,
    this.initialVerses,
    this.initialOffset,
    this.keepsPlace = true,
  });

  @override
  State<SourceReaderScreen> createState() => _SourceReaderScreenState();
}

class _SourceReaderScreenState extends State<SourceReaderScreen> {
  /// Section titles only. Loading every section's text would mean holding a
  /// whole Bible in memory to read one chapter of it.
  List<Map<String, dynamic>>? _sections;
  Map<String, dynamic>? _current;
  int _index = 0;

  /// Whether the work, or the section last asked for, couldn't be read, and
  /// which section that was (null for the work itself).
  ({int? section})? _failed;

  /// Counts the sections asked for, so that only the last one asked for opens.
  int _opens = 0;
  final _scroll = ScrollController();

  /// Whether [SourceReaderScreen.initialVerses] still apply: until the reader
  /// pages away from the section they are in.
  bool _marking = true;

  /// How this work cites Scripture, so that its proof texts open; null where
  /// they don't.
  ProofTextStyle? _proofTexts;

  final SettingsService _settings = SettingsService();

  late final ReadAloudPlayer _player;

  /// The reading plans through this work, so the last section of a day's
  /// portion can offer to mark it read.
  List<ReadingPlan> _plans = const [];

  /// The section a portion was just marked read at, the plan as it was, and
  /// what to say there.
  ({int index, ReadingPlan plan, int day, String text})? _marked;

  /// M'Cheyne's calendar, for plans through this work that follow it.
  ReadingSchedule? _mcheyne;

  /// Whether reading on finished a chapter, once the page has settled.
  final _chapters = ChapterReading();
  Timer? _settling;

  /// The section read-aloud was last heard in, to tell whether the reader is
  /// following it (still on that section) when it moves on to the next.
  int? _lastSpokenUnit;

  /// How this Bible numbers its verses; null where the verse sheet can't answer.
  VerseNumbers? _verseNumbers;

  /// Whether this is a Bible, whose chapters are set as pages of one, and
  /// where their paragraphs and lines of poetry begin.
  bool _isBible = false;
  BibleLayout? _layout;

  @override
  void initState() {
    super.initState();
    _player = context.read<ReadAloudPlayer>();
    _player.addListener(_followReading);
    ReadingWidgets.instance.changes.addListener(_reloadPlans);
    _load();
  }

  @override
  void dispose() {
    _player.removeListener(_followReading);
    ReadingWidgets.instance.changes.removeListener(_reloadPlans);
    _settling?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool get _readingThis => _player.sourceId == widget.sourceId;

  /// Read-aloud moved on to another section of this work: turn the page with
  /// it, unless the reader had already paged elsewhere to read on their own.
  void _followReading() {
    final position = _player.position;
    final sections = _sections;
    if (position == null || !_readingThis || sections == null) return;
    final previous = _lastSpokenUnit;
    _lastSpokenUnit = position.unitId;
    if (previous == null || previous == position.unitId) return;
    if (_current?['id'] != previous) return;
    final index = sections.indexWhere((s) => s['id'] == position.unitId);
    // Read Aloud moving on from the section before has read that one to its
    // end; starting somewhere else is a jump.
    if (index >= 0) _open(index, jump: index != _index + 1);
  }

  /// Listen: reads this work from the section on the page; pauses and
  /// resumes once it is reading this work.
  void _listen() {
    final sections = _sections;
    if (sections == null || sections.isEmpty) return;
    if (_readingThis && _player.position?.unitId == _current?['id']) {
      _player.togglePlayback();
      return;
    }
    final db = context.read<DatabaseService>();
    _lastSpokenUnit = null;
    _player.play(
      sourceId: widget.sourceId,
      title: widget.title,
      sections: [
        for (final s in sections)
          (id: s['id'] as int, title: s['title'] as String?),
      ],
      start: _index,
      fetch: (id) async {
        final unit = await db.getContentUnit(id);
        if (unit == null) return null;
        return (
          title: unit['title'] as String?,
          content: unit['content'] as String? ?? '',
        );
      },
    );
  }

  Future<void> _load() async {
    final db = context.read<DatabaseService>();
    _proofTexts = await _orElse<ProofTextStyle?>(
        () => db.proofTextStyle(widget.sourceId), null);
    if (!mounted) return;
    try {
      await _loadSections();
    } catch (e) {
      debugPrint('${widget.sourceId} could not be opened: $e');
      if (mounted) setState(() => _failed = (section: null));
    }
  }

  void _retry() {
    final section = _failed?.section;
    setState(() => _failed = null);
    section == null ? _load() : _open(section);
  }

  Future<void> _loadSections() async {
    final db = context.read<DatabaseService>();
    final sections = await db.database.rawQuery('''
      SELECT id, title, unit_number FROM content_units
      WHERE source_id = ? ORDER BY sequence
    ''', [widget.sourceId]);
    // None of these is the text, which can be read without them.
    final verseNumbers = await _orElse<VerseNumbers?>(
        () => db.verseNumbers(widget.sourceId), null);
    final plans =
        await _orElse(() => ReadingPlanStore().load(), const <ReadingPlan>[]);
    final mcheyne = plans.any((p) => p.schedule != null)
        ? await _orElse<ReadingSchedule?>(ReadingSchedule.loadMcheyne, null)
        : null;
    final slug =
        await _orElse<String?>(() => db.bibleSlug(widget.sourceId), null);
    final layout = slug == null ? null : await BibleLayout.load(slug);
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _verseNumbers = verseNumbers;
      _mcheyne = mcheyne;
      _isBible = slug != null;
      _layout = layout;
      _plans = [
        for (final p in plans)
          if (p.sourceId == widget.sourceId) p
      ];
    });
    if (sections.isEmpty) return;

    // Resume where this work was left, unless a specific section was asked
    // for. Always opening at section one is tolerable for a short confession
    // and useless for a Bible of 1,189 chapters.
    //
    // A named unit that is not in the list — a citation kept across a pack
    // change that dropped the passage — falls through to the saved place
    // rather than to nothing.
    final unitIndex = _indexOfUnit(sections);
    final asked = unitIndex ?? widget.initialIndex;
    final int start = asked ??
        await _orElse<int>(
            () => _settings.getReadingPosition(widget.sourceId), 0);
    if (!mounted) return;
    await _open(start.clamp(0, sections.length - 1));
    final find = widget.initialFind;
    if (unitIndex != null && find != null) _scrollToText(find);
    final offset = widget.initialOffset;
    if (unitIndex != null && offset != null) _scrollToOffset(offset);
  }

  static Future<T> _orElse<T>(Future<T> Function() read, T otherwise) async {
    try {
      return await read();
    } catch (e) {
      debugPrint('Opening a work without part of its record: $e');
      return otherwise;
    }
  }

  /// Brings [text] in the open section into view once it is laid out: as far
  /// down the page as it is through the section's text, less a little so
  /// what leads up to it shows. Proportional, not exact, which is near
  /// enough to land on a day's title among a handful of days.
  void _scrollToText(String text) {
    final content = _current?['content'] as String? ?? '';
    _scrollToOffset(content.indexOf(text));
  }

  void _scrollToOffset(int at) {
    final content = _current?['content'] as String? ?? '';
    if (at <= 0 || at > content.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final page = position.maxScrollExtent + position.viewportDimension;
      final target = at / content.length * page - 120;
      _scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
  }

  /// How the chapter on the page opens, when it is one of a Bible's: numbered
  /// verses under a book's name and a number. Null for anything else, a
  /// Bible's own preface included.
  ChapterOpening? get _opening {
    if (!_isBible || _current == null) return null;
    final opening = ChapterOpening.of(_current?['title'] as String?);
    if (opening == null) return null;
    final content = _current?['content'] as String? ?? '';
    return segmentPassage(content).kind == SegmentKind.verse ? opening : null;
  }

  /// Where [SourceReaderScreen.initialUnitId] sits in the running order.
  int? _indexOfUnit(List<Map<String, dynamic>> sections) {
    final wanted = widget.initialUnitId;
    if (wanted == null) return null;
    final index = sections.indexWhere((s) => s['id'] == wanted);
    return index < 0 ? null : index;
  }

  /// Opens section [index]. [jump] for one gone to, from the contents,
  /// rather than read on to.
  Future<void> _open(int index, {bool jump = false}) async {
    final sections = _sections;
    if (sections == null || sections.isEmpty) return;
    final bounded = index.clamp(0, sections.length - 1);

    final open = ++_opens;
    final Map<String, dynamic>? unit;
    try {
      unit = await context
          .read<DatabaseService>()
          .getContentUnit(sections[bounded]['id'] as int);
    } catch (e) {
      debugPrint('Section $bounded of ${widget.sourceId} not read: $e');
      if (mounted && open == _opens) {
        setState(() => _failed = (section: bounded));
      }
      return;
    }
    if (!mounted || open != _opens) return;
    if (unit == null) {
      // Its text was replaced after the list of sections was read, so trying
      // again starts from the list.
      setState(() => _failed = (section: null));
      return;
    }

    setState(() {
      _failed = null;
      if (_current != null) _marking = false;
      _index = bounded;
      _current = unit;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (!widget.keepsPlace) return;
    if (jump) _chapters.jumped();
    _settling?.cancel();
    _settling = Timer(ChapterReading.pause, () {
      // Read on into the next section: today counts as a day read, for the
      // widgets' streak.
      if (_chapters.settled(bounded)) ReadingLogStore().record();
    });
    try {
      await _settings.setReadingPosition(widget.sourceId, bounded);
      await RecentReadingStore().note(RecentReading(
        sourceId: widget.sourceId,
        title: unit['source_title'] as String? ?? widget.title,
        author: unit['source_author'] as String?,
        section:
            unit['title'] as String? ?? sections[bounded]['title'] as String?,
        index: bounded,
        at: DateTime.now(),
      ));
    } catch (e) {
      // The section is on the page; only the place in it wasn't kept.
      debugPrint('The place in ${widget.sourceId} was not kept: $e');
    }
  }

  /// The plans with a day to mark whose portion ends at the section on the
  /// page, and that day: today's (the first unread, self-paced), or, going
  /// by the date, a missed day being caught up on.
  ///
  /// Kept until the section, the plans or the date change: finding a day's
  /// readings among a Bible's 1,189 titles is too much to do again for every
  /// word read aloud, which is how often the page can be drawn.
  List<({ReadingPlan plan, int day})> get _endingHere {
    if (_plans.isEmpty) return const [];
    final now = DateTime.now();
    final key = (_index, _plans, _sections, now.year, now.month, now.day);
    if (_endings case (final k, final found) when k == key) return found;
    final titles = [
      for (final s in _sections ?? const <Map<String, dynamic>>[])
        s['title'] as String?
    ];
    final found = [
      for (final p in _plans)
        if (_dayEndingHere(p, now, titles) case final day?) (plan: p, day: day),
    ];
    _endings = (key, found);
    return found;
  }

  (Object, List<({ReadingPlan plan, int day})>)? _endings;

  int? _dayEndingHere(ReadingPlan plan, DateTime now, List<String?> titles) {
    final today = plan.dayOn(now);
    if (today == null) return null;
    final calendar = plan.schedule == null ? null : _mcheyne;
    // A day ends with the end of its last reading.
    bool endsHere(int d) {
      if (plan.isRead(d)) return false;
      final readings = plan.readings(d, titles, calendar);
      return readings.isNotEmpty && readings.last.end - 1 == _index;
    }

    if (endsHere(today)) return today;
    final dateDay = plan.dateDay(now);
    if (dateDay == null) return null;
    for (var d = 0; d < dateDay && d < plan.days; d++) {
      if (endsHere(d)) return d;
    }
    return null;
  }

  /// A day marked read on a Home screen widget while this page was open.
  Future<void> _reloadPlans() async {
    final plans = await ReadingPlanStore().load();
    if (!mounted) return;
    setState(() => _plans = [
          for (final p in plans)
            if (p.sourceId == widget.sourceId) p
        ]);
  }

  Future<void> _markRead(ReadingPlan plan, int day) async {
    final store = ReadingPlanStore();
    ReadingPlan? read;
    final kept = await keepPlanChange(
        mounted ? ScaffoldMessenger.maybeOf(context) : null, () async {
      read = await store.markRead(plan.id, DateTime.now(), day: day);
    });
    final plans = await store.load();
    if (!mounted) return;
    setState(() {
      _plans = [
        for (final p in plans)
          if (p.sourceId == widget.sourceId) p
      ];
      // Nothing was marked if the plan was stopped elsewhere meanwhile.
      final its = read;
      if (!kept || its == null) return;
      _marked = (
        index: _index,
        plan: plan,
        day: day,
        text: its.isFinished
            ? 'Plan read through. Well done.'
            : 'Day ${day + 1} of ${plan.days} read',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    final scale = context.watch<SettingsProvider>().fontScale;
    final theme = Theme.of(context);
    final player = context.watch<ReadAloudPlayer>();
    final readingThis = player.sourceId == widget.sourceId;
    final position = player.position;
    final speakingHere = readingThis && position?.unitId == _current?['id'];
    final opening = _opening;

    return Scaffold(
      appBar: AppBar(
        // A running head, as a printed book has: the work's name in small
        // spaced capitals over the page, quiet enough to read past. The
        // section's own name is the large serif heading on the page.
        centerTitle: true,
        scrolledUnderElevation: 0,
        title: Text(
          widget.title.toUpperCase(),
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 1.6,
          ),
        ),
        actions: [
          if (sections != null && sections.isNotEmpty)
            IconButton(
              tooltip:
                  readingThis && player.isPlaying ? 'Pause reading' : 'Listen',
              icon: Icon(readingThis && player.isPlaying
                  ? AppIcons.pauseReading
                  : AppIcons.listen),
              onPressed: _listen,
            ),
          if (sections != null && sections.isNotEmpty)
            IconButton(
              tooltip: 'Contents',
              icon: const Icon(Icons.list),
              onPressed: () => _showContents(sections),
            ),
        ],
      ),
      // The pager floats over the page rather than closing it off, so the last
      // lines of a section pass behind it instead of stopping at it.
      extendBody: true,
      bottomNavigationBar: sections == null || sections.isEmpty
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Read-aloud's controls, above the pager while this work is
                // being read.
                if (readingThis) _ReadAloudBar(player: player),
                _Pager(
                  index: _index,
                  total: sections.length,
                  onPrevious: _index > 0 ? () => _open(_index - 1) : null,
                  onNext: _index < sections.length - 1
                      ? () => _open(_index + 1)
                      : null,
                ),
              ],
            ),
      body: _failed != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_failed?.section == null
                      ? 'This work couldn’t be opened.'
                      : 'This section couldn’t be opened.'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                      onPressed: _retry, child: const Text('Try again')),
                ],
              ),
            )
          : sections == null
              ? const Center(child: CircularProgressIndicator())
              : sections.isEmpty
                  ? const Center(child: Text('This work has no sections.'))
                  : Builder(
                      // Inside the body, so the pager's measured height is in
                      // scope. See [floatingBottomInset].
                      builder: (context) => SingleChildScrollView(
                        controller: _scroll,
                        // A book's measure: past it the page grows margins,
                        // because a line much longer than this is hard to
                        // find the start of the next one from.
                        padding: EdgeInsets.fromLTRB(
                          _readingInset(context),
                          16,
                          _readingInset(context),
                          floatingBottomInset(context, extra: 32),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (opening != null)
                              ChapterHeading(
                                opening: opening,
                                margin: _readingInset(context),
                              )
                            else ...[
                              // The section's name in the display serif, as a
                              // chapter opens in a printed book.
                              Semantics(
                                header: true,
                                child: Text(
                                  _current?['title'] as String? ??
                                      sections[_index]['title'] as String? ??
                                      '',
                                  style:
                                      theme.textTheme.headlineLarge?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                    height: 1.1,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),
                            ],
                            // Keyed on the section so that paging to the next
                            // one rebuilds the reader from scratch rather than
                            // carrying a selection across a change of text.
                            PassageReader(
                              key: ValueKey(_current?['id'] ?? _index),
                              contentUnitId: (_current?['id'] as int?) ?? -1,
                              content: _current?['content'] as String? ?? '',
                              biblePage: opening != null,
                              layout: opening == null
                                  ? null
                                  : _layout
                                      ?.chapter(_current?['title'] as String?),
                              unitTitle: _current?['title'] as String? ??
                                  sections[_index]['title'] as String?,
                              sourceTitle:
                                  _current?['source_title'] as String? ??
                                      widget.title,
                              speakingStart:
                                  speakingHere ? position?.start : null,
                              speakingEnd: speakingHere ? position?.end : null,
                              markedVerses: _marking &&
                                      _current?['id'] == widget.initialUnitId
                                  ? widget.initialVerses
                                  : null,
                              onStudyVerse:
                                  _verseKey(1) == null ? null : _studyVerse,
                              // Clear of the pager floating below. The
                              // selection toolbar is an overlay entry, so it
                              // measures from the true screen edge — hence the
                              // safe area is taken back off the body inset,
                              // which already includes it.
                              toolbarBottomInset: floatingBottomInset(
                                    context,
                                    extra: 8,
                                  ) -
                                  MediaQuery.of(context).viewPadding.bottom,
                              proofTexts: _proofTexts,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                // Reading type, not UI type: a little larger
                                // and much looser than the default, and it
                                // honours the font-size setting.
                                fontSize:
                                    (theme.textTheme.bodyLarge?.fontSize ??
                                            16) *
                                        scale,
                                height: 1.6,
                              ),
                            ),
                            for (final end in _endingHere)
                              _PlanEnd(
                                plan: end.plan,
                                day: end.day,
                                onMarkRead: () => _markRead(end.plan, end.day),
                              ),
                            // The same block, the button giving way to the
                            // confirmation, so the page doesn't move.
                            if (_marked case final marked?
                                when marked.index == _index)
                              _PlanEnd(
                                  plan: marked.plan,
                                  day: marked.day,
                                  done: marked.text),
                          ],
                        ),
                      ),
                    ),
    );
  }

  /// The verse [number] of this chapter, or null where the verse sheet can't
  /// answer: in Tobit, or in a work that isn't a Bible.
  VerseKey? _verseKey(int number) {
    final numbers = _verseNumbers;
    if (numbers == null) return null;
    return VerseKey.of(_current?['title'] as String?, number, numbers);
  }

  Future<void> _studyVerse(int number, String words) async {
    final verse = _verseKey(number);
    final numbers = _verseNumbers;
    if (verse == null || numbers == null) return;
    await showVerseSheet(
      context,
      verse: verse,
      numbers: numbers,
      words: words,
      bible: (id: widget.sourceId, title: widget.title),
    );
  }

  /// A jump list, because 1,189 chapters cannot be paged through.
  void _showContents(List<Map<String, dynamic>> sections) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ContentsSheet(
        sections: sections,
        current: _index,
        onSelect: (index) {
          Navigator.pop(context);
          _open(index, jump: true);
        },
      ),
    );
  }
}

/// Jump to a section.
///
/// A flat list works for a confession of forty articles and fails completely
/// for a Bible: scrolling 1,189 undifferentiated rows to reach Habakkuk is not
/// navigation. So this filters, and it groups when grouping helps.
///
/// The grouping is derived from the titles rather than from a Scripture-aware
/// special case — "Genesis 1", "Genesis 2" share a stem, and so do "Session 4"
/// and "Session 5". Nothing here knows what a Bible is, which means it also
/// works for the next long work with numbered parts.
class _ContentsSheet extends StatefulWidget {
  final List<Map<String, dynamic>> sections;
  final int current;
  final ValueChanged<int> onSelect;

  const _ContentsSheet({
    required this.sections,
    required this.current,
    required this.onSelect,
  });

  @override
  State<_ContentsSheet> createState() => _ContentsSheetState();
}

class _ContentsSheetState extends State<_ContentsSheet> {
  final _filter = TextEditingController();

  /// Only worth grouping when it collapses the list substantially. Sixty-six
  /// groups over 1,189 chapters is navigation; 190 groups over 196 questions
  /// is the same list with headings in it.
  static const double _usefulRatio = 0.5;

  /// Whether this work is shown as books-with-chapter-chips or as a flat list.
  ///
  /// Decided once, from the *whole* work, rather than per keystroke from
  /// whatever the filter currently matches. Measuring the filtered set made the
  /// presentation depend on the query: "prove" matches Proverbs' 31 chapters and
  /// grouped, while "Corinth" matches 29 and fell back to a flat list — so the
  /// same Bible changed shape depending on which book you went looking for.
  /// Whether a work *has* books is a fact about the work, not about the search.
  late final bool _groups = _shouldGroup();

  bool _shouldGroup() {
    final stems = <String>{};
    for (final section in widget.sections) {
      stems.add(_stemOf(section['title'] as String? ?? ''));
    }
    return widget.sections.length > 30 &&
        stems.length <= widget.sections.length * _usefulRatio;
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  /// The title with any trailing number removed: "Genesis 12" -> "Genesis".
  static String _stemOf(String title) =>
      title.replaceFirst(RegExp(r'\s+\d+\s*$'), '').trim();

  @override
  Widget build(BuildContext context) {
    final query = _filter.text.trim().toLowerCase();

    final matches = <int>[];
    for (var i = 0; i < widget.sections.length; i++) {
      final title = widget.sections[i]['title'] as String? ?? '';
      if (query.isEmpty || title.toLowerCase().contains(query)) {
        matches.add(i);
      }
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _filter,
              autofocus: false,
              decoration: InputDecoration(
                hintText: 'Jump to…',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _filter.clear();
                          setState(() {});
                        },
                      ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('Nothing matches.'))
                : _groups
                    ? _grouped(controller, matches)
                    : _flat(controller, matches),
          ),
        ],
      ),
    );
  }

  Widget _flat(ScrollController controller, List<int> matches) {
    return ListView.builder(
      controller: controller,
      itemCount: matches.length,
      itemBuilder: (context, position) {
        final index = matches[position];
        return ListTile(
          dense: true,
          selected: index == widget.current,
          title: Text(widget.sections[index]['title'] as String? ??
              'Section ${index + 1}'),
          onTap: () => widget.onSelect(index),
        );
      },
    );
  }

  /// Two levels: the stem, then its numbered parts as a wrap of chips. A
  /// hundred and fifty Psalms fit in a few rows this way, where as list rows
  /// they are a scroll of their own.
  Widget _grouped(ScrollController controller, List<int> matches) {
    // Insertion-ordered, so books stay in canonical order rather than
    // whatever order a hash map hands back.
    final byStem = <String, List<int>>{};
    for (final index in matches) {
      final stem = _stemOf(widget.sections[index]['title'] as String? ?? '');
      byStem.putIfAbsent(stem, () => []).add(index);
    }
    final order = byStem.keys.toList();

    return ListView.builder(
      controller: controller,
      itemCount: order.length,
      itemBuilder: (context, position) {
        final stem = order[position];
        final members = byStem[stem]!;
        // Opened when it holds where the reader is, so the sheet lands on their
        // place rather than at the top of the book — and when the filter has
        // narrowed to a single book, since naming a book is itself a request to
        // see inside it.
        final expanded = members.contains(widget.current) || order.length == 1;

        return ExpansionTile(
          // Keyed by book, not by row: without this the tile at a given position
          // keeps its open/closed state as the filter changes the book standing
          // there, so opening Genesis and then searching left some unrelated
          // book hanging open. The expansion intent is in the key too, so a
          // group that becomes the only match reopens rather than staying shut.
          key: ValueKey('$stem/$expanded'),
          title: Text(stem),
          subtitle: Text('${members.length} sections',
              style: Theme.of(context).textTheme.labelSmall),
          initiallyExpanded: expanded,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final index in members)
                    ActionChip(
                      label: Text(_labelFor(index, stem)),
                      backgroundColor: index == widget.current
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                      onPressed: () => widget.onSelect(index),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Inside "Genesis" a chip should read "12", not "Genesis 12".
  String _labelFor(int index, String stem) {
    final title = widget.sections[index]['title'] as String? ?? '';
    // The stem comes from the trimmed title, so it is cut from that one: cut
    // from the title as stored, "  Genesis 12" lost "  Genes" and read "is 12".
    final trimmed = title.trim();
    final short =
        trimmed.startsWith(stem) ? trimmed.substring(stem.length).trim() : '';
    return short.isEmpty ? title : short;
  }
}

/// The widest a line of the reader's text runs, in logical pixels: about
/// seventy characters of Literata at the default size.
const double kReadingMeasure = 680;

/// The reader's side margin: 20 on a phone, more on a window wider than the
/// measure.
double _readingInset(BuildContext context) =>
    math.max(20, (MediaQuery.sizeOf(context).width - kReadingMeasure) / 2);

class _Pager extends StatelessWidget {
  final int index;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const _Pager({
    required this.index,
    required this.total,
    this.onPrevious,
    this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.of(context).padding.bottom;

    // A floating capsule rather than a bar ruled off from the page: the text is
    // the thing being read, and a solid strip bolted across the bottom of it
    // ends the page early. Held off the edges to the same margin as every other
    // floating control, so the chrome shares one rhythm.
    final capsule = floatingSurface(
      context: context,
      shape: squircle(
        26,
        side: BorderSide(
          color: (Theme.of(context).dividerTheme.color ?? scheme.outlineVariant)
              .withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            IconButton(
              onPressed: onPrevious,
              icon: const Icon(Icons.chevron_left),
              tooltip: 'Previous',
            ),
            Expanded(
              child: Text(
                '${index + 1} of $total',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            IconButton(
              onPressed: onNext,
              icon: const Icon(Icons.chevron_right),
              tooltip: 'Next',
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        ChromeMetrics.edgeInset,
        6,
        ChromeMetrics.edgeInset,
        safeBottom + 8,
      ),
      // Held to the page's measure, so it sits under the text it pages.
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kReadingMeasure + 40),
          child: capsule,
        ),
      ),
    );
  }
}

/// Read-aloud's controls, floating over the foot of the reader in the same
/// capsule as the pager: what is being read, back and forward a verse
/// or paragraph, play and pause, the speed, and stop.
class _ReadAloudBar extends StatelessWidget {
  final ReadAloudPlayer player;

  const _ReadAloudBar({required this.player});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = switch (player.status) {
      ReadAloudStatus.loading => 'Preparing…',
      ReadAloudStatus.paused => 'Paused',
      ReadAloudStatus.failed => player.error ?? 'Couldn\'t read aloud',
      _ => player.voice?.name ?? '',
    };

    final capsule = floatingSurface(
      context: context,
      shape: squircle(
        26,
        side: BorderSide(
          color: (theme.dividerTheme.color ?? scheme.outlineVariant)
              .withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      player.sectionTitle.isEmpty
                          ? player.workTitle
                          : player.sectionTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Back',
              icon: Icon(AppIcons.skipBack),
              onPressed: player.skipBack,
            ),
            IconButton(
              tooltip: player.isPlaying ? 'Pause' : 'Play',
              iconSize: 30,
              color: scheme.primary,
              icon: Icon(player.isPlaying ? AppIcons.pause : AppIcons.play),
              onPressed: player.togglePlayback,
            ),
            IconButton(
              tooltip: 'Forward',
              icon: Icon(AppIcons.skipForward),
              onPressed: player.skipForward,
            ),
            PopupMenuButton<double>(
              tooltip: 'Speed',
              initialValue: player.rate,
              onSelected: (rate) => player.rate = rate,
              itemBuilder: (context) => [
                for (final rate in ReadAloudSettings.rates)
                  PopupMenuItem(
                    value: rate,
                    child: Text(ReadAloudSettings.label(rate)),
                  ),
              ],
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                child: Text(
                  ReadAloudSettings.label(player.rate),
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Stop reading',
              icon: Icon(AppIcons.close, size: 18),
              onPressed: player.stop,
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          ChromeMetrics.edgeInset, 6, ChromeMetrics.edgeInset, 0),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kReadingMeasure + 40),
          child: capsule,
        ),
      ),
    );
  }
}

/// At the foot of the last section of a day's portion: a hairline, which
/// plan this was the reading for, and "Mark as read". Page content, set
/// quietly after the text, where the reader arrives at it.
class _PlanEnd extends StatelessWidget {
  final ReadingPlan plan;

  /// The day (0 for the first) this portion is.
  final int day;

  /// What to say once the portion is marked, in the button's place.
  final String? done;
  final VoidCallback? onMarkRead;

  const _PlanEnd(
      {required this.plan, required this.day, this.done, this.onMarkRead});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Center(
        child: Column(
          children: [
            Container(width: 24, height: 1, color: scheme.primary),
            const SizedBox(height: 16),
            Text(
              'The end of day ${day + 1} in ${plan.name}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: Center(
                child: done == null
                    ? FilledButton.tonal(
                        onPressed: onMarkRead,
                        child: const Text('Mark as read'),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.check, size: 18, color: scheme.primary),
                          const SizedBox(width: 8),
                          Text(done!,
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(color: scheme.primary)),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
