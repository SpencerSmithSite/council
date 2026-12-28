// Port of lib/src/services/search/library_author.dart.

import Foundation

/// One writer, and everything the library holds by them: what an author's page
/// shows.
///
/// Gathered from what the app already knows, so that it can't disagree with
/// the rest of it. The names are the ones Search and Ask are kept within
/// (`LibraryScope`), the works on the device come from the shelf, and those
/// that aren't come from the bundled `PackCatalogue`, offline as well.
///
/// The tradition is where the library shelves the works, and the dates are the
/// ones an author's own source prints (`PackCatalogue.authorDates`); an author
/// without them has none here. Only `description` was written for Council, and
/// the page says so.
///
/// Held to the Flutter app's answers by shared/golden/authors/authors.json.
public struct LibraryAuthor: Sendable, Equatable {
    /// Works of an author's that aren't on the device, and the collection that
    /// would bring them. `packID` is nil for any that no collection holds.
    public struct Elsewhere: Sendable, Equatable {
        public let packID: String?
        public let titles: [String]
    }

    public let name: String
    /// "c. 265–c. 340", as the source prints them, or nil.
    public let dates: String?
    /// Council's brief note on who this is
    /// (`PackCatalogue.authorDescriptions`), or nil for an author who has
    /// none yet.
    public let description: String?
    /// Where the library shelves the works, the one with the most first.
    public let traditions: [String]
    /// The works on the device, by title.
    public let shelf: [ShelfSource]
    /// The works that aren't, under the collections that would bring them.
    public let elsewhere: [Elsewhere]

    public var workCount: Int { shelf.count + elsewhere.reduce(0) { $0 + $1.titles.count } }

    /// What a search from the page is kept within, or nil while none of the
    /// author's works are on the device.
    public var scope: LibraryScope? { LibraryScope.author(name, in: shelf) }

    /// The name to open a page for, or nil where `author` is nobody in
    /// particular: the names `LibraryScope.authorName` leaves out,
    /// "Anonymous", whose works have only that in common, and the Bibles
    /// credited to themselves ("Geneva Bible", "American Standard Version"),
    /// whose page would be the one work it was opened from.
    public static func pageName(_ author: String?) -> String? {
        guard let name = LibraryScope.authorName(author),
              name != "Anonymous", !name.hasSuffix(" Bible"), !name.hasSuffix(" Version")
        else { return nil }
        return name
    }

    /// `author`'s works: those on `shelf`, which is the whole shelf, and those
    /// of `catalogue` that aren't on it, whoever it credits them to. Nil when
    /// there are none, or `author` has no page.
    public init?(_ author: String, shelf: [ShelfSource], catalogue: PackCatalogue) {
        guard let name = Self.pageName(author) else { return nil }

        let mine = shelf.filter { LibraryScope.writer($0) == name }
        let byID = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let here = LibraryScope.works(in: Array(byID.values)).compactMap { byID[$0.sourceIds[0]] }

        // Judged work by work, by an id that outlasts a new title or credit.
        // Not by title: a work since renamed would be offered to a reader who
        // has it. Nor by fragment: the reader's copy of one may be older than
        // a work in it, which would then be on neither list.
        let onDevice = Set(shelf.map(\.id))
        let listed = Set(catalogue.fragments.values.flatMap(\.works).compactMap(\.id))
        // A text replaced under a new id is the one case for the title.
        let replaced = Set(here.filter { !listed.contains($0.id) }.map(\.title))
        var missing: [String: [String]] = [:]
        for id in catalogue.fragments.keys.sorted() {
            let titles = catalogue.fragments[id]!.works
                .filter {
                    LibraryScope.writer(of: $0.title, creditedTo: $0.author) == name
                        && !($0.id.map(onDevice.contains) ?? false)
                        && !replaced.contains($0.title)
                }
                .map(\.title)
            if !titles.isEmpty { missing[id] = titles }
        }
        if here.isEmpty && missing.isEmpty { return nil }

        self.name = name
        dates = catalogue.authorDates[name]
        description = catalogue.authorDescriptions[name]
        traditions = Self.traditions(here, missing, catalogue)
        self.shelf = here
        elsewhere = Self.collections(missing, catalogue)
    }

    /// Every author with a page, on the device or not, by name.
    public static func names(shelf: [ShelfSource], catalogue: PackCatalogue) -> [String] {
        var credited = shelf.compactMap { LibraryScope.writer($0) }
        for fragment in catalogue.fragments.values {
            credited += fragment.authors
            credited += fragment.works.compactMap { LibraryScope.writer(of: $0.title, creditedTo: $0.author) }
        }
        return Set(credited.compactMap(pageName)).sorted {
            LibraryScope.precedes((LibraryScope.sortKey($0), $0), (LibraryScope.sortKey($1), $1))
        }
    }

    /// Those of `names` that `query` is part of, ignoring case and accents,
    /// for offering an author's page to a reader who types their name. None
    /// for fewer than three letters, or while more than four still match
    /// ("John"): it is the shelf that is being filtered, and they would push
    /// it away.
    public static func matching(_ query: String, _ names: [String]) -> [String] {
        let needle = PackCatalogue.foldForSearch(DartText.trimmed(query))
        if needle.utf16.count < 3 { return [] }
        let named = names.filter { PackCatalogue.foldForSearch($0).contains(needle) }
        return named.count > 4 ? [] : named
    }

    private static func traditions(_ here: [ShelfSource], _ missing: [String: [String]],
                                   _ catalogue: PackCatalogue) -> [String] {
        // Shelves of books rather than of a church: a translation of the Bible
        // doesn't make its translator's tradition "Scripture".
        let shelvesOnly: Set<String> = ["", "Other", "Scripture", "Universal"]
        var works: [String: Int] = [:]
        for source in here where !shelvesOnly.contains(source.tradition) {
            works[source.tradition, default: 0] += 1
        }
        for (id, titles) in missing {
            // The catalogue gives a fragment's traditions, not each work's, so
            // one that holds several says nothing about whose is whose.
            let traditions = catalogue.fragments[id]!.traditions
            guard traditions.count == 1, !shelvesOnly.contains(traditions[0]) else { continue }
            works[traditions[0], default: 0] += titles.count
        }
        return works.sorted {
            $0.value != $1.value ? $0.value > $1.value : $0.key.utf16.lexicographicallyPrecedes($1.key.utf16)
        }.map(\.key)
    }

    /// The fewest collections that bring everything `missing`, each chosen as
    /// Ask chooses the one to suggest for an author (`PackCatalogue.suggest`):
    /// the most of their works, then the narrowest, then the first listed.
    private static func collections(_ missing: [String: [String]], _ catalogue: PackCatalogue) -> [Elsewhere] {
        var left = missing
        var groups: [Elsewhere] = []
        while !left.isEmpty {
            var best: (id: String, contents: PackContents)?
            var bestCount = 0
            for pack in catalogue.orderedPacks {
                let count = Set(pack.contents.fragments).reduce(0) { $0 + (left[$1]?.count ?? 0) }
                guard count > 0 else { continue }
                if count > bestCount
                    || count == bestCount && pack.contents.titles.count < best!.contents.titles.count {
                    best = pack
                    bestCount = count
                }
            }
            let from = best?.contents.fragments ?? left.keys.sorted()
            groups.append(Elsewhere(packID: best?.id,
                                    titles: from.flatMap { left.removeValue(forKey: $0) ?? [] }))
        }
        return groups
    }
}
