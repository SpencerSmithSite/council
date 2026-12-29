// "Is this quote real?" and the Exact / Close labels on search results.
// Ported from lib/src/services/search/quote_check.dart, with the same rules
// and test cases (test/quote_check_test.dart, QuoteCheckTests.swift).

import Foundation

/// How closely a passage holds the words a reader typed. Ordered best first,
/// so `<` compares them.
public enum QuoteMatchKind: Int, Sendable, Hashable, Comparable {
    /// Every word, in order, with nothing between: word for word.
    case exact
    /// All but a word or so, or every word with a letter different (an old
    /// spelling, a typo): what a line quoted from memory looks like.
    case near
    /// Three in five of the words or more, in order, in one place, with
    /// others missing: a line cut down, or two sentences run together.
    case partial
    /// Not in this passage in any of those senses.
    case none

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Where and how well one passage holds a quotation.
public struct QuoteMatch: Sendable, Hashable {
    public let kind: QuoteMatchKind
    /// The matched words in the passage, as UTF-16 offsets into its content:
    /// from the first matched word's start to the last one's end. Empty at 0
    /// when `kind` is `.none`.
    public let range: Range<Int>
    /// Which of the quotations given to `QuoteCheck.matchAny` this is.
    public let quote: Int

    public init(_ kind: QuoteMatchKind, range: Range<Int> = 0..<0, quote: Int = 0) {
        self.kind = kind
        self.range = range
        self.quote = quote
    }

    public static let nothing = QuoteMatch(.none)
}

/// What Search says about a quotation: the passage that holds it best, and
/// how well.
public struct QuoteVerdict: Sendable, Hashable {
    public let kind: QuoteMatchKind
    /// The quotation checked: the part of the query in quote marks, or all
    /// of it.
    public let quote: String
    /// Which of the passages it was given holds the quotation best, or nil
    /// when none does.
    public let index: Int?
    public let match: QuoteMatch
    /// How many works hold it as well as `index` does, its own included
    /// (passages, when no works were given).
    public let alsoIn: Int
    /// The installed author the reader named beside the quotation, when they
    /// named one ("… — Luther").
    public let namedAuthor: String?

    public init(kind: QuoteMatchKind, quote: String, index: Int? = nil, match: QuoteMatch = .nothing,
                alsoIn: Int = 0, namedAuthor: String? = nil) {
        self.kind = kind
        self.quote = quote
        self.index = index
        self.match = match
        self.alsoIn = alsoIn
        self.namedAuthor = namedAuthor
    }

    /// The verdict in a few words. `within` is the author or work the search
    /// was kept inside, if any.
    public func headline(within: String? = nil) -> String {
        switch kind {
        case .exact: "Word for word"
        case .near: "Nearly word for word"
        case .partial: "Only in part"
        case .none: within.map { "Not in \($0)" } ?? "Not in your library"
        }
    }

    /// What the headline means, in a sentence.
    public func explanation(within: String? = nil) -> String {
        switch kind {
        case .exact: "These words are in your library as you have them."
        case .near: "The source has a word or a spelling different."
        case .partial: "Some of these words are here in this order. Others are missing or changed."
        case .none:
            within.map { "Nothing in \($0) has these words." }
                ?? "No work you have installed has these words. A line can still be genuine if it comes from a work you don\u{2019}t have."
        }
    }

    /// Who the line was found under, when the reader pinned it on someone
    /// else: "Found in John Calvin, not Martin Luther." Nil when they named
    /// no one, when it is theirs, and when it wasn't found at all. Found
    /// only in part (a line remembered in another translation, say), the
    /// closest words are still named: "Closest found in John Calvin, not
    /// Martin Luther."
    public func attributionNote(_ foundAuthor: String?) -> String? {
        guard let named = namedAuthor, kind != .none else { return nil }
        let found = DartText.trimmed(foundAuthor ?? "")
        if !found.isEmpty && QuoteCheck.sameAuthor(named, found) { return nil }
        if kind == .partial { return found.isEmpty ? nil : "Closest found in \(found), not \(named)." }
        return found.isEmpty ? "Not found under \(named)." : "Found in \(found), not \(named)."
    }

