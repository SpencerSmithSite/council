// AskQuoteCheck, with the same cases as test/ask_quote_check_test.dart, so
// the two apps label Ask's citations and answer a quoted question alike.

import Testing
@testable import CouncilCore

struct AskQuoteCheckTests {
    static let line = "our heart is restless until it repose in Thee"

    static func row(_ id: Int, _ source: Int, _ content: String, author: String? = nil, title: String? = nil,
                    date: String? = nil) -> ContentUnitRow {
        ContentUnitRow(id: id, sourceId: source, unitType: nil, unitNumber: nil, title: nil, content: content,
                       parentId: nil, sequence: nil, provenance: nil, sourceTitle: title, sourceAuthor: author,
                       dateComposed: date, sourceURL: nil, license: nil, tradition: nil, sourceType: nil, rank: nil)
    }

    static let spurgeon = row(1, 1, "As the old saint said, our heart is restless until it repose in Thee, "
        + "and so it is with every soul.", author: "Charles Spurgeon", title: "Sermons", date: "1880")
    static let augustine = row(2, 2, "Great art Thou, O Lord, and greatly to be praised. Thou hast made us "
        + "for Thyself, and our heart is restless, until it repose in Thee.", author: "Augustine of Hippo",
        title: "The Confessions", date: "c. 397")
    static let luther = row(3, 3, "The heart is never restless where the Word is heard.", author: "Martin Luther",
                            title: "Table Talk", date: "1566")
    static let topical = (10..<16).map { row($0, $0, "Passage \($0) on rest and the restless soul.", date: "1700") }
    static let known = ["Charles Spurgeon", "Augustine of Hippo", "Martin Luther"]

    // MARK: lookupQuery

    @Test func aQuotedLineIsLookedUpAsSearchWouldLookItUp() {
        #expect(AskQuoteCheck.lookupQuery("Did Luther say \"\(Self.line)\"?") == "\"\(Self.line)\"")
        #expect(AskQuoteCheck.lookupQuery("Who wrote \u{201C}Here I stand\u{201D}?") == "\"Here I stand\"")
    }

    @Test func nothingToLookUpWithoutQuoteMarksOrWithOneWord() {
        #expect(AskQuoteCheck.lookupQuery("What is grace?") == nil)
        #expect(AskQuoteCheck.lookupQuery("What does \"grace\" mean?") == nil)
    }

    // MARK: plan

