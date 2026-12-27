// Port of lib/src/services/scripture_reference.dart.
//
// Golden fixture: shared/golden/references/references.json (the book table,
// the pattern both apps build from it, and what each test string parses
// to), checked here by ScriptureReferenceTests and in Flutter by
// test/scripture_reference_test.dart.
//
// Reading a Bible reference out of what a reader typed: "Romans 3:28",
// "Ps 23", "1 Cor 13:4-7", "jn 3:16". The book names are the ones the bundled
// King James Version titles its chapters with ("Song of Solomon 2",
// "Psalms 23"), so a reference finds its chapter by title. Nothing here reads
// the corpus: whether a verse exists is for the lookup to find out
// (`Library.scripturePassage`).
//
// One NSRegularExpression, built from the same pattern text as Dart's RegExp.
// The pattern keeps to what ICU and Dart agree on: digits are `[0-9]` (ICU's
// `\d` takes every script's digits), and both engines try alternatives in
// order and backtrack the same way, so the longest alias, tried first, wins.

import Foundation

/// One book of the Protestant canon, as the bundled KJV names it.
public struct BibleBook: Sendable, Hashable {
    /// "Genesis", "1 Samuel", "Song of Solomon": the chapter titles' stem.
    public let name: String
    /// 1, 2 or 3 for "1 Samuel", "2 Kings", "3 John"; nil for the rest.
    public let ordinal: Int?
    public let chapters: Int
    /// The name without its number, lowercased, then the abbreviations a
    /// reader might type, lowercased and without a full stop. A numbered
    /// book's aliases are its stem's ("samuel", "sam") and need the number.
    public let aliases: [String]

    init(_ name: String, _ ordinal: Int?, _ chapters: Int, _ aliases: [String]) {
        self.name = name
        self.ordinal = ordinal
        self.chapters = chapters
        self.aliases = aliases
    }

    /// Obadiah, Philemon, 2 and 3 John, Jude: a lone number after the name is
    /// a verse ("Jude 5"), as it is usually written.
    public var singleChapter: Bool { chapters == 1 }

