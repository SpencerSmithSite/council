// Port of lib/src/services/proof_texts.dart.
//
// Golden fixture: shared/golden/proof-texts/proof-texts.json, written by
// test/proof_texts_golden_test.dart and checked here by ProofTextsGoldenTests.
// Its README states the rules.
//
// Finding the places in Scripture that a confession or a catechism cites, so
// that a reader can tap one and read it (issue 244). The works write them
// every way there is: "Rom. iii. 28", "Matthew 22:37-40", "1 Cor. 8.6",
// "John 14, 23", "chap. xiv. 15" after Acts was named, "ver. 5" after its
// chapter was. Nothing is stored about them and no text is changed: they are
// read out of the passage as it is shown, and only their offsets are kept, so
// highlights and notes stay where they are.
//
// A wrong verse is worse than none. What can't be read for certain is left as
// plain text: a scan's "2 Cor. iv. 1 6", a chapter the book hasn't got, a
// "ver. 5" with no chapter named in its paragraph. So is a number the work
// itself prints wrong, where the words it quotes are another verse's
// (ProofTextMisprints.swift).
//
// A walk over UTF-16 units rather than one pattern, so that the two apps read
// alike and the offsets are Dart's.

/// How one work cites Scripture.
public struct ProofTextStyle: Sendable, Hashable {
    /// "John 14, 23" is chapter 14, verse 23, as Lutheran books write it.
    /// Elsewhere "Romans 1, 2" is two chapters.
    public var commas: Bool
    /// The Psalms are numbered as in the Greek and Latin Bibles.
    public var greekPsalms: Bool
    /// The books are the Latin Bible's: 1 and 2 Kings are our 1 and 2 Samuel,
    /// and a book the King James Version hasn't got is counted as the
    /// Douay-Rheims counts it.
    public var latin: Bool
    /// 1 and 2 Kings are our 1 and 2 Samuel, as in the Greek Bible too, and
    /// the rest is as the King James Version has it.
    public var fourKings: Bool
    /// Citations that print a wrong number, which stay plain text: each as the
    /// words it ends with.
    public var misprints: [String]

    public init(commas: Bool = false, greekPsalms: Bool = false, latin: Bool = false, fourKings: Bool = false,
                misprints: [String] = []) {
        self.commas = commas
        self.greekPsalms = greekPsalms
        self.latin = latin
        self.fourKings = fourKings
        self.misprints = misprints
    }

    /// The kinds of work whose citations open: what the churches teach
    /// officially, and explanations of it. In a commentary or a sermon nearly
    /// every line cites something, and a tap there is for picking the line.
    static let sourceTypes: Set<String> = [
        "creed", "confession", "catechism", "council", "church-order",
        "discipline", "conference-minutes", "encyclical", "liturgy", "rule",
        "creed-exposition", "catechism-exposition",
    ]

    /// The works that write "John 14, 23".
    static let commaWorks: Set<String> = [
        "the-apology-of-the-augsburg-confession",
        "the-augsburg-confession",
        "the-smalcald-articles",
        "lessons-in-the-small-catechism-of-dr-martin-luther",
    ]

    /// The works whose psalms are the Greek Bible's. Not Philaret's catechism:
    /// its English translator used the King James's numbers.
    static let greekPsalmWorks: Set<String> = [
        "the-canons-and-decrees-of-the-council-of-trent",
        "the-council-of-trent-session-22-on-the-sacrifice-of-the-mass",
        "the-confession-of-dositheus",
        "the-book-of-needs-of-the-holy-orthodox-church",
        "the-rule-of-st-benedict",
    ]

    static let latinWorks: Set<String> = [
        "the-canons-and-decrees-of-the-council-of-trent",
        "the-council-of-trent-session-22-on-the-sacrifice-of-the-mass",
        "an-explanation-of-the-baltimore-catechism-of-christian-doctrine",
    ]

    static let fourKingsWorks: Set<String> = [
        "nicaea-ii-787-councils",
        "the-longer-catechism-of-the-orthodox-catholic-eastern-church",
    ]

    /// How the work `slug`, of source type `type`, cites Scripture; nil where
    /// its citations don't open.
    public static func of(type: String?, slug: String?) -> ProofTextStyle? {
        guard let type, sourceTypes.contains(type) else { return nil }
        let slug = slug ?? ""
        let papal = type == "encyclical"
        return ProofTextStyle(commas: commaWorks.contains(slug),
                              greekPsalms: papal || greekPsalmWorks.contains(slug),
                              latin: papal || latinWorks.contains(slug),
                              fourKings: fourKingsWorks.contains(slug),
                              misprints: ProofTextMisprints.all[slug] ?? [])
    }
}

/// One citation in a passage: a chapter and the verses named in it.
public struct ProofText: Sendable, Hashable {
    /// Where it stands in the passage's text, in UTF-16 units.
    public let start: Int
    public let end: Int

    /// The place as the work numbers it, written out: "Romans 3:28",
    /// "John 16:13, 14", "Psalm 25:5".
    public let label: String

    /// The same place as the King James Version numbers it, a run of verses to
    /// each, all in one chapter.
    public let references: [ScriptureReference]

    /// `references` written out. Not `label` where the work numbers the place
    /// another way.
    public var display: String { ProofTexts.display(of: references) }
}

