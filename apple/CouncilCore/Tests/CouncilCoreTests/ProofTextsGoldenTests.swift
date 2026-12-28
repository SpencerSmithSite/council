import Foundation
import GRDB
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/proof-texts/proof-texts.json: which words of
// a confession or a catechism cite Scripture, and what they open. The Flutter
// side writes and checks the same file in test/proof_texts_golden_test.dart;
// the README beside the fixture states the rules.

private struct GoldenProofTexts: Decodable {
    struct Style: Decodable {
        let type: String?
        let slug: String?
        let style: [String]?
    }

    struct Psalm: Decodable {
        let psalm: Int
        let verse: Int?
        let kingJames: [Int?]
    }

    struct Text: Decodable {
        struct Found: Decodable, Equatable {
            let at: [Int]
            let words: String
            let label: String
            let kingJames: String?
            let references: [String]
        }

        let about: String
        let style: [String]
        let work: String?
        let text: String
        let found: [Found]
    }

    struct Bible: Decodable {
        let slug: String
        let title: String
    }

    struct Chapter: Decodable {
        let bible: String
        let id: Int
        let title: String
        let content: String
    }

    struct Passage: Decodable {
        struct Shown: Decodable, Equatable {
            let title: String
            let unit: Int
            let runs: [[String]]
        }

        let installed: [String]
        let style: [String]
        let text: String
        let bible: String?
        let chapters: [Shown]
    }

    struct Lines: Decodable {
        let lines: String
        let verses: [String]
    }

    let misprints: [String: [String]]
    let lines: [Lines]
    let styles: [Style]
    let psalms: [Psalm]
    let texts: [Text]
    let bibles: [Bible]
    let chapters: [Chapter]
    let passages: [Passage]

    static func load() throws -> GoldenProofTexts {
        try JSONDecoder().decode(GoldenProofTexts.self,
                                 from: Data(contentsOf: Repo.golden("proof-texts/proof-texts.json")))
    }
}

extension ProofTextStyle {
    fileprivate init(flags: [String], work: String? = nil) {
        self.init(commas: flags.contains("commas"), greekPsalms: flags.contains("greekPsalms"),
                  latin: flags.contains("latin"), fourKings: flags.contains("fourKings"),
                  misprints: work.flatMap { ProofTextMisprints.all[$0] } ?? [])
    }
}

@Suite struct ProofTextsGoldenTests {
    @Test func whichWorksOpenTheirCitations() throws {
        let styles = try GoldenProofTexts.load().styles
        #expect(!styles.isEmpty)
        for style in styles {
            #expect(ProofTextStyle.of(type: style.type, slug: style.slug)
                == style.style.map { ProofTextStyle(flags: $0, work: style.slug) }, "\(style.slug ?? "nil")")
        }
    }

    @Test func greekPsalmsInTheKingJamesNumbers() throws {
        let psalms = try GoldenProofTexts.load().psalms
        #expect(!psalms.isEmpty)
        for psalm in psalms {
            let found = ProofTexts.kingJamesPsalm(psalm.psalm, psalm.verse)
            #expect([found.psalm, found.verse] == psalm.kingJames, "\(psalm.psalm):\(psalm.verse ?? 0)")
        }
    }

    @Test func citations() throws {
        let texts = try GoldenProofTexts.load().texts
        #expect(!texts.isEmpty)
        for text in texts {
            let units = Array(text.text.utf16)
            let found = ProofTexts.find(in: text.text, style: ProofTextStyle(flags: text.style, work: text.work))
                .map { proof in
                GoldenProofTexts.Text.Found(
                    at: [proof.start, proof.end],
                    words: String(decoding: units[proof.start..<proof.end], as: UTF16.self),
                    label: proof.label,
                    kingJames: proof.display == proof.label ? nil : proof.display,
                    references: proof.references.map(\.display))
            }
            #expect(found == text.found, "\(text.about): \(text.text)")
        }
    }

    @Test func citationsThatPrintAWrongNumber() throws {
        let misprints = try GoldenProofTexts.load().misprints
        #expect(!misprints.isEmpty)
        #expect(ProofTextMisprints.all == misprints)
    }

    @Test func versesInAChaptersLines() throws {
        let lines = try GoldenProofTexts.load().lines
        #expect(!lines.isEmpty)
        for line in lines {
            #expect(ProofVerse.read(line.lines).map { "\($0.number) \($0.text)" } == line.verses, "\(line.lines)")
        }
    }

    @Test func theWordsTheyOpen() async throws {
        let golden = try GoldenProofTexts.load()
        #expect(!golden.passages.isEmpty)
        for passage in golden.passages {
            let library = try await library(golden, installed: passage.installed)
            let style = ProofTextStyle(flags: passage.style)
            let proof = try #require(ProofTexts.find(in: passage.text, style: style).first)
            let found = try await library.proofPassage(proof, style: style)
            #expect(found.bible?.title == passage.bible, "\(passage.text)")
            let shown = found.chapters.map { chapter in
                GoldenProofTexts.Passage.Shown(title: chapter.title, unit: chapter.unitID,
                                               runs: chapter.runs.map { $0.map { "\($0.number) \($0.text)" } })
            }
            #expect(shown == passage.chapters, "\(passage.text)")
        }
    }

    /// The fixture's library, with only the Bibles `installed`.
    private func library(_ golden: GoldenProofTexts, installed: [String]) async throws -> Library {
        let corpus = try DatabaseQueue(configuration: Corpus.configuration())
        try await corpus.write { db in
            try db.execute(sql: """
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, title TEXT);
                CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, title TEXT, content TEXT);
                """)
            for (index, bible) in golden.bibles.enumerated() where installed.contains(bible.slug) {
                try db.execute(sql: "INSERT INTO sources VALUES (?, ?, ?)",
                               arguments: [index + 1, bible.slug, bible.title])
                for chapter in golden.chapters where chapter.bible == bible.slug {
                    try db.execute(sql: "INSERT INTO content_units VALUES (?, ?, ?, ?)",
                                   arguments: [chapter.id, index + 1, chapter.title, chapter.content])
                }
            }
        }
        return Library(database: corpus)
    }

    @Test func aWorksStyleIsReadFromTheLibrary() async throws {
        let corpus = try DatabaseQueue(configuration: Corpus.configuration())
        try await corpus.write { db in
            try db.execute(sql: """
                CREATE TABLE source_types (id INTEGER PRIMARY KEY, slug TEXT);
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, source_type_id INTEGER);
                INSERT INTO source_types VALUES (1, 'confession'), (2, 'sermon');
                INSERT INTO sources VALUES (1, 'the-smalcald-articles', 1), (2, 'a-sermon', 2);
                """)
        }
        let library = Library(database: corpus)
        #expect(try await library.proofTextStyle(source: 1) == ProofTextStyle(flags: ["commas"], work: "the-smalcald-articles"))
        #expect(try await library.proofTextStyle(source: 2) == nil)
        #expect(try await library.proofTextStyle(source: 3) == nil)
    }

    @Test func aScreenReaderSaysThemInFull() throws {
        let passage = SegmentedPassage("As it is written, Rom. iii. 28, and v. 1.\n\nSee 1 Cor. 8.6; Jude 3.")
        let proofs = ProofTexts.find(in: "As it is written, Rom. iii. 28, and v. 1.\n\nSee 1 Cor. 8.6; Jude 3.",
                                     style: ProofTextStyle())
        #expect(passage.segments.map { ProofTexts.spoken($0, proofs: proofs) }
            == ["As it is written, Romans 3:28, and Romans 5:1.", "See 1 Corinthians 8:6; Jude 3."])
    }
}
