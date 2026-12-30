import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/verse-numbers/verse-numbers.json: which King
// James verse another Bible's verse is. The Flutter side writes and checks the
// same file in test/verse_numbers_golden_test.dart; the README beside the
// fixture states the rules.

private struct GoldenNumbers: Decodable {
    struct Bible: Decodable {
        let slug: String
        let offered: Bool
    }

    struct Verse: Decodable {
        let bible: String
        let verse: [Int]
        let kingJames: [[Int]]
        let display: String?
    }

    struct KingJamesVerse: Decodable {
        let bible: String
        let verse: [Int]
        let here: [[Int]]
    }

    struct Reference: Decodable {
        let bible: String
        let reference: String
        let here: String?
        let passages: [String]
    }

    let bibles: [Bible]
    let verses: [Verse]
    let kingJames: [KingJamesVerse]
    let references: [Reference]

    static func load() throws -> GoldenNumbers {
        try JSONDecoder().decode(GoldenNumbers.self,
                                 from: Data(contentsOf: Repo.golden("verse-numbers/verse-numbers.json")))
    }
}

@Suite struct VerseNumbersGoldenTests {
    private func numbers(_ slug: String) throws -> VerseNumbers {
        try #require(VerseNumbers(slug: slug))
    }

    private func verse(_ key: [Int]) -> VerseKey {
        VerseKey(book: key[0], chapter: key[1], verse: key[2])
    }

    private func keys(_ verses: [VerseKey]) -> [[Int]] {
        verses.map { [$0.book, $0.chapter, $0.verse] }
    }

    @Test func bibles() throws {
        let golden = try GoldenNumbers.load()
        #expect(!golden.bibles.isEmpty)
        for bible in golden.bibles {
            #expect((VerseNumbers(slug: bible.slug) != nil) == bible.offered, "\(bible.slug)")
        }
        #expect(VerseNumbers(slug: nil) == nil)
    }

    @Test func versesToTheKingJames() throws {
        let golden = try GoldenNumbers.load()
        #expect(!golden.verses.isEmpty)
        for entry in golden.verses {
            let bible = try numbers(entry.bible)
            #expect(keys(bible.toKingJames(verse(entry.verse))) == entry.kingJames, "\(entry.verse) in \(entry.bible)")
            #expect(bible.kingJamesDisplay(verse(entry.verse)) == entry.display, "\(entry.verse) in \(entry.bible)")
        }
    }

    @Test func versesFromTheKingJames() throws {
        let golden = try GoldenNumbers.load()
        #expect(!golden.kingJames.isEmpty)
        for entry in golden.kingJames {
            let here = try numbers(entry.bible).fromKingJames(verse(entry.verse))
            #expect(keys(here) == entry.here, "\(entry.verse) in \(entry.bible)")
        }
    }

    @Test func references() throws {
        let golden = try GoldenNumbers.load()
        #expect(!golden.references.isEmpty)
        for entry in golden.references {
            let reference = try #require(ScriptureReference.parse(entry.reference))
            #expect(try numbers(entry.bible).referenceHere(reference)?.display == entry.here,
                    "\(entry.reference) in \(entry.bible)")
            #expect(try numbers(entry.bible).passagesHere(reference).map(\.display) == entry.passages,
                    "\(entry.reference) in \(entry.bible)")
        }
    }
}