    /// The 66 books in canonical order. Two-letter forms that are also
    /// common words or abbreviations ("re", "pr", "pp", "mr", "na") are left
    /// out on purpose: "pp 23" is pages, not Philippians.
    public static let all: [BibleBook] = [
        BibleBook("Genesis", nil, 50, ["genesis", "gen", "gn"]),
        BibleBook("Exodus", nil, 40, ["exodus", "exod", "exo", "ex"]),
        BibleBook("Leviticus", nil, 27, ["leviticus", "lev", "lv"]),
        BibleBook("Numbers", nil, 36, ["numbers", "num", "numb", "nm"]),
        BibleBook("Deuteronomy", nil, 34, ["deuteronomy", "deut", "deu", "dt"]),
        BibleBook("Joshua", nil, 24, ["joshua", "josh", "jos", "jsh"]),
        BibleBook("Judges", nil, 21, ["judges", "judg", "jdg", "jdgs", "jg"]),
        BibleBook("Ruth", nil, 4, ["ruth", "rth"]),
        BibleBook("1 Samuel", 1, 31, ["samuel", "sam", "sa", "sm"]),
        BibleBook("2 Samuel", 2, 24, ["samuel", "sam", "sa", "sm"]),
        BibleBook("1 Kings", 1, 22, ["kings", "kgs", "kin", "ki"]),
        BibleBook("2 Kings", 2, 25, ["kings", "kgs", "kin", "ki"]),
        BibleBook("1 Chronicles", 1, 29, ["chronicles", "chron", "chr", "ch"]),
        BibleBook("2 Chronicles", 2, 36, ["chronicles", "chron", "chr", "ch"]),
        BibleBook("Ezra", nil, 10, ["ezra", "ezr"]),
        BibleBook("Nehemiah", nil, 13, ["nehemiah", "neh"]),
        BibleBook("Esther", nil, 10, ["esther", "esth", "est"]),
        BibleBook("Job", nil, 42, ["job", "jb"]),
        BibleBook("Psalms", nil, 150, ["psalms", "psalm", "ps", "psa", "pss", "psm", "pslm"]),
        BibleBook("Proverbs", nil, 31, ["proverbs", "prov", "prv", "pro"]),
        BibleBook("Ecclesiastes", nil, 12, ["ecclesiastes", "eccl", "eccles", "ecc", "ec", "qoh", "qoheleth"]),
        BibleBook("Song of Solomon", nil, 8, [
            "song of solomon", "song of songs", "song of sol", "canticle of canticles",
            "canticles", "cant", "songs", "song", "sos",
        ]),
        BibleBook("Isaiah", nil, 66, ["isaiah", "isa", "is"]),
        BibleBook("Jeremiah", nil, 52, ["jeremiah", "jer", "jr"]),
        BibleBook("Lamentations", nil, 5, ["lamentations", "lam"]),
        BibleBook("Ezekiel", nil, 48, ["ezekiel", "ezek", "eze", "ezk"]),
        BibleBook("Daniel", nil, 12, ["daniel", "dan", "dn"]),
        BibleBook("Hosea", nil, 14, ["hosea", "hos"]),
        BibleBook("Joel", nil, 3, ["joel", "jl"]),
        BibleBook("Amos", nil, 9, ["amos", "am"]),
        BibleBook("Obadiah", nil, 1, ["obadiah", "obad", "ob"]),
        BibleBook("Jonah", nil, 4, ["jonah", "jon", "jnh"]),
        BibleBook("Micah", nil, 7, ["micah", "mic", "mc"]),
        BibleBook("Nahum", nil, 3, ["nahum", "nah"]),
        BibleBook("Habakkuk", nil, 3, ["habakkuk", "hab", "hb"]),
        BibleBook("Zephaniah", nil, 3, ["zephaniah", "zeph", "zep", "zp"]),
        BibleBook("Haggai", nil, 2, ["haggai", "hag", "hg"]),
        BibleBook("Zechariah", nil, 14, ["zechariah", "zech", "zec", "zc"]),
        BibleBook("Malachi", nil, 4, ["malachi", "mal", "ml"]),
        BibleBook("Matthew", nil, 28, ["matthew", "matt", "mat", "mt"]),
        BibleBook("Mark", nil, 16, ["mark", "mrk", "mk"]),
        BibleBook("Luke", nil, 24, ["luke", "luk", "lk"]),
        BibleBook("John", nil, 21, ["john", "jn", "jhn", "joh"]),
        BibleBook("Acts", nil, 28, ["acts of the apostles", "acts", "act"]),
        BibleBook("Romans", nil, 16, ["romans", "rom", "rm"]),
        BibleBook("1 Corinthians", 1, 16, ["corinthians", "cor"]),
        BibleBook("2 Corinthians", 2, 13, ["corinthians", "cor"]),
        BibleBook("Galatians", nil, 6, ["galatians", "gal"]),
        BibleBook("Ephesians", nil, 6, ["ephesians", "ephes", "eph"]),
        BibleBook("Philippians", nil, 4, ["philippians", "phil", "php"]),
        BibleBook("Colossians", nil, 4, ["colossians", "col"]),
        BibleBook("1 Thessalonians", 1, 5, ["thessalonians", "thess", "thes", "th"]),
        BibleBook("2 Thessalonians", 2, 3, ["thessalonians", "thess", "thes", "th"]),
        BibleBook("1 Timothy", 1, 6, ["timothy", "tim", "tm"]),
        BibleBook("2 Timothy", 2, 4, ["timothy", "tim", "tm"]),
        BibleBook("Titus", nil, 3, ["titus", "tit"]),
        BibleBook("Philemon", nil, 1, ["philemon", "philem", "phm", "phlm"]),
        BibleBook("Hebrews", nil, 13, ["hebrews", "heb"]),
        BibleBook("James", nil, 5, ["james", "jas", "jm"]),
        BibleBook("1 Peter", 1, 5, ["peter", "pet", "pt"]),
        BibleBook("2 Peter", 2, 3, ["peter", "pet", "pt"]),
        BibleBook("1 John", 1, 5, ["john", "jn", "jhn", "joh"]),
        BibleBook("2 John", 2, 1, ["john", "jn", "jhn", "joh"]),
        BibleBook("3 John", 3, 1, ["john", "jn", "jhn", "joh"]),
        BibleBook("Jude", nil, 1, ["jude", "jde"]),
        BibleBook("Revelation", nil, 22, ["revelation", "revelations", "apocalypse", "rev", "rv"]),
    ]
}

/// A place in the Bible: a chapter, a verse, or a run of either.
///
/// `verse` nil is the whole chapter (or, with `endChapter`, chapters
/// `chapter` to `endChapter`). `endChapter` is set only when the run crosses
/// into a later chapter, and `endVerse` only when the run ends somewhere
/// other than where it starts.
public struct ScriptureReference: Sendable, Hashable, CustomStringConvertible {
    public let book: BibleBook
    public let chapter: Int
    public let verse: Int?
    public let endChapter: Int?
    public let endVerse: Int?

    public init(book: BibleBook, chapter: Int, verse: Int? = nil, endChapter: Int? = nil, endVerse: Int? = nil) {
        self.book = book
        self.chapter = chapter
        self.verse = verse
        self.endChapter = endChapter
        self.endVerse = endVerse
    }

