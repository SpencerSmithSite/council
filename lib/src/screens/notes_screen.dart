import 'package:flutter/material.dart';

import '../services/annotation_service.dart';
import '../services/bookmark_service.dart';
import '../theme/app_theme.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';
import '../theme/highlight_colours.dart';
import '../util/relative_date.dart';
import '../widgets/export_notes.dart';
import 'content_detail_screen.dart';
import 'note_editor_screen.dart';

/// Everything the reader has written or marked, newest first.
///
/// Notes and highlights have separate lists. Unplaced entries from replaced
/// passages are grouped by work.
class NotesScreen extends StatefulWidget {
  /// Shown as one of the app's areas (the Notes tab) rather than pushed: a
  /// large title under the floating menu and settings buttons, no app bar.
  final bool embedded;

  const NotesScreen({super.key, this.embedded = false});

  @override
  State<NotesScreen> createState() => NotesScreenState();
}

class NotesScreenState extends State<NotesScreen>
    with SingleTickerProviderStateMixin {
  final _annotations = AnnotationService();
  late final TabController _tabs = TabController(length: 3, vsync: this);

  List<Note>? _notes;
  List<Highlight>? _highlights;
  List<Note> _unplacedNotes = [];
  List<Highlight> _unplacedHighlights = [];
  List<Bookmark> _unplacedBookmarks = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// Reloads the lists; the shell calls this when the Notes tab is shown
  /// again, since notes are written from the reader in other areas.
  Future<void> reload() => _load();

  Future<void> _load() async {
    // All of them. A list that stopped at some number would look like the
    // older ones had been lost.
    final notes = await _annotations.allNotes(unplaced: false, limit: -1);
    final highlights =
        await _annotations.allHighlights(unplaced: false, limit: -1);
    final unplacedNotes =
        await _annotations.allNotes(unplaced: true, limit: -1);
    final unplacedHighlights =
        await _annotations.allHighlights(unplaced: true, limit: -1);
    final unplacedBookmarks = await BookmarkService().unplacedBookmarks();
    if (!mounted) return;
    setState(() {
      _notes = notes;
      _highlights = highlights;
      _unplacedNotes = unplacedNotes;
      _unplacedHighlights = unplacedHighlights;
      _unplacedBookmarks = unplacedBookmarks;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tabs = TabBar(
      controller: _tabs,
      tabs: const [
        Tab(text: 'Notes'),
        Tab(text: 'Highlights'),
        Tab(text: 'Unplaced')
      ],
    );
    final pages = [
      _NotesList(notes: _notes, onChanged: _load),
      _HighlightsList(highlights: _highlights, onChanged: _load),
      _UnplacedList(
        loading: _notes == null,
        notes: _unplacedNotes,
        highlights: _unplacedHighlights,
        bookmarks: _unplacedBookmarks,
        onChanged: _load,
      ),
    ];
    if (widget.embedded) {
      final theme = Theme.of(context);
      final extra = quietExtraInset(MediaQuery.sizeOf(context).width);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: extra),
            child: const LargeTitle('Notes'),
          ),
          // Under the large title the two lists are a pair of words, not a
          // full-width strip of tabs: left-aligned, the chosen one in ink over
          // a short accent rule, on a hairline.
          //
          // Export sits at the far end of the same line: it acts on both
          // lists (and the bookmarks), so it belongs to the page rather than
          // to either tab.
          Padding(
            padding: EdgeInsets.symmetric(horizontal: extra + 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: theme.dividerColor, width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TabBar(
                      controller: _tabs,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelColor: theme.colorScheme.onSurface,
                      unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
                      labelStyle: theme.textTheme.titleSmall,
                      unselectedLabelStyle: theme.textTheme.titleSmall,
                      indicatorSize: TabBarIndicatorSize.label,
                      indicatorColor: theme.colorScheme.primary,
                      dividerHeight: 0,
                      tabs: const [
                        Tab(text: 'Notes'),
                        Tab(text: 'Highlights'),
                        Tab(text: 'Unplaced')
                      ],
                    ),
                  ),
                  const _ExportButton(),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: pages,
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notes'),
        actions: const [_ExportButton()],
        bottom: tabs,
      ),
      body: TabBarView(
        controller: _tabs,
        children: pages,
      ),
    );
  }
}

