// Port of lib/src/services/scripture_index.dart.
//
// Golden fixture: shared/golden/scripture-index, checked here by
// ScriptureIndexGoldenTests and in Flutter by
// test/scripture_index_golden_test.dart.

import Foundation
import GRDB

/// One verse: of the King James Version where the index counts them, or of the
/// Bible being read, whose numbers `VerseNumbers` turns into those.
public struct VerseKey: Sendable, Hashable {
    /// 1 to 66, in the King James order.
    public let book: Int
    public let chapter: Int
    public let verse: Int

    public init(book: Int, chapter: Int, verse: Int) {
        self.book = book
        self.chapter = chapter
        self.verse = verse
    }

    /// The verse `number` of the Bible chapter titled `unitTitle` ("Romans
    /// 3", "Jude 1"), or nil when the title isn't one of the 66 books' or the
    /// chapter is past the King James's last: Psalm 151, but not the
    /// Septuagint's Joel 4, which its `numbers` have.
    public init?(unitTitle: String?, verse number: Int, numbers: VerseNumbers = .kingJames) {
        guard let title = unitTitle, let space = title.lastIndex(of: " "),
              let chapter = Int(title[title.index(after: space)...]), chapter >= 1,
              let book = BibleBook.all.firstIndex(where: { $0.name == title[..<space] })
        else { return nil }
        self.init(book: book + 1, chapter: chapter, verse: number)
        guard chapter <= BibleBook.all[book].chapters || numbers.hasChapter(self) else { return nil }
    }

    /// The verse whose `verseKey` is `key`.
    init(key: Int) {
        self.init(book: key / 1_000_000, chapter: key / 1000 % 1000, verse: key % 1000)
    }

    var chapterKey: Int { book * 1000 + chapter }
    var verseKey: Int { chapterKey * 1000 + verse }

    /// "Romans 3:28".
    public var display: String {
        ScriptureReference(book: BibleBook.all[book - 1], chapter: chapter, verse: verse).display
    }
}

/// The groups the verse sheet shows, in order.
public enum MentionGroup: String, Sendable, CaseIterable, Identifiable {
    case commentaries, standards, fathers, others

    public var id: Self { self }

    public var heading: String {
        switch self {
        case .commentaries: "Commentaries"
        case .standards: "Creeds, confessions and catechisms"
        case .fathers: "Church Fathers"
        case .others: "Other works"
        }
    }
}

/// One section of a work that treats or cites the verse.
public struct VerseMention: Sendable, Hashable, Identifiable {
    public let unitID: Int
    public let unitTitle: String?
    /// The verses named, 0 to 0 for the whole chapter.
    public let first: Int
    public let last: Int
    /// Where it begins in the section's text, in UTF-16 units.
    public let at: Int

    public var id: Int { unitID }

    /// Whether this is on the verse more closely than `other`: on verses
    /// rather than the whole chapter, then on fewer of them, then starting
    /// nearer to it (a later start, as both hold the verse).
    func isCloser(than other: VerseMention) -> Bool {
        if (first == 0) != (other.first == 0) { return other.first == 0 }
        let span = last - first, otherSpan = other.last - other.first
        if span != otherSpan { return span < otherSpan }
        return first > other.first
    }
}

/// A work with something on the verse: its closest section, and the rest.
public struct WorkMentions: Sendable, Hashable, Identifiable {
    public let group: MentionGroup
    public let sourceID: Int
    public let title: String
    public let author: String?
    /// In reading order, one a section.
    public let sections: [VerseMention]
    /// The section nearest the point: the one on the fewest verses.
    public let best: VerseMention
    /// The words around `best`, for the list.
    public let excerpt: String

    public var id: Int { sourceID }
}

/// A verse, or a run of them, related to the one asked about.
public struct RelatedVerse: Sendable, Hashable, Identifiable {
    public let reference: ScriptureReference
    /// The chapter's unit in the Bible it was looked up in.
    public let unitID: Int
    /// Its words there, without verse numbers.
    public let words: String

    public var id: ScriptureReference { reference }
}