    /// The chapter's title in the bundled KJV, which is how it is found:
    /// "Romans 3", "Song of Solomon 2", "Jude 1".
    public var chapterTitle: String { "\(book.name) \(chapter)" }

    /// The same place where its chapter counts `verses` more verses before it.
    func shifted(by verses: Int) -> ScriptureReference {
        ScriptureReference(book: book, chapter: chapter, verse: verse.map { $0 + verses },
                           endChapter: endChapter, endVerse: endVerse.map { $0 + verses })
    }

    /// The verses to mark in the first chapter, first and last; nil for a
    /// whole chapter. A run into a later chapter marks to the end of the
    /// first (`last` nil).
    public var versesInFirstChapter: (first: Int, last: Int?)? {
        guard let verse else { return nil }
        if endChapter != nil { return (verse, nil) }
        return (verse, endVerse ?? verse)
    }

    /// As it is usually written: "Romans 3:28", "John 3:16–18", "Psalm 23",
    /// "Psalms 1–3", "Romans 3:21–4:2", "Jude 5". The range dash is an en dash.
    public var display: String {
        // One psalm is "Psalm 23"; the book, or several, is "Psalms".
        let name = book.name == "Psalms" && endChapter == nil ? "Psalm" : book.name
        let dash = "\u{2013}"
        if book.singleChapter {
            guard let verse else { return name }
            return endVerse.map { "\(name) \(verse)\(dash)\($0)" } ?? "\(name) \(verse)"
        }
        guard let verse else {
            guard let endChapter else { return "\(name) \(chapter)" }
            return endVerse.map { "\(name) \(chapter)\(dash)\(endChapter):\($0)" }
                ?? "\(name) \(chapter)\(dash)\(endChapter)"
        }
        if let endChapter {
            return "\(name) \(chapter):\(verse)\(dash)\(endChapter):\(endVerse ?? 0)"
        }
        return endVerse.map { "\(name) \(chapter):\(verse)\(dash)\($0)" } ?? "\(name) \(chapter):\(verse)"
    }

    public var description: String { display }

    // MARK: - Parsing

    /// `text` as one reference, the whole of it give or take surrounding
    /// space and a closing full stop or question mark, or nil when it is
    /// anything more or less: "Romans 3:28" is a reference, "Romans 3:28 and
    /// grace" is not. What Search uses, so only a query that *is* a reference
    /// goes straight to the verse.
    public static func parse(_ text: String) -> ScriptureReference? {
        let ns = text as NSString
        guard let match = whole.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return resolve(match, in: ns, prose: false)
    }

    /// Every reference in `text`, in order: "What does Paul mean in Rom 3:28
    /// and Jas 2:24?" holds Romans 3:28 and James 2:24. What Ask uses.
    ///
    /// Stricter than `parse` about words that are also ordinary English
    /// ("mark 2", "job 3"): in a sentence they need a capital letter or a
    /// verse to count. "Is" and "Am" (Isaiah, Amos) need both, so "it is
    /// 3:30" is a time and not Isaiah.
    public static func findAll(_ text: String) -> [ScriptureReference] {
        let ns = text as NSString
        return anywhere.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .compactMap { resolve($0, in: ns, prose: true) }
    }

    /// Group 1 the number in front, 2 the book, 3 the chapter, 4 the verse,
    /// 5 and 6 the end of a run ("-18", "-4:2").
    public static let pattern: String = "(?:(\(ordinals))\\s*)?(\(aliasPattern))\\.?\\s*"
        + "([0-9]{1,3})"
        + "(?:\\s*[:.]\\s*([0-9]{1,3})[ab]?)?"
        + "(?:\\s*[-\u{2010}\u{2011}\u{2013}\u{2014}]\\s*([0-9]{1,3})"
        + "(?:\\s*[:.]\\s*([0-9]{1,3}))?[ab]?)?"

    private static let ordinals = "[123]|iii|ii|i|1st|2nd|3rd|first|second|third"

