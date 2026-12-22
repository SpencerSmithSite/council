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
