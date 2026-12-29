import Foundation
import GRDB
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/pasted/pasted.json: which passage a question
// has pasted into it, whom the rest of it names, and what Ask answers from.
// The Flutter side writes and checks the same file in
// test/pasted_text_golden_test.dart; the README beside it says how.

private struct GoldenPasted: Decodable {
    struct Tradition: Decodable {
        let id: Int
        let name: String
    }

    struct Source: Decodable {
        let id: Int
        let slug: String
        let title: String
        let author: String?
        let date_composed: String?
        let tradition_id: Int
    }

    struct Unit: Decodable {
        let id: Int
        let source: Int
        let title: String
        let content: String
    }

    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        struct Cover: Decodable, Sendable, Equatable {
            let unit: Int
            let words: [[Int]]
            let counted: [[Int]]
            let start: Int
            let end: Int
        }

        struct Row: Decodable, Sendable, Equatable {
            let unit: Int
            let askedAbout: Bool
            let length: Int
            let head: String
        }

        struct Expected: Decodable, Sendable {
            let probes: [String]
            let covers: [Cover]
            let chosen: [Int]
            let own: String
            let all: String
            let names: [String]
            let bibles: [String]
            let absent: [String]?
            let ask: [Row]
        }

        let why: String
        let question: String
        let within: Int?
        let expected: Expected

        var testDescription: String { why }
    }

    let traditions: [Tradition]
    let sources: [Source]
    let units: [Unit]
    let cases: [Case]

    static func load() throws -> GoldenPasted {
        try JSONDecoder().decode(GoldenPasted.self, from: Data(contentsOf: Repo.golden("pasted/pasted.json")))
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
                CREATE TABLE tags (id INTEGER PRIMARY KEY, slug TEXT, name TEXT);
                CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER);
                CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, content_unit_id INTEGER, sequence INTEGER,
                    char_start INTEGER, char_end INTEGER);
                CREATE VIRTUAL TABLE content_fts USING fts5(content, title, content=content_units, content_rowid=id);
                """)
            for tradition in traditions {
                try db.execute(sql: "INSERT INTO traditions (id, name) VALUES (?, ?)",
                               arguments: [tradition.id, tradition.name])
            }
            for source in sources {
                try db.execute(sql: """
                    INSERT INTO sources (id, slug, title, author, date_composed, tradition_id)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [source.id, source.slug, source.title, source.author, source.date_composed,
                                     source.tradition_id])
            }
            for unit in units {
                try db.execute(sql: """
                    INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [unit.id, unit.source, unit.id, unit.title, unit.content])
            }
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
        }
        return Retrieval(database: database)
    }
}

/// Ascending numbers as inclusive runs.
private func runs(_ numbers: [Int]) -> [[Int]] {
    var found: [[Int]] = []
    for n in numbers {
        if let last = found.last, last[1] == n - 1 {
            found[found.count - 1][1] = n
        } else {
            found.append([n, n])
        }
    }
    return found
}

/// Every letter's small one, and what makes a word, as Dart has them
/// (shared/golden/pasted/letters.json).
private struct GoldenLetters: Decodable {
    let small: [[Int]]
    let words: [[Int]]
}

@Suite struct PastedTextGoldenTests {
    @Test func lettersAreDarts() throws {
        let golden = try JSONDecoder().decode(
            GoldenLetters.self, from: Data(contentsOf: Repo.golden("pasted/letters.json")))
        var small: [Int: Int] = [:]
        for range in golden.small {
            for code in stride(from: range[0], through: range[1], by: range[2]) { small[code] = code + range[3] }
        }
        var words = Set<Int>()
        for range in golden.words { words.formUnion(range[0]...range[1]) }
        var differing: [String] = []
        for code in 0...0x10FFFF {
            guard let scalar = Unicode.Scalar(UInt32(code)) else { continue }
            if Int(DartText.lowercased(scalar).value) != small[code] ?? code
                || QuoteCheck.isWordScalar(scalar) != words.contains(code) {
                differing.append(String(code, radix: 16))
            }
        }
        #expect(differing.isEmpty, "\(differing.count): \(differing.prefix(40))")
    }

    @Test func thePassageIsTold() async throws {
        let golden = try GoldenPasted.load()
        #expect(!golden.cases.isEmpty)
        let recogniser = try await golden.retrieval().recogniser()
        let dates = Dictionary(uniqueKeysWithValues: golden.sources.map { ($0.id, $0.date_composed) })
        for item in golden.cases {
            #expect(PastedText.probes(item.question) == item.expected.probes, "\(item.why)")

            var covers: [(id: Int, date: String?, cover: PastedCover)] = []
            for unit in golden.units {
                guard let cover = PastedText.cover(item.question, unit.content) else { continue }
                covers.append((id: unit.id, date: dates[unit.source] ?? nil, cover: cover))
            }
            #expect(covers.map {
                GoldenPasted.Case.Cover(unit: $0.id, words: runs($0.cover.words), counted: runs($0.cover.counted),
                                        start: $0.cover.start, end: $0.cover.end)
            } == item.expected.covers, "\(item.why)")

            let chosen = PastedText.choose(covers)
            #expect(chosen == item.expected.chosen, "\(item.why)")

            let words = PastedText.ownWords(item.question, chosen.compactMap { id in
                covers.first { $0.id == id }?.cover
            })
            #expect(DartText.equal(words.own, item.expected.own), "\(item.why): \(words.own)")
            #expect(DartText.equal(words.all, item.expected.all), "\(item.why): \(words.all)")
            #expect(PastedText.named(recogniser, words).labels == item.expected.names, "\(item.why)")
        }
    }

    @Test func askAnswersFromIt() async throws {
        let golden = try GoldenPasted.load()
        let retrieval = try golden.retrieval()
        for item in golden.cases {
            let rows = try await retrieval.searchForRAG(item.question, limit: 6, within: golden.scope(item.within))
            #expect(rows.map {
                GoldenPasted.Case.Row(unit: $0.id, askedAbout: $0.isAskedAbout, length: $0.content.utf16.count,
                                      head: String(decoding: Array($0.content.utf16.prefix(60)), as: UTF16.self))
            } == item.expected.ask, "\(item.why)")
            let bibles = try await retrieval.biblesAnswering(item.question)
            #expect(bibles == item.expected.bibles, "\(item.why)")
            let absent = try await retrieval.passageNotFound(item.question, within: golden.scope(item.within))
            #expect(absent?.passages == item.expected.absent, "\(item.why)")
        }
    }
}