    // The pattern is a constant; a failure to compile it is a programming
    // error that every test run would catch.
    // swiftlint:disable force_try
    private static let anywhere = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}])\(pattern)(?![\\p{L}\\p{N}])", options: [.caseInsensitive])
    private static let whole = try! NSRegularExpression(
        pattern: "^\\s*\(pattern)[.?!]?\\s*$", options: [.caseInsensitive])
    // swiftlint:enable force_try

    /// Every alias, longest first so "song of songs" is tried before "song",
    /// then alphabetically, with its spaces matching any run of whitespace.
    private static let aliasPattern: String = {
        let aliases = Set(BibleBook.all.flatMap(\.aliases)).sorted { a, b in
            a.utf16.count != b.utf16.count ? a.utf16.count > b.utf16.count : a < b
        }
        return aliases.map { $0.replacingOccurrences(of: " ", with: "\\s+") }.joined(separator: "|")
    }()

    private struct AliasKey: Hashable {
        let ordinal: Int?
        let alias: String
    }

    /// Books by number and alias: (nil, "romans"), (1, "cor").
    private static let byAlias: [AliasKey: BibleBook] = {
        var out: [AliasKey: BibleBook] = [:]
        for book in BibleBook.all {
            for alias in book.aliases { out[AliasKey(ordinal: book.ordinal, alias: alias)] = book }
        }
        return out
    }()

    /// Words that are also ordinary English, which in a sentence need a
    /// capital or a verse to be read as a book.
    private static let ordinaryWords: Set<String> = [
        "act", "acts", "col", "ex", "hos", "job", "jon", "judges", "lam",
        "mark", "numbers", "pro", "song", "songs",
    ]

    /// Words that are a book only with a verse, everywhere, and in a
    /// sentence only with a capital as well.
    private static let strictWords: Set<String> = ["is", "am"]

    private static func ordinal(_ text: String?) -> Int? {
        switch text?.lowercased() {
        case "1", "i", "1st", "first": 1
        case "2", "ii", "2nd", "second": 2
        case "3", "iii", "3rd", "third": 3
        default: nil
        }
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: NSString) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    private static func resolve(_ match: NSTextCheckingResult, in text: NSString, prose: Bool) -> ScriptureReference? {
        guard let typed = group(match, 2, in: text), let chapterText = group(match, 3, in: text),
              let chapter = Int(chapterText) else { return nil }
        let alias = typed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let ordinal = ordinal(group(match, 1, in: text))
        // A number in front of a book that has none ("read 2 Romans 8") is
        // not part of the reference in a sentence; on its own it makes none.
        let book = byAlias[AliasKey(ordinal: ordinal, alias: alias)]
            ?? (ordinal == nil || !prose ? nil : byAlias[AliasKey(ordinal: nil, alias: alias)])
        guard let book else { return nil }

        let verse = group(match, 4, in: text).flatMap { Int($0) }
        let end1 = group(match, 5, in: text).flatMap { Int($0) }
        let end2 = group(match, 6, in: text).flatMap { Int($0) }

        let first = typed.first.map(String.init) ?? ""
        let capital = first != first.lowercased()
        if strictWords.contains(alias), verse == nil || (prose && !capital) {
            return nil
        }
        if prose, book.ordinal == nil, ordinaryWords.contains(alias), verse == nil, !capital {
            return nil
        }
        return build(book, chapter, verse, end1, end2)
    }

    /// The reference the numbers make in `book`, or nil when they don't make
    /// one: a chapter the book doesn't have, a verse 0, a run that ends
    /// before it starts.
    private static func build(_ book: BibleBook, _ chapter: Int, _ verse: Int?, _ end1: Int?,
                              _ end2: Int?) -> ScriptureReference? {
        if book.singleChapter, verse == nil {
            // "Jude 5", "Jude 5-7": the number is a verse.
            if end2 != nil { return nil }
            return checked(book, 1, chapter, nil, end1)
        }
        guard let verse else {
            guard let end1 else { return checked(book, chapter, nil, nil, nil) }
            guard let end2 else {
                // "Romans 1-3": chapters.
                return end1 == chapter ? checked(book, chapter, nil, nil, nil) : checked(book, chapter, nil, end1, nil)
            }
            // "Romans 1-3:5"
            return checked(book, chapter, nil, end1, end2)
        }
        guard let end1 else { return checked(book, chapter, verse, nil, nil) }
        guard let end2 else {
            // "John 3:16-18": verses of one chapter.
            return checked(book, chapter, verse, nil, end1 == verse ? nil : end1)
        }
        // "Romans 3:21-4:2", or "John 3:16-3:18" within one chapter.
        if end1 == chapter {
            return checked(book, chapter, verse, nil, end2 == verse ? nil : end2)
        }
        return checked(book, chapter, verse, end1, end2)
    }

    private static func checked(_ book: BibleBook, _ chapter: Int, _ verse: Int?, _ endChapter: Int?,
                                _ endVerse: Int?) -> ScriptureReference? {
        guard chapter >= 1, chapter <= book.chapters else { return nil }
        if let verse, verse < 1 { return nil }
        if let endChapter, endChapter <= chapter || endChapter > book.chapters { return nil }
        if let endVerse {
            if endVerse < 1 { return nil }
            if endChapter == nil {
                guard let verse, endVerse > verse else { return nil }
            }
        }
        return ScriptureReference(book: book, chapter: chapter, verse: verse, endChapter: endChapter,
                                  endVerse: endVerse)
    }
}
