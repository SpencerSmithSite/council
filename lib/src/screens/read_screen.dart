import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/app_theme.dart';
import '../theme/quiet_widgets.dart';
import 'package:provider/provider.dart';

import '../services/database_service.dart';
import '../services/packs/pack_provider.dart';
import '../services/read_shelf_service.dart';
import '../services/scripture_reference.dart';
import '../services/search/library_scope.dart';
import '../services/search/quote_check.dart';
import '../widgets/library_scope_picker.dart';
import 'content_detail_screen.dart';
import 'browse_screen.dart';
import 'source_reader_screen.dart';

/// Everything installed, arranged to be read rather than queried.
///
/// Replaces the separate Browse, Search and Bookmarks tabs, which were three
/// routes into the same act. A reader looking for a text wants a shelf and a
/// search box, not a choice between three verbs.
class ReadScreen extends StatefulWidget {
  /// A shelf row's "Ask within": keep the Ask tab's answers inside that
  /// author or work and go there. Null hides the choice.
  final ValueChanged<LibraryScope>? onAskWithin;

  const ReadScreen({super.key, this.onAskWithin});

  @override
  State<ReadScreen> createState() => _ReadScreenState();
}

class _ReadScreenState extends State<ReadScreen> {
  final _query = TextEditingController();
  final _shelf = ReadShelfService();

  List<Map<String, dynamic>>? _sources;
  List<Map<String, dynamic>>? _results;
  bool _searching = false;

  /// How closely each of [_results] holds what was typed, and what that
  /// says about it as a quotation. Null until worked out (or for one word).
  _QuoteResult? _quote;

  /// Set when a search threw rather than returned nothing. The two look the
  /// same on screen otherwise, and they are not the same thing.
  String? _searchError;

  /// The passage the search *is*, when what was typed is a Bible reference
  /// ("Romans 3:28"): opened straight away, and kept at the top of the
  /// results for coming back to.
  ScripturePassage? _scripture;

  /// The author or work full-text search is kept inside, or null for the
  /// whole library. Not persisted, for the same reason as [_starredOnly].
  LibraryScope? _scope;

  // Persisted shelf arrangement: pinned and starred source ids, and the names
  // of tradition sections the reader has collapsed.
  Set<int> _pinned = {};
  Set<int> _starred = {};
  Set<String> _collapsed = {};

  // Whether the shelf is narrowed to starred works.
  //
  // Deliberately not persisted, unlike the rest of the arrangement above. A
  // filter that survived a relaunch would greet the reader with most of their
  // library missing and only a small highlighted button to explain why.
  bool _starredOnly = false;

  // The library's installed set, watched so the shelf reloads the moment a pack
  // is added or removed — the reader shouldn't have to pull-to-refresh to see a
  // download they just made.
  PackProvider? _packs;
  Set<String> _knownFragments = {};

