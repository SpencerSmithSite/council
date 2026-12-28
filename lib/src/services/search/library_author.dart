import '../packs/pack_catalogue.dart';
import 'library_scope.dart';

/// One writer, and everything the library holds by them: what an author's page
/// shows.
///
/// Gathered from what the app already knows, so that it can't disagree with
/// the rest of it. The names are the ones Search and Ask are kept within
/// ([LibraryScope]), the works on the device come from the shelf, and those
/// that aren't come from the bundled [PackCatalogue], offline as well.
///
/// The tradition is where the library shelves the works, and the dates are the
/// ones an author's own source prints ([PackCatalogue.authorDates]); an author
/// without them has none here. Only [description] was written for Council, and
/// the page says so.
///
/// The Swift app's `LibraryAuthor` (apple/CouncilCore) is a port of this, held
/// to it by `shared/golden/authors/authors.json`.
class LibraryAuthor {
  final String name;

  /// "c. 265–c. 340", as the source prints them, or null.
  final String? dates;

  /// Council's brief note on who this is ([PackCatalogue.authorDescriptions]),
  /// or null for an author who has none yet.
  final String? description;

  /// Where the library shelves the works, the one with the most first.
  final List<String> traditions;

  /// The shelf rows of the works on the device, by title.
  final List<Map<String, dynamic>> shelf;

  /// The works that aren't, under the collections that would bring them.
  final List<AuthorCollection> elsewhere;

  const LibraryAuthor({
    required this.name,
    this.dates,
    this.description,
    required this.traditions,
    required this.shelf,
    required this.elsewhere,
  });

  int get workCount =>
      shelf.length + elsewhere.fold(0, (n, group) => n + group.titles.length);

  /// What a search from the page is kept within, or null while none of the
  /// author's works are on the device.
  LibraryScope? get scope => LibraryScope.forAuthor(name, shelf);

  /// The name to open a page for, or null where [author] is nobody in
  /// particular: the names [LibraryScope.authorName] leaves out, "Anonymous",
  /// whose works have only that in common, and the Bibles credited to
  /// themselves ("Geneva Bible", "American Standard Version"), whose page would
  /// be the one work it was opened from.
  static String? pageName(String? author) {
    final name = LibraryScope.authorName(author);
    if (name == null ||
        name == 'Anonymous' ||
        name.endsWith(' Bible') ||
        name.endsWith(' Version')) {
      return null;
    }
    return name;
  }

  /// [author]'s works: those on [shelf] (`id`, `title`, `author` and
  /// `tradition`), and those of [catalogue] that aren't among [onDevice], the
  /// ids of every work on the device, whoever it is credited to. Null when
  /// there are none, or [author] has no page.
  static LibraryAuthor? of(
    String author, {
    required List<Map<String, dynamic>> shelf,
    required PackCatalogue catalogue,
    required Set<int> onDevice,
  }) {
    final name = pageName(author);
    if (name == null) return null;

    final byId = {
      for (final source in shelf)
        if (LibraryScope.writer(source) == name)
          source['id'] as int: source,
    };
    final here = [
      for (final work in LibraryScope.works(byId.values.toList()))
        byId[work.sourceIds.first]!,
    ];

    // Judged work by work, by an id that outlasts a new title or credit. Not
    // by title: a work since renamed would be offered to a reader who has it.
    // Nor by fragment: the reader's copy of one may be older than a work in
    // it, which would then be on neither list.
    final listed = {
      for (final fragment in catalogue.fragments.values)
        for (final work in fragment.works) work.id,
    };
    // A text replaced under a new id is the one case for the title.
    final replaced = {
      for (final source in here)
        if (!listed.contains(source['id'])) source['title'] as String? ?? '',
    };
    final missing = <String, List<String>>{};
    for (final id in catalogue.fragments.keys.toList()..sort()) {
      final titles = [
        for (final work in catalogue.fragments[id]!.works)
          if (LibraryScope.writerOf(work.title, work.author) == name &&
              !onDevice.contains(work.id) &&
              !replaced.contains(work.title))
            work.title,
      ];
      if (titles.isNotEmpty) missing[id] = titles;
    }
    if (here.isEmpty && missing.isEmpty) return null;

    return LibraryAuthor(
      name: name,
      dates: catalogue.authorDates[name],
      description: catalogue.authorDescriptions[name],
      traditions: _traditions(here, missing, catalogue),
      shelf: here,
      elsewhere: _collections(missing, catalogue),
    );
  }