    /// "Also in 2 other works." when more than one holds it as closely.
    public var alsoNote: String? {
        switch alsoIn {
        case ..<2: nil
        case 2: "Also in 1 other work."
        default: "Also in \(alsoIn - 1) other works."
        }
    }
}

/// Checks a quotation against passages: word for word, nearly, only in part,
/// or not at all.
///
/// Misattributed quotations are everywhere in this field, and a library that
/// holds the text is what can settle them. Search runs a reader's words as an
/// exact phrase first, then with every word close together, then any word
/// (`Retrieval.lexicalSearch`); this looks at what came back and says how
/// closely each passage holds the words, so a passage that is merely on the
/// topic is never read as the source of a line.
///
/// Words are compared the way full-text search compares them: case folded and
/// accents removed, punctuation ignored. Two words of four letters or more
/// that differ by one letter (two, from eight letters) count as the same word
/// spelled differently: *Saviour* and *Savior*, *heauen* and *heaven*. A
/// match with any such word is `.near`, never exact.
public enum QuoteCheck {
    /// The fewest words worth checking as a quotation. One word is a search.
    public static let minWords = 2
    /// The most words of a quotation compared; longer ones are checked on
    /// their first `maxWords`. As Search's phrase limit.
    public static let maxWords = 64
    /// How many words an unquoted query needs before Search treats it as a
    /// pasted line and says where it was found.
    public static let pastedLineWords = 6

    /// Characters that open or close a quotation, as Search reads them.
    static let quoteMarks: Set<Unicode.Scalar> = ["\u{22}", "\u{201C}", "\u{201D}", "\u{201E}"]

    // Alignment scores. A word matched outweighs a word missing on either
    // side, so the alignment bridges a word or two left out; a different word
    // costs more than one missing, so it is never taken for two.
    private static let exactScore = 4
    private static let spellingScore = 3
    private static let otherWordCost = 3
    private static let missingCost = 2

    // MARK: - Reading the query

    /// The quotations in `query`: each part in quote marks ("…" or “…”), or,
    /// when nothing is quoted, the whole query. Only those of `minWords`
    /// words or more.
    public static func quotations(_ query: String) -> [String] {
        var quoted: [String] = []
        var buffer = String.UnicodeScalarView()
        var inQuote = false
        for scalar in query.unicodeScalars {
            if quoteMarks.contains(scalar) {
                if inQuote { quoted.append(DartText.trimmed(String(buffer))) }
                buffer = String.UnicodeScalarView()
                inQuote.toggle()
            } else if inQuote {
                buffer.append(scalar)
            }
        }
        let candidates = quoted.isEmpty ? [DartText.trimmed(query)] : quoted
        return candidates.filter { wordCount($0) >= minWords }
    }

    /// Whether `query` puts a quotation in quote marks: a reader asking
    /// whether these words are real, not searching a topic.
    public static func isQuoted(_ query: String) -> Bool {
        let marks = query.unicodeScalars.filter { quoteMarks.contains($0) }.count
        return marks >= 2 && !quotations(query).isEmpty
    }

    /// Whether Search should say what it found of `query` as a quotation.
    ///
    /// Always when the reader put it in quote marks: they are asking. Without
    /// them, only for a line of `pastedLineWords` words or more that was
    /// found word for word or nearly, so a search for a topic is never told
    /// it "isn't in your library".
    public static func offersVerdict(_ query: String, _ kind: QuoteMatchKind) -> Bool {
        if isQuoted(query) { return true }
        guard kind == .exact || kind == .near else { return false }
        return wordCount(query) >= pastedLineWords
    }

    /// What `query` says outside its quote marks: where a reader names who
    /// the line is pinned on. Empty when nothing is quoted.
    public static func attribution(_ query: String) -> String {
        guard isQuoted(query) else { return "" }
        var out = String.UnicodeScalarView()
        var inQuote = false
        for scalar in query.unicodeScalars {
            if quoteMarks.contains(scalar) {
                inQuote.toggle()
                out.append(" ")
            } else if !inQuote {
                out.append(scalar)
            }
        }
        return DartText.trimmed(String(out))
    }

    // MARK: - Authors

    /// Words that name nobody on their own.
    private static let nameStopwords: Set<String> = [
        "the", "of", "and", "saint", "st", "st.", "pope", "bishop", "john",
        "gregory", "thomas", "de", "von", "van", "a", "an",
    ]

    /// The words of a name that tell its owner apart, folded.
    private static func nameKey(_ name: String) -> Set<String> {
        Set(words(in: name).map(\.text).filter { $0.unicodeScalars.count >= 3 && !nameStopwords.contains($0) })
    }

