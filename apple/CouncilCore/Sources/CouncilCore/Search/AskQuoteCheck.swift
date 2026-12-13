// "Is this quote real?" and the Exact / Close labels, for Ask.
// Ported from lib/src/services/search/ask_quote_check.dart, with the same
// rules and test cases (test/ask_quote_check_test.dart,
// AskQuoteCheckTests.swift).

import Foundation

/// Search says how closely each result holds what was typed, and answers a
/// quotation in quote marks with a verdict (`QuoteCheck`). Ask does the same
/// for a question: each citation that holds the question's quotation is
/// labelled, so a passage that is merely on the topic is never read as the
/// source of a line, and a question that puts a line in quote marks ("Did
/// Luther say “Here I stand”?") gets the verdict above its answer.
///
/// The verdict is Search's, not retrieval's. Chat retrieval brings back six
/// passages chosen for the question as a whole, and a line it missed would
/// read as "not in your library" when Search would have found it. So a quoted
/// question is looked up as Search looks it up (`lookupQuery`, forty rows),
/// judged on those rows, and the passage that holds it is given to the model
/// as well, cut to the words around the line (`excerpt`), so the answer can
/// quote its source rather than guess. An unquoted question is only checked
/// against what retrieval found, and says something only when it was found
/// (a pasted line, as `QuoteCheck.offersVerdict` has it), so a question
/// about a topic is never told it "isn't in your library".
public enum AskQuoteCheck {
    /// How many rows the lookup asks Search for: the Read tab's limit, so
    /// Ask's verdict is the one Search would give.
    public static let lookupLimit = 40

    /// How far before the matched words `excerpt` looks for the start of
    /// their sentence, in UTF-16 code units.
    public static let excerptLead = 200

    /// About how long an `excerpt` is: a chunk of a passage, as chat
    /// retrieval cuts the others.
    public static let excerptLength = 1200

    /// What Ask searches the library for to check a question's quotation:
    /// its first quotation, in quote marks, as a reader would type it into
    /// Search. Nil when the question puts nothing in quote marks.
    public static func lookupQuery(_ question: String) -> String? {
        guard QuoteCheck.isQuoted(question), let first = QuoteCheck.quotations(question).first else { return nil }
        return "\"\(first)\""
    }

    /// Checks `question`'s quotation against what Ask will answer from, and
    /// says which passages to answer from.
    ///
    /// `retrieved` is chat retrieval's answer, at most `limit` rows; `lookup`
    /// is Search's answer to `lookupQuery`, when there was one. `pinned` is
    /// the passage the reader asked about, which leads the citations.
    /// `known` is every installed author, so a line pinned on one of them can
    /// be checked; `within` names the author or work the question was kept
    /// inside.
    ///
    /// When the lookup found the line in a passage retrieval left out, or in
    /// a part of it retrieval didn't cut, that passage leads
    /// `AskQuotePlan.retrieved` as an `excerpt` around the line, and the last
    /// one drops so there are still `limit`.
    public static func plan(question: String, retrieved: [ContentUnitRow], lookup: [ContentUnitRow]? = nil,
                            pinned: PinnedPassage? = nil, known: [String]? = nil, within: String? = nil,
                            limit: Int = 6) -> AskQuotePlan {
        let quotes = QuoteCheck.quotations(question)
        guard !quotes.isEmpty else { return AskQuotePlan(retrieved: retrieved) }

        var rows = retrieved
        var verdict: QuoteVerdict?
        var holderID: Int?
        var words: String?

        if let lookup {
            let judged = QuoteCheck.judge(question, contents: lookup.map(\.content),
                                          years: lookup.map(\.dateComposed), works: lookup.map(\.sourceId),
                                          known: known)
            verdict = judged
            if let index = judged.index {
                var hit = lookup[index]
                holderID = hit.id
                words = quotedWords(hit.content, judged.match)
                if hit.id != pinned?.contentUnitId {
                    let at = rows.firstIndex { $0.id == hit.id }
                    let held = at.map { QuoteCheck.matchAny(quotes, rows[$0].content).kind } ?? QuoteMatchKind.none
                    // Retrieval's cut of that passage already holds the line
                    // as well: nothing to add.
                    if held > judged.kind {
                        hit.content = excerpt(hit.content, judged.match)
                        if let at { rows.remove(at: at) }
                        rows.insert(hit, at: 0)
                        if rows.count > limit { rows = Array(rows.prefix(limit)) }
                    }
                }
            }
        }

        var passages: [(id: Int?, content: String)] = []
        if let pinned { passages.append((pinned.contentUnitId, pinned.quote)) }
        passages += rows.map { ($0.id, $0.content) }
        let matches = passages.map { QuoteCheck.matchAny(quotes, $0.content) }

        if lookup == nil {
            // Unquoted: only what retrieval found, and only when it was found.
            let lead: [String?] = pinned == nil ? [] : [nil]
            let leadWork: [Int?] = pinned == nil ? [] : [nil]
            let judged = QuoteCheck.judge(question, contents: passages.map(\.content), matches: matches,
                                          years: lead + rows.map(\.dateComposed),
                                          works: leadWork + rows.map(\.sourceId), known: known)
            if QuoteCheck.offersVerdict(question, judged.kind), let index = judged.index {
                verdict = judged
                holderID = passages[index].id
                words = quotedWords(passages[index].content, judged.match)
            }
        }

        var record: AskQuoteVerdict?
        if let verdict {
            let citation = holderID.flatMap { id in passages.firstIndex { $0.id == id } }
            record = AskQuoteVerdict(kind: verdict.kind, quote: verdict.quote, citation: citation,
                                     words: citation == nil ? nil : words, alsoIn: verdict.alsoIn,
                                     namedAuthor: verdict.namedAuthor, within: within)
        }
        return AskQuotePlan(retrieved: rows, matches: matches.map(\.kind), verdict: record)
    }

