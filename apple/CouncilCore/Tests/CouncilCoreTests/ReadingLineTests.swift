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

    /// Romans 3 (1048) opened on the Mac, as its sections reported it: on the
    /// way there the lazy stack laid out 1 Corinthians 10 to 13 (1071 to
    /// 1074) and never showed them, so nothing ever took their positions
    /// away. 1072's, with the greater top, won from then on.
    @Test func aSectionLaidOutButNeverShownIsNotTheOneBeingRead() {
        var sections = ReadingLine.Sections<Int>()
        sections.moved(1071, to: Span(top: -1409, bottom: -409))
        sections.moved(1072, to: Span(top: -409, bottom: 590))
        sections.moved(1073, to: Span(top: 590, bottom: 1590))
        #expect(sections.section(at: 1) == nil)

        sections.moved(1048, to: Span(top: -837, bottom: 355))
        sections.moved(1049, to: Span(top: 355, bottom: 1548))
        sections.appeared(1048)
        sections.appeared(1049)
        #expect(sections.section(at: 1) == 1048)
        sections.moved(1048, to: Span(top: -1300, bottom: -108))
        sections.moved(1049, to: Span(top: -108, bottom: 1085))
        #expect(sections.section(at: 1) == 1049)
    }

    /// A section is laid out before it appears, and may not move again.
    @Test func aSectionCountsFromTheMomentItAppears() {
        var sections = ReadingLine.Sections<Int>()
        sections.moved(7, to: Span(top: 0, bottom: 900))
        #expect(sections.section(at: 1) == nil)
        sections.appeared(7)
        #expect(sections.section(at: 1) == 7)
    }

    @Test func aSectionThatLeftIsForgottenUntilItIsLaidOutAgain() {
        var sections = ReadingLine.Sections<Int>()
        sections.moved(7, to: Span(top: -200, bottom: 900))
        sections.appeared(7)
        sections.left(7)
        #expect(sections.section(at: 1) == nil)
        sections.appeared(7)
        #expect(sections.section(at: 1) == nil)
        sections.moved(7, to: Span(top: -50, bottom: 1050))
        #expect(sections.section(at: 1) == 7)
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
    @Test func readingOnIntoTheNextChapterCounts() {
        var chapters = ChapterReading()
        let r1 = chapters.settled(at: 4)
        #expect(!r1)  // where the reader opened
        let r2 = chapters.settled(at: 5)
        #expect(r2)
        let r3 = chapters.settled(at: 5)
        #expect(!r3)
        let r4 = chapters.settled(at: 3)
        #expect(!r4)  // back a chapter
        let r5 = chapters.settled(at: 4)
        #expect(r5)
    }

    @Test func aJumpToTheNextChapterDoesNotCount() {
        var chapters = ChapterReading()
        _ = chapters.settled(at: 4)
        chapters.jumpBegan()
        // The wait begun before the jump ends while the jump is still
        // fetching: it neither counts nor becomes the baseline.
        let r6 = chapters.settled(at: 4)
        #expect(!r6)
        let r7 = chapters.settled(at: 5)
        #expect(!r7)
        chapters.jumpLanded(at: 5)
        let r8 = chapters.settled(at: 5)
        #expect(!r8)
        let r9 = chapters.settled(at: 6)
        #expect(r9)
    }

    @Test func aJumpThatSettlesBeforeItReturnsStillCountsTheNextChapter() {
        var chapters = ChapterReading()
        _ = chapters.settled(at: 4)
        chapters.jumpBegan()
        let r10 = chapters.settled(at: 9)
        #expect(!r10)  // the target settled first
        chapters.jumpLanded(at: 9)
        // The page stays put until the reader reads on: that counts.
        let r11 = chapters.settled(at: 10)
        #expect(r11)
    }

    @Test func overlappingJumpsMeasureFromTheLastLanding() {
        var chapters = ChapterReading()
        chapters.jumpBegan()
        chapters.jumpBegan()
        chapters.jumpLanded(at: 2)
        let r12 = chapters.settled(at: 3)
        #expect(!r12)
        chapters.jumpLanded(at: 7)
        let r13 = chapters.settled(at: 8)
        #expect(r13)
    }

    @Test func aJumpTheReaderScrolledAwayFromMeasuresFromWhereThePageSettles() {
        var chapters = ChapterReading()
        _ = chapters.settled(at: 4)
        chapters.jumpBegan()
        // The reader took over before the jump to 9 landed; the page settles
        // on 20. Neither 10 (after the unseen target) nor 20 counts.
        chapters.jumpLanded(at: nil)
        let r14 = chapters.settled(at: 20)
        #expect(!r14)
        let r15 = chapters.settled(at: 21)
        #expect(r15)
    }
}
