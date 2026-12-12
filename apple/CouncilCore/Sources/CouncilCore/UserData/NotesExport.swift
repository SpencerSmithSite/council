// Port of lib/src/services/notes_export.dart.

import Foundation

/// Everything the reader has written, marked and kept, as one Markdown file.
///
/// Notes, highlights and bookmarks live only on the device, and nothing syncs
/// them, so this file is the reader's way to keep a copy, move to another
/// device by hand, or paste their notes into something else. It is written to
/// be read as plain text as much as rendered: a heading per passage, its work
/// and date in one italic line, the corpus's words as a quotation and the
/// reader's own words as they typed them.
///
/// Held, with the Flutter app's `notesMarkdown`, to
/// shared/golden/export/export.json (`NotesExportGoldenTests`), so a file
/// exported on one platform reads the same as one exported on another.
public enum NotesExport {
    /// The whole file. The lists are written in the order given: callers pass
    /// them as the Notes screen and Bookmarks list show them, most recent
    /// first. Dates are read in `calendar`'s time zone, which for the app is
    /// the device's, the zone the stored timestamps were written in.
    public static func markdown(notes: [Note], highlights: [Highlight], bookmarks: [Bookmark],
                                exportedAt: Date, calendar: Calendar = .current) -> String {
        let calendar = gregorian(calendar)
        var out = "# Council notes\n\n"

        var counts: [String] = []
        if !notes.isEmpty { counts.append(count(notes.count, "note", "notes")) }
        if !highlights.isEmpty { counts.append(count(highlights.count, "highlight", "highlights")) }
        if !bookmarks.isEmpty { counts.append(count(bookmarks.count, "bookmark", "bookmarks")) }
        let exported = date(exportedAt, calendar)
        if counts.isEmpty {
            out += "Exported \(exported). Nothing has been written, highlighted or bookmarked yet.\n"
            return out
        }
        out += "Exported \(exported): \(list(counts)).\n"

        if !notes.isEmpty {
            out += "\n## Notes\n"
            for note in notes {
                var details = [date(note.createdAt, calendar)]
                if !sameDay(note.createdAt, note.updatedAt, calendar) {
                    details.append("edited \(date(note.updatedAt, calendar))")
                }
                entry(&out,
                      heading: heading([note.reference, note.unitTitle, note.sourceTitle], fallback: "Note"),
                      source: note.sourceTitle, details: details, quote: note.quote, body: note.body)
            }
        }

        if !highlights.isEmpty {
            out += "\n## Highlights\n"
            for highlight in highlights {
                var details: [String] = []
                let colour = dartTrim(highlight.colour)
                if !colour.isEmpty { details.append(colourLabel(colour)) }
                details.append(date(highlight.createdAt, calendar))
                entry(&out,
                      heading: heading([highlight.reference, highlight.unitTitle, highlight.sourceTitle],
                                       fallback: "Highlight"),
                      source: highlight.sourceTitle, details: details, quote: highlight.quote, body: nil)
            }
        }

        if !bookmarks.isEmpty {
            out += "\n## Bookmarks\n"
            for bookmark in bookmarks {
                entry(&out,
                      heading: heading([bookmark.title, bookmark.source], fallback: "Bookmark"),
                      source: bookmark.source, details: [date(bookmark.addedAt, calendar)],
                      quote: bookmark.preview, body: nil)
            }
        }

        return out
    }

