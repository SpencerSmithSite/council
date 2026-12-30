import Foundation
import GRDB
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/bibles/bibles.json: which Bibles a question
// names, the words left to search with, and the passages it is shown from them.
// The Flutter side writes and checks the same file in
// test/bibles_golden_test.dart; the README beside it says how.

private struct GoldenBibles: Decodable {
    struct Source: Decodable {
        let id: Int
        let slug: String
        let title: String
        let author: String?
    }

    struct Unit: Decodable {
        let id: Int
        let source: Int
        let title: String
        let content: String
    }

    struct Passage: Decodable, Equatable {
        let unit: Int
        let reference: String
        let verses: String?

        init(unit: Int, reference: String, verses: String?) {
            self.unit = unit
            self.reference = reference
            self.verses = verses
        }

        init(_ passage: ScripturePassage) {
            self.init(unit: passage.unitID, reference: passage.reference.display, verses: passage.verseLines)
        }
    }

    struct Ask: Decodable {
        struct Expected: Decodable {
            let bibles: [Int]
            let sourceIds: [Int]
            let words: [String]
            let passages: [Passage]
            let lacking: String
        }

        let query: String
        let within: Int?
        let expected: Expected
    }

    struct Search: Decodable {
        let text: String
        let within: Int?
        let expected: Passage?
    }

    struct Pin: Decodable {
        let question: String
        let within: Int?
        let expected: Passage?
    }

    let sources: [Source]
    let units: [Unit]
    let ask: [Ask]
    let search: [Search]
    let pin: [Pin]

    static func load() throws -> GoldenBibles {
        try JSONDecoder().decode(GoldenBibles.self, from: Data(contentsOf: Repo.golden("bibles/bibles.json")))
    }

    func scope(_ id: Int?) throws -> LibraryScope? {
        guard let id else { return nil }
        let source = try #require(sources.first { $0.id == id })
        return LibraryScope.work(ShelfSource(id: source.id, title: source.title, author: source.author,
                                             dateComposed: nil, tradition: "Other", branch: "Other", units: 1))
    }

    /// The fixture's library.
    func retrieval() throws -> Retrieval {
        let database = try DatabaseQueue()
        try database.write { db in
            try db.execute(sql: """
                CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT);
                CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT);
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, title TEXT, author TEXT, date_composed TEXT,
                    source_url TEXT, license TEXT, tradition_id INTEGER, source_type_id INTEGER);
                CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, sequence INTEGER,
                    title TEXT, unit_number INTEGER, unit_type TEXT, content TEXT);
                """)
            for source in sources {
                try db.execute(sql: "INSERT INTO sources (id, slug, title, author) VALUES (?, ?, ?, ?)",
                               arguments: [source.id, source.slug, source.title, source.author])
            }
            for unit in units {
                try db.execute(sql: """
                    INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [unit.id, unit.source, unit.id, unit.title, unit.content])
            }
        }
        return Retrieval(database: database)
    }
}

@Suite struct BiblesGoldenTests {
    @Test func questionsNameTheirBibles() async throws {
        let golden = try GoldenBibles.load()
        #expect(!golden.ask.isEmpty)
        let recogniser = EntityRecogniser(
            sources: golden.sources.sorted { $0.id < $1.id }.map { .init(id: $0.id, title: $0.title, author: $0.author) },
            traditions: [])
        for ask in golden.ask {
            // However the reader's phone types the apostrophe.
            for query in [ask.query, ask.query.replacingOccurrences(of: "'", with: "\u{2019}")] {
                let named = recogniser.recognise(query)
                #expect(named.bibles == ask.expected.bibles, "\(query)")
                #expect(named.sourceIds.sorted() == ask.expected.sourceIds, "\(query)")
                #expect(QueryShaping.scopedTerms(query, named: named) == ask.expected.words, "\(query)")
            }
        }
    }

    @Test func passagesComeFromThem() async throws {
        let golden = try GoldenBibles.load()
        let retrieval = try golden.retrieval()
        for ask in golden.ask {
            for query in [ask.query, ask.query.replacingOccurrences(of: "'", with: "\u{2019}")] {
                let passages = try await retrieval.namedScripture(query, within: golden.scope(ask.within))
                #expect(passages.map(GoldenBibles.Passage.init) == ask.expected.passages, "\(query)")
                let lacking = try await retrieval.passagesLacking(query, within: golden.scope(ask.within))
                #expect(ChatText.passagesLacking(lacking) == ask.expected.lacking, "\(query)")
            }
        }
    }

    @Test func searchGoesToThem() async throws {
        let golden = try GoldenBibles.load()
        let retrieval = try golden.retrieval()
        #expect(!golden.search.isEmpty)
        for search in golden.search {
            let passage = try await retrieval.searchedPassage(search.text, within: golden.scope(search.within))
            #expect(passage.map(GoldenBibles.Passage.init) == search.expected, "\(search.text)")
        }
    }

    @Test func pinsAreTakenFromThem() async throws {
        let golden = try GoldenBibles.load()
        let retrieval = try golden.retrieval()
        #expect(!golden.pin.isEmpty)
        for pin in golden.pin {
            let reference = try #require(ScriptureReference.findAll(pin.question).first)
            let passage = try await retrieval.passageToPin(reference, from: pin.question,
                                                           within: golden.scope(pin.within))
            #expect(passage.map(GoldenBibles.Passage.init) == pin.expected, "\(pin.question)")
        }
    }
}