public enum ProofTexts {
    /// The citations in `text`, in order, none overlapping another.
    public static func find(in text: String, style: ProofTextStyle) -> [ProofText] {
        var reader = ProofReader(text, style)
        return reader.read()
    }

    /// Runs of verses of one chapter, written out: "John 16:13, 16–18". The
    /// first as it is written alone, the rest as their verses.
    static func display(of references: [ScriptureReference]) -> String {
        guard let first = references.first else { return "" }
        let more = references.dropFirst().map { run in
            let verse = "\(run.verse ?? 1)"
            return run.endVerse.map { "\(verse)\u{2013}\($0)" } ?? verse
        }
        return ([first.display] + more).joined(separator: ", ")
    }

    /// What a screen reader says for `segment`: its words, each citation
    /// written out ("Romans 3:28" for "Rom. iii. 28"). One that runs past the
    /// segment's end is left as it is printed.
    public static func spoken(_ segment: PassageSegment, proofs: [ProofText]) -> String {
        let units = Array(segment.text.utf16)
        let textStart = segment.end - units.count
        var out = ""
        var cursor = 0
        for proof in proofs where proof.start >= textStart && proof.end <= segment.end {
            let (from, to) = (proof.start - textStart, proof.end - textStart)
            guard from >= cursor else { continue }
            out += String(decoding: units[cursor..<from], as: UTF16.self) + proof.label
            cursor = to
        }
        return out + String(decoding: units[cursor...], as: UTF16.self)
    }

    /// The books cited that are outside the 66, as the Bibles here that have
    /// them title their chapters ("Sirach 3").
    static let apocryphalBooks: [BibleBook] = [
        BibleBook("Tobit", nil, 14, ["tobit", "tobias", "tob"]),
        BibleBook("Judith", nil, 16, ["judith"]),
        BibleBook("Wisdom", nil, 19, ["wisdom", "wisd", "wis"]),
        BibleBook("Sirach", nil, 51, ["sirach", "ecclesiasticus", "ecclus", "eccli", "sir"]),
        BibleBook("Baruch", nil, 6, ["baruch", "bar"]),
        BibleBook("1 Maccabees", 1, 16, ["maccabees", "macc", "mac", "mach"]),
        BibleBook("2 Maccabees", 2, 15, ["maccabees", "macc", "mac", "mach"]),
    ]

    static func isApocryphal(_ book: BibleBook) -> Bool {
        apocryphalBooks.contains { $0.name == book.name }
    }

    /// Spellings in these works that the reference a reader types doesn't need.
    private static let oldSpellings: [String: [String]] = [
        "Leviticus": ["levit"],
        "Joshua": ["josue"],
        "1 Samuel": ["samu"],
        "2 Samuel": ["samu"],
        "Psalms": ["psal"],
        "Isaiah": ["isai", "esa", "esay", "isaias"],
        "Jeremiah": ["jerem"],
        "Lamentations": ["lament"],
        "Ezekiel": ["ezech"],
        "Hosea": ["osee"],
        "Zechariah": ["zach", "zachar"],
        "Malachi": ["malach"],
        "Matthew": ["matth", "math"],
        "Mark": ["mar"],
        "1 Corinthians": ["corinth"],
        "2 Corinthians": ["corinth"],
        "Galatians": ["galat"],
        "Philippians": ["philip", "philipp"],
        "Colossians": ["coloss", "colos"],
        "1 Thessalonians": ["thessal"],
        "2 Thessalonians": ["thessal"],
        "Hebrews": ["hebr"],
        "James": ["jam"],
        "Revelation": ["revel", "apoc"],
    ]

    /// Abbreviations that are also words or initials: a book only with a full
    /// stop and a verse after them ("Is. xxxviii. 15").
    fileprivate static let needVerse: Set<String> = [
        "is", "am", "ex", "act", "col", "tit", "mar", "lam", "jon", "bar",
        "sir", "mic", "job", "mark", "numbers", "judges", "wisdom", "hos", "pro",
        "song", "songs", "mac", "dan",
    ]

    fileprivate struct BookKey: Hashable {
        let ordinal: Int?
        let alias: String
    }

    fileprivate static let books: [BookKey: BibleBook] = {
        var out: [BookKey: BibleBook] = [:]
        for book in BibleBook.all + apocryphalBooks {
            for alias in book.aliases where !alias.contains(" ") {
                out[BookKey(ordinal: book.ordinal, alias: alias)] = book
            }
            for alias in oldSpellings[book.name] ?? [] {
                out[BookKey(ordinal: book.ordinal, alias: alias)] = book
            }
        }
        return out
    }()

    /// Names of more than one word, by their first: the rest of each, and the
    /// book.
    fileprivate static let longNames: [String: [(rest: String, book: BibleBook)]] = {
        let names = [
            ("song", " of solomon", "Song of Solomon"),
            ("song", " of songs", "Song of Solomon"),
            ("canticle", " of canticles", "Song of Solomon"),
            ("acts", " of the apostles", "Acts"),
            ("wisdom", " of solomon", "Wisdom"),
        ]
        var out: [String: [(rest: String, book: BibleBook)]] = [:]
        for (first, rest, name) in names {
            guard let book = (BibleBook.all + apocryphalBooks).first(where: { $0.name == name }) else { continue }
            out[first, default: []].append((rest, book))
        }
        return out
    }()