/// What the library says about a verse: the commentaries that treat it and
/// the works that cite it.
///
/// The answers come from `assets/scripture_index.db.gz`, built over the whole
/// corpus by tools/build_scripture_index.py (which says why it is a file of
/// its own rather than part of the packs). It names units by id, so a work
/// the reader hasn't installed simply isn't found.
public struct ScriptureIndex: Sendable {
    /// Must match tools/build_scripture_index.py's INDEX_VERSION, which it
    /// stamps on the file. The unpacked copy is replaced when this changes.
    public static let version = 1

    public static let bundledArchiveName = "scripture_index.db.gz"

    private let index: any DatabaseReader

    public init(index: any DatabaseReader) {
        self.index = index
    }

    /// Opens the index, unpacking `bundledArchive` into `directory` the first
    /// time. Synchronous, and a moment's work that first time: call it off the
    /// main actor.
    public static func open(in directory: URL, bundledArchive: URL) throws -> ScriptureIndex {
        let fm = FileManager.default
        let prefix = "scripture-index-"
        // The version is in the name, so an old copy is never opened by mistake.
        let file = directory.appending(path: "\(prefix)\(version).db")
        if !fm.fileExists(atPath: file.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: directory.path) where name.hasPrefix(prefix) {
                try fm.removeItem(at: directory.appending(path: name))
            }
            // Written aside and moved, so a half-written file is never the index.
            let partial = file.appendingPathExtension("partial")
            try Gzip.decompress(bundledArchive, to: partial)
            try fm.moveItem(at: partial, to: file)
        }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.label = "ScriptureIndex"
        return ScriptureIndex(index: try DatabaseQueue(path: file.path, configuration: configuration))
    }

    private struct Reference: Sendable {
        let comments: Bool
        let unitID: Int
        let first: Int
        let last: Int
        let at: Int
    }

    private struct Unit {
        let title: String?
        let sequence: Int
        let sourceID: Int
        let work: String
        let author: String?
        let type: String
    }

    /// The works in `corpus` on `verse`, by group: commentaries on it, then
    /// the works that cite it, a work appearing once. `verse` is counted as its
    /// Bible counts, by `numbers`.
    public func lookUp(_ verse: VerseKey, numbers: VerseNumbers = .kingJames,
                       in corpus: any DatabaseReader) async throws -> [WorkMentions] {
        let verses = numbers.toKingJames(verse)
        guard !verses.isEmpty else { return [] }
        let holds = Array(repeating: "(chapter = ? AND ((first <= ? AND last >= ?) OR first = 0))",
                          count: verses.count).joined(separator: " OR ")
        let references = try await index.read { db in
            try Row.fetchAll(db, sql: """
                SELECT kind, unit_id, first, last, at FROM passage_refs
                WHERE \(holds)
                ORDER BY kind, unit_id, first, last
                """, arguments: StatementArguments(verses.flatMap { [$0.chapterKey, $0.verse, $0.verse] }))
            .map { row in
                Reference(comments: (row["kind"] as Int) == 0, unitID: row["unit_id"],
                          first: row["first"], last: row["last"], at: row["at"])
            }
        }
        guard !references.isEmpty else { return [] }
        // One read, so the works and their excerpts are of one library even
        // while a pack is being merged.
        return try await corpus.read { db in try Self.works(references, in: db) }
    }

    /// The verses related to `verse`, strongest first, in the words of the
    /// Bible whose source id is `bible`. One that Bible hasn't got is left out.
    /// Both `verse` and the references are counted as that Bible counts, by
    /// `numbers`.
    ///
    /// From OpenBible.info's cross references, which must be credited (CC BY)
    /// wherever they are shown.
    public func related(to verse: VerseKey, numbers: VerseNumbers = .kingJames, in corpus: any DatabaseReader,
                        bible: Int) async throws -> [RelatedVerse] {
        let verses = numbers.toKingJames(verse)
        guard !verses.isEmpty else { return [] }
        let links = try await index.read { db in
            try Row.fetchAll(db, sql: """
                SELECT first, last FROM verse_links
                WHERE verse IN (\(SQLList.marks(verses.count)))
                ORDER BY rank, verse
                """, arguments: StatementArguments(verses.map(\.verseKey)))
                .compactMap { Self.reference(first: $0["first"], last: $0["last"]) }
        }
        // A verse with the words of two has both their links, some of them the
        // same and some to each other.
        var seen: Set<String> = [verse.display]
        let references = links.compactMap(numbers.referenceHere).filter { seen.insert($0.display).inserted }
        guard !references.isEmpty else { return [] }
        let titles = Array(Set(references.map(\.chapterTitle)))
        return try await corpus.read { db in
            var chapters: [String: (id: Int, content: String)] = [:]
            let rows = try Row.fetchAll(db, sql: """
                SELECT id, title, content FROM content_units
                WHERE source_id = ? AND title IN (\(SQLList.marks(titles.count)))
                ORDER BY id
                """, arguments: StatementArguments([bible]) + StatementArguments(titles))
            for row in rows {
                guard let id = row.lenientInt("id"), let title = row.lenientString("title"),
                      chapters[title] == nil else { continue }
                chapters[title] = (id, row.lenientString("content") ?? "")
            }
            return references.compactMap { reference in
                guard let chapter = chapters[reference.chapterTitle],
                      let verses = reference.versesInFirstChapter else { return nil }
                let words = Self.words(ScripturePassage.verseLines(in: chapter.content, first: verses.first,
                                                                   last: verses.last, lettered: true))
                return words.isEmpty ? nil : RelatedVerse(reference: reference, unitID: chapter.id, words: words)
            }
        }
    }

    private static func reference(first: Int, last: Int) -> ScriptureReference? {
        let book = first / 1_000_000 - 1
        guard BibleBook.all.indices.contains(book) else { return nil }
        let chapter = first / 1000 % 1000, endChapter = last / 1000 % 1000
        return ScriptureReference(book: BibleBook.all[book], chapter: chapter, verse: first % 1000,
                                  endChapter: endChapter == chapter ? nil : endChapter,
                                  endVerse: last == first ? nil : last % 1000)
    }

    /// Whole verses, until there are enough for a list.
    private static func words(_ lines: String) -> String {
        var words = ""
        for line in lines.components(separatedBy: "\n") {
            let text = line.drop { $0 != "." }.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if words.utf16.count >= 240 { return words + "\u{2026}" }
            if !words.isEmpty { words += " " }
            words += text
        }
        return words
    }

    private static func works(_ references: [Reference], in db: Database) throws -> [WorkMentions] {
        let units = try Self.units(Set(references.map(\.unitID)), in: db)

        // Source id to its rows. A work that treats the verse is a commentary
        // on it even where it also cites it.
        var byWork: [Int: [Reference]] = [:]
        var commenting: Set<Int> = []
        for reference in references {
            guard let unit = units[reference.unitID] else { continue }
            if reference.comments { commenting.insert(unit.sourceID) }
            byWork[unit.sourceID, default: []].append(reference)
        }

        var works: [(work: WorkMentions, type: String)] = []
        for (source, all) in byWork {
            let isCommentary = commenting.contains(source)
            var sections: [Int: VerseMention] = [:]
            for reference in all where reference.comments == isCommentary {
                let mention = VerseMention(unitID: reference.unitID, unitTitle: units[reference.unitID]?.title,
                                           first: reference.first, last: reference.last, at: reference.at)
                if let other = sections[reference.unitID], !mention.isCloser(than: other) { continue }
                sections[reference.unitID] = mention
            }
            let ordered = sections.values.sorted {
                (units[$0.unitID]?.sequence ?? 0, $0.unitID) < (units[$1.unitID]?.sequence ?? 0, $1.unitID)
            }
            guard var best = ordered.first else { continue }
            for mention in ordered.dropFirst() where mention.isCloser(than: best) { best = mention }
            guard let unit = units[best.unitID] else { continue }

            let group: MentionGroup = if isCommentary {
                .commentaries
            } else if standards.contains(unit.type) {
                .standards
            } else if unit.type == "father" {
                .fathers
            } else {
                .others
            }
            let excerpt = try Self.excerpt(of: best, commentary: isCommentary, in: db)
            works.append((WorkMentions(group: group, sourceID: source, title: unit.work, author: unit.author,
                                       sections: ordered, best: best, excerpt: excerpt), unit.type))
        }
        return works.sorted(by: precedes).map(\.work)
    }

    private static func units(_ ids: Set<Int>, in db: Database) throws -> [Int: Unit] {
        var units: [Int: Unit] = [:]
        for some in Array(ids).chunks(ofCount: 500) {
            let rows = try Row.fetchAll(db, sql: """
                SELECT u.id, u.title, u.sequence, u.source_id, s.title AS work,
                       s.author, COALESCE(t.slug, '') AS type
                FROM content_units u
                JOIN sources s ON s.id = u.source_id
                LEFT JOIN source_types t ON t.id = s.source_type_id
                WHERE u.id IN (\(SQLList.marks(some.count)))
                """, arguments: StatementArguments(some))
            for row in rows {
                guard let id = row.lenientInt("id"), let source = row.lenientInt("source_id") else { continue }
                units[id] = Unit(title: row.lenientString("title"), sequence: row.lenientInt("sequence") ?? 0,
                                 sourceID: source, work: row.lenientString("work") ?? "",
                                 author: row.lenientString("author"), type: row.lenientString("type") ?? "")
            }
        }
        return units
    }

    /// The source types that speak for a church, in the order shown.
    private static let standards = ["creed", "confession", "catechism", "council"]

    private static func precedes(_ a: (work: WorkMentions, type: String),
                                 _ b: (work: WorkMentions, type: String)) -> Bool {
        let one = a.work, two = b.work
        if one.group != two.group {
            return place(of: one.group) < place(of: two.group)
        }
        switch one.group {
        case .commentaries:
            break
        case .standards:
            let first = standards.firstIndex(of: a.type) ?? 0, second = standards.firstIndex(of: b.type) ?? 0
            if first != second { return first < second }
        case .fathers, .others:
            if one.sections.count != two.sections.count { return one.sections.count > two.sections.count }
        }
        // By UTF-16 code unit, as Dart compares strings.
        if one.title.utf16.elementsEqual(two.title.utf16) { return one.sourceID < two.sourceID }
        return one.title.utf16.lexicographicallyPrecedes(two.title.utf16)
    }

    private static func place(of group: MentionGroup) -> Int {
        MentionGroup.allCases.firstIndex(of: group) ?? 0
    }

    private static let before = 140, length = 320

    /// The words at a mention: a commentary from where it takes up the verse,
    /// a citation with what leads up to it. SQLite counts characters where
    /// `at` counts UTF-16 units, which differ only after an emoji or a rare
    /// script's letter, and then by a few characters of an excerpt.
    private static func excerpt(of mention: VerseMention, commentary: Bool, in db: Database) throws -> String {
        let start = commentary ? mention.at : max(0, mention.at - before)
        guard let row = try Row.fetchOne(db, sql: """
            SELECT substr(content, ?, ?) AS words, length(content) AS size
            FROM content_units WHERE id = ?
            """, arguments: [start + 1, length, mention.unitID]) else { return "" }
        // Scalars, not Characters: a space before a combining mark, or the
        // "\r\n" Swift reads as one, must split here as they do in Dart.
        var words = (row.lenientString("words") ?? "").unicodeScalars[...]
        let more = start + length < (row.lenientInt("size") ?? 0)
        let cutStart = !commentary && start > 0
        if cutStart, let space = words.firstIndex(of: " ") {
            words = words[words.index(after: space)...]
        }
        if more, let space = words.lastIndex(of: " "), space > words.startIndex {
            words = words[..<space]
        }
        let joined = words.split { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" }
            .map { String($0) }
            .joined(separator: " ")
        return (cutStart ? "\u{2026}" : "") + joined + (more ? "\u{2026}" : "")
    }
}

extension Library {
    /// How the Bible `sourceID` numbers its verses, or nil where the verse
    /// sheet can't answer for it (`VerseNumbers.init(slug:)`).
    public func verseNumbers(source sourceID: Int) async throws -> VerseNumbers? {
        let slug = try await database.read { db in
            try String.fetchOne(db, sql: "SELECT slug FROM sources WHERE id = ?", arguments: [sourceID])
        }
        return VerseNumbers(slug: slug)
    }
}