    /// The one author in `authors` that `text` names, or nil when it names
    /// none of them or several equally.
    ///
    /// An author is named by a word of their name that tells them apart:
    /// three letters or more, not a title or a common first name ("Saint",
    /// "John"), compared folded. Naming more of a name wins ("Jonathan
    /// Edwards" over "Edwards" alone), and a tie names no one.
    public static func namedAuthor(_ text: String, authors: [String]) -> String? {
        let said = Set(words(in: text).map(\.text))
        guard !said.isEmpty else { return nil }
        var best: String?
        var bestCount = 0
        var tied = false
        var seen = Set<String>()
        for author in authors where seen.insert(author).inserted {
            let count = nameKey(author).filter(said.contains).count
            guard count > 0 else { continue }
            if count > bestCount {
                best = author
                bestCount = count
                tied = false
            } else if count == bestCount {
                tied = true
            }
        }
        return tied ? nil : best
    }

    /// Whether `a` and `b` name the same person: one's distinguishing words
    /// all in the other ("Calvin" and "John Calvin").
    public static func sameAuthor(_ a: String, _ b: String) -> Bool {
        let ka = nameKey(a), kb = nameKey(b)
        if ka.isEmpty || kb.isEmpty { return fold(DartText.trimmed(a)) == fold(DartText.trimmed(b)) }
        return ka.isSubset(of: kb) || kb.isSubset(of: ka)
    }

    // MARK: - The verdict

    /// Checks `query`'s quotations against `contents`, in search order, and
    /// says which holds them best.
    ///
    /// `matches` are `matchAny`'s answers for `contents`, when the caller has
    /// them already (Search labels every row with them). `works` names each
    /// passage's work (its source id), so `alsoIn` counts works rather than
    /// passages.
    ///
    /// The best kind wins; among passages that hold the quotation equally
    /// well the earliest work does (`years`, as `yearOf` reads
    /// `date_composed`), so a line found in Augustine and in a sermon quoting
    /// him is Augustine's. Then search order.
    public static func judge(_ query: String, contents: [String], matches: [QuoteMatch]? = nil,
                             years: [String?]? = nil, works: [Int?]? = nil,
                             known: [String]? = nil) -> QuoteVerdict {
        let quotes = quotations(query)
        let quote = quotes.first ?? DartText.trimmed(query)
        let named = known.flatMap { namedAuthor(attribution(query), authors: $0) }
        guard !quotes.isEmpty else { return QuoteVerdict(kind: .none, quote: quote, namedAuthor: named) }

        var bestIndex: Int?
        var bestMatch = QuoteMatch.nothing
        var bestYear = noYear
        var holding = Set<Int?>()
        for (i, content) in contents.enumerated() {
            let match = matches?[i] ?? matchAny(quotes, content)
            guard match.kind != .none else { continue }
            let year = yearOf(years?[i] ?? nil)
            let work: Int? = works == nil ? i : works![i]
            if match.kind < bestMatch.kind {
                bestIndex = i
                bestMatch = match
                bestYear = year
                holding = [work]
            } else if match.kind == bestMatch.kind {
                holding.insert(work)
                if year < bestYear {
                    bestIndex = i
                    bestMatch = match
                    bestYear = year
                }
            }
        }
        return QuoteVerdict(kind: bestMatch.kind, quote: bestIndex == nil ? quote : quotes[bestMatch.quote],
                            index: bestIndex, match: bestMatch, alsoIn: holding.count, namedAuthor: named)
    }

    static let noYear = 1 << 30

    /// The year a `date_composed` names, for putting works in order: the
    /// first number in it ("c. 397", "1536–1559"), negative before Christ
    /// ("150 BC"), the middle of a century ("4th century" is 350). Unknown
    /// sorts last.
    public static func yearOf(_ date: String?) -> Int {
        guard let date else { return noYear }
        let scalars = Array(date.unicodeScalars)
        func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 0x30 && s.value <= 0x39 }
        guard var k = scalars.firstIndex(where: isDigit) else { return noYear }
        var year = 0
        var digits = 0
        while k < scalars.count, isDigit(scalars[k]), digits < 4 {
            year = year * 10 + Int(scalars[k].value - 0x30)
            k += 1
            digits += 1
        }
        // What follows, as Dart's `\s*(st|nd|rd|th)?\s*(century|cent\.?)?`.
        let rest = String(String.UnicodeScalarView(scalars[k...])).lowercased()
        var tail = Substring(rest)
        func skipSpaces() { tail = tail.drop { DartText.isRegExpWhitespace($0.unicodeScalars.first!) } }
        skipSpaces()
        for suffix in ["st", "nd", "rd", "th"] where tail.hasPrefix(suffix) {
            tail = tail.dropFirst(suffix.count)
            break
        }
        skipSpaces()
        if tail.hasPrefix("century") || tail.hasPrefix("cent") { year = (year - 1) * 100 + 50 }
        let lower = date.lowercased()
        if lower.contains("bc") || lower.contains("b.c") { year = -year }
        return year
    }

