// QuoteCheck, with the same cases as test/quote_check_test.dart, so the two
// apps give the same verdicts and labels.

import Testing
@testable import CouncilCore

struct QuoteCheckTests {
    static let athanasius = "For He was made man that we might be made God; and He manifested Himself by a body "
        + "that we might receive the idea of the unseen Father."
    static let augustine = "Great art Thou, O Lord, and greatly to be praised; great is Thy power, and Thy wisdom "
        + "infinite. Thou hast made us for Thyself, and our heart is restless, until it repose in Thee."

    private func marked(_ content: String, _ m: QuoteMatch) -> String {
        let units = Array(content.utf16)
        return String(decoding: units[m.range], as: UTF16.self)
    }

    // MARK: match

    @Test func wordForWordWhateverTheCaseAndPunctuation() {
        let m = QuoteCheck.match("made man, that we might be made God", Self.athanasius)
        #expect(m.kind == .exact)
        #expect(marked(Self.athanasius, m) == "made man that we might be made God")
    }

    @Test func accentsAndCurlyApostrophesAreIgnored() {
        #expect(QuoteCheck.match("Nicée", "the council of Nicee met").kind == .exact)
        #expect(QuoteCheck.match("God\u{2019}s grace", "it is God's grace alone").kind == .exact)
    }