  @override
  void initState() {
    super.initState();
    // Ordered, not fired in parallel: the stored arrangement has to be in hand
    // before the shelf can decide whether to apply the collapsed-by-default
    // state, or a late-arriving preference load overwrites that decision and
    // the first open comes up expanded after all.
    _restoreShelf();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _packs = context.read<PackProvider>();
      _knownFragments = _packs!.installedFragments.toSet();
      _packs!.addListener(_onPacksChanged);
    });
  }

  /// Reload the shelf when the *installed set* changes — not on the many
  /// progress ticks a download fires — so newly installed sources appear (and
  /// removed ones disappear) without a manual refresh.
  void _onPacksChanged() {
    final packs = _packs;
    if (packs == null) return;
    final current = packs.installedFragments;
    if (current.length != _knownFragments.length ||
        !current.containsAll(_knownFragments)) {
      _knownFragments = current.toSet();
      _loadShelf();
    }
  }

  Future<void> _restoreShelf() async {
    await _loadShelfPrefs();
    if (mounted) await _loadShelf();
  }

  Future<void> _loadShelfPrefs() async {
    final pinned = await _shelf.pinned();
    final starred = await _shelf.starred();
    final collapsed = await _shelf.collapsed();
    if (mounted) {
      setState(() {
        _pinned = pinned;
        _starred = starred;
        _collapsed = collapsed;
      });
    }
  }

  // Every arrangement gesture below repaints first and writes afterwards.
  // Persisting is a platform-channel hop and a file write; awaiting it before
  // setState put that latency between the reader's tap and the section
  // actually opening, which read as the whole shelf being sluggish. The write
  // cannot meaningfully fail — and if it did, the shelf is still correct for
  // this session and merely reverts on the next launch — so nothing is gained
  // by making the frame wait for it.
  void _togglePin(int id) {
    final next = _pinned.toggled(id);
    setState(() => _pinned = next);
    _shelf.setPinned(next);
  }

  void _toggleStar(int id) {
    final next = _starred.toggled(id);
    setState(() => _starred = next);
    _shelf.setStarred(next);
  }

  void _toggleStarredOnly() {
    setState(() => _starredOnly = !_starredOnly);
  }

  void _toggleCollapse(String tradition) {
    final next = _collapsed.toggled(tradition);
    setState(() => _collapsed = next);
    _shelf.setCollapsed(next);
  }

  /// Every tradition that currently has a (non-pinned) section on the shelf —
  /// the set "collapse all" acts on.
  Set<String> _traditionNames() {
    final sources = _sources;
    if (sources == null) return {};
    return {
      for (final s in sources)
        if (!_pinned.contains(s['id'] as int)) s['tradition'] as String,
    };
  }

  /// True when every collapsible section is already collapsed, so the header
  /// button offers "expand all" rather than "collapse all".
  bool get _allCollapsed {
    final traditions = _traditionNames();
    return traditions.isNotEmpty && traditions.every(_collapsed.contains);
  }

  void _toggleCollapseAll() {
    // Collapse everything, or — if it is all collapsed already — expand it.
    final next = _allCollapsed ? <String>{} : _traditionNames();
    setState(() => _collapsed = next);
    _shelf.setCollapsed(next);
  }

  @override
  void dispose() {
    _packs?.removeListener(_onPacksChanged);
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadShelf() async {
    final db = context.read<DatabaseService>();
    // Ordered by the taxonomy rather than by the alphabet: branches run in
    // historical order (the undivided church, then each split by its date),
    // and families run in their own order inside a branch. Sorting either by
    // name would put Adventist above Anglican and the Reformation above
    // Chalcedon, which is the shape of a list rather than of a church.
    //
    // `branches` arrived with the taxonomy, so this query cannot run against a
    // corpus unpacked before it — a LEFT JOIN to a table that does not exist
    // is an error, not a null, and no amount of COALESCE saves it. What makes
    // it safe is [DatabaseService.corpusVersion], bumped to 16 in the same
    // change: the app throws away an installed copy whose stamp differs and
    // unpacks the bundled one, so by the time this runs the table is there.
    // The COALESCEs below are for missing *rows*, which are possible — a
    // source whose tradition predates the taxonomy has a null branch_id.
    final rows = await db.database.rawQuery('''
      SELECT s.id, s.title, s.author, s.date_composed,
             COALESCE(t.name, 'Other') AS tradition,
             COALESCE(b.name, 'Other') AS branch,
             COUNT(cu.id) AS units
      FROM sources s
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN branches b ON t.branch_id = b.id
      JOIN content_units cu ON cu.source_id = s.id
      GROUP BY s.id
      ORDER BY COALESCE(b.sort_order, 99), b.name,
               COALESCE(t.sort_order, 99), t.name,
               s.author, s.title
    ''');
    if (!mounted) return;
    setState(() => _sources = rows);
    await _applyDefaultCollapse();
  }

  /// Start collapsed, until the reader says otherwise.
  ///
  /// Can only run once the shelf has loaded, because the section names come
  /// from the sources themselves — and it re-runs after a pack is installed so
  /// a tradition that has only just appeared starts collapsed too, rather than
  /// being the one section left hanging open.
  Future<void> _applyDefaultCollapse() async {
    if (await _shelf.hasArrangedSections()) return;
    final traditions = _traditionNames();
    if (traditions.isEmpty) return;
    final next = await _shelf.applyDefaultCollapse(traditions);
    if (mounted) setState(() => _collapsed = next);
  }

  /// The shelf, narrowed by the starred filter and by whatever is in the box.
  ///
  /// The text match covers title, author and tradition, because a reader
  /// hunting for Augustine may type any of the three.
  List<Map<String, dynamic>>? get _filtered {
    var all = _sources;
    if (all == null) return null;

    if (_starredOnly) {
      all = all
          .where((source) => _starred.contains(source['id'] as int))
          .toList();
    }

    final query = _query.text.trim().toLowerCase();
    if (query.isEmpty) return all;

    return all.where((source) {
      final haystack = [
        source['title'],
        source['author'],
        source['tradition'],
      ].whereType<String>().join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();
  }

  Future<void> _search(String text) async {
    if (text.trim().isEmpty) {
      setState(() => _results = null);
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
      _quote = null;
      _scripture = null;
    });
    // Guarded, because the alternative is a spinner that never stops. A throw
    // out of search() — an FTS5 syntax error was one, before the query builder
    // started quoting its terms — escaped as an unhandled async error and left
    // _searching true with nothing on screen but the indicator, for the life of
    // the app. A reader is owed a sentence and a usable tab.
    final db = context.read<DatabaseService>();
    try {
      // A reference goes to its verse: looked up in the King James Version,
      // unless the search is kept to works that leave it out.
      final reference = ScriptureReference.parse(text);
      var scripture =
          reference == null ? null : await db.scripturePassage(reference);
      final scope = _scope;
      if (scripture != null &&
          scope != null &&
          !scope.sourceIds.contains(scripture.sourceId)) {
        scripture = null;
      }
      if (!mounted) return;
      if (scripture != null && _query.text == text) _openScripture(scripture);

      var rows = await db.search(text, limit: 40, within: _scope);
      if (!mounted) return;
      // Off the main isolate: forty chapters compared word by word.
      final quote = await compute(_checkQuote, (
        query: text,
        contents: [for (final r in rows) r['content'] as String? ?? ''],
        years: [for (final r in rows) r['date_composed'] as String?],
        works: [for (final r in rows) r['source_id'] as int?],
        known: [
          for (final s in _sources ?? const <Map<String, dynamic>>[])
            if ((s['author'] as String?)?.trim().isNotEmpty ?? false)
              (s['author'] as String).trim(),
        ],
      ));
      if (!mounted || _query.text != text) return;
      // The passage the verdict is about leads, so the card and the first
      // result agree.
      final lead = quote?.offered == true ? quote!.verdict.index : null;
      var matches = quote?.matches;
      if (lead != null && lead > 0 && matches != null) {
        rows = [rows[lead], ...rows.sublist(0, lead), ...rows.sublist(lead + 1)];
        matches = [
          matches[lead],
          ...matches.sublist(0, lead),
          ...matches.sublist(lead + 1)
        ];
      }
      setState(() {
        _results = rows;
        _scripture = scripture;
        _quote = quote == null
            ? null
            : _QuoteResult(
                matches: matches!,
                verdict: quote.verdict,
                offered: quote.offered,
                lead: lead != null);
        _searching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = 'Something went wrong searching for that. '
            'Try different wording.';
      });
    }
  }

  /// The reader, at the chapter [passage] is in, its verses marked and
  /// scrolled to.
  void _openScripture(ScripturePassage passage) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderScreen(
          sourceId: passage.sourceId,
          title: passage.sourceTitle,
          initialUnitId: passage.unitId,
          initialVerses: passage.reference.versesInFirstChapter,
        ),
      ),
    );
  }

  /// Search within [scope] from now on, and again for what is in the field
  /// if its results are on screen.
  void _keepWithin(LibraryScope? scope) {
    setState(() => _scope = scope);
    if (_results != null && _query.text.trim().isNotEmpty) _search(_query.text);
  }

  /// A shelf row's long press: search or ask within that work or its author.
  Future<void> _offerScopes(Map<String, dynamic> source) async {
    final work = LibraryScope.work(source);
    final author = work.author == null
        ? null
        : LibraryScope.forAuthor(work.author!, _sources ?? const []);
    final onAsk = widget.onAskWithin;
    final choice = await showModalBottomSheet<(LibraryScope, bool)>(
      context: context,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) {
        Widget option(LibraryScope scope, {required bool ask}) => ListTile(
              leading: Icon(ask ? AppIcons.ask : AppIcons.search),
              title: Text(ask
                  ? 'Ask within ${scope.name}'
                  : 'Search within ${scope.name}'),
              onTap: () => Navigator.pop(context, (scope, ask)),
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              option(work, ask: false),
              if (onAsk != null) option(work, ask: true),
              if (author != null && author.workCount > 1) ...[
                option(author, ask: false),
                if (onAsk != null) option(author, ask: true),
              ],
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    final (scope, ask) = choice;
    if (ask) {
      onAsk?.call(scope);
    } else {
      _keepWithin(scope);
    }
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.text.trim().isNotEmpty || _scope != null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // Search lives in the floating bottom bubble now: typing filters the
      // shelf live, return runs a full-text search inside the passages. It
      // hovers over the shelf, which passes behind it.
      extendBody: true,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Only once a search is under way (or kept to a scope): over the
          // shelf on its own it would be one more thing to read past.
          if (searching) LibraryScopeBar(scope: _scope, onChanged: _keepWithin),
          FloatingComposer(
            controller: _query,
            hintText: _scope == null
                ? 'Search the library'
                : 'Search within ${_scope!.name}',
            leadingIcon: AppIcons.search,
            onChanged: (_) => setState(() => _results = null),
            onSubmit: () => _search(_query.text),
            onClear: () {
              _query.clear();
              _search('');
              setState(() {});
            },
          ),
        ],
      ),
      body: _searching
          ? const Center(child: CircularProgressIndicator())
          : _results != null
              ? _Results(
                  rows: _results!,
                  scripture: _scripture,
                  onOpenScripture: _openScripture,
                  quote: _quote,
                  problem: _searchError,
                  scope: _scope,
                  onClearScope: () => _keepWithin(null),
                )
              : _Shelf(
                  sources: _filtered,
                  onRefresh: _loadShelf,
                  filtered: _query.text.trim().isNotEmpty,
                  starredOnly: _starredOnly,
                  anyStarred: _starred.isNotEmpty,
                  pinned: _pinned,
                  starred: _starred,
                  collapsed: _collapsed,
                  allCollapsed: _allCollapsed,
                  onTogglePin: _togglePin,
                  onToggleStar: _toggleStar,
                  onToggleCollapse: _toggleCollapse,
                  onToggleCollapseAll: _toggleCollapseAll,
                  onToggleStarredOnly: _toggleStarredOnly,
                  onOfferScopes: _offerScopes,
                ),
    );
  }
}

