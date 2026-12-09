// Port of lib/src/speech/speech_script.dart (`speechScript`, `speakable`).
//
// Golden fixture: shared/golden/speech/speech.json, written by
// test/speech_golden_test.dart and checked here by SpeechGoldenTests, so both
// apps say the same words for a section and mark the same ranges while they
// say them.
//
// What read-aloud says for a section, and where in the text each piece is. A
// voice takes one utterance at a time: a heading, a verse, or a sentence or two
// of prose. Each keeps the UTF-16 range of the unit's content it was read from
// (the offsets highlights use), so the reader can mark the words being spoken
// and start from the verse a reader tapped. What is spoken is not what is
// printed: verse numbers are left out, footnote markers are dropped, `LORD` is
// said as a word rather than spelled, and `1 Cor. 2:9` is read the way a
// person reads it aloud.
//
// The patterns are the Dart file's strings, character for character. They
// spell out their classes instead of using `\s`, `\d` or `\b`, which Dart and
// ICU define differently, so NSRegularExpression matches what Dart's RegExp
// does. NSString is used throughout because its offsets are UTF-16 code units,
// as Dart's are.

import Foundation

/// One piece of a section for a voice to say.
public struct SpeechUtterance: Sendable, Hashable {
    /// The segment this was read from, or nil for the section's heading.
    public let segment: Int?
    /// UTF-16 offsets into the unit's content of the words this says. Both
    /// are 0 for the heading, which is not part of the content.
    public let start: Int
    public let end: Int
    /// The words to say, already made speakable (`SpeechScript.speakable`).
    public let text: String

    public init(segment: Int?, start: Int, end: Int, text: String) {
        self.segment = segment
        self.start = start
        self.end = end
        self.text = text
    }

    public var isHeading: Bool { segment == nil }
}

public enum SpeechScript {
    /// The longest piece handed to a voice at once, in UTF-16 code units.
    ///
    /// Neural voices read a few hundred phonemes at a time and get slower and
    /// less steady past that; system voices cope with any length but can only
    /// be paused or skipped between utterances. A long sentence is broken at
    /// its clauses to stay under this.
    public static let maxUtteranceLength = 320

    /// Everything read-aloud says for one section, in order: the heading, then
    /// the passage, a verse or a sentence at a time.
    public static func utterances(title: String?, content: String, passage: SegmentedPassage) -> [SpeechUtterance] {
        var out: [SpeechUtterance] = []
        let heading = speakable(title ?? "")
        if !heading.isEmpty {
            out.append(SpeechUtterance(segment: nil, start: 0, end: 0, text: heading))
        }
        let ns = content as NSString
        for segment in passage.segments {
            // A paragraph that is nothing but an editor's bracketed note
            // (`[LVII. Ben.]`, an edition's sermon numbers) is apparatus.
            if Pattern.editorialNote.matches(segment.text) { continue }
            // A verse's range starts at its number, which isn't read; the
            // words are `segment.text`, found from the start of the range.
            var from = segment.start
            if segment.start <= ns.length {
                let found = ns.range(of: segment.text, options: .literal,
                                     range: NSRange(location: segment.start, length: ns.length - segment.start))
                if found.location != NSNotFound && found.location <= segment.end { from = found.location }
            }
            for (start, end) in pieces(ns, from, segment.end) {
                let raw = ns.substring(with: NSRange(location: start, length: end - start))
                // A paragraph's own number (`4.`, `LVII.`), printed as a
                // sentence of its own: not read, as a verse's number isn't.
                if Pattern.paragraphNumber.matches(raw) { continue }
                let text = speakable(raw)
                if text.isEmpty { continue }
                out.append(SpeechUtterance(segment: segment.index, start: start, end: end, text: text))
            }
        }
        return out
    }

    /// `text` as it should be said: markers dropped, editorial brackets
    /// opened, capitals and citations made readable, whitespace collapsed.
    public static func speakable(_ text: String) -> String {
        var out = Pattern.markers.replace(text) { _, _ in "" }
        // `[part of]`: the editor's words are read, the brackets aren't.
        out = out.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")

        out = Pattern.capitalWord.replace(out) { match, ns in
            let word = ns.substring(with: match.range)
            if Pattern.romanNumeral.matches(word) || spelled.contains(word) { return word }
            let units = Array(word.utf16)
            return String(decoding: units[0..<1], as: UTF16.self)
                + DartText.lowercased(String(decoding: units[1...], as: UTF16.self))
        }
        out = Pattern.bookCitation.replace(out) { match, ns in
            let abbreviation = ns.substring(with: match.range(at: 1))
            return books[DartText.lowercased(abbreviation)] ?? ns.substring(with: match.range)
        }
        out = Pattern.numberedBook.replace(out) { match, ns in
            let number = Int(ns.substring(with: match.range(at: 1))) ?? 1
            return "\(ordinals[number - 1]) \(ns.substring(with: match.range(at: 2)))"
        }
        out = Pattern.chapterVerse.replace(out) { match, ns in
            let chapter = ns.substring(with: match.range(at: 1))
            let verse = ns.substring(with: match.range(at: 2))
            let last = match.range(at: 3)
            return last.location == NSNotFound
                ? "\(chapter) verse \(verse)"
                : "\(chapter) verses \(verse) to \(ns.substring(with: last))"
        }
        for (pattern, words) in Pattern.shortForms {
            out = pattern.replace(out) { _, _ in words }
        }
        out = Pattern.whitespaceRun.replace(out) { _, _ in " " }
        // Where a dropped marker left a space before a stop or a comma.
        out = Pattern.spaceBeforeStop.replace(out) { _, _ in "" }
        return DartText.trimmed(out)
    }