    /// The Latin Bible's four books of Kings.
    fileprivate static let latinKings = ["1 Samuel", "2 Samuel", "1 Kings", "2 Kings"]

    // MARK: - Greek psalms

    /// Psalms of the Greek and Latin Bibles that count the title as a verse,
    /// or as two. (Psalm 9, whose title is one, holds the King James's 9 and
    /// 10.)
    private static let titleIsOneVerse: Set<Int> = [
        3, 4, 5, 6, 7, 8, 10, 11, 17, 18, 19, 20, 21, 29, 30, 33, 35, 37, 38,
        39, 40, 41, 43, 44, 45, 46, 47, 48, 52, 54, 55, 56, 57, 58, 60, 61, 62,
        63, 64, 66, 67, 68, 69, 74, 75, 76, 79, 80, 82, 83, 84, 87, 88, 91, 101,
        107, 139, 141,
    ]
    private static let titleIsTwoVerses: Set<Int> = [50, 51, 53, 59]

    /// The King James's psalm and verse for `verse` of the Greek `psalm`; the
    /// verse nil for a whole psalm. A title is the first verse there.
    static func kingJamesPsalm(_ psalm: Int, _ verse: Int?) -> (psalm: Int, verse: Int?) {
        func at(_ chapter: Int, _ shift: Int) -> (psalm: Int, verse: Int?) {
            (chapter, verse.map { max($0 + shift, 1) })
        }
        let v = verse ?? 1
        switch psalm {
        case 9: return v > 21 ? at(10, -21) : at(9, -1)
        case 113: return v > 8 ? at(115, -8) : at(114, 0)
        case 114: return at(116, 0)
        case 115: return at(116, 9)
        case 146: return at(147, 0)
        case 147: return at(147, 11)
        default:
            return at(psalm < 9 || psalm > 147 ? psalm : psalm + 1,
                      titleIsOneVerse.contains(psalm) ? -1 : titleIsTwoVerses.contains(psalm) ? -2 : 0)
        }
    }

    /// The King James's words for the whole of the Greek `psalm`, or of
    /// `psalm` to `last`. The Greek 9 and 113 are two psalms there, and the
    /// Greek 114, 115, 146 and 147 are each half of one.
    static func kingJamesWholePsalm(_ psalms: BibleBook, _ psalm: Int, to last: Int?) -> ScriptureReference {
        let from: (psalm: Int, verse: Int?) = switch psalm {
        case 115: (116, 10)
        case 147: (147, 12)
        default: (kingJamesPsalm(psalm, nil).psalm, nil)
        }
        let end = last ?? psalm
        let to: (psalm: Int, verse: Int?) = switch end {
        case 9: (10, nil)
        case 113: (115, nil)
        case 114: (116, 9)
        case 146: (147, 11)
        default: (kingJamesPsalm(end, nil).psalm, nil)
        }
        if from.psalm != to.psalm {
            // From a second half to another psalm: from the whole of its first.
            return ScriptureReference(book: psalms, chapter: from.psalm, endChapter: to.psalm, endVerse: to.verse)
        }
        if from.verse == nil, to.verse == nil { return ScriptureReference(book: psalms, chapter: from.psalm) }
        return ScriptureReference(book: psalms, chapter: from.psalm, verse: from.verse ?? 1,
                                  endVerse: to.verse ?? (from.psalm == 116 ? 19 : 20))
    }
}

/// A run of verses: `last` is `first` for one alone.
private struct VerseRun {
    var first: Int
    var last: Int
}

/// The verses read after a chapter.
private struct CitedVerses {
    var runs: [VerseRun]
    var endChapter: Int?
    var end: Int
}

/// A word that names a book, and the book as the work means it.
private struct NamedBook {
    let book: BibleBook
    let cited: String?
    let end: Int
}

private struct CitedPlace {
    let chapter: Int
    let roman: Bool
    let verses: CitedVerses
}

private struct ChapterNumber {
    let value: Int
    let end: Int
    let roman: Bool
}

private struct ProofReader {
    private let style: ProofTextStyle
    private let u: [UInt16]
    private let misprints: [[UInt16]]
    private var found: [ProofText] = []

    /// The book and chapter last cited in this paragraph, which "chap. 5" and
    /// "ver. 5" are of, and whether its chapter was in roman numerals.
    private var book: NamedBook?
    private var chapter: Int?
    private var roman = false

    /// Whether this paragraph has cited more than one chapter, or named
    /// another book in passing. A bare "ver. 5" may then be of any of them.
    private var mixed = false

    /// Whether the paragraph has since spoken of "this epistle": the one the
    /// work is on, which "chap. 5" is then of, and not the one last cited.
    /// "Ver. 5" is too only after "this very epistle" or "this same letter".
    private var elsewhere = false
    private var wellElsewhere = false

    /// Where the last citation ended. The further on "chap. 5" is, the
    /// likelier it is of a book named in words ("as our Saviour says"). These
    /// are how far the ones that quote their verse were right, read against
    /// the King James Version (27 December 2026).
    private var last = 0
    private static let chapterReach = 300
    private static let verseReach = 600

