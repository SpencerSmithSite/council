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
        }
    }

    /// Ask has a rule of its own for the Psalms (`GreekPsalm`), which finds a
    /// passage with a verse to spare on either side. What it finds has to hold
    /// the verses that this table says. The Douay-Rheims divides the fourth
    /// psalm so differently that Ask has only the second half of two verses.
    @Test func askFindsTheSamePsalms() throws {
        try askFindsTheSamePsalms("the-holy-bible-douay-rheims-challoner-revision", in: "eng_dra_units.json",
                                  halves: ["Psalm 4:6: Psalm 4:6, not 4:8", "Psalm 4:7: Psalm 4:7, not 4:9"])
        try askFindsTheSamePsalms("the-septuagint-brenton-s-english-translation", in: "eng_Brenton_units.json",
                                  halves: [])
    }

    private func askFindsTheSamePsalms(_ slug: String, in file: String, halves: [String]) throws {
        #expect(GreekPsalm.bibles.contains(slug))
        let bible = try numbers(slug)
        let king = try psalmLengths("kjv_units.json")
        let here = try psalmLengths(file)
        let index = try #require(BibleBook.all.firstIndex { $0.name == "Psalms" })
        var checked = 0
        var apart: [String] = []
        for (psalm, length) in king.sorted(by: { $0.key < $1.key }) {
            for number in 1...length {
                let asked = GreekPsalm.of(ScriptureReference(book: BibleBook.all[index], chapter: psalm, verse: number))
                #expect(asked.count == 1)
                let one = try #require(asked.first)
                let there = one.reference.chapter
                let verse = number + (one.shift ?? (here[there] ?? 0) - length)
                for found in bible.fromKingJames(VerseKey(book: index + 1, chapter: psalm, verse: number)) {
                    checked += 1
                    if found.chapter != there || abs(found.verse - verse) > 1 {
                        apart.append("Psalm \(psalm):\(number): \(found.display), not \(there):\(verse)")
                    }
                }
            }
        }
        #expect(apart == halves, "\(slug)")
        #expect(checked > 2400)
    }

    private struct Work: Decodable {
        struct Unit: Decodable {
            let title: String?
            let content: String
        }

        let units: [Unit]
    }

    /// How many verses each psalm has in one of the Bibles the library is made
    /// from.
    private func psalmLengths(_ file: String) throws -> [Int: Int] {
        let data = try Data(contentsOf: Repo.root.appending(path: "tools/data").appending(path: file))
        let units = try JSONDecoder().decode([Work].self, from: data).flatMap(\.units)
        var lengths: [Int: Int] = [:]
        for unit in units {
            guard let title = unit.title, title.hasPrefix("Psalms "),
                  let psalm = Int(title.dropFirst("Psalms ".count)) else { continue }
            lengths[psalm] = ScripturePassage.verseCount(in: unit.content)
        }
        return lengths
    }
}