    // MARK: - Pieces

    /// `start..<end` of `content` split into sentences, and any sentence
    /// longer than `maxUtteranceLength` split again at its clauses.
    static func pieces(_ content: NSString, _ start: Int, _ end: Int) -> [(Int, Int)] {
        guard end > start else { return [] }
        let text = content.substring(with: NSRange(location: start, length: end - start)) as NSString
        var sentences: [(Int, Int)] = []
        var cursor = 0
        for boundary in Pattern.sentenceEnd.matches(in: text) {
            if abbreviationBefore(text, boundary.range.location) { continue }
            sentences.append((cursor, boundary.range.location))
            cursor = boundary.range.location + boundary.range.length
        }
        sentences.append((cursor, text.length))

        let units = Array((text as String).utf16)
        var out: [(Int, Int)] = []
        for (s, e) in sentences {
            for (a, b) in clauses(text, s, e) {
                let kept = DartText.trimmedBounds(units, a..<b)
                if kept.isEmpty { continue }
                out.append((start + kept.lowerBound, start + kept.upperBound))
            }
        }
        return out
    }

    /// Splits `s..<e` of `text` into runs no longer than `maxUtteranceLength`,
    /// at the last `;`, `:`, `—` or `,` before the limit, else the last space.
    static func clauses(_ text: NSString, _ s: Int, _ e: Int) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var from = s
        while e - from > maxUtteranceLength {
            let limit = from + maxUtteranceLength
            var cut = -1
            for mark in [";", ":", "\u{2014}", ","] {
                let at = lastIndex(of: mark, in: text, startingAtOrBefore: limit - 1)
                // Not so early that the piece is a word or two.
                if at > from + maxUtteranceLength / 3 && at > cut {
                    cut = at + 1
                    break
                }
            }
            if cut < 0 {
                let space = lastIndex(of: " ", in: text, startingAtOrBefore: limit)
                cut = space > from ? space : limit
            }
            out.append((from, cut))
            from = cut
        }
        out.append((from, e))
        return out
    }

    /// Dart's `lastIndexOf(mark, start)` for a one-code-unit mark.
    private static func lastIndex(of mark: String, in text: NSString, startingAtOrBefore start: Int) -> Int {
        let upper = min(start + 1, text.length)
        guard upper > 0 else { return -1 }
        let found = text.range(of: mark, options: [.literal, .backwards], range: NSRange(location: 0, length: upper))
        return found.location == NSNotFound ? -1 : found.location
    }

    private static func abbreviationBefore(_ text: NSString, _ end: Int) -> Bool {
        guard end >= 1, text.character(at: end - 1) == 0x2E else { return false }
        var start = end - 1
        while start > 0 && isWordUnit(text.character(at: start - 1)) { start -= 1 }
        let word = text.substring(with: NSRange(location: start, length: end - 1 - start))
        guard !word.isEmpty else { return false }
        if word.utf16.count == 1, let unit = word.utf16.first, unit >= 0x41 && unit <= 0x5A { return true }
        return noBreakAfter.contains(DartText.lowercased(word))
    }

    private static func isWordUnit(_ unit: unichar) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) || unit == 0x2E
    }

    // MARK: - Words

    /// Words a full stop follows without ending the sentence: titles, the
    /// Latin pointers, and the books of the Bible as citations shorten them.
    private static let noBreakAfter: Set<String> = Set([
        "mr", "mrs", "ms", "messrs", "dr", "st", "sts", "rev", "revd", "fr",
        "prof", "cf", "viz", "e.g", "i.e", "ch", "chap", "ver", "vv", "vol",
        "no", "p", "pp", "ibid", "comp", "sc", "ps", "psa",
    ]).union(books.keys)

    /// The books of the Bible as citations in the corpus abbreviate them, keyed
    /// in lower case, with the name to say.
    private static let books: [String: String] = [
        "gen": "Genesis", "exod": "Exodus", "ex": "Exodus", "lev": "Leviticus",
        "num": "Numbers", "deut": "Deuteronomy", "josh": "Joshua",
        "judg": "Judges", "sam": "Samuel", "kgs": "Kings", "chron": "Chronicles",
        "neh": "Nehemiah", "esth": "Esther", "psa": "Psalm", "ps": "Psalm",
        "prov": "Proverbs", "eccl": "Ecclesiastes", "eccles": "Ecclesiastes",
        "cant": "Song of Songs", "isa": "Isaiah", "esa": "Isaiah",
        "jer": "Jeremiah", "lam": "Lamentations", "ezek": "Ezekiel",
        "dan": "Daniel", "hos": "Hosea", "obad": "Obadiah", "mic": "Micah",
        "nah": "Nahum", "hab": "Habakkuk", "zeph": "Zephaniah", "hag": "Haggai",
        "zech": "Zechariah", "mal": "Malachi", "matt": "Matthew", "mt": "Matthew",
        "mk": "Mark", "lk": "Luke", "jn": "John", "rom": "Romans",
        "cor": "Corinthians", "gal": "Galatians", "eph": "Ephesians",
        "phil": "Philippians", "col": "Colossians", "thess": "Thessalonians",
        "tim": "Timothy", "tit": "Titus", "philem": "Philemon", "heb": "Hebrews",
        "jas": "James", "pet": "Peter", "rev": "Revelation",
    ]

    private static let ordinals = ["First", "Second", "Third"]

    /// Abbreviations meant to be spelled out, so not read as words.
    private static let spelled: Set<String> = ["AD", "BC", "KJV", "ASV", "NT", "OT", "UK", "USA"]
}