    /// The words of `content` that `match` covers, on one line, cut to 280
    /// code units: the source's own words, which may differ from the
    /// reader's.
    public static func quotedWords(_ content: String, _ match: QuoteMatch) -> String {
        let units = Array(content.utf16)
        guard match.range.lowerBound >= 0, match.range.upperBound <= units.count else { return "" }
        // `replaceAll(RegExp(r'\s+'), ' ')`, then `trim()`.
        var collapsed: [UInt16] = []
        var inSpace = false
        for unit in units[match.range] {
            if DartText.isRegExpWhitespace(unit) {
                if !inSpace { collapsed.append(0x20) }
                inSpace = true
            } else {
                collapsed.append(unit)
                inSpace = false
            }
        }
        let words = DartText.trimmed(String(decoding: collapsed, as: UTF16.self))
        let wordUnits = Array(words.utf16)
        guard wordUnits.count > 280 else { return words }
        var end = 280
        if isHighSurrogate(wordUnits[end - 1]) { end -= 1 }
        return DartText.trimmedRight(String(decoding: wordUnits[..<end], as: UTF16.self)) + "\u{2026}"
    }

    /// About `excerptLength` code units of `content` around `match`, for the
    /// model: from the start of the sentence the matched words are in (when
    /// one starts within `excerptLead` before them; otherwise from the words
    /// themselves), cut at a space after them. "…" marks a cut at either end.
    ///
    /// The words open the excerpt rather than sitting in its middle because
    /// a prompt shortens each passage from its end to fit the model's
    /// context, and a small model's share can be 400 characters.
    public static func excerpt(_ content: String, _ match: QuoteMatch) -> String {
        let units = Array(content.utf16)
        let n = units.count
        guard n > excerptLength else { return content }
        let start = match.range.lowerBound
        let matchEnd = match.range.upperBound
        var from = 0
        if start > excerptLead {
            from = start
            var i = start - 1
            while i >= start - excerptLead {
                let c = units[i]
                if c == 0x0A || ((c == 0x2E || c == 0x3F || c == 0x21) && isSpace(units[i + 1])) {
                    from = i + 1
                    break
                }
                i -= 1
            }
        }
        var to = max(from + excerptLength, matchEnd)
        if to >= n {
            to = n
        } else {
            var i = to - 1
            while i > matchEnd {
                if isSpace(units[i]) {
                    to = i
                    break
                }
                i -= 1
            }
            if isHighSurrogate(units[to - 1]) { to -= 1 }
        }
        let body = DartText.trimmed(String(decoding: units[from..<to], as: UTF16.self))
        return (from > 0 ? "\u{2026}" : "") + body + (to < n ? "\u{2026}" : "")
    }

    private static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    private static func isHighSurrogate(_ c: UInt16) -> Bool { c >= 0xD800 && c <= 0xDBFF }
}

