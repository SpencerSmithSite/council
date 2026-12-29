import Foundation
import GRDB
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/scripture-index/scripture-index.json: what
// the verse sheet finds in a small library. The Flutter side writes and checks
// the same file in test/scripture_index_golden_test.dart; the README beside
// the fixture states the rules.

private struct GoldenIndex: Decodable {
    struct Source: Decodable {
        let id: Int
        let title: String
        let author: String?
        let type: String?
    }

    struct Unit: Decodable {
        let id: Int
        let source: Int
        let sequence: Int
        let title: String?
        let content: String
    }

    struct Title: Decodable {
        let title: String?
        let verse: Int
        let numbers: String?
        let key: [Int]?
        let display: String?
    }

    struct LookUp: Decodable {
        let key: [Int]
        let numbers: String?
        let expected: [Work]
    }

    struct Work: Decodable, Equatable {
        let group: String
        let source: Int
        let title: String
        let author: String?
        let sections: [[Int]]
        let best: Int
        let bestTitle: String?
        let excerpt: String
    }

    struct Related: Decodable {
        struct Verse: Decodable, Equatable {
            let reference: String
            let unit: Int
            let words: String
        }

        let key: [Int]
        let numbers: String?
        let bible: Int
        let expected: [Verse]
    }

    let sources: [Source]
    let units: [Unit]
    let refs: [[Int]]
    let links: [[Int]]
    let related: [Related]
    let titles: [Title]
    let lookups: [LookUp]

    static func load() throws -> GoldenIndex {
        try JSONDecoder().decode(GoldenIndex.self,
                                 from: Data(contentsOf: Repo.golden("scripture-index/scripture-index.json")))
    }
}

@Suite struct ScriptureIndexGoldenTests {
    @Test func chapterTitlesBecomeVerseKeys() throws {
        for title in try GoldenIndex.load().titles {
            let key = VerseKey(unitTitle: title.title, verse: title.verse, numbers: try numbers(title.numbers))
            #expect(key.map { [$0.book, $0.chapter, $0.verse] } == title.key, "\(title.title ?? "nil")")
            #expect(key?.display == title.display)
        }
    }