/// The Dart file's patterns, compiled once.
private enum Pattern {
    /// Dart's `\s`: Unicode spaces and line ends, and U+FEFF.
    static let ws = #"[\t\n\x0B\f\r    -     　﻿]"#
    /// Dart's `\b` at the start and at the end of a word of ASCII letters and digits.
    static let wordStart = #"(?<![A-Za-z0-9_])"#
    static let wordEnd = #"(?![A-Za-z0-9_])"#

    static let editorialNote = DartRegExp(#"^\[[^\[\]]*\]$"#)
    static let paragraphNumber = DartRegExp(#"^(?:[0-9]{1,4}|[IVXLCDM]{1,8})\.$"#)
    static let sentenceEnd = DartRegExp(#"(?<=[.!?][")\]”’]?)"# + ws + #"+(?=[A-Z"“‘(\[])"#)
    static let bookCitation = DartRegExp(wordStart + #"([A-Za-z]{2,6})\.(?="# + ws + #"*[0-9])"#)
    static let chapterVerse = DartRegExp(wordStart + #"([0-9]{1,3}):([0-9]{1,3})"#
        + "(?:" + ws + "*[-–]" + ws + #"*([0-9]{1,3}))?"# + wordEnd)
    static let markers = DartRegExp(ws + #"*\[(?:[0-9]{1,3}|sic|"# + ws + #"*)\]|[*†‡]"#)
    static let capitalWord = DartRegExp(wordStart + "[A-Z][A-Z’']+" + wordEnd)
    static let romanNumeral = DartRegExp(#"^M{0,4}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$"#)
    static let numberedBook = DartRegExp(wordStart + "([123])" + ws
        + "+(Samuel|Kings|Chronicles|Corinthians|Thessalonians|Timothy|Peter|John)" + wordEnd)
    static let shortForms: [(DartRegExp, String)] = [
        // The stop stays, as it may also end the sentence.
        (DartRegExp("&c(?![A-Za-z])"), "et cetera"),
        (DartRegExp(wordStart + #"viz\."#), "namely"),
        (DartRegExp(wordStart + #"i\."# + ws + #"?e\."#), "that is"),
        (DartRegExp(wordStart + #"e\."# + ws + #"?g\."#), "for example"),
        (DartRegExp(wordStart + #"cf\."#), "compare"),
        (DartRegExp(wordStart + #"ibid\."#), "in the same place"),
        (DartRegExp(wordStart + #"(?:ch|chap)\.(?="# + ws + "*[0-9])"), "chapter"),
        (DartRegExp(wordStart + #"vv\.(?="# + ws + "*[0-9])"), "verses"),
        (DartRegExp(wordStart + #"(?:ver|v)\.(?="# + ws + "*[0-9])"), "verse"),
        (DartRegExp(ws + "&" + ws), " and "),
    ]
    static let whitespaceRun = DartRegExp(ws + "+")
    static let spaceBeforeStop = DartRegExp(" (?=[,.;:!?])")

    /// An NSRegularExpression used the way Dart's RegExp is here: `^` and `$`
    /// at the ends of the whole string, matches found leftmost first.
    struct DartRegExp: @unchecked Sendable {
        let expression: NSRegularExpression

        init(_ pattern: String) {
            // The patterns are constants; one that doesn't compile is a bug.
            expression = try! NSRegularExpression(pattern: pattern)
        }

        func matches(_ text: String) -> Bool {
            let ns = text as NSString
            return expression.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
        }

        func matches(in text: NSString) -> [NSTextCheckingResult] {
            expression.matches(in: text as String, range: NSRange(location: 0, length: text.length))
        }

        /// Dart's `replaceAllMapped`.
        func replace(_ text: String, with replacement: (NSTextCheckingResult, NSString) -> String) -> String {
            let ns = text as NSString
            let found = matches(in: ns)
            guard !found.isEmpty else { return text }
            var out = ""
            var cursor = 0
            for match in found {
                out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                out += replacement(match, ns)
                cursor = match.range.location + match.range.length
            }
            out += ns.substring(from: cursor)
            return out
        }
    }
}