  /// Every author with a page, on the device or not, by name.
  static List<String> names({
    required List<Map<String, dynamic>> shelf,
    required PackCatalogue catalogue,
  }) {
    final credited = [
      for (final source in shelf) LibraryScope.writer(source),
      for (final fragment in catalogue.fragments.values) ...[
        ...fragment.authors,
        for (final work in fragment.works)
          LibraryScope.writerOf(work.title, work.author),
      ],
    ];
    return credited.map(pageName).nonNulls.toSet().toList()
      ..sort((a, b) {
        final byKey =
            LibraryScope.sortKey(a).compareTo(LibraryScope.sortKey(b));
        return byKey != 0 ? byKey : a.compareTo(b);
      });
  }

  /// Those of [names] that [query] is part of, ignoring case and accents, for
  /// offering an author's page to a reader who types their name. None for
  /// fewer than three letters, or while more than four still match ("John"):
  /// it is the shelf that is being filtered, and they would push it away.
  static List<String> matching(String query, List<String> names) {
    final needle = PackCatalogue.foldForSearch(query.trim());
    if (needle.length < 3) return const [];
    final named = [
      for (final name in names)
        if (PackCatalogue.foldForSearch(name).contains(needle)) name,
    ];
    return named.length > 4 ? const [] : named;
  }

  static List<String> _traditions(List<Map<String, dynamic>> here,
      Map<String, List<String>> missing, PackCatalogue catalogue) {
    final works = <String, int>{};
    void count(String? tradition, int more) {
      // Shelves of books rather than of a church: a translation of the Bible
      // doesn't make its translator's tradition "Scripture".
      if (tradition == null ||
          const {'', 'Other', 'Scripture', 'Universal'}.contains(tradition)) {
        return;
      }
      works[tradition] = (works[tradition] ?? 0) + more;
    }

    for (final source in here) {
      count(source['tradition'] as String?, 1);
    }
    for (final MapEntry(key: id, value: titles) in missing.entries) {
      // The catalogue gives a fragment's traditions, not each work's, so one
      // that holds several says nothing about whose is whose.
      final traditions = catalogue.fragments[id]!.traditions;
      if (traditions.length == 1) count(traditions.single, titles.length);
    }
    return works.keys.toList()
      ..sort((a, b) {
        final byWorks = works[b]!.compareTo(works[a]!);
        return byWorks != 0 ? byWorks : a.compareTo(b);
      });
  }

  /// The fewest collections that bring everything [missing], each chosen as
  /// Ask chooses the one to suggest for an author ([PackCatalogue.suggest]):
  /// the most of their works, then the narrowest, then the first listed.
  static List<AuthorCollection> _collections(
      Map<String, List<String>> missing, PackCatalogue catalogue) {
    final left = Map.of(missing);
    final groups = <AuthorCollection>[];
    while (left.isNotEmpty) {
      String? best;
      var bestCount = 0;
      for (final MapEntry(key: id, value: pack) in catalogue.packs.entries) {
        final count = pack.fragments
            .toSet()
            .fold(0, (n, f) => n + (left[f]?.length ?? 0));
        if (count > bestCount ||
            count > 0 &&
                count == bestCount &&
                pack.titles.length < catalogue.packs[best]!.titles.length) {
          best = id;
          bestCount = count;
        }
      }
      final from = best == null ? left.keys : catalogue.packs[best]!.fragments;
      groups.add(AuthorCollection(best, [
        for (final id in from.toList()) ...?left.remove(id),
      ]));
    }
    return groups;
  }
}

/// Works of an author's that aren't on the device, and the collection that
/// would bring them. [packId] is null for any that no collection holds.
class AuthorCollection {
  final String? packId;
  final List<String> titles;

  const AuthorCollection(this.packId, this.titles);
}
