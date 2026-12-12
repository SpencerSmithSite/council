// Port of lib/src/services/inference/citation_check.dart (`CitationCheck`).
// Tests: CitationCheckTests, the same cases as test/citation_check_test.dart.

/// Finds the citation markers in an answer that name a source it was never
/// given.
///
/// A model handed six passages can still write "[7]". Nothing in the library
/// backs that number, and a reader who sees a bracketed citation reasonably
/// takes the sentence before it to be sourced. The prompt asks the model to
/// stay inside the numbers it was given (`ChatPrompt.closingInstruction`);
/// this is how the app tells the reader when it didn't, so the claim is read
/// as unsupported rather than trusted.
///
/// Markers are found as the transcript's `CitationMarkers` finds them to link
/// them:
///
/// - `[3]`, `[2, 3]`, `[2,3]`, `[1-3]` and `[1–3]` are markers; each number
///   in one is checked on its own (a range's ends, not what lies between).
/// - Not a marker: an escaped `\[3]`, an image `![3]`, a link label `[3](…)`,
///   a reference definition `[3]: …`, and anything in code (fenced blocks and
///   backtick spans).
/// - Numbers of more than three digits are left alone: an answer naming the
///   year "[1054]" in brackets isn't citing a thousandth source.
///
/// Works in UTF-16 code units, as Dart's strings do, so the two apps agree on
/// every answer. Every character that matters here is ASCII or the en dash,
/// and none of them is half of a surrogate pair.
public enum CitationCheck {
    private static let open = UInt16(UInt8(ascii: "["))
    private static let close = UInt16(UInt8(ascii: "]"))
    private static let backtick = UInt16(UInt8(ascii: "`"))
    private static let backslash = UInt16(UInt8(ascii: "\\"))
    private static let bang = UInt16(UInt8(ascii: "!"))
    private static let space = UInt16(UInt8(ascii: " "))
    private static let tilde = UInt16(UInt8(ascii: "~"))
    private static let paren = UInt16(UInt8(ascii: "("))
    private static let colon = UInt16(UInt8(ascii: ":"))
    private static let separators: Set<UInt16> = [UInt16(UInt8(ascii: ",")), space,
                                                  UInt16(UInt8(ascii: "-")), 0x2013]

    /// The numbers `answer` cites that aren't 1 through `sourceCount`, in
    /// ascending order, each once. Empty when every marker names a real
    /// source, and when there are no sources to check against (a sentence the
    /// app wrote itself, or search-only mode).
    public static func outOfRange(_ answer: String, sourceCount: Int) -> [Int] {
        guard sourceCount > 0, answer.contains("[") else { return [] }
        var found = Set<Int>()
        var fence: [UInt16]?
        // Split on the code unit: a Swift `Character` holds "\r\n" whole, so
        // splitting characters on "\n" would miss Windows line ends.
        for line in answer.utf16.split(separator: 0x0A, omittingEmptySubsequences: false) {
            let units = Array(line)
            let indent = units.prefix { $0 == space }.count
            let trimmed = units[indent...]
            if let opener = fence {
                if trimmed.starts(with: opener) { fence = nil }
                continue
            }
            if indent < 4 {
                if trimmed.starts(with: [backtick, backtick, backtick]) {
                    fence = [backtick, backtick, backtick]
                    continue
                }
                if trimmed.starts(with: [tilde, tilde, tilde]) {
                    fence = [tilde, tilde, tilde]
                    continue
                }
            }
            scan(units, sourceCount: sourceCount, into: &found)
        }
        return found.sorted()
    }

    /// What the reader is told under an answer with such markers, or nil when
    /// there are none: "[7]", "[7] and [9]", "[7], [8] and [9]".
    public static func notice(_ numbers: [Int], sourceCount: Int) -> String? {
        guard let last = numbers.last else { return nil }
        let marks = numbers.map { "[\($0)]" }
        let named = marks.count == 1
            ? marks[0]
            : marks.dropLast().joined(separator: ", ") + " and [\(last)]"
        let given = sourceCount == 1 ? "1 source" : "\(sourceCount) sources"
        let statements = marks.count == 1 ? "statement" : "statements"
        return "This answer cites \(named), but it was given only \(given). "
            + "Treat the \(statements) marked \(named) as unsupported."
    }

    // MARK: - Scanning

    private static func scan(_ line: [UInt16], sourceCount: Int, into found: inout Set<Int>) {
        guard line.contains(open) else { return }
        var i = 0
        while i < line.count {
            let c = line[i]
            if c == backtick {
                var run = 0
                while i + run < line.count, line[i + run] == backtick { run += 1 }
                let opener = Array(repeating: backtick, count: run)
                if let end = find(opener, in: line, from: i + run) {
                    i = end + run
                } else {
                    i += run
                }
                continue
            }
            if c == open, let end = markerEnd(line, at: i) {
                collect(line[(i + 1)..<end], sourceCount: sourceCount, into: &found)
                i = end + 1
                continue
            }
            i += 1
        }
    }

    /// The index of the `]` closing a marker that opens at `start`, or nil
    /// when the bracket there isn't a marker.
    private static func markerEnd(_ line: [UInt16], at start: Int) -> Int? {
        if start > 0, line[start - 1] == backslash || line[start - 1] == bang { return nil }
        var end = start + 1
        while end < line.count, line[end] != close {
            guard isDigit(line[end]) || separators.contains(line[end]) else { return nil }
            end += 1
        }
        guard end < line.count, end > start + 1 else { return nil }
        if end + 1 < line.count, line[end + 1] == paren || line[end + 1] == colon { return nil }
        return end
    }

    private static func collect(_ inner: ArraySlice<UInt16>, sourceCount: Int, into found: inout Set<Int>) {
        for digits in inner.split(whereSeparator: { separators.contains($0) }) {
            guard digits.count <= 3 else { continue }
            let n = digits.reduce(0) { $0 * 10 + Int($1 - 0x30) }
            if n < 1 || n > sourceCount { found.insert(n) }
        }
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }

    private static func find(_ needle: [UInt16], in haystack: [UInt16], from: Int) -> Int? {
        var i = from
        while i + needle.count <= haystack.count {
            if haystack[i..<(i + needle.count)].elementsEqual(needle) { return i }
            i += 1
        }
        return nil
    }
}