/// What `AskQuoteCheck.plan` decides for one question.
public struct AskQuotePlan: Sendable {
    /// The passages to answer from, after the pinned one: retrieval's, with
    /// the passage holding the quotation leading when the lookup found it
    /// elsewhere.
    public let retrieved: [ContentUnitRow]
    /// How closely each citation holds the question's quotation, in the
    /// citations' order (the pinned passage first, when there is one). Nil
    /// when the question has nothing to check (one word).
    public let matches: [QuoteMatchKind]?
    /// The answer to "is this quote real?", when the question asks it.
    public let verdict: AskQuoteVerdict?

    public init(retrieved: [ContentUnitRow], matches: [QuoteMatchKind]? = nil, verdict: AskQuoteVerdict? = nil) {
        self.retrieved = retrieved
        self.matches = matches
        self.verdict = verdict
    }
}

/// The verdict on a question's quotation, as an answer carries it and the
/// chat history stores it.
///
/// Stored on the answer's first citation (`Citation.quoteCheck`), inside the
/// citations JSON the history already keeps, so it needs no new column and
/// an older build reading the same history simply doesn't show it.
public struct AskQuoteVerdict: Sendable, Hashable {
    public let kind: QuoteMatchKind
    /// The quotation checked, as the reader typed it.
    public let quote: String
    /// Which of the answer's citations holds it, counted from 0, or nil
    /// when none does.
    public let citation: Int?
    /// The source's own words where it matched (`AskQuoteCheck.quotedWords`).
    public let words: String?
    /// How many works hold it as closely.
    public let alsoIn: Int
    /// The installed author the question pinned the line on, if any.
    public let namedAuthor: String?
    /// The author or work the question was kept inside, if any.
    public let within: String?

    public init(kind: QuoteMatchKind, quote: String, citation: Int? = nil, words: String? = nil, alsoIn: Int = 0,
                namedAuthor: String? = nil, within: String? = nil) {
        self.kind = kind
        self.quote = quote
        self.citation = citation
        self.words = words
        self.alsoIn = alsoIn
        self.namedAuthor = namedAuthor
        self.within = within
    }

    /// As `QuoteCheck.judge` gave it, for its sentences.
    public var verdict: QuoteVerdict {
        QuoteVerdict(kind: kind, quote: quote, index: citation, alsoIn: alsoIn, namedAuthor: namedAuthor)
    }

    public var headline: String { verdict.headline(within: within) }
    public var explanation: String { verdict.explanation(within: within) }

    /// Whether the line was found closely enough to show the source's words.
    public var found: Bool { citation != nil && kind != .none }

    // MARK: - JSON, as Dart's toJson / fromJson

    /// Optional keys only when set, in Dart's order, so the JSON is the same
    /// text in both apps.
    var json: OrderedJSON {
        var members: [(key: String, value: OrderedJSON)] = [("kind", .string(kind.name)), ("quote", .string(quote))]
        if let citation { members.append(("citation", .int(citation))) }
        if let words { members.append(("words", .string(words))) }
        members.append(("alsoIn", .int(alsoIn)))
        if let namedAuthor { members.append(("namedAuthor", .string(namedAuthor))) }
        if let within { members.append(("within", .string(within))) }
        return .object(members)
    }

    /// Nil when `json` isn't a verdict: stored by a later build in a shape
    /// this one doesn't know, say. A citation's verdict must never take its
    /// conversation down with it.
    init?(json: OrderedJSON?) {
        guard let json, json.isObject, let kind = QuoteMatchKind(name: json["kind"]?.stringValue),
              let quote = json["quote"]?.stringValue else { return nil }
        self.kind = kind
        self.quote = quote
        citation = json["citation"]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
        words = json["words"]?.stringValue
        alsoIn = json["alsoIn"]?.intValue ?? 0
        namedAuthor = json["namedAuthor"]?.stringValue
        within = json["within"]?.stringValue
    }
}

extension QuoteMatchKind {
    /// Dart's `kind.name`, as stored: "exact", "near", "partial", "none".
    public var name: String {
        switch self {
        case .exact: "exact"
        case .near: "near"
        case .partial: "partial"
        case .none: "none"
        }
    }

    /// The kind stored under `name`, or nil for anything else.
    public init?(name: String?) {
        switch name {
        case "exact": self = .exact
        case "near": self = .near
        case "partial": self = .partial
        case "none": self = .none
        default: return nil
        }
    }
}
