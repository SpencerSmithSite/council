import Foundation
import GRDB
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/layout/layout.json: how the Flutter reader
// (lib/src/reader/bible_layout.dart) divides a chapter into paragraphs and
// lines of poetry, reproduced by CouncilCore/Reading/BibleLayout.swift. The
// Flutter side writes and checks the same file in
// test/bible_layout_golden_test.dart; the README beside it has the format.

struct GoldenLayoutCase: Decodable, Sendable, CustomTestStringConvertible {
    struct Block: Decodable, Sendable, Equatable {
        let kind: String
        let gap: Bool
        /// Each `[segment, from, to]`.
        let pieces: [[Int]]

        init(kind: String, gap: Bool, pieces: [[Int]]) {
            self.kind = kind
            self.gap = gap
            self.pieces = pieces
        }

        /// Written as `[kind, gap, piece, …]`.
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            kind = try row.decode(String.self)
            gap = try row.decode(Bool.self)
            var pieces: [[Int]] = []
            while !row.isAtEnd { pieces.append(try row.decode([Int].self)) }
            self.pieces = pieces
        }
    }

    let id: String
    let why: String
    let content: String
    let check: String?
    let breaks: String?
    let blocks: [Block]

    var testDescription: String { id }

    var layout: ChapterLayout? {
        guard let check, let breaks else { return nil }
        return ChapterLayout(check: check, breaks: breaks)
    }
}

struct GoldenLayoutFile: Decodable {
    struct Checksum: Decodable {
        let text: String
        let checksum: String
    }

    struct Opening: Decodable {
        let title: String?
        let book: String?
        let number: Int?
    }

    let checksums: [Checksum]
    let openings: [Opening]
    let cases: [GoldenLayoutCase]
}

enum GoldenLayout {
    static let file: GoldenLayoutFile = {
        do {
            let data = try Data(contentsOf: Repo.golden("layout/layout.json"))
            return try JSONDecoder().decode(GoldenLayoutFile.self, from: data)
        } catch {
            fatalError("Could not read shared/golden/layout/layout.json: \(error)")
        }
    }()
}

@Suite("Layout golden fixture")
struct BibleLayoutGoldenTests {
    @Test func fixtureIsPresent() {
        let cases = GoldenLayout.file.cases
        #expect(!cases.isEmpty)
        #expect(Set(cases.map(\.id)).count == cases.count)
        #expect(Set(cases.flatMap(\.blocks).map(\.kind)).isSuperset(of: ["p", "m", "q", "r"]))
    }

    @Test func checksums() {
        for golden in GoldenLayout.file.checksums {
            #expect(ChapterLayout.checksum(golden.text) == golden.checksum, "\(golden.text.debugDescription)")
        }
    }

    @Test func openings() {
        for golden in GoldenLayout.file.openings {
            let opening = ChapterOpening(title: golden.title)
            #expect(opening?.book == golden.book, "\(golden.title.debugDescription)")
            #expect(opening?.number == golden.number, "\(golden.title.debugDescription)")
        }
    }

    @Test(arguments: GoldenLayout.file.cases)
    func blocks(_ golden: GoldenLayoutCase) {
        let blocks = PageBlock.blocks(of: SegmentedPassage(golden.content), content: golden.content,
                                      layout: golden.layout)
        let actual = blocks.map { block in
            GoldenLayoutCase.Block(kind: block.kind.rawValue, gap: block.gap,
                                   pieces: block.pieces.map { [$0.segment, $0.from, $0.to] })
        }
        #expect(actual == golden.blocks)
    }
}

@Suite("Bible layout files")
struct BibleLayoutFileTests {
    /// Every layout the app carries reads. Whether each is right for its
    /// Bible's text is checked by `tools/build_bible_layout.py check`, which
    /// tools/test_ingesters.py runs.
    @Test func bundledFilesRead() throws {
        let folder = Repo.asset("layout")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(files.contains { $0.lastPathComponent == "the-holy-bible-king-james-version.json" })
        for file in files {
            _ = try #require(BibleLayout(json: Data(contentsOf: file)), "\(file.lastPathComponent)")
        }
        let kingJames = try #require(BibleLayout(json: Data(
            contentsOf: folder.appending(path: "the-holy-bible-king-james-version.json"))))
        #expect(kingJames.chapter("Psalms 23")?.startsWithPoetry == true)
        #expect(kingJames.chapter("Ruth 1")?.startsWithPoetry == false)
        #expect(kingJames.chapter("Hezekiah 1") == nil)
    }

    /// Poetry that begins later in the chapter isn't what it opens with.
    @Test(arguments: [("1q 2q", true), ("1+r", true), ("2q", false), ("1.12q", false), ("1p 2q", false), ("", false)])
    func startsWithPoetry(_ breaks: String, _ want: Bool) {
        #expect(ChapterLayout(check: "", breaks: breaks).startsWithPoetry == want)
    }

    @Test func anotherFormatIsNone() {
        #expect(BibleLayout(json: Data(#"{"format":2,"chapters":{}}"#.utf8)) == nil)
        #expect(BibleLayout(json: Data("no".utf8)) == nil)
        #expect(BibleLayout(json: Data(#"{"format":1,"chapters":{}}"#.utf8)) != nil)
    }

    @Test func onlyBiblesHaveAPage() async throws {
        let corpus = try DatabaseQueue(configuration: Corpus.configuration())
        try await corpus.write { db in
            try db.execute(sql: """
                CREATE TABLE source_types (id INTEGER PRIMARY KEY, slug TEXT);
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT, source_type_id INTEGER);
                INSERT INTO source_types VALUES (1, 'scripture'), (2, 'creed');
                INSERT INTO sources VALUES (1, 'the-holy-bible-king-james-version', 1), (2, 'nicene-creed', 2);
                """)
        }
        let library = Library(database: corpus)
        #expect(try await library.bibleSlug(source: 1) == "the-holy-bible-king-james-version")
        #expect(try await library.bibleSlug(source: 2) == nil)
        #expect(try await library.bibleSlug(source: 3) == nil)
    }
}
