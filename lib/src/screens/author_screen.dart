import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/database_service.dart';
import '../services/packs/pack_manifest.dart';
import '../services/packs/pack_provider.dart';
import '../services/search/library_author.dart';
import '../services/search/search_requests.dart';
import '../theme/floating_controls.dart';
import '../theme/floating_insets.dart';
import '../theme/quiet_widgets.dart';
import 'browse_screen.dart';
import 'source_reader_screen.dart';

/// Opens [author]'s page ([LibraryAuthor.pageName] says who has one).
void openAuthor(BuildContext context, String author) => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => AuthorScreen(author: author)),
    );

/// One writer's page: every work of theirs in the library, those on the shelf
/// to read and those that aren't with the collection that would bring them,
/// and a search kept to what they wrote.
///
/// The Apple app's `AuthorView`.
class AuthorScreen extends StatefulWidget {
  final String author;

  const AuthorScreen({super.key, required this.author});

  @override
  State<AuthorScreen> createState() => _AuthorScreenState();
}

class _AuthorScreenState extends State<AuthorScreen> {
  final _query = TextEditingController();

  /// Null until the shelf has been read.
  List<Map<String, dynamic>>? _shelf;

  /// Every work on the device, read with [_shelf].
  Set<int> _onDevice = const {};
  String? _problem;

  late final PackProvider _packs;
  Map<String, String?> _knownChecksums = {};

  @override
  void initState() {
    super.initState();
    _packs = context.read<PackProvider>();
    _knownChecksums = Map.of(_packs.installedChecksums);
    _packs.addListener(_onPacksChanged);
    _load();
  }

  @override
  void dispose() {
    _packs.removeListener(_onPacksChanged);
    _query.dispose();
    super.dispose();
  }

  /// Their works again when a pack is added, updated or removed, as the shelf
  /// does, and not on a download's every step.
  void _onPacksChanged() {
    if (mapEquals(_packs.installedChecksums, _knownChecksums)) return;
    _knownChecksums = Map.of(_packs.installedChecksums);
    _load();
  }

  Future<void> _load() async {
    try {
      final db = context.read<DatabaseService>();
      final shelf = await db.worksBy(widget.author);
      final onDevice = await db.sourceIds();
      if (!mounted) return;
      setState(() {
        _shelf = shelf;
        _onDevice = onDevice;
        _problem = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _problem = 'The library could not be read just now.');
    }
  }

  void _search(LibraryAuthor author) {
    final scope = author.scope;
    final text = _query.text.trim();
    if (scope == null || text.isEmpty) return;
    SearchRequests.asked.value = (scope: scope, text: text);
  }

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final shelf = _shelf;
    final author = shelf == null
        ? null
        : LibraryAuthor.of(
            widget.author,
            shelf: shelf,
            catalogue: packs.catalogue,
            onDevice: _onDevice,
          );
    final searchable = author?.scope != null;

    return Scaffold(
      extendBody: true,
      bottomNavigationBar: searchable
          ? FloatingComposer(
              controller: _query,
              hintText: 'Search within ${author!.name}',
              leadingIcon: AppIcons.search,
              // Not to filter by: it makes the return key say Search.
              onChanged: (_) {},
              onSubmit: () => _search(author),
              onClear: _query.clear,
            )
          : null,
      body: Stack(
        children: [
          Positioned.fill(
            // Inside the body, so the composer's measured height is in scope.
            // See [floatingBottomInset].
            child: Builder(
              builder: (context) => ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.only(
                  left: quietExtraInset(MediaQuery.sizeOf(context).width),
                  right: quietExtraInset(MediaQuery.sizeOf(context).width),
                  bottom: searchable
                      ? floatingBottomInset(context, extra: 8)
                      : MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  LargeTitle(author?.name ?? widget.author),
                  if (_problem case final problem?)
                    _Note(problem, isError: true)
                  else if (shelf == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (author == null)
                    // Their pack removed from under the page, and nothing of
                    // theirs in the catalogue.
                    const _Note('Nothing by this author is in the library.')
                  else
                    ..._works(author),
                ],
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: ChromeMetrics.edgeInset,
            child: FloatingBubble(
              icon: AppIcons.back,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _works(LibraryAuthor author) {
    final facts = [
      if (author.dates case final dates?) dates,
      ...author.traditions,
    ].join(' · ');
    return [
      if (facts.isNotEmpty) _Note(facts),
      _Note([
        author.workCount == 1 ? '1 work' : '${author.workCount} works',
        if (author.shelf.isNotEmpty && author.elsewhere.isNotEmpty)
          '${author.shelf.length} on your shelf',
      ].join(' · ')),
      if (author.description case final description?) _Description(description),
      const SizedBox(height: 12),
      if (author.shelf.isNotEmpty) ...[
        const QuietLabel('On your shelf', padding: _labelPadding),
        _Cell([for (final source in author.shelf) _ShelfWork(source)]),
      ],
      if (author.elsewhere.isNotEmpty) ...[
        const QuietLabel('Not downloaded', padding: _labelPadding),
        for (final group in author.elsewhere)
          _Cell([
            // Over the works rather than under them, which can be dozens.
            if (group.packId case final id?) _BringThem(id),
            for (final title in group.titles) _MissingWork(title),
          ]),
      ],
    ];
  }

  static const _labelPadding = EdgeInsets.fromLTRB(20, 12, 20, 8);
}

/// A line under the author's name.
class _Note extends StatelessWidget {
  final String text;
  final bool isError;

  const _Note(this.text, {this.isError = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: isError ? scheme.error : scheme.onSurfaceVariant),
      ),
    );
  }
}

/// Council's brief note on who the author was. Labelled, because everything
/// else in the library is someone's own words and this isn't.
class _Description extends StatelessWidget {
  final String text;

  const _Description(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              'A note by Council',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rows in one cell, a hairline between them, as a pack's page lists works.
class _Cell extends StatelessWidget {
  final List<Widget> rows;

  const _Cell(this.rows);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: QuietCell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, row) in rows.indexed) ...[
                if (index > 0)
                  Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 16,
                      color: Theme.of(context).dividerColor),
                row,
              ],
            ],
          ),
        ),
      );
}

/// A work on the device: opens it in the reader, as its row in the Library
/// does.
class _ShelfWork extends StatelessWidget {
  final Map<String, dynamic> source;

