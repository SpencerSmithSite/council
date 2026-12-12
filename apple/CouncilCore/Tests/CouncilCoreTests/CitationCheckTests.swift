// CitationCheck, with the same cases as test/citation_check_test.dart, so the
// two apps flag the same answers.

import Testing
@testable import CouncilCore

struct CitationCheckTests {
    // MARK: outOfRange

    @Test func everyMarkerInRangeReportsNothing() {
        #expect(CitationCheck.outOfRange("Grace precedes [1]. So [2, 3].", sourceCount: 3).isEmpty)
    }

    @Test func aNumberPastTheSourceCount() {
        #expect(CitationCheck.outOfRange("The Council of Orange affirmed it [7].", sourceCount: 6) == [7])
    }

    @Test func zeroIsNeverASource() {
        #expect(CitationCheck.outOfRange("As stated [0].", sourceCount: 6) == [0])
    }

    @Test func listsAndRangesEachNumberOnItsOwnSortedOnce() {
        #expect(CitationCheck.outOfRange("See [2, 9] and [1-8], [3–9] and [9][4].", sourceCount: 6) == [8, 9])
    }

    @Test func noSourcesNothingToCheckAgainst() {
        #expect(CitationCheck.outOfRange("Something [3].", sourceCount: 0).isEmpty)
    }

    @Test func notMarkers() {
        #expect(CitationCheck.outOfRange(#"\[9] ![9] [9](https://x) [a9] [9a] [] [ ]"#, sourceCount: 2).isEmpty)
        #expect(CitationCheck.outOfRange("[9]: https://x", sourceCount: 2).isEmpty)
    }

    @Test func codeIsLeftAlone() {
        let answer = "Inline `[9]` and ``a [8] b`` here [1].\n"
            + "```\n[7]\n```\n"
            + "~~~\n[6]\n~~~\n"
            + "After [5]."
        #expect(CitationCheck.outOfRange(answer, sourceCount: 2) == [5])
    }

    @Test func anUnclosedFenceHidesTheRest() {
        #expect(CitationCheck.outOfRange("[1]\n```\n[9]", sourceCount: 2).isEmpty)
    }

    @Test func yearsInBracketsAreNotCitations() {
        #expect(CitationCheck.outOfRange("The schism [1054] split them [1].", sourceCount: 2).isEmpty)
    }

    @Test func aMarkerAtTheEndOfALineAndOneUnclosed() {
        #expect(CitationCheck.outOfRange("Ends here [4]\nThen [5", sourceCount: 3) == [4])
    }

    @Test func windowsLineEndsStillEndAFence() {
        #expect(CitationCheck.outOfRange("```\r\n[9]\r\n```\r\nAfter [5].", sourceCount: 2) == [5])
    }

    // MARK: notice

    @Test func noticeForNone() {
        #expect(CitationCheck.notice([], sourceCount: 6) == nil)
    }

    @Test func noticeForOne() {
        #expect(CitationCheck.notice([7], sourceCount: 6)
            == "This answer cites [7], but it was given only 6 sources. "
            + "Treat the statement marked [7] as unsupported.")
    }

    @Test func noticeForTwoOverOneSource() {
        #expect(CitationCheck.notice([2, 3], sourceCount: 1)
            == "This answer cites [2] and [3], but it was given only 1 source. "
            + "Treat the statements marked [2] and [3] as unsupported.")
    }

    @Test func noticeForThree() {
        #expect(CitationCheck.notice([7, 8, 9], sourceCount: 6)
            == "This answer cites [7], [8] and [9], but it was given only 6 sources. "
            + "Treat the statements marked [7], [8] and [9] as unsupported.")
    }

    // MARK: The prompt

    @Test func theSystemPromptNoLongerInvitesOutsideKnowledge() {
        #expect(!ChatPrompt.systemPrompt.contains("Church Fathers"))
        #expect(!ChatPrompt.systemPrompt.contains("dates and attributions"))
        #expect(ChatPrompt.systemPrompt.contains("answer only from"))
    }

    @Test func theClosingInstructionNamesTheRange() {
        #expect(ChatPrompt.closingInstruction(sourceCount: 1).hasPrefix("Answer only from source [1] above"))
        #expect(ChatPrompt.closingInstruction(sourceCount: 6).hasPrefix("Answer only from sources [1] to [6] above"))
    }
}