    @Test func aQuotedLineRetrievalMissedLeadsThePassages() {
        let plan = AskQuoteCheck.plan(question: "Did Luther really say \"\(Self.line)\"?", retrieved: Self.topical,
                                      lookup: [Self.spurgeon, Self.augustine, Self.luther], known: Self.known)
        // Augustine's, the earliest work that holds it, leads; there are
        // still six, the last of retrieval's dropped.
        #expect(plan.retrieved.map(\.id) == [2, 10, 11, 12, 13, 14])
        #expect(plan.matches == [.exact, .none, .none, .none, .none, .none])
        let verdict = plan.verdict!
        #expect(verdict.kind == .exact)
        #expect(verdict.quote == Self.line)
        #expect(verdict.citation == 0)
        #expect(verdict.words == "\u{2026}our heart is restless, until it repose in Thee.")
        #expect(verdict.alsoIn == 2)
        #expect(verdict.namedAuthor == "Martin Luther")
        #expect(verdict.headline == "Word for word")
        #expect(verdict.verdict.attributionNote("Augustine of Hippo")
            == "Found in Augustine of Hippo, not Martin Luther.")
    }

    @Test func aPassageRetrievalAlreadyHoldsTheLineInStaysWhereItIs() {
        let plan = AskQuoteCheck.plan(question: "\"\(Self.line)\"",
                                      retrieved: [Self.topical[0], Self.augustine, Self.topical[1]],
                                      lookup: [Self.augustine, Self.spurgeon])
        #expect(plan.retrieved.map(\.id) == [10, 2, 11])
        #expect(plan.matches == [.none, .exact, .none])
        #expect(plan.verdict?.citation == 1)
        #expect(plan.verdict?.namedAuthor == nil)
    }

    @Test func thePinnedPassageIsTheFirstCitation() {
        let plan = AskQuoteCheck.plan(
            question: "Is \"\(Self.line)\" Augustine?", retrieved: Array(Self.topical.prefix(2)),
            lookup: [Self.augustine],
            pinned: PinnedPassage(contentUnitId: 99, quote: "Thou hast made us for Thyself.", reference: ""),
            known: Self.known)
        #expect(plan.retrieved.map(\.id) == [2, 10, 11])
        #expect(plan.matches == [.none, .exact, .none, .none])
        #expect(plan.verdict?.citation == 1)
        // Named, and his: no note.
        #expect(plan.verdict?.namedAuthor == "Augustine of Hippo")
        #expect(plan.verdict?.verdict.attributionNote("Augustine of Hippo") == nil)
    }

    @Test func aQuotedLineFoundNowhereSaysSoAndChangesNothing() {
        let plan = AskQuoteCheck.plan(question: "Who said \u{201C}Here I stand, I can do no other\u{201D}?",
                                      retrieved: Self.topical, lookup: [Self.luther], within: "Martin Luther")
        #expect(plan.retrieved == Self.topical)
        let verdict = plan.verdict!
        #expect(verdict.kind == .none)
        #expect(verdict.citation == nil)
        #expect(verdict.words == nil)
        #expect(!verdict.found)
        #expect(verdict.headline == "Not in Martin Luther")
    }

    @Test func aQuestionAboutATopicGetsNoVerdictAndNoLabels() {
        let plan = AskQuoteCheck.plan(question: "Why is the heart restless?", retrieved: [Self.spurgeon, Self.luther])
        #expect(plan.verdict == nil)
        #expect(plan.matches == [.none, .none])
        #expect(plan.retrieved.map(\.id) == [1, 3])
    }

    @Test func aPastedLineRetrievalFoundGetsAVerdict() {
        let plan = AskQuoteCheck.plan(question: Self.line, retrieved: [Self.luther, Self.spurgeon])
        #expect(plan.matches == [.none, .exact])
        #expect(plan.verdict?.kind == .exact)
        #expect(plan.verdict?.citation == 1)
        #expect(plan.verdict?.words == "\u{2026}our heart is restless until it repose in Thee\u{2026}")
    }

    @Test func oneWordHasNothingToCheck() {
        let plan = AskQuoteCheck.plan(question: "Grace?", retrieved: [Self.spurgeon])
        #expect(plan.matches == nil)
        #expect(plan.verdict == nil)
    }

    // MARK: excerpt

    @Test func aShortPassageIsGivenWhole() {
        let content = Self.augustine.content
        #expect(AskQuoteCheck.excerpt(content, QuoteCheck.match(Self.line, content)) == content)
    }

    @Test func aLongOneFromTheSentenceTheLineIsIn() {
        let before = String(repeating: "Lorem ipsum dolor sit amet. ", count: 30)
        let after = String(repeating: " Consectetur adipiscing elit sed do.", count: 60)
        let content = before + "Thou hast made us for Thyself, and \(Self.line)." + after
        let excerpt = AskQuoteCheck.excerpt(content, QuoteCheck.match(Self.line, content))
        #expect(excerpt.hasPrefix("\u{2026}Thou hast made us for Thyself, and \(Self.line)."))
        #expect(excerpt.hasSuffix("\u{2026}"))
        #expect(excerpt.utf16.count <= AskQuoteCheck.excerptLength + 2)
        #expect(!excerpt.dropLast().hasSuffix(" "))
    }

    @Test func noSentenceStartNearbyFromTheWordsThemselves() {
        let content = String(repeating: "word ", count: 100) + Self.line + String(repeating: " more", count: 300)
        let excerpt = AskQuoteCheck.excerpt(content, QuoteCheck.match(Self.line, content))
        #expect(excerpt.hasPrefix("\u{2026}\(Self.line) more"))
    }

    // MARK: stored with the citations

    static let verdict = AskQuoteVerdict(kind: .near, quote: line, citation: 0,
                                         words: "our heart is restless, until it repose in Thee", alsoIn: 1,
                                         namedAuthor: "Martin Luther")

    @Test func labelsAndTheVerdictOnlyWhenSet() {
        let citations = Citation.labelled([Citation(contentId: 2, source: "The Confessions"),
                                           Citation(contentId: 10, source: "Sermons")],
                                          matches: [.near, .none], verdict: Self.verdict)
        #expect(Citation.jsonText(citations) == """
            [{"contentId":2,"source":"The Confessions","author":null,"tradition":null,"sourceUrl":null,\
            "match":"near","quoteCheck":{"kind":"near","quote":"\(Self.line)","citation":0,"words":\
            "our heart is restless, until it repose in Thee","alsoIn":1,"namedAuthor":"Martin Luther"}},\
            {"contentId":10,"source":"Sermons","author":null,"tradition":null,"sourceUrl":null}]
            """)
    }

    @Test func readBack() {
        let citations = Citation.labelled([Citation(contentId: 2, source: "The Confessions")], matches: [.near],
                                          verdict: Self.verdict)
        let back = Citation.decode(jsonText: Citation.jsonText(citations))!.first!
        #expect(back.match == .near)
        #expect(back.quoteCheck == Self.verdict)
        #expect(back.quoteCheck?.within == nil)
    }

    @Test func olderCitationsAndOnesThisBuildCannotReadHaveNeither() {
        let old = Citation.decode(jsonText: #"[{"contentId":2,"source":"The Confessions","author":null}]"#)!.first!
        #expect(old.match == nil)
        #expect(old.quoteCheck == nil)
        let odd = Citation.decode(jsonText: #"""
            [{"contentId":2,"source":"The Confessions","match":"loose","quoteCheck":{"kind":"exact"}}]
            """#)!.first!
        #expect(odd.match == nil)
        #expect(odd.quoteCheck == nil)
    }
}