    // MARK: - Matching

    /// How closely `content` holds the best of `quotes`, with which one it
    /// was: the first of the best kind.
    public static func matchAny(_ quotes: [String], _ content: String) -> QuoteMatch {
        var best = QuoteMatch.nothing
        for (k, quote) in quotes.enumerated() {
            let m = match(quote, content)
            if m.kind < best.kind {
                best = QuoteMatch(m.kind, range: m.range, quote: k)
                if m.kind == .exact { break }
            }
        }
        return best
    }

    /// How closely `content` holds `quote`.
    ///
    /// The best local alignment of the quotation's words with the passage's
    /// (Smith–Waterman over words), then counted: every word matched with
    /// none between is exact; up to one word in six different, missing or
    /// extra (from four words; none below that), or a spelling different, is
    /// near; three words in five or more, and at least four, matched in order
    /// is partial.
    public static func match(_ quote: String, _ content: String) -> QuoteMatch {
        var q = words(in: quote).map(\.text)
        guard !q.isEmpty else { return .nothing }
        if q.count > maxWords { q = Array(q.prefix(maxWords)) }
        let p = words(in: content)
        guard !p.isEmpty else { return .nothing }
        let n = q.count
        let allowance = n < 4 ? 0 : max(1, n / 6)
        let threeFifths = (n * 3 + 4) / 5
        let partialMin = n < 4 ? n + 1 : max(4, threeFifths)
        let needed = n < 4 ? n : partialMin

        // How each distinct passage word compares with each quotation word:
        // 2 the same, 1 spelled differently, 0 neither.
        var qIndex: [String: Int] = [:]
        var distinct: [String] = []
        for w in q where qIndex[w] == nil {
            qIndex[w] = distinct.count
            distinct.append(w)
        }
        let qIds = q.map { qIndex[$0]! }
        var table: [String: [Int]?] = [:]
        var present = [Bool](repeating: false, count: distinct.count)
        var pRows: [[Int]?] = []
        pRows.reserveCapacity(p.count)
        for word in p {
            if let row = table[word.text] {
                pRows.append(row)
                continue
            }
            var row: [Int]?
            for (k, d) in distinct.enumerated() {
                let s = word.text == d ? 2 : sameWordSpeltDifferently(word.text, d) ? 1 : 0
                if s > 0 {
                    if row == nil { row = [Int](repeating: 0, count: distinct.count) }
                    row![k] = s
                    present[k] = true
                }
            }
            table[word.text] = .some(row)
            pRows.append(row)
        }
        guard qIds.filter({ present[$0] }).count >= needed else { return .nothing }

        // One column per passage word, rolling; each cell the best alignment
        // ending at quote word i and passage word j, with its tallies.
        let size = n + 1
        var score = [Int](repeating: 0, count: size), prevScore = score
        var matched = score, prevMatched = score
        var spelt = score, prevSpelt = score
        var edits = score, prevEdits = score
        var qStart = score, prevQStart = score
        var pStart = score, prevPStart = score

        var best = 0, bestI = 0, bestJ = 0
        var bestMatched = 0, bestSpelt = 0, bestEdits = 0, bestQStart = 0, bestPStart = 0

        // Whether any alignment is still running into the next column. A
        // column of a word the quotation doesn't have, after one where
        // nothing was running, stays all zero, so it is skipped: most of a
        // long passage.
        var running = false
        for j in 1...p.count {
            let row = pRows[j - 1]
            if row == nil && !running { continue }
            running = false
            score[0] = 0
            for i in 1...n {
                let s = row?[qIds[i - 1]] ?? 0
                // Diagonal: the two words aligned.
                let diag = prevScore[i - 1] + (s == 2 ? exactScore : s == 1 ? spellingScore : -otherWordCost)
                // Up: quote word i missing from the passage.
                let up = score[i - 1] - missingCost
                // Left: passage word j not in the quotation.
                let left = prevScore[i] - missingCost
                var h = 0
                if diag > 0 && diag >= up && diag >= left {
                    h = diag
                    let fresh = prevScore[i - 1] == 0
                    matched[i] = (fresh ? 0 : prevMatched[i - 1]) + (s > 0 ? 1 : 0)
                    spelt[i] = (fresh ? 0 : prevSpelt[i - 1]) + (s == 1 ? 1 : 0)
                    edits[i] = (fresh ? 0 : prevEdits[i - 1]) + (s == 0 ? 1 : 0)
                    qStart[i] = fresh ? i : prevQStart[i - 1]
                    pStart[i] = fresh ? j : prevPStart[i - 1]
                } else if up > 0 && up >= left {
                    h = up
                    matched[i] = matched[i - 1]
                    spelt[i] = spelt[i - 1]
                    edits[i] = edits[i - 1] + 1
                    qStart[i] = qStart[i - 1]
                    pStart[i] = pStart[i - 1]
                } else if left > 0 {
                    h = left
                    matched[i] = prevMatched[i]
                    spelt[i] = prevSpelt[i]
                    edits[i] = prevEdits[i] + 1
                    qStart[i] = prevQStart[i]
                    pStart[i] = prevPStart[i]
                }
                score[i] = h
                if h > 0 { running = true }
                if h > best {
                    best = h
                    bestI = i
                    bestJ = j
                    bestMatched = matched[i]
                    bestSpelt = spelt[i]
                    bestEdits = edits[i]
                    bestQStart = qStart[i]
                    bestPStart = pStart[i]
                }
            }
            swap(&score, &prevScore)
            swap(&matched, &prevMatched)
            swap(&spelt, &prevSpelt)
            swap(&edits, &prevEdits)
            swap(&qStart, &prevQStart)
            swap(&pStart, &prevPStart)
        }
        guard best > 0 else { return .nothing }

        // Quote words before the alignment began or after it ended are
        // missing too.
        let allEdits = bestEdits + (bestQStart - 1) + (n - bestI)
        let kind: QuoteMatchKind
        if bestMatched == n && allEdits == 0 && bestSpelt == 0 {
            kind = .exact
        } else if allEdits <= allowance && bestMatched >= min(minWords, n) {
            kind = .near
        } else if bestMatched >= partialMin {
            kind = .partial
        } else {
            return .nothing
        }
        return QuoteMatch(kind, range: p[bestPStart - 1].start..<p[bestJ - 1].end)
    }