    init(_ text: String, _ style: ProofTextStyle) {
        self.style = style
        u = Array(text.utf16)
        misprints = style.misprints.map { Array($0.utf16) }
    }

    mutating func read() -> [ProofText] {
        var i = 0
        while i < u.count {
            if isBlankLine(i) {
                forget()
                mixed = false
            }
            if !Self.isWord(u[i]) || (i > 0 && Self.isWord(u[i - 1])) {
                i += 1
                continue
            }
            let end = named(i) ?? chapterAgain(i) ?? verseAgain(i)
            if end == nil { notice(i) }
            i = end ?? i + 1
        }
        return found
    }

    private mutating func forget() {
        book = nil
        chapter = nil
        elsewhere = false
        wellElsewhere = false
    }

    /// Words that are no citation but say that what follows may be of another
    /// chapter: "in chap. xiv. he describes", "the next chapter", and "xi.
    /// xii." in a list of them. A bare "ver. 5" then stays plain.
    private mutating func notice(_ i: Int) {
        guard let named = book else { return }
        let end = letters(i)
        let word = word(i, end)
        if word == "this" {
            for rest in [" very", " same", ""] {
                guard let after = rest.isEmpty ? end : words(end, rest) else { continue }
                if words(after, " epistle") != nil || words(after, " letter") != nil
                    || words(after, " gospel") != nil || words(after, " book") != nil {
                    elsewhere = true
                    if !rest.isEmpty { wellElsewhere = true }
                }
            }
            return
        }
        if Self.chapterWords.contains(word) {
            if let number = chapterNumber(spaces(skip(end, Self.stop))) {
                if number.value != chapter { mixed = true }
            } else if !Self.sameChapter.contains(wordBefore(i)) {
                mixed = true
            }
            return
        }
        if roman, end - i > 1, u[i] >= 0x61, let number = chapterNumber(i), number.value != chapter,
           number.value <= named.book.chapters {
            mixed = true
        }
    }

    private static let chapterWords: Set<String> = ["chap", "ch", "chapter", "chapters", "chaps"]

    /// "In this chapter", which is the one cited; not "in the next chapter".
    private static let sameChapter: Set<String> = ["this", "that", "the", "same", "whole", "very", "a"]

    /// The word that ends just before `i`, or an empty one.
    private func wordBefore(_ i: Int) -> String {
        var end = i
        while end > 0, !Self.isWord(u[end - 1]) {
            if u[end - 1] != 0x20, u[end - 1] != 0x0A { return "" }
            end -= 1
        }
        var start = end
        while start > 0, Self.isLetter(u[start - 1]) { start -= 1 }
        return word(start, end)
    }

    // MARK: Citations

    /// A book, its chapter and verses, then any more places in it. Nil when
    /// none starts at `i`; else where it ends.
    private mutating func named(_ i: Int) -> Int? {
        guard let named = bookAt(i) else {
            // "As Peter says": what follows may be his.
            if isAuthor(i) { pass(nil) }
            return nil
        }
        let end = cited(i, named)
        if end == nil { pass(named.book) }
        return end
    }

    /// A book named with no place that could be read: unless it is the one
    /// last cited, "chap. 5" may now be of either.
    private mutating func pass(_ passed: BibleBook?) {
        guard let book, book.book.name != passed?.name else { return }
        forget()
        mixed = true
    }

    private mutating func cited(_ i: Int, _ named: NamedBook) -> Int? {
        let book = named.book
        let stopped = at(named.end) == Self.stop
        var j = skip(named.end, Self.stop)
        j = spaces(skip(j, Self.comma))
        if j == named.end { return nil }

        if book.singleChapter {
            // "Jude 5", "Jude ver. 5". A chapter and verse ("Jude 1:5") is
            // below.
            if let verses = verses(verseWord(j) ?? j, 0), place(j, book) == nil {
                return add(i, named, 1, verses, roman: false)
            }
        }

        let alias = word(i, named.end)
        // "Philip II. 3 ships" is a king; the epistle is "Philip. ii. 3".
        if alias == "philip", at(named.end) == 0x20, Self.isCapital(at(j)) { return nil }
        let strict = ProofTexts.needVerse.contains(alias)
        let chapterWord = chapterWord(j)
        j = chapterWord ?? j
        let placed = place(j, book)
        // "Than I. John iii. 16": the Gospel, or the first epistle.
        if let placed, book.name == "John", placed.chapter <= 5, isAfterNumeral(i) { return nil }
        if let place = placed, stopped || (alias != "is" && alias != "am") {
            let end = add(i, named, place.chapter, place.verses, roman: place.roman)
            return more(end)
        }
        if strict, chapterWord == nil { return nil }
        return wholeChapter(i, j, named, sure: chapterWord != nil)
    }