    /// The fixture's library, and its index.
    private func library(_ golden: GoldenIndex) async throws -> (corpus: DatabaseQueue, index: ScriptureIndex) {
        let corpus = try DatabaseQueue(configuration: Corpus.configuration())
        try await corpus.write { db in
            try db.execute(sql: """
                CREATE TABLE source_types (id INTEGER PRIMARY KEY, slug TEXT UNIQUE);
                CREATE TABLE sources (id INTEGER PRIMARY KEY, title TEXT, author TEXT, source_type_id INTEGER);
                CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, sequence INTEGER,
                                            title TEXT, content TEXT);
                """)
            for source in golden.sources {
                if let type = source.type {
                    try db.execute(sql: "INSERT OR IGNORE INTO source_types (slug) VALUES (?)", arguments: [type])
                }
                try db.execute(sql: """
                    INSERT INTO sources VALUES (?, ?, ?, (SELECT id FROM source_types WHERE slug = ?))
                    """, arguments: [source.id, source.title, source.author, source.type])
            }
            for unit in golden.units {
                try db.execute(sql: "INSERT INTO content_units VALUES (?, ?, ?, ?, ?)",
                               arguments: [unit.id, unit.source, unit.sequence, unit.title, unit.content])
            }
        }
        let references = try DatabaseQueue()
        try await references.write { db in
            try db.execute(sql: """
                CREATE TABLE passage_refs (chapter INTEGER, first INTEGER, last INTEGER, kind INTEGER,
                                           unit_id INTEGER, at INTEGER);
                CREATE TABLE verse_links (verse INTEGER, rank INTEGER, first INTEGER, last INTEGER);
                """)
            for reference in golden.refs {
                try db.execute(sql: "INSERT INTO passage_refs VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: StatementArguments(reference))
            }
            for link in golden.links {
                try db.execute(sql: "INSERT INTO verse_links VALUES (?, ?, ?, ?)",
                               arguments: StatementArguments(link))
            }
        }
        return (corpus, ScriptureIndex(index: references))
    }

    private func numbers(_ slug: String?) throws -> VerseNumbers {
        try slug.map { try #require(VerseNumbers(slug: $0)) } ?? .kingJames
    }

    @Test func relatedVerses() async throws {
        let golden = try GoldenIndex.load()
        let (corpus, index) = try await library(golden)
        #expect(!golden.related.isEmpty)
        for related in golden.related {
            let verse = VerseKey(book: related.key[0], chapter: related.key[1], verse: related.key[2])
            let verses = try await index.related(to: verse, numbers: try numbers(related.numbers), in: corpus,
                                                 bible: related.bible).map {
                GoldenIndex.Related.Verse(reference: $0.reference.display, unit: $0.unitID, words: $0.words)
            }
            #expect(verses == related.expected, "\(related.key) in \(related.bible)")
        }
    }

    @Test func lookUps() async throws {
        let golden = try GoldenIndex.load()
        let (corpus, index) = try await library(golden)
        #expect(!golden.lookups.isEmpty)
        for lookUp in golden.lookups {
            let verse = VerseKey(book: lookUp.key[0], chapter: lookUp.key[1], verse: lookUp.key[2])
            let works = try await index.lookUp(verse, numbers: try numbers(lookUp.numbers), in: corpus).map { work in
                GoldenIndex.Work(group: work.group.rawValue, source: work.sourceID, title: work.title,
                                 author: work.author,
                                 sections: work.sections.map { [$0.unitID, $0.first, $0.last, $0.at] },
                                 best: work.best.unitID, bestTitle: work.best.unitTitle, excerpt: work.excerpt)
            }
            #expect(works == lookUp.expected, "\(lookUp.key)")
        }
    }

    /// The file the app ships opens, is the version the app expects, and finds
    /// nothing for a reader who has only the bundled Bible.
    @Test func theBundledIndexUnpacksAndAnswers() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "council-scripture-index-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = directory.appending(path: "scripture-index-0.db")
        try Data("old".utf8).write(to: old)

        let archive = Repo.asset(ScriptureIndex.bundledArchiveName)
        let index = try ScriptureIndex.open(in: directory, bundledArchive: archive)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            == ["scripture-index-\(ScriptureIndex.version).db"])

        let file = try DatabaseQueue(path: directory.appending(path: "scripture-index-\(ScriptureIndex.version).db").path)
        let version = try await file.read { try Int.fetchOne($0, sql: "PRAGMA user_version") }
        #expect(version == ScriptureIndex.version)
        let books = try await file.read {
            try Int.fetchOne($0, sql: "SELECT COUNT(DISTINCT chapter / 1000) FROM passage_refs")
        }
        #expect(books == 66)

        let verse = try #require(VerseKey(unitTitle: "Romans 3", verse: 28))
        let works = try await index.lookUp(verse, in: GoldenCorpus.database)
        #expect(works.isEmpty)
        let bible = try #require(try await GoldenCorpus.database.read {
            try Int.fetchOne($0, sql: "SELECT id FROM sources WHERE slug = ?",
                             arguments: [ScripturePassage.kjvSourceSlug])
        })
        let related = try await index.related(to: verse, in: GoldenCorpus.database, bible: bible)
        #expect(related.contains { $0.reference.display == "Galatians 2:16" })
    }

    @Test func onlyBiblesWhoseVersesAreMatched() async throws {
        let corpus = try DatabaseQueue(configuration: Corpus.configuration())
        try await corpus.write { db in
            try db.execute(sql: """
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT);
                INSERT INTO sources VALUES (1, 'the-holy-bible-king-james-version'),
                    (2, 'the-holy-bible-world-english-bible'),
                    (3, 'the-westminster-confession-of-faith');
                """)
        }
        let library = Library(database: corpus)
        #expect(try await library.verseNumbers(source: 1) == .kingJames)
        #expect(try await library.verseNumbers(source: 2) == VerseNumbers(slug: "the-holy-bible-world-english-bible"))
        #expect(try await library.verseNumbers(source: 3) == nil)
        #expect(try await library.verseNumbers(source: 4) == nil)
    }
}