    /// Whether two different words are one word spelled two ways: both four
    /// letters or more, one letter apart (two, when both have eight or more).
    static func sameWordSpeltDifferently(_ a: String, _ b: String) -> Bool {
        if SearchSpelling.word(a) == SearchSpelling.word(b) { return true }
        let ra = Array(a.unicodeScalars), rb = Array(b.unicodeScalars)
        let shorter = min(ra.count, rb.count)
        guard shorter >= 4 else { return false }
        let limit = shorter >= 8 ? 2 : 1
        guard abs(ra.count - rb.count) <= limit else { return false }
        // Levenshtein, stopping once every way is past the limit.
        var prev = Array(0...rb.count)
        var cur = [Int](repeating: 0, count: rb.count + 1)
        for x in 1...ra.count {
            cur[0] = x
            var rowMin = cur[0]
            for y in 1...rb.count {
                let v = min(prev[y - 1] + (ra[x - 1] == rb[y - 1] ? 0 : 1), prev[y] + 1, cur[y - 1] + 1)
                cur[y] = v
                rowMin = min(rowMin, v)
            }
            if rowMin > limit { return false }
            swap(&prev, &cur)
        }
        return prev[rb.count] <= limit
    }

    // MARK: - Words

    /// The words of `text`, each folded, with its UTF-16 start and end: runs
    /// of letters, numbers and combining marks, as full-text search splits
    /// (`[\p{L}\p{N}\p{M}]+` in Dart).
    static func words(in text: String) -> [(text: String, start: Int, end: Int)] {
        var out: [(String, Int, Int)] = []
        var offset = 0
        var start: Int?
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if isWordScalar(scalar) {
                if start == nil { start = offset }
                current.append(scalar)
            } else if let begun = start {
                out.append((fold(String(current)), begun, offset))
                start = nil
                current = String.UnicodeScalarView()
            }
            offset += scalar.utf16.count
        }
        if let begun = start { out.append((fold(String(current)), begun, offset)) }
        return out
    }

    static func wordCount(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            let isWord = isWordScalar(scalar)
            if isWord && !inWord { count += 1 }
            inWord = isWord
        }
        return count
    }

    /// Those of Unicode 16, which are the ones Dart's regular expressions know.
    /// The system this runs on may know later ones.
    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
        }
        guard let age = scalar.properties.age, age.major <= 16 else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    /// Case folded and accents removed, as full-text search compares words:
    /// decomposed, marks dropped, lowercased as Dart does.
    static func fold(_ word: String) -> String {
        if word.unicodeScalars.allSatisfy(\.isASCII) { return DartText.lowercased(word) }
        var out = String.UnicodeScalarView()
        for scalar in word.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            default: out.append(DartText.lowercased(scalar))
            }
        }
        return String(out)
    }
}