    /// "Rom. viii.", "Psalm 51", "Matthew 5-7", "John chap. 14": a chapter and
    /// no verse.
    private mutating func wholeChapter(_ start: Int, _ j: Int, _ named: NamedBook, sure: Bool) -> Int? {
        guard let number = chapterNumber(j), number.value <= named.book.chapters else { return nil }
        // "Ruth, 1 Samuel" is two books, and "2 Thessalonians, 1 to Timothy" a
        // list of them.
        if bookAt(j) != nil { return nil }
        if !sure, at(skip(named.end, Self.stop)) == Self.comma { return nil }
        // "Leo XIII" and "John XXII" are popes; books are cited so in capitals
        // only with a verse, or after "chap.".
        if number.roman, !sure, u[j] < 0x61, named.book.name != "Psalms" || number.value == 1 {
            return nil
        }
        // A verse that couldn't be read, "Ps. 1. 19" for "Ps. l. 19": the
        // chapter can't be trusted either.
        var k = spaces(number.end)
        if at(k) == Self.stop || at(k) == Self.comma || at(k) == Self.colon { k = spaces(k + 1) }
        if Self.isDigit(at(k)), bookAt(k) == nil { return nil }
        if let word = verseWord(k), Self.isDigit(at(word)) { return nil }
        var last: Int?
        var end = number.end
        if let dash = dash(end), let to = chapterNumber(dash) {
            if to.value <= number.value || to.value > named.book.chapters { return nil }
            last = to.value
            end = to.end
        }
        emit(start, end, named, number.value, [], last)
        self.last = end
        remember(named, number.value, number.roman)
        return end
    }

    /// "chap. xiv. 15" and "ch. 3:5": the book last named.
    private mutating func chapterAgain(_ i: Int) -> Int? {
        guard let named = book, !elsewhere, i - last <= Self.chapterReach, let j = chapterWord(i),
              let place = place(j, named.book) else { return nil }
        let end = add(i, named, place.chapter, place.verses, roman: place.roman)
        return more(end)
    }

    /// "ver. 5", "verses 5-7": the chapter last named. "v. 5" is the fifth
    /// chapter as often as the fifth verse where chapters are in roman
    /// numerals.
    private mutating func verseAgain(_ i: Int) -> Int? {
        guard let named = book, let chapter, !mixed, !wellElsewhere, i - last <= Self.verseReach,
              let j = verseWord(i), !(roman && at(i + 1) | 0x20 != 0x65),
              let verses = verses(j, 0) else { return nil }
        return add(i, named, chapter, verses, roman: roman)
    }

    /// More places in the same book: "; 5:1", ", and xiv. 15", ".3.17".
    private mutating func more(_ from: Int) -> Int {
        guard let named = book else { return from }
        var end = from
        while true {
            var j = spaces(end)
            // The stop of "ff.;" ends an abbreviation, not the sentence.
            if at(end - 1) == 0x66, at(end) == Self.stop { j = spaces(end + 1) }
            let mark = at(j)
            let marked = mark == Self.semicolon || mark == Self.comma || mark == Self.stop
            if marked { j = spaces(j + 1) }
            let joined = joiner(j)
            j = joined ?? j
            let word = chapterWord(j)
            let start = j
            j = word ?? j
            if word == nil {
                // Nothing between, or a full stop: the next sentence, unless
                // it is set tight, "Gen. 2.17.3.17", or in numerals, "John vi.
                // 69. iii. 18".
                if !marked, joined == nil { return end }
                if mark == Self.stop, joined == nil, j != end + 1, !(roman && at(j) >= 0x61) { return end }
                // "John 3, 5, 6, 7" goes on in verses.
                if style.commas, mark != Self.semicolon, joined == nil { return end }
            }
            if bookAt(j) != nil { return end }
            guard let place = place(j, named.book) else { return end }
            end = add(start, named, place.chapter, place.verses, roman: place.roman)
        }
    }

    private mutating func add(_ start: Int, _ named: NamedBook, _ chapter: Int, _ verses: CitedVerses,
                              roman: Bool) -> Int {
        emit(start, verses.end, named, chapter, verses.runs, verses.endChapter)
        last = verses.end
        remember(named, verses.endChapter ?? chapter, roman)
        return verses.end
    }

    private mutating func remember(_ named: NamedBook, _ chapter: Int, _ roman: Bool) {
        if let book, book.book.name != named.book.name || self.chapter != chapter { mixed = true }
        book = named
        self.chapter = chapter
        self.roman = roman
        elsewhere = false
        wellElsewhere = false
    }

    /// Whether the citation that ends at `end` is one of the work's misprints.
    private func isMisprint(_ end: Int) -> Bool {
        misprints.contains { words in
            end >= words.count && u[(end - words.count)..<end].elementsEqual(words)
        }
    }

    private mutating func emit(_ start: Int, _ end: Int, _ named: NamedBook, _ chapter: Int, _ runs: [VerseRun],
                               _ endChapter: Int?) {
        if isMisprint(end) { return }
        let book = named.book
        func written(_ place: (Int, Int?) -> (psalm: Int, verse: Int?)) -> [ScriptureReference] {
            if runs.isEmpty {
                return [ScriptureReference(book: book, chapter: place(chapter, nil).psalm,
                                           endChapter: endChapter.map { place($0, nil).psalm })]
            }
            return runs.map { run in
                let from = place(chapter, run.first)
                let to = place(endChapter ?? chapter, run.last)
                let isOneChapter = to.psalm == from.psalm
                return ScriptureReference(book: book, chapter: from.psalm, verse: from.verse,
                                          endChapter: isOneChapter ? nil : to.psalm,
                                          endVerse: isOneChapter && to.verse == from.verse ? nil : to.verse)
            }
        }

        let cited = written { ($0, $1) }
        var references = cited
        if style.greekPsalms, book.name == "Psalms" {
            references = runs.isEmpty
                ? [ProofTexts.kingJamesWholePsalm(book, chapter, to: endChapter)]
                : written(ProofTexts.kingJamesPsalm)
        }
        var label = ProofTexts.display(of: cited)
        if let name = named.cited { label = name + String(label.dropFirst(book.name.count)) }
        found.append(ProofText(start: start, end: end, label: label, references: references))
    }