class _UnplacedList extends StatelessWidget {
  const _UnplacedList({
    required this.loading,
    required this.notes,
    required this.highlights,
    required this.bookmarks,
    required this.onChanged,
  });

  final bool loading;
  final List<Note> notes;
  final List<Highlight> highlights;
  final List<Bookmark> bookmarks;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    const unknown = 'Unknown work';
    final works = <String, List<Widget>>{};
    for (final note in notes) {
      (works[note.sourceTitle ?? unknown] ??= []).add(ListTile(
        title: Text(note.body.isEmpty ? (note.quote ?? 'Note') : note.body),
        subtitle: const Text('Note'),
        onTap: () async {
          await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NoteEditorScreen(note: note),
              ));
          await onChanged();
        },
      ));
    }
    for (final highlight in highlights) {
      (works[highlight.sourceTitle ?? unknown] ??= []).add(_deletable(
        context: context,
        key: ValueKey('unplaced-highlight-${highlight.id}'),
        delete: () => AnnotationService().deleteHighlight(highlight.id),
        child: ListTile(
          title: Text(highlight.quote),
          subtitle: const Text('Highlight'),
        ),
      ));
    }
    for (final bookmark in bookmarks) {
      (works[bookmark.source] ??= []).add(_deletable(
        context: context,
        key: ValueKey('unplaced-bookmark-${bookmark.contentId}'),
        delete: () =>
            BookmarkService().deleteUnplacedBookmark(bookmark.contentId),
        child: ListTile(
          title: Text(bookmark.title),
          subtitle: Text(bookmark.preview?.isNotEmpty == true
              ? 'Bookmark · ${bookmark.preview}'
              : 'Bookmark'),
        ),
      ));
    }
    if (works.isEmpty) {
      return const _Empty(
        title: 'No unplaced entries',
        detail: 'Notes, highlights and bookmarks from replaced passages '
            'appear here when their original passage cannot be found.',
      );
    }
    return ListView(
      padding: _listPadding(context),
      children: [
        for (final work in works.keys.toList()..sort()) ...[
          ListTile(
              title:
                  Text(work, style: Theme.of(context).textTheme.titleMedium)),
          ...works[work]!,
        ],
      ],
    );
  }

  Widget _deletable({
    required BuildContext context,
    required Key key,
    required Future<void> Function() delete,
    required Widget child,
  }) =>
      Dismissible(
        key: key,
        direction: DismissDirection.endToStart,
        background: const _DeleteBackground(),
        confirmDismiss: (_) => _deleteRow(context, delete, onChanged),
        child: child,
      );
}

/// Exports every note, highlight and bookmark to one Markdown file.
class _ExportButton extends StatelessWidget {
  const _ExportButton();

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => exportNotes(context, origin: originOf(context)),
      icon: Icon(AppIcons.export, size: 18),
      label: const Text('Export'),
    );
  }
}

class _NotesList extends StatelessWidget {
  final List<Note>? notes;
  final Future<void> Function() onChanged;

