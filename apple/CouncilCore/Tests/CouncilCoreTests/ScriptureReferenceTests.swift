import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/references/references.json: the book
// table, the pattern built from it, and what `parse` and `findAll` make of
// each test string, as lib/src/services/scripture_reference.dart does. The
// Flutter side checks the same file in test/scripture_reference_test.dart.

struct GoldenReference: Decodable, Sendable, Equatable {
    let book: String
    let chapter: Int
    let verse: Int?
    let endChapter: Int?
    let endVerse: Int?
    let display: String

    init(book: String, chapter: Int, verse: Int?, endChapter: Int?, endVerse: Int?, display: String) {
        self.book = book
        self.chapter = chapter
        self.verse = verse
        self.endChapter = endChapter
        self.endVerse = endVerse
        self.display = display
    }

    init(_ reference: ScriptureReference) {
        self.init(book: reference.book.name, chapter: reference.chapter, verse: reference.verse,
                  endChapter: reference.endChapter, endVerse: reference.endVerse, display: reference.display)
    }
}

struct GoldenParseCase: Decodable, Sendable, CustomTestStringConvertible {
    let input: String
    let expected: GoldenReference?
    var testDescription: String { "parse \"\(input)\"" }
}

struct GoldenFindAllCase: Decodable, Sendable, CustomTestStringConvertible {
    let input: String
    let expected: [GoldenReference]
    var testDescription: String { "findAll \"\(input)\"" }
}

private struct GoldenReferencesFile: Decodable {
    struct Book: Decodable, Equatable {
        let name: String
        let ordinal: Int?
        let chapters: Int
        let aliases: [String]
    }

    let pattern: String
    let books: [Book]
    let parse: [GoldenParseCase]
    let findAll: [GoldenFindAllCase]
}

private let referencesGolden: GoldenReferencesFile = {
    // swiftlint:disable:next force_try
    let data = try! Data(contentsOf: Repo.golden("references/references.json"))
    // swiftlint:disable:next force_try
    return try! JSONDecoder().decode(GoldenReferencesFile.self, from: data)
}()

struct ScriptureReferenceTests {
    @Test func bookTableIsTheFixtures() {
        let books = BibleBook.all.map {
            GoldenReferencesFile.Book(name: $0.name, ordinal: $0.ordinal, chapters: $0.chapters, aliases: $0.aliases)
        }
        #expect(books == referencesGolden.books)
    }

    @Test func patternIsTheFixtures() {
        #expect(ScriptureReference.pattern == referencesGolden.pattern)
    }

    @Test(arguments: referencesGolden.parse)
    func parse(_ golden: GoldenParseCase) {
        #expect(ScriptureReference.parse(golden.input).map(GoldenReference.init) == golden.expected)
    }

    @Test(arguments: referencesGolden.findAll)
    func findAll(_ golden: GoldenFindAllCase) {
        #expect(ScriptureReference.findAll(golden.input).map(GoldenReference.init) == golden.expected)
    }

    @Test func runIntoTheNextChapterMarksToTheEndOfTheFirst() throws {
        let run = try #require(ScriptureReference.parse("Romans 3:21-4:2"))
        #expect(run.chapterTitle == "Romans 3")
        #expect(run.versesInFirstChapter?.first == 21)
        #expect(run.versesInFirstChapter?.last == nil)
        #expect(ScriptureReference.parse("Jude 5-7")?.chapterTitle == "Jude 1")
        #expect(ScriptureReference.parse("Psalm 23")?.versesInFirstChapter == nil)
    }
}
