import 'package:flutter/material.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import 'package:provider/provider.dart';

import '../services/packs/pack_catalogue.dart';
import '../services/packs/pack_manifest.dart';
import '../services/packs/pack_provider.dart';
import '../services/search/library_author.dart';
import 'author_screen.dart';

/// Add and remove bodies of source material.
///
/// The app ships the King James Bible and nothing else. Scripture is what every
/// tradition here is arguing about, so an app without it starts every
/// conversation missing the text under discussion — and it is the one body of
/// material that makes the app useful before anything has been downloaded.
/// Everything else is chosen.
class BrowseScreen extends StatefulWidget {
  /// True when hosted inside the main tab shell, which already paints the
  /// background and floats the menu and settings bubbles over the content.
  ///
  /// False when the screen is pushed as its own route — from Settings' "Manage
  /// content" or from the Read tab. A pushed route has none of that chrome, so
  /// it must paint its own themed background (a transparent scaffold otherwise
  /// shows through to black) and offer a back button of its own.
  final bool embedded;

  const BrowseScreen({super.key, this.embedded = false});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => context.read<PackProvider>().refresh(),
    );
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// The collections matching the search box: by name and description, and
  /// by the titles and authors of the works inside them.
  ///
  /// A reader looking for the Westminster Confession, or for Wesley, should
  /// find the packs that hold them without knowing they are called "Reformed
  /// & Presbyterian" or "Methodist & Wesleyan". The works come from the
  /// bundled catalogue, so this works offline and for packs not yet
  /// downloaded.
  List<Collection> _matching(List<Collection> all, PackCatalogue catalogue) {
    final query = PackCatalogue.foldForSearch(_query.text.trim());
    if (query.isEmpty) return all;
    return all.where((c) {
      return PackCatalogue.foldForSearch(c.name).contains(query) ||
          PackCatalogue.foldForSearch(c.description).contains(query) ||
          catalogue.worksMatching(c.id, _query.text).isNotEmpty;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final manifest = packs.manifest;
    final searching = _query.text.trim().isNotEmpty;

    // Without a catalogue (offline since launch) there is nothing to add, but
    // what the reader has is still theirs to look at and remove.
    final visible = _matching(
        manifest?.collections ?? packs.installedCollections, packs.catalogue);
    final top = MediaQuery.of(context).padding.top;

    final content = Builder(
      // Inside the body, so the composer's measured height is in scope. See
      // [floatingBottomInset].
      builder: (context) => RefreshIndicator(
              onRefresh: packs.refresh,
              child: ListView(
                padding: EdgeInsets.only(
                  // Held to the Quiet measure on a wide window.
                  left: quietExtraInset(MediaQuery.sizeOf(context).width),
                  right: quietExtraInset(MediaQuery.sizeOf(context).width),
                  
                  bottom: floatingBottomInset(context, extra: 8),
                ),
                children: [
                  const LargeTitle('Collections'),
                  if (packs.error != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        packs.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  if (packs.loading && manifest == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  // The bundled-Bible notice is about the whole library, not a
                  // search result, so it steps aside while searching.
                  if (!searching && packs.collectionsToUpdate.isNotEmpty)
                    const _UpdatesNotice(),
                  if (!searching) const _BundledNotice(),
                  // What the reader has is shown while the rest is looked for:
                  // offline, that can take as long as the request does.
                  for (final group in manifest != null
                      ? _grouped(visible)
                      : [
                          if (visible.isNotEmpty)
                            MapEntry('On this device', visible)
                        ]) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Text(group.key,
                            style: Theme.of(context).textTheme.titleSmall),
                      ),
                      for (final collection in group.value)
                        _PackTile(
                          pack: collection,
                          // Which works matched, when the pack's own name and
                          // description didn't, so a result found by a title
                          // inside it says why it is there.
                          matchedWorks: searching &&
                                  !_namedBy(collection, _query.text)
                              ? packs.catalogue
                                  .worksMatching(collection.id, _query.text)
                              : const [],
                        ),
                    ],
                  if (manifest != null &&
                      manifest.collections.isEmpty &&
                      !searching)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('No additional content is published yet.'),
                    ),
                  if (searching && visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'No packs match "${_query.text.trim()}".',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                ],
              ),
            ),
      );

    // As a tab, the shell paints the background and the chrome; the screen stays
    // transparent. As a pushed route it owns both — a themed background and a
    // floating back button in the top-left corner.
    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : null,
      // The search capsule floats over the shelf; the packs pass behind it.
      extendBody: true,
      bottomNavigationBar: FloatingComposer(
        controller: _query,
        hintText: 'Search packs',
        leadingIcon: AppIcons.search,
        onChanged: (_) => setState(() {}),
        onClear: () {
          _query.clear();
          setState(() {});
        },
      ),
      body: widget.embedded
          ? content
          : Stack(
              children: [
                Positioned.fill(child: content),
                Positioned(
                  top: top + 8,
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
}

/// Whether [query] appears in [pack]'s own name or description.
bool _namedBy(Collection pack, String query) {
  final needle = PackCatalogue.foldForSearch(query.trim());
  return PackCatalogue.foldForSearch(pack.name).contains(needle) ||
      PackCatalogue.foldForSearch(pack.description).contains(needle);
}

/// What ships with the app.
///
/// Stated rather than assumed: a reader looking at a library of things to
/// download should be able to see what they already have without working it
/// out from the absence of a download button.
class _BundledNotice extends StatelessWidget {
  const _BundledNotice();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.menu_book_outlined, size: 18,
              color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'The King James Bible is included with the app and is always '
              'available offline.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Newer text for collections the reader already has.
///
/// Installed collections otherwise only offer Remove, so a corrected
/// fragment never reached anyone who had the old one. Offered rather than
/// done behind the reader's back: it can be a large download, and a phone on
/// a metered connection should not spend it unasked.
class _UpdatesNotice extends StatelessWidget {
  const _UpdatesNotice();

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final scheme = Theme.of(context).colorScheme;
    final count = packs.collectionsToUpdate.length;
    // An update in progress, as distinct from a new collection downloading
    // beside it, which leaves the offer standing.
    final updatingName = packs.collectionsToUpdate
        .where((c) => packs.isBusy(c.id))
        .map((c) => c.name)
        .firstOrNull;
    final busy = updatingName != null || packs.removing;
    final what = count == 1
        ? 'one of your collections'
        : '$count of your collections';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.auto_stories_outlined,
                  size: 18, color: scheme.onPrimaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  updatingName != null
                      ? 'Updating $updatingName…'
                      : 'Updated text is ready for $what '
                          '(${formatBytes(packs.updateBytes)}). Your '
                          'highlights and notes stay on the words you marked.',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.onPrimaryContainer),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: busy ? null : packs.updateAll,
              icon: const Icon(Icons.download),
              label: Text(count == 1 ? 'Update' : 'Update all'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Collections in a deliberate order: the comparative baseline first, then
/// broad periods, then traditions, then individual authors, then the
/// commentary series. Someone opening this for the first time should meet
/// "Creeds & Confessions" before a list of twenty patristic writers.
List<MapEntry<String, List<Collection>>> _grouped(List<Collection> all) {
  const order = {
    CollectionKind.essential: 'Start here',
    CollectionKind.scripture: 'Scripture',
    CollectionKind.era: 'By period',
    CollectionKind.tradition: 'By tradition',
    CollectionKind.author: 'By author',
    CollectionKind.commentary: 'Commentaries',
    CollectionKind.other: 'More',
  };
  final groups = <MapEntry<String, List<Collection>>>[];
  for (final entry in order.entries) {
    final members = all.where((c) => c.kind == entry.key).toList();
    if (members.isNotEmpty) groups.add(MapEntry(entry.value, members));
  }
  return groups;
}

/// "17 works", or "1 work".
String _worksCount(int n) => n == 1 ? '1 work' : '$n works';

class _PackTile extends StatelessWidget {
  final Collection pack;

  /// The works inside [pack] that the search matched, when its name and
  /// description did not.
  final List<PackWork> matchedWorks;

  const _PackTile({required this.pack, this.matchedWorks = const []});

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final installed = packs.isInstalled(pack.id);
    final theme = Theme.of(context);
    final works = packs.catalogue.worksIn(pack.id).length;

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // The whole card opens the pack's page, which lists what is in it
        // before anything is downloaded. The buttons inside keep their own
        // taps.
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PackDetailScreen(pack: pack),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(pack.name, style: theme.textTheme.titleMedium),
                  ),
                  if (installed)
                    const Icon(Icons.check_circle, size: 20)
                  else
                    Text(
                      // What it costs *now*. Zero is common and honest:
                      // someone holding Church Fathers already has everything
                      // Augustine needs, and quoting a download that will not
                      // happen would be a routine small lie.
                      packs.bytesToInstall(pack) == 0
                          ? 'Already downloaded'
                          : formatBytes(packs.bytesToInstall(pack)),
                      style: theme.textTheme.labelMedium,
                    ),
                ],
              ),
              if (pack.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(pack.description, style: theme.textTheme.bodySmall),
              ],
              if (matchedWorks.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _includes(matchedWorks),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              // The count at the start of the line and the action at its end,
              // or one above the other where the two don't fit side by side
              // (a narrow phone, a large font, Update beside Remove).
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                overflowSpacing: 8,
                children: [
                  // Says the card opens, and what it opens to.
                  if (works == 0)
                    const SizedBox.shrink()
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _worksCount(works),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Icon(Icons.chevron_right,
                            size: 16, color: theme.colorScheme.onSurfaceVariant),
                      ],
                    ),
                  PackActions(pack: pack),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// "Includes The Pilgrim's Progress and The Holy War", naming at most two.
  static String _includes(List<PackWork> works) {
    final names = works.take(2).map((w) => w.title).toList();
    final rest = works.length - names.length;
    if (rest > 0) return 'Includes ${names.join(', ')} and $rest more';
    return 'Includes ${names.join(' and ')}';
  }
}

/// The one action that applies to [pack], on its card, on its page and on the
/// page of an author whose works it holds:
///   • busy      → an App Store-style progress ring, no button
///   • installed → Remove, and Update when newer text is offered
///   • costs bytes → Download
///   • already present via another pack (0 bytes) → nothing; the header
///     already reads "Already downloaded", and offering a download that would
///     fetch nothing was the bug.
class PackActions extends StatelessWidget {
  final Collection pack;

  const PackActions({super.key, required this.pack});

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final installed = packs.isInstalled(pack.id);
    final busy = packs.isBusy(pack.id);
    // Downloads run side by side (their merges take turns inside
    // PackService), but a removal holds everything: it works out which
    // fragments no other collection needs, and one still downloading isn't
    // recorded yet. So Download waits only on a removal, and Remove waits on
    // everything.
    final downloadBlocked = packs.removing;
    final removeBlocked = packs.busy;

    if (busy) {
      final progress = packs.progressOf(pack.id);
      return _DownloadRing(
        // Indeterminate until the first bytes arrive, so the ring does not sit
        // empty looking stalled while the request connects.
        value: progress > 0 ? progress : null,
      );
    }
    if (installed) {
      // Side by side when both fit, one above the other when they don't.
      // This was a Row, which could overflow the card at large text sizes on
      // a narrow phone: the OverflowBar around it moves the pair under the
      // count but can't make the pair itself narrower. Changed 2026-12-21
      // with the same fix in the Apple app, where the squeezed buttons
      // wrapped "Re-move" on an iPhone.
      return OverflowBar(
        spacing: 8,
        overflowSpacing: 8,
        overflowAlignment: OverflowBarAlignment.end,
        children: [
          // Newer text for what the reader already has: see [_UpdatesNotice].
          if (packs.bytesToUpdate(pack) > 0)
            FilledButton.tonalIcon(
              onPressed: downloadBlocked ? null : () => packs.install(pack),
              icon: const Icon(Icons.download),
              label: Text('Update · ${formatBytes(packs.bytesToUpdate(pack))}'),
            ),
          TextButton.icon(
            onPressed:
                removeBlocked ? null : () => _confirmRemove(context, packs),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove'),
          ),
        ],
      );
    }
    if (packs.bytesToInstall(pack) > 0) {
      return FilledButton.tonalIcon(
        onPressed: downloadBlocked ? null : () => packs.install(pack),
        icon: const Icon(Icons.download),
        label: const Text('Download'),
      );
    }
    return const SizedBox.shrink();
  }

  /// Removing is destructive and re-downloading costs the user data, so it is
  /// confirmed rather than immediate.
  Future<void> _confirmRemove(BuildContext context, PackProvider packs) async {
    final confirmed = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: Text('Remove ${pack.name}?'),
        content: const Text(
          'Anything also included in another collection you have downloaded '
          'will be kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await packs.uninstall(pack);
  }
}

/// One pack's page: what it is, what it would cost, and every work in it
/// under its author, so a reader can see exactly what they would get before
/// downloading it.
///
/// The list comes from the bundled catalogue, so it is there offline and for
/// packs not yet installed. A pack published after this build has no entry
/// there, and its page shows the description alone.
class PackDetailScreen extends StatelessWidget {
  final Collection pack;

  const PackDetailScreen({super.key, required this.pack});

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final theme = Theme.of(context);
    final groups = packs.catalogue.worksByAuthor(pack.id);
    final works = groups.fold<int>(0, (n, g) => n + g.works.length);
    final authors = groups.where((g) => g.author != null).length;
    final installed = packs.isInstalled(pack.id);
    final bytes = packs.bytesToInstall(pack);
    final inset = quietExtraInset(MediaQuery.sizeOf(context).width);
    final top = MediaQuery.of(context).padding.top;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final facts = [
      if (works > 0) _worksCount(works),
      if (authors > 1) '$authors authors',
      if (installed)
        'Downloaded'
      else if (bytes == 0)
        'Already downloaded'
      else
        formatBytes(bytes),
    ].join(' · ');

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                left: inset,
                right: inset,
                bottom: MediaQuery.of(context).padding.bottom + 32,
              ),
              children: [
                LargeTitle(pack.name),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                  child: Text(pack.description,
                      style: theme.textTheme.bodyMedium),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
                  child: OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    overflowSpacing: 8,
                    children: [
                      Text(facts, style: muted),
                      PackActions(pack: pack),
                    ],
                  ),
                ),
                if (packs.errorFor(pack.id) case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Text(error,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.error)),
                  ),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  for (final group in groups) ...[
                    // The author over their works, or "Church documents" for
                    // the confessions and decrees that have none. A pack that
                    // is all one group just says "Contents", since the author
                    // would only repeat the title.
                    _WorksHeading(
                      groups.length == 1
                          ? 'Contents'
                          : group.author ?? 'Church documents',
                      author: groups.length == 1 ? null : group.author,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: QuietCell(
                        child: Column(
                          children: [
                            for (var i = 0; i < group.works.length; i++) ...[
                              if (i > 0)
                                Divider(
                                    height: 0.5,
                                    thickness: 0.5,
                                    indent: 16,
                                    color: theme.dividerColor),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(group.works[i].title,
                                      style: theme.textTheme.bodyMedium),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          Positioned(
            top: top + 8,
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
}

/// The heading over one author's works on a pack's page. The author's opens
/// their own page, which lists what the other collections hold by them too.
class _WorksHeading extends StatelessWidget {
  final String text;

  /// Null where the heading names nobody.
  final String? author;

  const _WorksHeading(this.text, {this.author});

  @override
  Widget build(BuildContext context) {
    final name = LibraryAuthor.pageName(author);
    final label = QuietLabel(
      text,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      trailing: name == null
          ? null
          : Icon(AppIcons.chevronRight,
              size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
    if (name == null) return label;
    return Semantics(
      button: true,
      child: InkWell(onTap: () => openAuthor(context, name), child: label),
    );
  }
}

/// The App Store download indicator: a thin ring that fills clockwise around a
/// small centre square as the pack downloads.
///
/// [value] is the fraction complete, or null before the first bytes arrive, when
/// the ring spins as an indeterminate indicator rather than sitting empty.
class _DownloadRing extends StatelessWidget {
  final double? value;

  const _DownloadRing({this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const diameter = 30.0;

    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // The faint full track the progress ring is drawn over.
          SizedBox(
            width: diameter,
            height: diameter,
            child: CircularProgressIndicator(
              value: 1,
              strokeWidth: 2.5,
              valueColor:
                  AlwaysStoppedAnimation(scheme.surfaceContainerHighest),
            ),
          ),
          SizedBox(
            width: diameter,
            height: diameter,
            child: CircularProgressIndicator(
              value: value,
              strokeWidth: 2.5,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation(scheme.primary),
            ),
          ),
          // The centre square, the App Store's "downloading" (and tap-to-stop)
          // affordance. Purely indicative here — the download runs to
          // completion — but it is the shape users read as an active download.
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}