  const _NotesList({required this.notes, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (notes == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (notes!.isEmpty) {
      return const _Empty(
        title: 'No notes yet',
        detail: 'While reading, tap a verse or paragraph and choose the note '
            'button to write about it.',
      );
    }

    return RefreshIndicator(
      onRefresh: onChanged,
      child: ListView.separated(
        padding: _listPadding(context),
        itemCount: notes!.length,
        separatorBuilder: (_, __) => const _Rule(),
        itemBuilder: (context, index) {
          final note = notes![index];
          return Dismissible(
            key: ValueKey('note-${note.id}'),
            direction: DismissDirection.endToStart,
            background: const _DeleteBackground(),
            confirmDismiss: (_) => _deleteRow(context,
                () => AnnotationService().deleteNote(note.id), onChanged),
            child: ListTile(
              isThreeLine: true,
              title: Text(
                note.body.isEmpty ? '(no text)' : note.body,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                // The reader's own words, in the reading face.
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontFamily: kReadingFontFamily,
                      fontSize: 17,
                      height: 1.4,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((note.quote ?? '').isNotEmpty)
                    Text(
                      '“${note.quote!}”',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontFamily: kReadingFontFamily,
                            fontStyle: FontStyle.italic,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    _caption(note.reference, note.sourceTitle, note.updatedAt),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NoteEditorScreen(note: note),
                  ),
                );
                await onChanged();
              },
            ),
          );
        },
      ),
    );
  }
}

class _HighlightsList extends StatelessWidget {
  final List<Highlight>? highlights;
  final Future<void> Function() onChanged;

  const _HighlightsList({required this.highlights, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (highlights == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (highlights!.isEmpty) {
      return const _Empty(
        title: 'Nothing highlighted yet',
        detail: 'Tap a verse or paragraph while reading, then choose a colour.',
      );
    }

    final brightness = Theme.of(context).brightness;

    return RefreshIndicator(
      onRefresh: onChanged,
      child: ListView.separated(
        padding: _listPadding(context),
        itemCount: highlights!.length,
        separatorBuilder: (_, __) => const _Rule(),
        itemBuilder: (context, index) {
          final highlight = highlights![index];
          return Dismissible(
            key: ValueKey('highlight-${highlight.id}'),
            direction: DismissDirection.endToStart,
            background: const _DeleteBackground(),
            confirmDismiss: (_) => _deleteRow(
                context,
                () => AnnotationService().deleteHighlight(highlight.id),
                onChanged),
            child: ListTile(
              leading: Container(
                width: 4,
                height: 40,
                decoration: BoxDecoration(
                  color: HighlightColour.fromId(highlight.colour)
                      .resolve(brightness),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              title: Text(
                highlight.quote,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontFamily: kReadingFontFamily,
                      fontSize: 16,
                      height: 1.45,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _caption(highlight.reference, highlight.sourceTitle,
                      highlight.createdAt),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ContentDetailScreen(contentId: highlight.contentUnitId),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Asks, deletes, and reads the lists again, which is what takes the row
/// away: it goes only once the write has succeeded. So this is always false,
/// for `confirmDismiss`.
Future<bool> _deleteRow(BuildContext context, Future<void> Function() delete,
    Future<void> Function() onChanged) async {
  if (!await _confirmDelete(context)) return false;
  try {
    await delete();
  } catch (e) {
    debugPrint('[notes] could not delete: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That couldn’t be deleted. Try again.')));
    }
    return false;
  }
  await onChanged();
  return false;
}

Future<bool> _confirmDelete(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete?'),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

String _caption(String? reference, String? source, DateTime when) {
  return [
    if ((reference ?? '').isNotEmpty) reference!,
    if ((source ?? '').isNotEmpty) source!,
    formatWhen(when),
  ].join(' · ');
}

class _DeleteBackground extends StatelessWidget {
  const _DeleteBackground();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.errorContainer,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Icon(Icons.delete_outline,
          color: Theme.of(context).colorScheme.onErrorContainer),
    );
  }
}

class _Empty extends StatelessWidget {
  final String title;
  final String detail;

  const _Empty({required this.title, required this.detail});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: QuietEmptyState(title: title, message: detail),
      ),
    );
  }
}

/// The hairline between two rows, inset to the text.
class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => Divider(
        height: 1,
        thickness: 0.5,
        indent: 16,
        endIndent: 16,
        color: Theme.of(context).dividerColor,
      );
}

/// A list's padding: held to the Quiet measure on a wide window, and clear
/// of the floating chrome at the foot.
EdgeInsets _listPadding(BuildContext context) {
  final extra = quietExtraInset(MediaQuery.sizeOf(context).width);
  return EdgeInsets.fromLTRB(extra, 8, extra, floatingBottomInset(context));
}