/// A copy of this set with [value] removed if present and added if not.
///
/// A copy rather than a mutation because the shelf's state fields are compared
/// by identity when Flutter decides what to rebuild; mutating the existing set
/// in place would leave the field pointing at the same object and the change
/// could be missed.
extension _Toggle<T> on Set<T> {
  Set<T> toggled(T value) {
    final next = Set<T>.of(this);
    if (!next.remove(value)) next.add(value);
    return next;
  }
}

/// The installed works, grouped by tradition, with pinned works lifted to the
/// top and each tradition section collapsible.
class _Shelf extends StatelessWidget {
  final List<Map<String, dynamic>>? sources;
  final Future<void> Function() onRefresh;

  /// Narrowed by the search box.
  final bool filtered;

  /// Narrowed to starred works.
  final bool starredOnly;

  /// Whether anything is starred *at all*, which is what separates "the filter
  /// found nothing" from "there is nothing to filter for yet".
  final bool anyStarred;

  final Set<int> pinned;
  final Set<int> starred;
  final Set<String> collapsed;
  final bool allCollapsed;
  final ValueChanged<int> onTogglePin;
  final ValueChanged<int> onToggleStar;
  final ValueChanged<String> onToggleCollapse;
  final VoidCallback onToggleCollapseAll;
  final VoidCallback onToggleStarredOnly;

