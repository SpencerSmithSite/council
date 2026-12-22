import Testing
@testable import CouncilCore

@Suite struct ReadingLineTests {
    private typealias Span = ReadingLine.Span

    @Test func theSectionAcrossTheLineIsTheOneBeingRead() {
        let spans: [Int: Span] = [1: Span(top: -900, bottom: -10),
                                  2: Span(top: -10, bottom: 600),
                                  3: Span(top: 600, bottom: 1500)]
        #expect(ReadingLine.section(at: 1, in: spans) == 2)
    }

    /// The Prayer Book case: "Morning Prayer (part 2)" crossed the line for a
    /// moment while text arrived above, and the section already at the top
    /// never reported again, so the title bar kept the earlier name. Asked
    /// from the spans as they now stand, the answer follows the page.
    @Test func aSectionAlreadyAcrossTheLineIsFoundAfterItsNeighboursGrow() {
        var spans: [Int: Span] = [10: Span(top: -40, bottom: 860),
                                  11: Span(top: 860, bottom: 1760)]
        #expect(ReadingLine.section(at: 1, in: spans) == 10)
        // Section 10's text arrives at its real, shorter height; 11 moves up
        // and is now across the line, without ever *starting* to cross it in
        // a frame of its own.
        spans[10] = Span(top: -2400, bottom: -200)
        spans[11] = Span(top: -200, bottom: 2900)
        #expect(ReadingLine.section(at: 1, in: spans) == 11)
    }

    @Test func aGapMidLayoutFallsToTheLowestSectionStartingAbove() {
        let spans: [Int: Span] = [1: Span(top: -3000, bottom: -2000),
                                  2: Span(top: -1200, bottom: -100)]
        #expect(ReadingLine.section(at: 1, in: spans) == 2)
    }

    @Test func nothingAboveTheLineLeavesTheCallerWhereItWas() {
        let spans: [Int: Span] = [5: Span(top: 40, bottom: 900)]
        #expect(ReadingLine.section(at: 1, in: spans) == nil)
        #expect(ReadingLine.section(at: 1, in: [Int: Span]()) == nil)
    }

    @Test func overlappingSpansDuringLayoutGoToTheLaterSection() {
        let spans: [Int: Span] = [1: Span(top: -500, bottom: 300),
                                  2: Span(top: -20, bottom: 800)]
        #expect(ReadingLine.section(at: 1, in: spans) == 2)
    }
}

@MainActor
@Suite struct ReadingPlaceTests {
    final class Page {
        var section: Int?
        init(_ section: Int?) { self.section = section }
    }

    /// The link case: the wait begins on a section passed on the way, and
    /// the page lands on another before it ends. The landing is saved.
    @Test func thePlaceSavedIsWhereThePageIsWhenTheWaitEnds() async {
        let page = Page(72)
        let wait = Task { await ReadingPlace.settled(after: .milliseconds(200)) { page.section } }
        try? await Task.sleep(for: .milliseconds(20))
        page.section = 85
        #expect(await wait.value == 85)
    }

    @Test func aCancelledWaitSavesNothing() async {
        let wait = Task { await ReadingPlace.settled(after: .seconds(5)) { 85 } }
        wait.cancel()
        #expect(await wait.value == nil)
    }
}

/// When reading on counts as finishing a chapter (the widgets' streak).
@Suite struct ChapterReadingTests {
    /// `#expect` can't call a mutating method itself, so each settle goes
    /// through here.
    private func settles(_ chapters: inout ChapterReading, at index: Int) -> Bool {
        chapters.settled(at: index)
    }

    @Test func readingOnIntoTheNextChapterCounts() {
        var chapters = ChapterReading()
        #expect(!settles(&chapters, at: 4))  // where the reader opened
        #expect(settles(&chapters, at: 5))
        #expect(!settles(&chapters, at: 5))
        #expect(!settles(&chapters, at: 3))  // back a chapter
        #expect(settles(&chapters, at: 4))
    }

    @Test func aJumpToTheNextChapterDoesNotCount() {
        var chapters = ChapterReading()
        _ = chapters.settled(at: 4)
        chapters.jumpBegan()
        // The wait begun before the jump ends while the jump is still
        // fetching: it neither counts nor becomes the baseline.
        #expect(!settles(&chapters, at: 4))
        #expect(!settles(&chapters, at: 5))
        chapters.jumpLanded(at: 5)
        #expect(!settles(&chapters, at: 5))
        #expect(settles(&chapters, at: 6))
    }

    @Test func aJumpThatSettlesBeforeItReturnsStillCountsTheNextChapter() {
        var chapters = ChapterReading()
        _ = chapters.settled(at: 4)
        chapters.jumpBegan()
        #expect(!settles(&chapters, at: 9))  // the target settled first
        chapters.jumpLanded(at: 9)
        // The page stays put until the reader reads on: that counts.
        #expect(settles(&chapters, at: 10))
    }

    @Test func overlappingJumpsMeasureFromTheLastLanding() {
        var chapters = ChapterReading()
        chapters.jumpBegan()
        chapters.jumpBegan()
        chapters.jumpLanded(at: 2)
        #expect(!settles(&chapters, at: 3))
        chapters.jumpLanded(at: 7)
        #expect(settles(&chapters, at: 8))
    }
}
