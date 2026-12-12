/// One author or one work that Search and Ask can be kept inside.
///
/// Chosen by the reader, unlike [RecognisedEntities], which is what a question
/// happened to name. That difference decides how retrieval treats it: a
/// recognised scope that finds too little falls back to the whole library,
/// because the reader may not have meant it as a limit; a chosen one never
/// does, because "only Calvin" that quietly answers from Aquinas when Calvin is
/// thin is the very thing the reader asked to avoid.
///
/// The Swift app's `LibraryScope` (apple/CouncilCore) is a port of this.
class LibraryScope {
  final LibraryScopeKind kind;

  /// The author's name, or the work's title: what the control shows.
  final String name;

  /// The work's author, for a work; null for an author.
  final String? author;

  /// The works it admits, in shelf order. Never empty.
  final List<int> sourceIds;

  const LibraryScope({
    required this.kind,
    required this.name,
    this.author,
    required this.sourceIds,
  });

  /// Stable across launches and content changes for the same author or work.
  String get id => kind == LibraryScopeKind.author
      ? 'author:$name'
      : 'work:${sourceIds.isEmpty ? -1 : sourceIds.first}';

  int get workCount => sourceIds.length;

  @override
  bool operator ==(Object other) =>
      other is LibraryScope &&
      other.kind == kind &&
      other.name == name &&
      other.author == author &&
      _sameIds(other.sourceIds, sourceIds);

  @override
  int get hashCode =>
      Object.hash(kind, name, author, Object.hashAll(sourceIds));

  static bool _sameIds(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// One work, from a shelf row (`id`, `title`, `author`).
  static LibraryScope work(Map<String, dynamic> source) => LibraryScope(
        kind: LibraryScopeKind.work,
        name: source['title'] as String? ?? 'Untitled',
        author: authorName(source['author'] as String?),
        sourceIds: [source['id'] as int],
      );

  /// Every work on [shelf] by [author], or null when there are none (the pack
  /// holding them was removed).
  static LibraryScope? forAuthor(
      String author, List<Map<String, dynamic>> shelf) {
    final name = author.trim();
    final ids = [
      for (final source in shelf)
        if (authorName(source['author'] as String?) == name)
          source['id'] as int,
    ];
    return ids.isEmpty
        ? null
        : LibraryScope(
            kind: LibraryScopeKind.author, name: name, sourceIds: ids);
  }

  /// Every author on [shelf] with at least one work, by name.
  ///
  /// The placeholder authors the corpus uses for collections (Miscellaneous,
  /// Apocrypha) are left out, as [EntityRecogniser] leaves them out: they
  /// gather unrelated works, and "only Miscellaneous" scopes nothing a reader
  /// would choose.
  static List<LibraryScope> authors(List<Map<String, dynamic>> shelf) {
    final ids = <String, List<int>>{};
    for (final source in shelf) {
      final name = authorName(source['author'] as String?);
      if (name == null) continue;
      (ids[name] ??= []).add(source['id'] as int);
    }
    final names = ids.keys.toList()
      ..sort((a, b) {
        final byKey = sortKey(a).compareTo(sortKey(b));
        return byKey != 0 ? byKey : a.compareTo(b);
      });
    return [
      for (final name in names)
        LibraryScope(
            kind: LibraryScopeKind.author, name: name, sourceIds: ids[name]!),
    ];
  }

  /// Every work on [shelf], by title.
  static List<LibraryScope> works(List<Map<String, dynamic>> shelf) {
    final sorted = [...shelf]..sort((a, b) {
        final byKey = sortKey(a['title'] as String? ?? '')
            .compareTo(sortKey(b['title'] as String? ?? ''));
        return byKey != 0 ? byKey : (a['id'] as int).compareTo(b['id'] as int);
      });
    return [for (final source in sorted) work(source)];
  }

  /// The same scope against a shelf that may have changed: an author's works
  /// re-read (a pack added or removed), a work dropped if it is gone.
  LibraryScope? refreshed(List<Map<String, dynamic>> shelf) {
    if (kind == LibraryScopeKind.author) return forAuthor(name, shelf);
    final id = sourceIds.isEmpty ? null : sourceIds.first;
    for (final source in shelf) {
      if (source['id'] == id) return work(source);
    }
    return null;
  }

  /// Whether [text] (what the reader typed into the picker's filter) matches
  /// this scope's name or author, ignoring case.
  bool matches(String text) {
    final needle = text.toLowerCase().trim();
    if (needle.isEmpty) return true;
    return name.toLowerCase().contains(needle) ||
        (author ?? '').toLowerCase().contains(needle);
  }

  /// A shelf author worth scoping to: trimmed, and not a placeholder.
  static String? authorName(String? author) {
    final name = (author ?? '').trim();
    if (name.isEmpty || name == 'Miscellaneous' || name == 'Apocrypha') {
      return null;
    }
    return name;
  }

  /// Lowercased, without a leading "The " or "A ", so "The Institutes" sorts
  /// under I.
  static String sortKey(String text) {
    final lower = text.trim().toLowerCase();
    for (final article in const ['the ', 'a ', 'an ']) {
      if (lower.startsWith(article)) return lower.substring(article.length);
    }
    return lower;
  }
}

enum LibraryScopeKind { author, work }