  /// A row's long press: search or ask within it.
  final ValueChanged<Map<String, dynamic>>? onOfferScopes;

  const _Shelf({
    required this.sources,
    required this.onRefresh,
    required this.pinned,
    required this.starred,
    required this.collapsed,
    required this.allCollapsed,
    required this.onTogglePin,
    required this.onToggleStar,
    required this.onToggleCollapse,
    required this.onToggleCollapseAll,
    required this.onToggleStarredOnly,
    this.onOfferScopes,
    this.filtered = false,
    this.starredOnly = false,
    this.anyStarred = false,
  });

  /// Whether a branch needs a heading of its own, or would only repeat the one
  /// family inside it.
  static bool _showsBranchHeader(
          MapEntry<String, Map<String, List<Map<String, dynamic>>>> branch) =>
      !(branch.value.length == 1 && branch.value.keys.first == branch.key);

  /// Whether the shelf is showing a subset of what is installed.
  ///
  /// Sections stay open while it is: a collapsed section under a filter shows
  /// its own header and hides the very rows the reader narrowed the shelf to
  /// find, which reads as "no results" when there are results. The reader's own
  /// collapsed arrangement is untouched and comes back when the filter lifts.
  bool get _narrowed => filtered || starredOnly;

  @override
  Widget build(BuildContext context) {
    if (sources == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final scheme = Theme.of(context).colorScheme;

    // Whether there is at least one collapsible tradition section to act on.
    // Under a filter every section is forced open, so the control would have
    // nothing to say.
    final hasSections =
        !_narrowed && sources!.any((s) => !pinned.contains(s['id'] as int));

    final header = LargeTitle(
      'Library',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasSections)
            IconButton(
              tooltip: allCollapsed ? 'Expand all' : 'Collapse all',
              icon: Icon(allCollapsed ? Icons.unfold_more : Icons.unfold_less),
              onPressed: onToggleCollapseAll,
            ),
          // Filled and tinted while on: the shelf is hiding most of the library
          // and the reason has to be visible, or the missing works read as a
          // bug rather than a filter.
          IconButton(
            tooltip: starredOnly ? 'Show all works' : 'Show starred only',
            icon: Icon(starredOnly ? AppIcons.starFill : AppIcons.star),
            color: starredOnly ? scheme.primary : null,
            isSelected: starredOnly,
            onPressed: onToggleStarredOnly,
          ),
        ],
      ),
    );

    if (sources!.isEmpty) {
      // Which nothing this is matters: a filter hiding everything needs a way
      // out, and a reader who has never starred anything needs to be told what
      // starring is rather than shown an empty result.
      final String message;
      if (starredOnly && !anyStarred) {
        message = 'No works are starred yet. Swipe a work to the left to star '
            'it, and it will be listed here.';
      } else if (starredOnly && filtered) {
        message = 'No starred work matches.';
      } else if (starredOnly) {
        message = 'No starred works are on your shelf.';
      } else if (filtered) {
        message = 'Nothing on your shelf matches. Press return to search '
            'inside the texts instead.';
      } else {
        message = 'Nothing installed yet.';
      }

      return ListView(
        padding: EdgeInsets.only(bottom: floatingBottomInset(context)),
        children: [
          header,
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 48, 32, 12),
            child: Center(
              child: QuietEmptyState(
                title: starredOnly ? 'Nothing starred here' : 'An empty shelf',
                message: message,
                action: starredOnly
                    ? TextButton(
                        onPressed: onToggleStarredOnly,
                        child: const Text('Show all works'),
                      )
                    : null,
              ),
            ),
          ),
        ],
      );
    }

    // Pinned works are lifted into their own section at the top and dropped
    // from their tradition group, so they are never listed twice.
    final pinnedSources =
        sources!.where((s) => pinned.contains(s['id'] as int)).toList();

    // Branch → tradition → works. Both levels are plain maps, which in Dart
    // preserve insertion order, so the taxonomy's ordering comes straight from
    // the query's ORDER BY and is not re-derived here.
    //
    // Scripture used to be lifted out of the alphabet by name at this point,
    // because leaving it to fall between Reformed and Universal buried the one
    // section nobody should have to look for. The special case is gone: it is
    // the first family of the first branch, so it already sits directly under
    // Pinned, and hoisting it a second time would move it out of the branch
    // that explains why it is there.
    final byBranch = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final source in sources!) {
      if (pinned.contains(source['id'] as int)) continue;
      byBranch
          .putIfAbsent(source['branch'] as String, () => {})
          .putIfAbsent(source['tradition'] as String, () => [])
          .add(source);
    }

    // Slivers rather than a ListView of boxes: a section's rows have to stay
    // lazily built, or expanding an 82-work tradition would lay out 82 tiles in
    // a single frame — off-screen ones included — and visibly stutter.
    //
    // On a wide window the shelf keeps to the Quiet measure, padded in from
    // both sides rather than boxed, so the whole window still scrolls it.
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) => CustomScrollView(
          // Dragging the shelf puts the search keyboard away.
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(
                  horizontal: quietExtraInset(constraints.maxWidth)),
              sliver: SliverMainAxisGroup(slivers: [
                SliverToBoxAdapter(child: header),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
                // Always shown, even empty. Pinning is the shelf's main arrangement
                // gesture and it is invisible: without a labelled place for pinned
                // works to land, nothing on screen suggests the gesture exists.
                SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: 'Pinned',
                    count: pinnedSources.isEmpty ? null : pinnedSources.length,
                  ),
                ),
                if (pinnedSources.isEmpty)
                  const SliverToBoxAdapter(child: _EmptyPinnedSlot())
                else
                  _card(context, pinnedSources),
                // The gap that separates one tradition from the next is deliberately
                // larger than the gap between a section's own label and its card, so
                // "these belong together" and "this is a new group" read differently
                // at a glance rather than as one undifferentiated run of rows.
                for (final branch in byBranch.entries) ...[
                  const SliverToBoxAdapter(child: SizedBox(height: 28)),
                  // Suppressed where it would only repeat itself. Some branches hold
                  // a single family of the same name — Eastern Orthodox inside
                  // Eastern Orthodox — and stacking the two headings says nothing
                  // twice. The family's heading is the one kept, because it is the
                  // one carrying the count and the disclosure control.
                  if (_showsBranchHeader(branch))
                    SliverToBoxAdapter(child: _BranchHeader(title: branch.key)),
                  // The branch heading takes over the 28 px gap that used to sit
                  // before every family, so the first family under it is pulled
                  // close. Adding a second full gap cost about fifty vertical pixels
                  // per branch, which on a 320 px phone at the largest font size was
                  // enough to push the first family below the floating search bar.
                  for (final (index, tradition)
                      in branch.value.entries.indexed) ...[
                    SliverToBoxAdapter(
                      child: SizedBox(
                          height: _showsBranchHeader(branch) && index == 0
                              ? 10
                              : 20),
                    ),
                    SliverToBoxAdapter(
                      child: _SectionHeader(
                        title: tradition.key,
                        count: tradition.value.length,
                        collapsed:
                            !_narrowed && collapsed.contains(tradition.key),
                        // No disclosure control under a filter: the section cannot be
                        // closed while narrowed, so offering the chevron would be
                        // offering a control that does nothing.
                        onToggle: _narrowed
                            ? null
                            : () => onToggleCollapse(tradition.key),
                      ),
                    ),
                    if (_narrowed || !collapsed.contains(tradition.key))
                      _card(context, tradition.value),
                  ],
                ],
                // With Scripture alone the shelf is one book, and the reason is not
                // obvious from an otherwise working screen.
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 24, 24,
                        24 + floatingBottomInset(context, extra: 8)),
                    child: Center(
                      child: TextButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const BrowseScreen()),
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('Add more to your library'),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  /// One section's rows, each drawn as its own card.
  ///
  /// A card per work rather than one card per section with rules between the
  /// rows: grouping every work into a single slab made the individual works
  /// run together again, which is the thing this layout exists to stop. What
  /// marks a *section* is the label above it and the wider gap before it — the
  /// cards themselves only ever mark one work each.
  Widget _card(BuildContext context, List<Map<String, dynamic>> rows) {
    final scheme = Theme.of(context).colorScheme;
    final hairline =
        Theme.of(context).dividerTheme.color ?? scheme.outlineVariant;

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverList.separated(
        itemCount: rows.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        // A [Material] rather than a decorated box, because the tile inside
        // paints its ink on the nearest Material ancestor: a plain background
        // painted over that ancestor would sit on top of the splash and swallow
        // it, and the row would stop responding visibly to taps.
        itemBuilder: (context, i) => Material(
          // Outlined and barely tinted rather than solidly filled: the outline
          // is enough to bound the row, and a heavier fill would compete with
          // the chrome floating over it.
          // The page's cell colour with a hairline, as Home's cards are.
          color: scheme.surface,
          shape: squircle(
            _kShelfCardRadius,
            side: BorderSide(color: hairline, width: 0.5),
          ),
          // Clipped to its own shape so a tap ripple or the coloured
          // swipe-action background stays inside the corners.
          clipBehavior: Clip.antiAlias,
          child: _tile(context, rows[i]),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> source) {
    final id = source['id'] as int;
    return _SourceTile(
      source: source,
      isPinned: pinned.contains(id),
      isStarred: starred.contains(id),
      onTogglePin: () => onTogglePin(id),
      onToggleStar: () => onToggleStar(id),
      onLongPress: onOfferScopes == null ? null : () => onOfferScopes!(source),
    );
  }
}

/// A grouped-shelf section header. Plain for "Pinned"; a tappable disclosure
/// row (with a rotating chevron and a count) for the collapsible tradition
/// sections.
/// The name of a branch of Christianity, introducing the families inside it.
///
/// Deliberately not collapsible, and the reason is not visual. The collapsed
/// set is persisted as a list of *names*, and a branch can share its name with
/// the family inside it — collapsing "Eastern Orthodox" would have to mean one
/// or the other and would silently mean both. Families stay the unit the
/// reader opens and closes; a branch is a label over them.
class _BranchHeader extends StatelessWidget {
  final String title;

  const _BranchHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Spaced capitals in the secondary ink, as every section label in
          // the Quiet design is: the branch outranks the family below it by
          // standing over a rule, not by colour or size.
          QuietLabel(title, padding: const EdgeInsets.only(bottom: 8)),
          Divider(height: 1, thickness: 0.5, color: theme.dividerColor),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int? count;
  final bool collapsed;
  final VoidCallback? onToggle;

  const _SectionHeader({
    required this.title,
    this.count,
    this.collapsed = false,
    this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final row = Padding(
      // The gap above a label is whitespace the caller controls (see the
      // [SizedBox]s around this widget in [_Shelf]), so it can differ between
      // "new category" and "title to first category". This padding only
      // holds the label close to the card it introduces.
      padding: onToggle == null
          ? const EdgeInsets.fromLTRB(16, 0, 16, 8)
          : const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            // A family is a shelf, so it is named in the display serif; Pinned
            // is an arrangement rather than a shelf, so it is a plain label.
            child: onToggle == null
                ? Text(
                    title.toUpperCase(),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      letterSpacing: 1.6,
                    ),
                  )
                : Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontFamily: kDisplayFontFamily,
                      fontWeight: FontWeight.w400,
                      fontSize: 24,
                      height: 1.1,
                    ),
                  ),
          ),
          if (count != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                '$count',
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          if (onToggle != null)
            // Points down when the section is open, right when it is collapsed —
            // the standard iOS disclosure behaviour.
            AnimatedRotation(
              turns: collapsed ? 0 : 0.25,
              duration: const Duration(milliseconds: 150),
              child: Icon(AppIcons.chevronRight,
                  size: 18, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );

    if (onToggle == null) return row;
    // The hover and press wash keeps to the heading's own rounded shape,
    // inside the column, rather than a hard band across the shelf.
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.circular(10),
        child: row,
      ),
    );
  }
}