extension QuoteCheck {
    /// How many words `sourceWords` reaches past a close match, to the end
    /// of its sentence, to show what the source has where the reader's words
    /// differ.
    public static let contextWords = 6

    /// The source's own words for `match` in `content`, on one line, as a
    /// verdict shows them: cut to 280 code units, with "…" where they stop
    /// short of their sentence (Dart's `QuoteCheck.sourceWords`).
    ///
    /// A close match (near or partial) reaches on to the start and end of
    /// its sentence when that is no more than `contextWords` words away, so a
    /// line remembered as "…rests in thee" shows the source's "…rest in
    /// You." rather than stopping at "in". A full stop (or ? ! ; :) straight
    /// after the words is kept.
    public static func sourceWords(_ content: String, _ match: QuoteMatch) -> String {
        let units = Array(content.utf16)
        let n = units.count
        guard match.kind != .none, match.range.lowerBound >= 0, match.range.upperBound <= n,
              !match.range.isEmpty else { return "" }
        var from = match.range.lowerBound
        var to = match.range.upperBound
        if match.kind != .exact {
            // Forward to the end of the sentence.
            var words = 0, inWord = false, reached = false, end = to, i = to
            while i < n {
                let c = units[i]
                if c == 0x0A { reached = true; break }
                if isTerminator(c) { end = i + 1; reached = true; break }
                if isSpaceUnit(c) {
                    inWord = false
                } else {
                    if !inWord {
                        words += 1
                        if words > contextWords { break }
                    }
                    inWord = true
                    end = i + 1
                }
                i += 1
            }
            if i >= n { reached = true }
            if reached { to = end }
            // Back to its start.
            words = 0
            inWord = false
            reached = false
            var start = from
            i = from - 1
            while i >= 0 {
                let c = units[i]
                if c == 0x0A || isTerminator(c) { reached = true; break }
                if isSpaceUnit(c) {
                    inWord = false
                } else {
                    if !inWord {
                        words += 1
                        if words > contextWords { break }
                    }
                    inWord = true
                    start = i
                }
                i -= 1
            }
            if i < 0 { reached = true }
            if reached { from = start }
        }
        if to < n && isTerminator(units[to]) { to += 1 }
        var before = from - 1
        while before >= 0 && isSpaceUnit(units[before]) { before -= 1 }
        let opens = before < 0 || units[before] == 0x0A || isTerminator(units[before])
        var after = to
        while after < n && isSpaceUnit(units[after]) && units[after] != 0x0A { after += 1 }
        let closes = (to > 0 && isTerminator(units[to - 1])) || after >= n || units[after] == 0x0A

        // `replaceAll(RegExp(r'\s+'), ' ')`, then `trim()`.
        var collapsed: [UInt16] = []
        var inSpace = false
        for unit in units[from..<to] {
            if DartText.isRegExpWhitespace(unit) {
                if !inSpace { collapsed.append(0x20) }
                inSpace = true
            } else {
                collapsed.append(unit)
                inSpace = false
            }
        }
        var text = DartText.trimmed(String(decoding: collapsed, as: UTF16.self))
        var cut = !closes
        let textUnits = Array(text.utf16)
        if textUnits.count > 280 {
            var end = 280
            if textUnits[end - 1] >= 0xD800 && textUnits[end - 1] <= 0xDBFF { end -= 1 }
            text = DartText.trimmedRight(String(decoding: textUnits[..<end], as: UTF16.self))
            cut = true
        }
        return (opens ? "" : "\u{2026}") + text + (cut ? "\u{2026}" : "")
    }

    private static func isTerminator(_ c: UInt16) -> Bool {
        c == 0x2E || c == 0x3F || c == 0x21 || c == 0x3B || c == 0x3A
    }

    private static func isSpaceUnit(_ c: UInt16) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0
    }
}
