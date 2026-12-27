// Port of `kjvSourceSlug`, `scriptureVerseLines` and `ScripturePassage` in
// lib/src/services/scripture_reference.dart. The lookup itself is
// `Retrieval.scripturePassage`, as Dart's is `DatabaseService.scripturePassage`.

import Foundation

/// A reference found in the library: the row of its chapter in one Bible and,
/// for a reference to verses, their lines.
public struct ScripturePassage: Sendable, Hashable {
    /// The bundled King James Version, where a reference is looked up unless
    /// another Bible is named or chosen: it is in the core corpus, so every
    /// install has it.
    public static let kjvSourceSlug = "the-holy-bible-king-james-version"

    public let reference: ScriptureReference
    public let row: ContentUnitRow
    /// `verseLines(in:first:last:)` for the verses cited in the first
    /// chapter; nil for a whole chapter.
    public let verseLines: String?

    public init(reference: ScriptureReference, row: ContentUnitRow, verseLines: String?) {
        self.reference = reference
        self.row = row
        self.verseLines = verseLines
    }

    public var unitID: Int { row.id }
    public var sourceID: Int { row.sourceId ?? -1 }
    public var sourceTitle: String { row.sourceTitle ?? "The Holy Bible" }

    /// The words cited, without verse numbers, on one line: what Search
    /// shows under the reference (cut near `maxLength` characters) and,
    /// uncut, what pinning it in Ask quotes. For a whole chapter, the whole
    /// chapter.
    public func quote(maxLength: Int? = nil) -> String {
        let lines = verseLines ?? row.content
        let words = lines.components(separatedBy: "\n").compactMap { line -> String? in
            if Self.verseNumber(line) != nil, let dot = line.firstIndex(of: ".") {
                return String(line[line.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }.joined(separator: " ")
        guard let maxLength, words.count > maxLength else { return words }
        let head = words.prefix(maxLength)
        let cut = head.lastIndex(of: " ").map { words[..<$0] } ?? head
        return String(cut) + "\u{2026}"
    }

    /// The lines of a Bible chapter's `content` holding verses `first` to
    /// `last` (nil: to the end of the chapter), as stored ("28. Therefore we
    /// conclude…"), joined by newlines. Empty when the chapter has none.
    ///
    /// A line's verse is the run of ASCII digits it starts with, after any
    /// spaces or tabs, when a full stop follows, as Dart reads it. A line with
    /// no such number, like the Septuagint's extra verses ("4a. I will pay…"),
    /// belongs to the verse before it, as it does on the page.
    public static func verseLines(in content: String, first: Int, last: Int?) -> String {
        // Split on "\n" alone, as Dart's `split('\n')` does: Swift's own line
        // splitting would also break at "\r\n" and U+2028.
        var kept: [String] = []
        var verse: Int?
        for line in content.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            verse = verseNumber(line) ?? verse
            guard let number = verse, number >= first else { continue }
            if let last, number > last { continue }
            kept.append(line)
        }
        return kept.joined(separator: "\n")
    }

    /// How many numbered verses a chapter's `content` has.
    static func verseCount(in content: String) -> Int {
        content.components(separatedBy: "\n").count(where: { verseNumber($0) != nil })
    }

    static func verseNumber(_ line: String) -> Int? {
        let units = Array(line.utf16)
        var i = 0
        while i < units.count, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
        let start = i
        while i < units.count, units[i] >= 0x30, units[i] <= 0x39 { i += 1 }
        guard i > start, i - start <= 3, i < units.count, units[i] == 0x2E else { return nil }
        return Int(String(decoding: units[start..<i], as: UTF16.self))
    }
}