/// The Pinned section with nothing in it: an empty card in the same shape the
/// filled sections take, holding the instruction for the gesture that fills it.
///
/// Drawn rather than left as bare text so the section keeps the outline every
/// other section has — an empty slot that visibly *is* a container reads as
/// somewhere works can be put, where a floating line of grey text reads as a
/// stray caption. The border is dashed to say the same thing again: this is a
/// place, and it is waiting.
class _EmptyPinnedSlot extends StatelessWidget {
  const _EmptyPinnedSlot();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline =
        Theme.of(context).dividerTheme.color ?? scheme.outlineVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: CustomPaint(
        painter: _DashedOutlinePainter(
          radius: _kShelfCardRadius,
          color: hairline,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(AppIcons.pin, size: 15, color: scheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Swipe a work right to keep it here',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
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

/// A dashed rounded outline, in the same continuous-corner shape the filled
/// section cards use, so the empty slot lines up with them exactly.
class _DashedOutlinePainter extends CustomPainter {
  final double radius;
  final Color color;

  const _DashedOutlinePainter({required this.radius, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRSuperellipse(
        RSuperellipse.fromRectXY(Offset.zero & size, radius, radius),
      );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;

    const dash = 5.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(
              distance, (distance + dash).clamp(0, metric.length)),
          paint,
        );
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutlinePainter old) =>
      old.radius != radius || old.color != color;
}

/// A source on the shelf. Swipe right to pin it to the top, swipe left to star
/// it; a filled star glyph marks the starred ones. (Starring a whole source is
/// deliberately separate from the passage-level bookmarks reached from the
/// header.) The row springs back after either swipe rather than being dismissed
/// — the gestures toggle state, they do not remove anything.
/// The corner of a work's card on the shelf: Home's cards' corner, so the two
/// screens' cells match.
const double _kShelfCardRadius = 16;

class _SourceTile extends StatelessWidget {
  final Map<String, dynamic> source;
  final bool isPinned;
  final bool isStarred;
  final VoidCallback onTogglePin;
  final VoidCallback onToggleStar;
  final VoidCallback? onLongPress;

  const _SourceTile({
    required this.source,
    required this.isPinned,
    required this.isStarred,
    required this.onTogglePin,
    required this.onToggleStar,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final id = source['id'] as int;
    final title = source['title'] as String? ?? 'Untitled';

    final tile = ListTile(
      title: Text(title, style: quietWorkTitle(context)),
      subtitle: Text([
        if ((source['author'] as String?)?.isNotEmpty ?? false)
          source['author'] as String,
        if ((source['date_composed'] as String?)?.isNotEmpty ?? false)
          source['date_composed'] as String,
        '${source['units']} sections',
      ].join(' · ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isStarred)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(AppIcons.starFill, size: 16, color: scheme.primary),
            ),
          Icon(AppIcons.chevronRight, size: 18, color: scheme.onSurfaceVariant),
        ],
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SourceReaderScreen(sourceId: id, title: title),
        ),
      ),
      onLongPress: onLongPress,
    );

    // Right-click offers the same as a long press, for a mouse.
    final pressable = onLongPress == null
        ? tile
        : GestureDetector(onSecondaryTap: onLongPress, child: tile);

    return Dismissible(
      key: ValueKey('shelf-source-$id'),
      background: _swipeAction(
        leading: true,
        color: scheme.primary,
        onColor: scheme.onPrimary,
        icon: AppIcons.pin,
        label: isPinned ? 'Unpin' : 'Pin to top',
      ),
      secondaryBackground: _swipeAction(
        leading: false,
        color: scheme.tertiary,
        onColor: scheme.onTertiary,
        icon: isStarred ? AppIcons.starFill : AppIcons.star,
        label: isStarred ? 'Unstar' : 'Star',
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          onTogglePin();
        } else {
          onToggleStar();
        }
        // Never actually dismiss: the swipe is an action, and the row stays.
        return false;
      },
      child: pressable,
    );
  }

  Widget _swipeAction({
    required bool leading,
    required Color color,
    required Color onColor,
    required IconData icon,
    required String label,
  }) {
    return Container(
      color: color,
      alignment: leading ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: onColor, size: 22),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(color: onColor, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// What [_checkQuote] works out for a search: how closely each row holds the
/// query, and the verdict on it as a quotation.
class _QuoteResult {
  /// One per row, in the rows' order.
  final List<QuoteMatch> matches;
  final QuoteVerdict verdict;

  /// Whether to show [verdict] ([QuoteCheck.offersVerdict]).
  final bool offered;

  /// Whether the first row is the verdict's passage.
  final bool lead;

  const _QuoteResult({
    required this.matches,
    required this.verdict,
    required this.offered,
    this.lead = false,
  });
}

/// [QuoteCheck] over a search's rows, or null when the query is one word
/// (nothing to compare as a line). Top level, for [compute].
_QuoteResult? _checkQuote(
    ({
      String query,
      List<String> contents,
      List<String?> years,
      List<int?> works,
      List<String> known,
    }) input) {
  final quotes = QuoteCheck.quotations(input.query);
  if (quotes.isEmpty) return null;
  final matches = [
    for (final c in input.contents) QuoteCheck.matchAny(quotes, c),
  ];
  final verdict = QuoteCheck.judge(input.query, input.contents,
      matches: matches,
      years: input.years,
      works: input.works,
      known: input.known);
  return _QuoteResult(
    matches: matches,
    verdict: verdict,
    offered: QuoteCheck.offersVerdict(input.query, verdict.kind),
  );
}

class _Results extends StatelessWidget {
  final List<Map<String, dynamic>> rows;

  /// The passage the query names as a Bible reference, shown first.
  final ScripturePassage? scripture;
  final ValueChanged<ScripturePassage>? onOpenScripture;

  /// How closely each row holds the query, and the verdict on it as a
  /// quotation, when it has two words or more.
  final _QuoteResult? quote;

  /// Why there are no rows, when the reason is that the search failed rather
  /// than that the library holds nothing. Offering to browse collections is the
  /// wrong thing to say about a query that never ran.
  final String? problem;

  /// What the search was kept inside, so finding nothing says where it looked.
  final LibraryScope? scope;

  /// Takes the scope off, so the same words search the whole library.
  final VoidCallback? onClearScope;

  const _Results({
    required this.rows,
    this.scripture,
    this.onOpenScripture,
    this.quote,
    this.problem,
    this.scope,
    this.onClearScope,
  });

  @override
  Widget build(BuildContext context) {
    final verdict = quote != null && quote!.offered ? quote!.verdict : null;
    final scripture = this.scripture;
    if (rows.isEmpty && scripture == null) {
      final message = problem;
      // A quotation asked about and found nowhere: say so as the answer it
      // is, not as an empty search.
      final asked = message == null && verdict != null;
      return Center(
        child: Padding(
          // Centred in the space the search capsule leaves, not behind it.
          padding:
              EdgeInsets.fromLTRB(32, 32, 32, floatingBottomInset(context)),
          child: QuietEmptyState(
            title: asked
                ? verdict.headline(within: scope?.name)
                : message == null
                    ? 'Nothing found'
                    : 'Search went wrong',
            message: asked
                ? verdict.explanation(within: scope?.name)
                : message ??
                    (scope == null
                        ? 'Nothing in what you have installed matches.'
                        : 'Nothing in ${scope!.name} matches.'),
            action: message == null && scope != null
                ? TextButton(
                    onPressed: onClearScope,
                    child: const Text('Search the whole library'),
                  )
                : message == null
                    ? TextButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const BrowseScreen()),
                        ),
                        child: const Text('Browse collections'),
                      )
                    : null,
          ),
        ),
      );
    }

    final extra = quietExtraInset(MediaQuery.sizeOf(context).width);
    return ListView.separated(
      padding: EdgeInsets.only(
        top: floatingTopInset(context),
        bottom: floatingBottomInset(context, extra: 8),
        left: extra,
        right: extra,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.length +
          (verdict == null ? 0 : 1) +
          (scripture == null ? 0 : 1),
      separatorBuilder: (_, index) =>
          index < (verdict == null ? 0 : 1) + (scripture == null ? 0 : 1)
              ? const SizedBox(height: 12)
              : const Divider(height: 1),
      itemBuilder: (context, at) {
        if (scripture != null && at == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _ScriptureCard(
              passage: scripture,
              onOpen: () => onOpenScripture?.call(scripture),
            ),
          );
        }
        final item = scripture == null ? at : at - 1;
        if (verdict != null && item == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _QuoteVerdictCard(
              verdict: verdict,
              row: quote!.lead ? rows.first : null,
              scope: scope,
            ),
          );
        }
        final index = verdict == null ? item : item - 1;
        final row = rows[index];
        final body = (row['content'] as String? ?? '').replaceAll('\n', ' ');
        final match = quote?.matches[index];
        return ListTile(
          title: Text(row['title'] as String? ?? 'Untitled',
              style: quietWorkTitle(context)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '${row['source_title'] ?? ''}'
                      '${row['tradition'] != null ? ' · ${row['tradition']}' : ''}',
                      style: Theme.of(context).textTheme.labelSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (match != null && match.kind != QuoteMatchKind.none) ...[
                    const SizedBox(width: 8),
                    _MatchLabel(match.kind),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                match != null && match.kind != QuoteMatchKind.none
                    ? _snippetAt(body, match.start)
                    : body.length > 160
                        ? '${body.substring(0, 160)}…'
                        : body,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          isThreeLine: true,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ContentDetailScreen(contentId: row['id'] as int),
            ),
          ),
        );
      },
    );
  }
}

/// About 160 characters of [body] from a little before [start], cut at
/// word boundaries, so a result shows the words it matched rather than its
/// opening.
String _snippetAt(String body, int start) {
  var from = start <= 40 ? 0 : start - 40;
  if (from > 0) {
    final space = body.indexOf(' ', from);
    from = space < 0 || space >= start ? start : space + 1;
  }
  var to = from + 160;
  if (to >= body.length) {
    to = body.length;
  } else {
    final space = body.lastIndexOf(' ', to);
    if (space > start) to = space;
  }
  return '${from > 0 ? '…' : ''}${body.substring(from, to).trim()}'
      '${to < body.length ? '…' : ''}';
}

/// The verse a search for a Bible reference names, above the results: the
/// reference, its words, and where they are from. Opens the chapter at it.
class _ScriptureCard extends StatelessWidget {
  final ScripturePassage passage;
  final VoidCallback onOpen;