    /// The name offered for the file: `Council notes 2026-12-12.md`.
    public static func filename(exportedAt: Date, calendar: Calendar = .current) -> String {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: exportedAt)
        func two(_ n: Int?) -> String { n.map { $0 < 10 ? "0\($0)" : "\($0)" } ?? "00" }
        return "Council notes \(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day)).md"
    }

    /// "12 December 2026". Spelled out rather than numeric, so a file read in
    /// another country isn't misread, and the same in both apps whatever the
    /// device's language. Empty for a timestamp the database couldn't read
    /// (`Date.distantPast`).
    static func date(_ when: Date, _ calendar: Calendar) -> String {
        guard when > .distantPast else { return "" }
        let parts = calendar.dateComponents([.year, .month, .day], from: when)
        guard let year = parts.year, let month = parts.month, let day = parts.day,
              (1...12).contains(month) else { return "" }
        return "\(day) \(months[month - 1]) \(year)"
    }

    private static let months = [
        "January", "February", "March", "April", "May", "June", "July",
        "August", "September", "October", "November", "December",
    ]

    /// `calendar`'s time zone on the Gregorian calendar, whatever calendar the
    /// device is set to, as Dart's `DateTime` always is.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    private static func entry(_ out: inout String, heading: String, source: String?, details: [String],
                              quote: String?, body: String?) {
        out += "\n### \(inline(heading))\n\n"

        // The work is left out of the line under the heading when the heading
        // already is the work (a note on a passage with no title of its own).
        let work = dartTrim(source ?? "")
        var meta: [String] = []
        if !work.isEmpty && work != heading { meta.append(inline(work)) }
        meta += details.filter { !$0.isEmpty }
        out += "*\(meta.joined(separator: " · "))*\n"

        let quoted = clean(quote ?? "")
        if !quoted.isEmpty {
            out += "\n"
            for line in quoted.split(separator: "\n", omittingEmptySubsequences: false) {
                let text = inline(dartTrimRight(String(line)))
                out += text.isEmpty ? ">\n" : "> \(text)\n"
            }
        }

        // The reader's own words go in as they wrote them: they may well have
        // written Markdown on purpose, and escaping it would print their
        // asterisks.
        let written = clean(body ?? "")
        if !written.isEmpty { out += "\n\(written)\n" }
    }

    /// The first of `candidates` with any text, runs of white space made one
    /// space, else `fallback`.
    private static func heading(_ candidates: [String?], fallback: String) -> String {
        for candidate in candidates {
            let text = dartTrim(candidate ?? "")
            guard !text.isEmpty else { continue }
            var collapsed = String.UnicodeScalarView()
            var inSpace = false
            for scalar in text.unicodeScalars {
                if isDartSpace(scalar) {
                    if !inSpace { collapsed.append(" ") }
                    inSpace = true
                } else {
                    collapsed.append(scalar)
                    inSpace = false
                }
            }
            return String(collapsed)
        }
        return fallback
    }

    /// Line endings made `\n`, and blank lines and spaces at either end gone.
    private static func clean(_ text: String) -> String {
        dartTrim(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }

    /// The corpus's words made safe to print as Markdown without changing how
    /// they read: the characters that would turn into emphasis or code are
    /// escaped, and so is a line that would otherwise begin a heading,
    /// quotation, list or table. Brackets are left alone: a bare `[1]` is not
    /// a link, and footnote markers are common in the texts.
    static func inline(_ text: String) -> String {
        var escaped = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if "\\`*_<".unicodeScalars.contains(scalar) { escaped.append("\\") }
            escaped.append(scalar)
        }
        // Spaces and tabs, then a character that would start a block.
        var index = escaped.startIndex
        while index < escaped.endIndex, escaped[index] == " " || escaped[index] == "\t" {
            index = escaped.index(after: index)
        }
        if index < escaped.endIndex, "#>+-=|".unicodeScalars.contains(escaped[index]) {
            escaped.insert("\\", at: index)
        }
        return String(escaped)
    }

    private static func sameDay(_ a: Date, _ b: Date, _ calendar: Calendar) -> Bool {
        calendar.isDate(a, inSameDayAs: b)
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(n) \(many)"
    }

    /// "a", "a and b", "a, b and c".
    private static func list(_ items: [String]) -> String {
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The colour's name, as the reader picked it: the stored id capitalised,
    /// which is each colour's label, and still says something for an id
    /// written by a later version that this build doesn't know.
    private static func colourLabel(_ id: String) -> String {
        id.prefix(1).uppercased() + id.dropFirst()
    }

    // MARK: - Dart's white space

    /// The characters Dart's `String.trim` removes, so that both apps trim
    /// and collapse exactly the same text. Swift's `.whitespacesAndNewlines`
    /// differs at the edges (U+FEFF, for one).
    private static func isDartSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000,
             0xFEFF:
            true
        default:
            false
        }
    }

    private static func dartTrim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isDartSpace($0) }),
              let last = scalars.lastIndex(where: { !isDartSpace($0) })
        else { return "" }
        return String(scalars[first...last])
    }

    private static func dartTrimRight(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let last = scalars.lastIndex(where: { !isDartSpace($0) }) else { return "" }
        return String(scalars[...last])
    }
}