    // MARK: Books

    /// The book named at `i`, with its number if it has one, or nil.
    private func bookAt(_ i: Int) -> NamedBook? {
        if let ordinal = ordinalAt(i) { return titleAt(ordinal.end, ordinal.number) }
        return titleAt(i, nil)
    }

    private func titleAt(_ i: Int, _ ordinal: Int?) -> NamedBook? {
        // Capitalised: "job 3" and "acts 5" in a sentence aren't books.
        guard at(i) >= 0x41, at(i) <= 0x5A else { return nil }
        let end = letters(i)
        let word = word(i, end)
        if ordinal == nil {
            for name in ProofTexts.longNames[word] ?? [] {
                if let after = words(end, name.rest) { return NamedBook(book: name.book, cited: nil, end: after) }
            }
        }
        if style.latin || style.fourKings, let ordinal, ["kings", "kgs", "kin", "ki"].contains(word),
           let book = BibleBook.all.first(where: { $0.name == ProofTexts.latinKings[ordinal - 1] }) {
            return NamedBook(book: book, cited: "\(ordinal) Kings", end: end)
        }
        return ProofTexts.books[ProofTexts.BookKey(ordinal: ordinal, alias: word)]
            .map { NamedBook(book: $0, cited: nil, end: end) }
    }

    /// Whether a numbered book's name stands at `i` without its number:
    /// "Peter", "Samuel".
    private func isAuthor(_ i: Int) -> Bool {
        guard at(i) >= 0x41, at(i) <= 0x5A else { return false }
        let end = letters(i)
        return end - i > 4 && ProofTexts.books[ProofTexts.BookKey(ordinal: 1, alias: word(i, end))] != nil
    }

    /// Whether "I.", "II." or "III." stands just before `i`.
    private func isAfterNumeral(_ i: Int) -> Bool {
        var end = i - 1
        while at(end) == 0x20 { end -= 1 }
        guard at(end) == Self.stop else { return false }
        var start = end
        while at(start - 1) == 0x49 { start -= 1 }
        return end - start > 0 && end - start < 4 && !Self.isWord(at(start - 1))
    }

    /// 1 to 4 before a name, and where the name begins: "1 Cor", "II Tim",
    /// "i Pet" (a scan's 1), "First John", "1 S. John", "(I. Cor".
    private func ordinalAt(_ i: Int) -> (number: Int, end: Int)? {
        var end = i
        while Self.isWord(at(end)) { end += 1 }
        if end == i || end - i > 6 { return nil }
        let number: Int
        switch String(decoding: u[i..<end], as: UTF16.self) {
        case "1", "I", "i", "1st", "First", "first": number = 1
        case "2", "II", "ii", "2nd", "Second", "second": number = 2
        case "3", "III", "iii", "3rd", "Third", "third": number = 3
        case "4", "IV", "iv": number = 4
        default: return nil
        }
        var j = end
        if at(j) == Self.stop {
            // "1. John 3:16" at the start of a line is a list's first point.
            let before = i == 0 ? 0x0A : u[i - 1]
            if before == 0x0A { return nil }
            // "He is greater than I. John xiv. 28" is the Gospel.
            if !Self.isDigit(u[i]), before != 0x28, before != 0x5B, !["in", "see"].contains(wordBefore(i)) {
                return nil
            }
            j += 1
        }
        j = spaces(j)
        // "1 S. John" and "1 St. Peter".
        if at(j) == 0x53 {
            let saint = skip(j + 1, 0x74)
            if at(saint) == Self.stop { j = spaces(saint + 1) }
        }
        // "1John", but not "IJohn".
        if j == end, !Self.isDigit(u[i]) { return nil }
        return (number, j)
    }

    // MARK: Chapters and verses

    /// A chapter and its verses at `i`: "3:28", "iii. 28", "8.6", and "14, 23"
    /// in a work that writes so. Nil when it isn't one, or `book` hasn't got
    /// the chapter.
    private func place(_ i: Int, _ book: BibleBook) -> CitedPlace? {
        guard let number = chapterNumber(i), number.value <= book.chapters,
              let verse = verseAfter(number.end, roman: number.roman),
              let verses = verses(verse, number.value) else { return nil }
        if let end = verses.endChapter, end > book.chapters { return nil }
        return CitedPlace(chapter: number.value, roman: number.roman, verses: verses)
    }

    /// Where the verse begins after a chapter that ends at `i`.
    private func verseAfter(_ i: Int, roman: Bool) -> Int? {
        let mark = at(i)
        let marked = mark == Self.stop || mark == Self.comma || mark == Self.semicolon
        let after = spaces(marked ? i + 1 : i)
        if let word = verseWord(after), Self.isDigit(at(word)) { return word }
        let colon = spaces(i)
        if at(colon) == Self.colon {
            let verse = spaces(colon + 1)
            return Self.isDigit(at(verse)) ? verse : nil
        }
        if roman {
            // "ii., 9".
            if mark == Self.stop, at(i + 1) == Self.comma {
                let verse = spaces(i + 2)
                return Self.isDigit(at(verse)) ? verse : nil
            }
            if mark == Self.semicolon || after == i { return nil }
            return Self.isDigit(at(after)) ? after : nil
        }
        if mark == Self.stop, Self.isDigit(at(i + 1)) { return i + 1 }
        if style.commas, mark == Self.comma, Self.isDigit(at(after)) { return after }
        return nil
    }