  const _ScriptureCard({required this.passage, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return QuietCell(
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const QuietLabel('Go to the passage',
                  padding: EdgeInsets.only(bottom: 6)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      passage.reference.display,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontFamily: kDisplayFontFamily,
                        fontWeight: FontWeight.w400,
                        fontSize: 24,
                        height: 1.1,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: scheme.primary),
                ],
              ),
              const SizedBox(height: 12),
              QuietQuoted(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      passage.quote(maxLength: 280),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: kReadingFontFamily,
                        color: scheme.onSurface,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      passage.sourceTitle,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Exact" or "Close" beside a result: how much weight it can bear as the
/// source of what was typed. Nothing for a passage that only shares words.
class _MatchLabel extends StatelessWidget {
  final QuoteMatchKind kind;

  const _MatchLabel(this.kind);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exact = kind == QuoteMatchKind.exact;
    final colour =
        exact ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      label: exact ? 'Exact match' : 'Close match',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: colour.withValues(alpha: 0.5), width: 0.5),
        ),
        child: Text(
          exact ? 'Exact' : 'Close',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colour,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The answer to "is this quote real?", above the results: how closely the
/// library holds the line, the words as the source has them, and where.
class _QuoteVerdictCard extends StatelessWidget {
  final QuoteVerdict verdict;

  /// The passage that holds it, when one does (the first result).
  final Map<String, dynamic>? row;
  final LibraryScope? scope;

  const _QuoteVerdictCard({required this.verdict, this.row, this.scope});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final row = this.row;
    final content = row?['content'] as String? ?? '';
    final found = row != null && verdict.kind != QuoteMatchKind.none;
    var words = found
        ? content
            .substring(verdict.match.start, verdict.match.end)
            .replaceAll(RegExp(r'\s+'), ' ')
        : verdict.quote;
    if (words.length > 280) words = '${words.substring(0, 280).trimRight()}…';
    final author = (row?['source_author'] as String?)?.trim();
    final source = [
      if (author != null && author.isNotEmpty) author,
      if ((row?['source_title'] as String?)?.isNotEmpty ?? false)
        row!['source_title'] as String,
      if ((row?['title'] as String?)?.isNotEmpty ?? false)
        row!['title'] as String,
    ].join(' · ');
    final note = found ? verdict.attributionNote(author) : null;
    final also = found ? verdict.alsoNote : null;

    final card = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QuietLabel('Is this quote real?',
              padding: EdgeInsets.only(bottom: 6)),
          Text(
            verdict.headline(within: scope?.name),
            style: theme.textTheme.titleLarge?.copyWith(
              fontFamily: kDisplayFontFamily,
              fontWeight: FontWeight.w400,
              fontSize: 24,
              height: 1.1,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            verdict.explanation(within: scope?.name),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          if (found) ...[
            const SizedBox(height: 14),
            QuietQuoted(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: kReadingFontFamily,
                      color: scheme.onSurface,
                      height: 1.45,
                    ),
                  ),
                  if (source.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      source,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: 10),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (also != null) ...[
            const SizedBox(height: 4),
            Text(
              also,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    return QuietCell(
      child: found
          ? InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ContentDetailScreen(contentId: row['id'] as int),
                ),
              ),
              child: card,
            )
          : card,
    );
  }
}
