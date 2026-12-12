import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/database_service.dart';
import '../services/search/library_scope.dart';
import '../theme/floating_controls.dart';
import '../theme/quiet_widgets.dart';

/// What the reader picked: an author or work, or the whole library (null).
class ScopeChoice {
  final LibraryScope? scope;
  const ScopeChoice(this.scope);
}

/// Asks which author or work to search or ask within. Null when the sheet was
/// put away without a choice, so "no change" and "the whole library" differ.
Future<ScopeChoice?> showLibraryScopePicker(
  BuildContext context, {
  LibraryScope? current,
}) {
  final db = context.read<DatabaseService>();
  return showModalBottomSheet<ScopeChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    // Held to a readable width on a wide window, as the page is.
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.85,
      child: _ScopePicker(db: db, current: current),
    ),
  );
}

/// The control that says what Search or Ask is kept inside, and changes it: a
/// quiet pill reading "Whole library", or "Within John Calvin" with a cross
/// that goes back to the whole library.
///
/// The Apple app's `LibraryScopeControl` is the same control in Liquid Glass.
class LibraryScopeChip extends StatelessWidget {
  final LibraryScope? scope;
  final ValueChanged<LibraryScope?> onChanged;

  const LibraryScopeChip({
    super.key,
    required this.scope,
    required this.onChanged,
  });

  Future<void> _choose(BuildContext context) async {
    final choice = await showLibraryScopePicker(context, current: scope);
    if (choice != null) onChanged(choice.scope);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scoped = scope != null;
    final ink = scoped ? scheme.primary : scheme.onSurfaceVariant;
    final style = theme.textTheme.labelLarge?.copyWith(
      color: ink,
      fontWeight: scoped ? FontWeight.w600 : FontWeight.w500,
    );

    return Semantics(
      button: true,
      label: scoped
          ? 'Searching within ${scope!.name}. Change'
          : 'Searching the whole library. Choose an author or work',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        shape: StadiumBorder(
          side: BorderSide(
            color: scoped
                ? scheme.primary.withValues(alpha: 0.45)
                : theme.dividerColor,
            width: 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Flexible, so at the largest font size on a narrow phone the
            // name gives way (ellipsis) rather than pushing the ✕ off.
            Flexible(
              child: InkWell(
                onTap: () => _choose(context),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(12, 7, scoped ? 4 : 12, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                          switch (scope?.kind) {
                            null => AppIcons.scopeLibrary,
                            LibraryScopeKind.author => AppIcons.scopeAuthor,
                            LibraryScopeKind.work => AppIcons.scopeWork,
                          },
                          size: 16,
                          color: ink),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          scoped ? 'Within ${scope!.name}' : 'Whole library',
                          style: style,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!scoped) ...[
                        const SizedBox(width: 2),
                        Icon(Icons.expand_more, size: 16, color: ink),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (scoped)
              InkWell(
                onTap: () => onChanged(null),
                child: Tooltip(
                  message: 'Search the whole library',
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 7, 10, 7),
                    child: Icon(AppIcons.close, size: 16, color: ink),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The chip in its place above a floating composer: lined up with the
/// capsule's leading edge, inside the page's measure.
class LibraryScopeBar extends StatelessWidget {
  final LibraryScope? scope;
  final ValueChanged<LibraryScope?> onChanged;

  const LibraryScopeBar({
    super.key,
    required this.scope,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          ChromeMetrics.edgeInset, 4, ChromeMetrics.edgeInset, 0),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kQuietMeasure - 2 * 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: LibraryScopeChip(scope: scope, onChanged: onChanged),
          ),
        ),
      ),
    );
  }
}

class _ScopePicker extends StatefulWidget {
  final DatabaseService db;
  final LibraryScope? current;

  const _ScopePicker({required this.db, this.current});

  @override
  State<_ScopePicker> createState() => _ScopePickerState();
}

class _ScopePickerState extends State<_ScopePicker> {
  final _filter = TextEditingController();
  List<LibraryScope>? _authors;
  List<LibraryScope>? _works;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final shelf = await widget.db.scopeSources();
      if (!mounted) return;
      setState(() {
        _authors = LibraryScope.authors(shelf);
        _works = LibraryScope.works(shelf);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _problem = 'The library could not be read just now.');
    }
  }

  void _pick(LibraryScope? scope) => Navigator.pop(context, ScopeChoice(scope));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = _filter.text;
    final authors = _authors?.where((a) => a.matches(text)).toList();
    final works = _works?.where((w) => w.matches(text)).toList();

    Widget row({
      required String title,
      String? subtitle,
      required bool selected,
      required VoidCallback onTap,
      bool work = false,
    }) {
      return ListTile(
        title: Text(
          title,
          style: work
              ? quietWorkTitle(context)
              : theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
        ),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: selected
            ? Icon(AppIcons.check, color: scheme.primary, size: 20)
            : null,
        selected: selected,
        onTap: onTap,
      );
    }

    final current = widget.current;
    final children = <Widget>[
      row(
        title: 'Whole library',
        subtitle: 'Everything you have installed',
        selected: current == null,
        onTap: () => _pick(null),
      ),
      if (authors != null && authors.isNotEmpty) ...[
        const QuietLabel('Authors',
            padding: EdgeInsets.fromLTRB(16, 20, 16, 4)),
        for (final author in authors)
          row(
            title: author.name,
            subtitle:
                author.workCount == 1 ? '1 work' : '${author.workCount} works',
            selected: current?.id == author.id,
            onTap: () => _pick(author),
          ),
      ],
      if (works != null && works.isNotEmpty) ...[
        const QuietLabel('Works', padding: EdgeInsets.fromLTRB(16, 20, 16, 4)),
        for (final work in works)
          row(
            title: work.name,
            subtitle: work.author,
            selected: current?.id == work.id,
            onTap: () => _pick(work),
            work: true,
          ),
      ],
      if (_problem != null)
        Padding(
          padding: const EdgeInsets.all(24),
          child:
              QuietEmptyState(title: 'Library unavailable', message: _problem),
        )
      else if (authors != null &&
          works != null &&
          authors.isEmpty &&
          works.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: QuietEmptyState(
            title: 'Nothing found',
            message: 'No author or work matches “${text.trim()}”.',
          ),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
          child: Text('Search and ask within',
              style: theme.textTheme.headlineSmall
                  ?.copyWith(color: scheme.onSurface)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Text(
            'Keep Search and Ask to one author or work.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _filter,
            autofocus: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Authors and works',
              prefixIcon: Icon(AppIcons.search, size: 20),
              isDense: true,
              filled: true,
              fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(
          child: _authors == null && _problem == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom + 16),
                  children: children,
                ),
        ),
      ],
    );
  }
}