    /// The verses at `i`, of `chapter` (0 where a run can't leave it).
    private func verses(_ i: Int, _ chapter: Int) -> CitedVerses? {
        guard let first = verse(i) else { return nil }
        var runs: [VerseRun] = []
        var number = first.value
        var end = first.end
        while true {
            if let dash = dash(end) {
                // "3:21-4:2" and "iii. 21-iv. 2".
                if let to = chapterNumber(dash), chapter > 0, runs.isEmpty, to.value > chapter,
                   let start = verseAfter(to.end, roman: to.roman), let last = verse(start),
                   at(to.end) != Self.comma {
                    return CitedVerses(runs: [VerseRun(first: number, last: last.value)], endChapter: to.value,
                                       end: last.end)
                }
                if let last = verse(dash), last.value > number {
                    Self.join(&runs, number, last.value)
                    number = last.value
                    end = last.end
                } else {
                    Self.join(&runs, number, number)
                }
            } else {
                Self.join(&runs, number, number)
            }
            // ", 21" and " and 21", and ".21" after "Rom. 3, 20": verses in a
            // list go up.
            var j = spaces(end)
            let isComma = at(j) == Self.comma
                || (style.commas && at(end) == Self.stop && Self.isDigit(at(end + 1)))
            if isComma { j = spaces(j + 1) }
            let joined = joiner(j)
            if !isComma, joined == nil { break }
            j = joined ?? j
            guard let next = verse(j), next.value > number, bookAt(j) == nil else { break }
            number = next.value
            end = next.end
        }
        return CitedVerses(runs: runs, endChapter: nil, end: end)
    }

    private static func join(_ runs: inout [VerseRun], _ first: Int, _ last: Int) {
        if let before = runs.last, before.last + 1 == first {
            runs[runs.count - 1].last = last
        } else {
            runs.append(VerseRun(first: first, last: last))
        }
    }

    /// A verse's number at `i`, and a letter for its half ("5b").
    private func verse(_ i: Int) -> (value: Int, end: Int)? {
        let end = digits(i)
        if end == i || end - i > 3 { return nil }
        let value = number(i, end)
        if value < 1 || value > 176 { return nil }
        // "11ff.", "1 f.": and what follows it.
        let on = at(end) == 0x20 ? end + 1 : end
        if let after = words(on, "f") ?? words(on, "ff"), at(after) == Self.stop || on == end {
            return (value, after)
        }
        if Self.isLetter(at(end)) {
            if at(end) < 0x61 || at(end) > 0x63 || Self.isWord(at(end + 1)) { return nil }
            return (value, end + 1)
        }
        // "5:1" is a chapter; so is "5.1". Not where verses follow a comma.
        if !style.commas {
            let colon = spaces(end)
            if at(colon) == Self.colon, Self.isDigit(at(spaces(colon + 1))) { return nil }
            if at(end) == Self.stop, Self.isDigit(at(end + 1)), endsAt(end + 1) { return nil }
        }
        // "James I. 5 February 1603".
        if at(end) == 0x20, isMonth(end + 1) { return nil }
        // A scan's "1 6" is 16, or it isn't: unless a numbered book comes
        // next.
        let space = spaces(end)
        if space > end, Self.isDigit(at(space)), bookAt(space) == nil { return nil }
        return (value, end)
    }

    private static let months: Set<String> = [
        "January", "February", "March", "April", "June", "July", "August",
        "September", "October", "November", "December",
    ]

    /// Whether a month is named at `i`. May begins sentences too, so it is one
    /// only with its year: "5 May 1603".
    private func isMonth(_ i: Int) -> Bool {
        let word = String(decoding: u[i..<letters(i)], as: UTF16.self)
        if word != "May" { return Self.months.contains(word) }
        let year = spaces(skip(letters(i), Self.comma))
        return digits(year) - year == 4
    }

    /// Whether the number at `i` ends there, rather than going on as the
    /// chapter of a place set tight: after "2.17", ".3.17" is another place.
    private func endsAt(_ i: Int) -> Bool {
        let end = digits(i)
        return !(at(end) == Self.stop && Self.isDigit(at(end + 1)))
    }

    /// A chapter's number at `i`, arabic or roman (all of one case).
    private func chapterNumber(_ i: Int) -> ChapterNumber? {
        if Self.isDigit(at(i)) {
            let end = digits(i)
            if end - i > 3 || Self.isLetter(at(end)) { return nil }
            let value = number(i, end)
            return value < 1 ? nil : ChapterNumber(value: value, end: end, roman: false)
        }
        let end = letters(i)
        if end == i || end - i > 8 || Self.isWord(at(end)) { return nil }
        let written = u[i..<end]
        guard written.allSatisfy({ $0 >= 0x61 }) || written.allSatisfy({ $0 < 0x61 }) else { return nil }
        return Self.romanValue(word(i, end)).map { ChapterNumber(value: $0, end: end, roman: true) }
    }