    @Test func aWordDifferentIsNear() {
        let modern = QuoteCheck.match(
            "You have made us for yourself, and our heart is restless until it rests in you", Self.augustine)
        #expect(modern.kind == .partial)
        let near = QuoteCheck.match(
            "Thou hast made us for Thyself, and our heart is restless, until it rest in Thee", Self.augustine)
        #expect(near.kind == .near)
        #expect(marked(Self.augustine, near)
                == "Thou hast made us for Thyself, and our heart is restless, until it repose in Thee")
    }

    @Test func aWordLeftOutIsNear() {
        #expect(QuoteCheck.match("Great art Thou O Lord and greatly be praised", Self.augustine).kind == .near)
    }

    @Test func anOldSpellingIsNearNeverExact() {
        #expect(QuoteCheck.match("the kingdom of heauen is at hand",
                                 "Repent ye: for the kingdom of heaven is at hand.").kind == .near)
        #expect(QuoteCheck.match("our Saviour Jesus", "unto our Savior Jesus Christ").kind == .near)
    }

    @Test func shortWordsAreNotSpellingsOfEachOther() {
        #expect(QuoteCheck.match("might be made", "might he made").kind == .none)
    }

    @Test func threeInFiveInOrderIsPartial() {
        let m = QuoteCheck.match("Thou hast made us for Thyself and our heart is never at peace", Self.augustine)
        #expect(m.kind == .partial)
        #expect(marked(Self.augustine, m) == "Thou hast made us for Thyself, and our heart is")
        #expect(QuoteCheck.match(
            "Thou hast made us for Thyself and we shall never find peace anywhere else at all",
            Self.augustine).kind == .none)
    }

    @Test func theWordsScatteredAboutAreNotAMatch() {
        #expect(QuoteCheck.match("God made man", "Man is mortal. In the beginning God made all.").kind == .none)
        #expect(QuoteCheck.match("Preach the gospel at all times and if necessary use words",
                                 Self.augustine).kind == .none)
    }

    @Test func shortQuotationsAreExactOrNearOnly() {
        #expect(QuoteCheck.match("lamb of God", "the lamb of Christ").kind == .none)
        #expect(QuoteCheck.match("grace alone", "grace is alone").kind == .none)
        #expect(QuoteCheck.match("grace alone", "by grace alone we").kind == .exact)
    }

    @Test func matchingOnlyTheCheckedPrefixIsPartial() {
        let prefix = Array(repeating: "word", count: QuoteCheck.maxWords).joined(separator: " ")
        #expect(QuoteCheck.match(prefix, prefix).kind == .exact)
        #expect(QuoteCheck.match(prefix + " missing ending", prefix).kind == .partial)
    }

    @Test func fourWordsCanBeNearWithOneMissing() {
        #expect(QuoteCheck.match("thy kingdom come today", "thy kingdom come").kind == .near)
    }

    @Test func nothingToMatch() {
        #expect(QuoteCheck.match("", Self.athanasius) == .nothing)
        #expect(QuoteCheck.match("made man", "") == .nothing)
    }

    // MARK: quotations

    @Test func quotedPartsStraightOrCurly() {
        #expect(QuoteCheck.quotations("\u{201C}the bread of life\u{201D} Augustine") == ["the bread of life"])
        #expect(QuoteCheck.quotations("\"faith alone\" or \"grace alone\"") == ["faith alone", "grace alone"])
    }

    @Test func theWholeQueryWhenNothingIsQuoted() {
        #expect(QuoteCheck.quotations("the bread of life") == ["the bread of life"])
        #expect(QuoteCheck.quotations("grace").isEmpty)
        #expect(QuoteCheck.quotations("\"grace\" Luther").isEmpty)
    }

    @Test func isQuotedAndAttribution() {
        #expect(QuoteCheck.isQuoted("\"faith alone\" Luther"))
        #expect(!QuoteCheck.isQuoted("faith alone"))
        #expect(!QuoteCheck.isQuoted("say \"hi"))
        #expect(QuoteCheck.attribution("\u{201C}faith alone\u{201D} \u{2014} Luther") == "\u{2014} Luther")
        #expect(QuoteCheck.attribution("faith alone Luther") == "")
    }

    @Test func offersVerdict() {
        #expect(QuoteCheck.offersVerdict("\"faith alone\"", .none))
        #expect(QuoteCheck.offersVerdict("Be still and know that I am God", .exact))
        #expect(!QuoteCheck.offersVerdict("what does Calvin say about grace", .none))
        #expect(!QuoteCheck.offersVerdict("what does Calvin say about grace", .partial))
        #expect(!QuoteCheck.offersVerdict("lamb of God", .exact))
    }

    // MARK: namedAuthor

    static let authors = ["John Calvin", "Martin Luther", "Augustine of Hippo", "Jonathan Edwards", "John Owen",
                          "Gregory of Nyssa", "Gregory of Nazianzus"]

    @Test func aSurnameNamesItsAuthor() {
        #expect(QuoteCheck.namedAuthor("— Luther", authors: Self.authors) == "Martin Luther")
        #expect(QuoteCheck.namedAuthor("St. Augustine", authors: Self.authors) == "Augustine of Hippo")
        #expect(QuoteCheck.namedAuthor("calvin said it", authors: Self.authors) == "John Calvin")
    }

    @Test func aSharedFirstNameNamesNoOne() {
        #expect(QuoteCheck.namedAuthor("John", authors: Self.authors) == nil)
        #expect(QuoteCheck.namedAuthor("Gregory", authors: Self.authors) == nil)
        #expect(QuoteCheck.namedAuthor("", authors: Self.authors) == nil)
        #expect(QuoteCheck.namedAuthor("Francis of Assisi", authors: Self.authors) == nil)
    }

    @Test func sameAuthor() {
        #expect(QuoteCheck.sameAuthor("Calvin", "John Calvin"))
        #expect(!QuoteCheck.sameAuthor("Martin Luther", "John Calvin"))
    }

    // MARK: judge

    @Test func theBestMatchWinsThenTheEarliestWork() {
        let verdict = QuoteCheck.judge(
            "\"our heart is restless until it repose in Thee\" — Luther",
            contents: [
                "Nothing about it here.",
                "As Augustine said, our heart is restless, until it repose in Thee.",
                Self.augustine,
                "our heart is restless until it rests in Thee",
            ],
            years: ["1850", "1880", "c. 397", "1900"],
            works: [1, 2, 3, 4],
            known: ["Martin Luther", "Augustine of Hippo"])
        #expect(verdict.kind == .exact)
        #expect(verdict.index == 2)
        #expect(verdict.alsoIn == 2)
        #expect(verdict.namedAuthor == "Martin Luther")
        #expect(verdict.quote == "our heart is restless until it repose in Thee")
    }

    @Test func foundNowhere() {
        let verdict = QuoteCheck.judge("\"Preach the gospel at all times; if necessary, use words\"",
                                       contents: [Self.augustine, Self.athanasius])
        #expect(verdict.kind == .none)
        #expect(verdict.index == nil)
        #expect(verdict.alsoIn == 0)
    }

    @Test func whatItSays() {
        let found = QuoteVerdict(kind: .exact, quote: "x y", alsoIn: 3, namedAuthor: "Martin Luther")
        #expect(found.headline() == "Word for word")
        #expect(found.attributionNote("John Calvin") == "Found in John Calvin, not Martin Luther.")
        #expect(found.attributionNote("Luther") == nil)
        #expect(found.attributionNote(nil) == "Not found under Martin Luther.")
        #expect(found.alsoNote == "Also in 2 other works.")
        let partial = QuoteVerdict(kind: .partial, quote: "x y", alsoIn: 2, namedAuthor: "Martin Luther")
        #expect(partial.headline() == "Only in part")
        #expect(partial.attributionNote("John Calvin") == "Closest found in John Calvin, not Martin Luther.")
        #expect(partial.attributionNote("Luther") == nil)
        #expect(partial.attributionNote(nil) == nil)
        #expect(partial.alsoNote == "Also in 1 other work.")
        let none = QuoteVerdict(kind: .none, quote: "x y")
        #expect(none.headline() == "No match found")
        #expect(none.headline(within: "John Owen") == "No match found")
        #expect(none.explanation(within: "John Owen") == "The search did not find these words in John Owen.")
        #expect(none.alsoNote == nil)
        #expect(none.attributionNote("John Calvin") == nil)
    }

    @Test func matchAnySaysWhichQuotationMatched() {
        let m = QuoteCheck.matchAny(["faith alone", "the Word was God"], "and the Word was God.")
        #expect(m.kind == .exact)
        #expect(m.quote == 1)
    }

    @Test func years() {
        #expect(QuoteCheck.yearOf("c. 397") == 397)
        #expect(QuoteCheck.yearOf("1536–1559") == 1536)
        #expect(QuoteCheck.yearOf("4th century") == 350)
        #expect(QuoteCheck.yearOf("150 BC") == -150)
        #expect(QuoteCheck.yearOf("unknown") > 3000)
        #expect(QuoteCheck.yearOf(nil) > 3000)
    }

    // MARK: sourceWords

    private func shown(_ quote: String, _ content: String) -> String {
        QuoteCheck.sourceWords(content, QuoteCheck.match(quote, content))
    }

    static let madeGod = "He was made man that we might be made God."

    @Test func sourceWordsWordForWordWithTheirFullStop() {
        #expect(shown("our heart is restless until it repose in Thee", Self.augustine)
            == "\u{2026}our heart is restless, until it repose in Thee.")
        #expect(shown("made man that we might be made God", Self.madeGod)
            == "\u{2026}made man that we might be made God.")
    }

    @Test func sourceWordsCloseMatchReachesToTheEndsOfItsSentence() {
        #expect(shown("he was made man so that we might be made God", Self.madeGod)
            == "He was made man that we might be made God.")
        let translated = "Thou hast made us for Thyself, and our hearts are restless until they rest in You."
        let m = QuoteCheck.match("our heart is restless until it rests in thee", translated)
        #expect(m.kind == .partial)
        #expect(QuoteCheck.sourceWords(translated, m) == "\u{2026}our hearts are restless until they rest in You.")
    }

    @Test func sourceWordsNotMoreThanSixWordsAndSaysWhereItStopsShort() {
        let long = "One two three four five six seven eight nine our heart is restless until it rests in thee "
            + "and ten eleven twelve thirteen fourteen fifteen sixteen"
        let m = QuoteCheck.match("our heart is restless until it rest in thee", long)
        #expect(m.kind == .near)
        #expect(QuoteCheck.sourceWords(long, m) == "\u{2026}our heart is restless until it rests in thee\u{2026}")
    }

    @Test func sourceWordsNothingForNoMatch() {
        #expect(QuoteCheck.sourceWords(Self.madeGod, .nothing) == "")
    }
}