  const _ShelfWork(this.source);

  @override
  Widget build(BuildContext context) {
    final title = source['title'] as String? ?? 'Untitled';
    final units = source['units'] as int;
    return ListTile(
      title: Text(title, style: quietWorkTitle(context)),
      subtitle: Text([
        if ((source['date_composed'] as String?)?.isNotEmpty ?? false)
          source['date_composed'] as String,
        units == 1 ? '1 section' : '$units sections',
      ].join(' · ')),
      trailing: Icon(AppIcons.chevronRight,
          size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              SourceReaderScreen(sourceId: source['id'] as int, title: title),
        ),
      ),
    );
  }
}

/// A work that isn't on the device: its name in the quieter ink, with nothing
/// to tap, since the row at the top of its group says how to have it.
class _MissingWork extends StatelessWidget {
  final String title;

  const _MissingWork(this.title);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Text(
          title,
          style: quietWorkTitle(context)?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}

/// The collection that brings the works below it: its name and what it costs,
/// which open its page, and its Download button.
///
/// Until the list of collections has loaded (offline since launch) there is
/// nothing to download from, so it leads to Collections, which says so and
/// tries again.
class _BringThem extends StatelessWidget {
  final String packId;

  const _BringThem(this.packId);

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final theme = Theme.of(context);
    final collection = packs.manifest?.collections
        .where((c) => c.id == packId)
        .firstOrNull;
    final bytes = collection == null ? 0 : packs.bytesToInstall(collection);
    final error = packs.errorFor(packId);

    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => collection == null
              ? const BrowseScreen()
              : PackDetailScreen(pack: collection),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        [
                          'In ${packs.nameOf(packId)}',
                          if (bytes > 0) formatBytes(bytes),
                        ].join(' · '),
                        style: theme.textTheme.labelLarge
                            ?.copyWith(color: theme.colorScheme.primary),
                      ),
                    ),
                    Icon(AppIcons.chevronRight,
                        size: 16, color: theme.colorScheme.primary),
                  ],
                ),
                if (collection != null) PackActions(pack: collection),
              ],
            ),
            if (error != null)
              Text(error,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.error)),
          ],
        ),
      ),
    );
  }
}