    private static let numerals: [(worth: Int, letters: String)] = [
        (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"),
        (9, "ix"), (5, "v"), (4, "iv"), (1, "i"),
    ]

    /// What a roman numeral is, or nil when it isn't written properly.
    private static func romanValue(_ numeral: String) -> Int? {
        var value = 0
        var rest = numeral[...]
        for (worth, letters) in numerals {
            while rest.hasPrefix(letters) {
                value += worth
                rest = rest.dropFirst(letters.count)
            }
        }
        if !rest.isEmpty || value > 199 { return nil }
        var left = value
        var proper = ""
        for (worth, letters) in numerals {
            while left >= worth {
                proper += letters
                left -= worth
            }
        }
        return proper == numeral ? value : nil
    }

    // MARK: Pieces

    private static let stop: UInt16 = 0x2E, comma: UInt16 = 0x2C, colon: UInt16 = 0x3A
    private static let semicolon: UInt16 = 0x3B

    private func at(_ i: Int) -> UInt16 { i >= 0 && i < u.count ? u[i] : 0 }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }

    /// ASCII letters, and the accented ones that would make a longer word of
    /// what looks like an abbreviation.
    private static func isLetter(_ unit: UInt16) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
            || (unit >= 0xC0 && unit <= 0x24F && unit != 0xD7 && unit != 0xF7)
    }

    private static func isCapital(_ unit: UInt16) -> Bool { unit >= 0x41 && unit <= 0x5A }

    private static func isWord(_ unit: UInt16) -> Bool { isDigit(unit) || isLetter(unit) }

    private func skip(_ i: Int, _ unit: UInt16) -> Int { at(i) == unit ? i + 1 : i }

    /// Where the run of letters at `i` ends.
    private func letters(_ i: Int) -> Int {
        var end = i
        while Self.isLetter(at(end)) { end += 1 }
        return end
    }

    private func digits(_ i: Int) -> Int {
        var end = i
        while Self.isDigit(at(end)) { end += 1 }
        return end
    }

    /// The digits from `i` to `end`, three at most.
    private func number(_ i: Int, _ end: Int) -> Int {
        u[i..<end].reduce(0) { $0 * 10 + Int($1) - 0x30 }
    }

    private func word(_ i: Int, _ end: Int) -> String {
        String(decoding: u[i..<end], as: UTF16.self).lowercased()
    }

    /// Past spaces, and at most one line's end.
    private func spaces(_ from: Int) -> Int {
        var i = from
        var lines = 0
        while true {
            let unit = at(i)
            if unit == 0x0A {
                lines += 1
                if lines > 1 { return i }
            }
            if unit != 0x20, unit != 0x09, unit != 0x0A, unit != 0x0D, unit != 0xA0 { return i }
            i += 1
        }
    }

    /// Whether the text between paragraphs begins at `i`.
    private func isBlankLine(_ i: Int) -> Bool {
        guard u[i] == 0x0A else { return false }
        var j = i + 1
        while at(j) == 0x20 || at(j) == 0x09 || at(j) == 0x0D { j += 1 }
        return at(j) == 0x0A
    }

    /// Past a dash that joins two numbers, "-", "–" and Ridgley's ",—".
    private func dash(_ i: Int) -> Int? {
        var j = i
        while at(j) == 0x20 { j += 1 }
        j = skip(j, Self.comma)
        while at(j) == 0x20 { j += 1 }
        let start = j
        while at(j) == 0x2D || (at(j) >= 0x2010 && at(j) <= 0x2014) { j += 1 }
        if j == start { return nil }
        while at(j) == 0x20 { j += 1 }
        return j
    }

    /// Past "and" or "&" and the space after.
    private func joiner(_ i: Int) -> Int? {
        if at(i) == 0x26 { return spaces(i + 1) }
        guard let end = words(i, "and") else { return nil }
        let after = spaces(end)
        return after == end ? nil : after
    }

    /// Past "chap.", "ch.", "chapter" and the space after.
    private func chapterWord(_ i: Int) -> Int? {
        pastWord(i, Self.chapterWords)
    }

    /// Past "ver.", "verse", "v." and the space after.
    private func verseWord(_ i: Int) -> Int? {
        if let end = pastWord(i, ["ver", "vers", "verse", "verses"]) { return end }
        guard let short = pastWord(i, ["v", "vv"]) else { return nil }
        return at(letters(i)) == Self.stop ? short : nil
    }

    private func pastWord(_ i: Int, _ words: Set<String>) -> Int? {
        let end = letters(i)
        if end == i || end - i > 8 || !words.contains(word(i, end)) { return nil }
        let after = spaces(skip(end, Self.stop))
        return after == end ? nil : after
    }

    /// Past `words`, whose spaces are any run of them, in any case.
    private func words(_ from: Int, _ words: String) -> Int? {
        var i = from
        for unit in words.utf16 {
            if unit == 0x20 {
                let after = spaces(i)
                if after == i { return nil }
                i = after
            } else {
                if at(i) | 0x20 != unit { return nil }
                i += 1
            }
        }
        return Self.isWord(at(i)) ? nil : i
    }
}
