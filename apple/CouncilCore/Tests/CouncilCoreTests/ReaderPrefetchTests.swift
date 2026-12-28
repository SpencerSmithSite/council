import Testing
@testable import CouncilCore

@Suite struct ReaderPrefetchTests {
    private func window(_ index: Int, of lengths: [Int?]) -> ClosedRange<Int>? {
        ReaderPrefetch.window(around: index, count: lengths.count, length: { lengths[$0] })
    }

    @Test func chaptersOfScriptureKeepTheFewest() {
        #expect(window(50, of: Array(repeating: 3_400, count: 100)) == 47...56)
    }

    /// Three catechism answers are a few lines: scrolling up met sections
    /// whose text hadn't come.
    @Test func shortSectionsReachFurther() throws {
        let range = try #require(window(50, of: Array(repeating: 250, count: 100)))
        // 400 a section with its title: 20 make 8,000 and 30 make 12,000.
        #expect(range == 30...80)
    }

    @Test func oneLineSectionsStopAtTheMost() {
        #expect(window(100, of: Array(repeating: 1, count: 300)) == 60...140)
    }

    @Test func theWindowStopsAtTheEndsOfTheWork() {
        let short = Array(repeating: Optional(250), count: 10)
        #expect(window(0, of: short) == 0...9)
        #expect(window(9, of: short) == 0...9)
        #expect(window(10, of: short) == nil)
        #expect(window(0, of: []) == nil)
    }

    @Test func unknownLengthsReadAsChapters() {
        #expect(window(50, of: Array(repeating: nil, count: 100)) == 47...56)
    }

    @Test func heightFollowsLengthWidthAndType() {
        func height(_ characters: Int, width: Double, line: Double = 24) -> Double {
            ReaderPrefetch.height(characters: characters, advance: 8, lineHeight: line, width: width)
        }
        // 420 points at 8 a character, less half a word: 50 to the line.
        #expect(height(5_000, width: 420) == 2_400)
        #expect(height(5_000, width: 420, line: 30) == 3_000)
        #expect(height(5_000, width: 220) > height(5_000, width: 420))
        #expect(height(0, width: 420) == 24)
        #expect(height(100, width: 0) == 24)
    }
}
