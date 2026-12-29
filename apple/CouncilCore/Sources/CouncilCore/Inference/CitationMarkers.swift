import Foundation

// MARK: - Citation markers

/// Turns an answer's `[1]`, `[2, 3]` and `[1-3]` markers into links the
/// transcript can open.
///
/// Done on the Markdown source rather than on the parsed text so that the
/// parser makes the links and `Text` draws them as it draws any link: in the
/// tint, tappable, announced by VoiceOver as links. Only numbers that name a
/// source the answer has (1 through `count`) are linked; a model inventing a
/// [7] for six sources gets no link to nowhere, and `CitationCheck` says so
/// under the answer. Code (fenced blocks and backtick spans) is left alone,
/// and so is a bracket that is already a Markdown link (`[1](…)`) or a reference definition (`[1]: …`).
public enum CitationMarkers {
    static let scheme = "council-citation"

    /// The source number a link made by `linked` points at.
    public static func sourceNumber(_ url: URL) -> Int? {
        guard url.scheme == scheme, let host = url.host() else { return nil }
        return Int(host)
    }

    public static func linked(_ markdown: String, count: Int) -> String {
        guard count > 0, markdown.contains("[") else { return markdown }
        var out: [String] = []
        var fence: String?
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " }
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                out.append(String(line))
                continue
            }
            if line.prefix(while: { $0 == " " }).count < 4 {
                if trimmed.hasPrefix("```") { fence = "```"; out.append(String(line)); continue }
                if trimmed.hasPrefix("~~~") { fence = "~~~"; out.append(String(line)); continue }
            }
            out.append(linkLine(String(line), count: count))
        }
        return out.joined(separator: "\n")
    }

    /// One line outside a fence: the markers outside backtick spans.
    private static func linkLine(_ line: String, count: Int) -> String {
        guard line.contains("[") else { return line }
        let chars = Array(line)
        var out = ""
        var i = 0
        while i < chars.count {
            // A backtick span: copied through to its matching run.
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "`" { run += 1 }
                let opener = String(repeating: "`", count: run)
                if let close = find(opener, in: chars, from: i + run) {
                    out += String(chars[i..<(close + run)])
                    i = close + run
                } else {
                    out += opener
                    i += run
                }
                continue
            }
            if chars[i] == "[", let (replacement, end) = marker(chars, at: i, count: count) {
                out += replacement
                i = end
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// The marker starting at `start`, linked, and the index after it; nil
    /// when the bracket isn't a citation marker.
    private static func marker(_ chars: [Character], at start: Int, count: Int) -> (String, Int)? {
        // Escaped, or an image.
        if start > 0, chars[start - 1] == "\\" || chars[start - 1] == "!" { return nil }
        var end = start + 1
        while end < chars.count, chars[end] != "]" {
            guard (chars[end].isASCII && chars[end].isNumber) || ", -–".contains(chars[end]) else { return nil }
            end += 1
        }
        guard end < chars.count, end > start + 1 else { return nil }
        // A link's label, or a reference definition. (`[3][4]` is two
        // markers, which is how models write them; a numeric reference
        // link, `[text][4]` with a `[4]: url` definition, isn't something an
        // answer contains.)
        if end + 1 < chars.count, "(:".contains(chars[end + 1]) { return nil }

        let inner = String(chars[(start + 1)..<end])
        var anyLinked = false
        // "2, 3" and "1-3": each number linked on its own, the separators kept.
        var linked = ""
        var digits = ""
        func flushDigits() {
            guard !digits.isEmpty else { return }
            if let n = Int(digits), (1...count).contains(n) {
                linked += "[\(digits)](\(scheme)://\(n))"
                anyLinked = true
            } else {
                linked += digits
            }
            digits = ""
        }
        for c in inner {
            if c.isNumber { digits.append(c) } else { flushDigits(); linked.append(c) }
        }
        flushDigits()
        guard anyLinked else { return nil }
        return ("\\[\(linked)\\]", end + 1)
    }

    private static func find(_ needle: String, in chars: [Character], from: Int) -> Int? {
        let n = Array(needle)
        var i = from
        while i + n.count <= chars.count {
            if Array(chars[i..<(i + n.count)]) == n { return i }
            i += 1
        }
        return nil
    }
}
