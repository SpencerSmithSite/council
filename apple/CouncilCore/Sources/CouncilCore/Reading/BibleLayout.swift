// Port of lib/src/reader/bible_layout.dart (`BlockKind`, `ChapterOpening`,
// `BibleLayout`, `layoutChecksum`, `pageBlocks`).
//
// Golden fixture: shared/golden/layout/layout.json, written by
// test/bible_layout_golden_test.dart.
//
// How a chapter of the Bible is set: where its paragraphs and its lines of
// poetry begin.
//
// The breaks come from each edition's own markup and are kept in files of
// their own, assets/layout/<source slug>.json, built by
// tools/build_bible_layout.py, which says why and gives the format. Nothing
// here changes the text: a break only says that what follows starts a new
// line, and the reader draws it in place of the space that stands there. So
// highlights and notes, which are offsets into the text, never move.

import Foundation
import GRDB

/// What a stretch of a chapter is set as.
public enum BlockKind: String, Sendable, Hashable {
    /// A paragraph, its first line indented.
    case paragraph = "p"
    /// A paragraph that carries on from before, or a psalm's title.
    case flush = "m"
    /// A line of poetry, and lines of it set further in.
    case line = "q"
    case line2 = "r"
    case line3 = "s"

    /// How far in a line of poetry is set, in steps; nil for prose.
    public var level: Int? {
        switch self {
        case .paragraph, .flush: nil
        case .line: 0
        case .line2: 1
        case .line3: 2
        }
    }

    public var isPoetry: Bool { level != nil }
}

/// Part of a verse (or of an unnumbered segment) within one block: its words
/// from `from` to `to`, in UTF-16 units of the segment's text.
public struct BlockPiece: Sendable, Hashable {
    public let segment: Int
    public let from: Int
    public let to: Int

    public init(segment: Int, from: Int, to: Int) {
        self.segment = segment
        self.from = from
        self.to = to
    }

    /// Whether the verse begins here, so its number is shown.
    public var opens: Bool { from == 0 }
}

/// A paragraph or a line of poetry.
public struct PageBlock: Sendable, Hashable {
    public let kind: BlockKind
    /// Whether the edition leaves a space above it, as between stanzas.
    public let gap: Bool
    public internal(set) var pieces: [BlockPiece] = []

    init(kind: BlockKind, gap: Bool) {
        self.kind = kind
        self.gap = gap
    }

    /// The blocks `passage` is set in.
    ///
    /// With no `layout` the chapter is one block. Breaks inside a verse count
    /// only while `content` is the text they were made for, and only where a
    /// space stands; breaks at the start of a verse always hold.
    public static func blocks(of passage: SegmentedPassage, content: String,
                              layout: ChapterLayout?) -> [PageBlock] {
        var byVerse: [Int: [(at: Int, gap: Bool, kind: BlockKind)]] = [:]
        if let layout {
            let exact = ChapterLayout.checksum(content) == layout.check
            for token in layout.breaks.split(separator: " ") {
                guard let found = Break(token), found.at == 0 || exact else { continue }
                byVerse[found.verse, default: []].append((found.at, found.gap, found.kind))
            }
        }

        var blocks: [PageBlock] = []
        for segment in passage.segments {
            let text = Array(segment.text.utf16)
            // Once each: a chapter that numbers a verse twice has one set of
            // breaks.
            let breaks = segment.number.flatMap { byVerse.removeValue(forKey: $0) } ?? []
            var from = 0
            for next in breaks {
                if next.at == 0 {
                    blocks.append(PageBlock(kind: next.kind, gap: next.gap))
                    continue
                }
                guard next.at > from + 1, next.at < text.count, text[next.at - 1] == 0x20 else { continue }
                if blocks.isEmpty { blocks.append(PageBlock(kind: .flush, gap: false)) }
                blocks[blocks.count - 1].pieces.append(BlockPiece(segment: segment.index, from: from, to: next.at - 1))
                blocks.append(PageBlock(kind: next.kind, gap: next.gap))
                from = next.at
            }
            if blocks.isEmpty { blocks.append(PageBlock(kind: .flush, gap: false)) }
            blocks[blocks.count - 1].pieces.append(BlockPiece(segment: segment.index, from: from, to: text.count))
        }
        return blocks
    }

    /// One break as the file writes it: `4.62+q` is a line of poetry with a
    /// space above it, 62 units into verse 4. (Dart's
    /// `^(\d+)(?:\.(\d+))?(\+?)([pmqrs])$`.)
    fileprivate struct Break {
        let verse: Int
        let at: Int
        let gap: Bool
        let kind: BlockKind

        init?(_ token: Substring) {
            var rest = token
            guard let last = rest.popLast(), let kind = BlockKind(rawValue: String(last)) else { return nil }
            self.kind = kind
            gap = rest.last == "+"
            if gap { rest.removeLast() }
            let numbers = rest.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(numbers.count), let verse = Self.number(numbers[0]) else { return nil }
            self.verse = verse
            if numbers.count == 2 {
                guard let at = Self.number(numbers[1]) else { return nil }
                self.at = at
            } else {
                at = 0
            }
        }

        private static func number(_ digits: Substring) -> Int? {
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
            return Int(digits)
        }
    }
}

/// Where one chapter's blocks begin.
public struct ChapterLayout: Sendable, Hashable {
    /// `checksum` of the text the breaks were made for.
    public let check: String
    public let breaks: String

    public init(check: String, breaks: String) {
        self.check = check
        self.breaks = breaks
    }

    /// Whether the chapter's first words are a line of poetry.
    public var startsWithPoetry: Bool {
        guard let first = PageBlock.Break(breaks.prefix(while: { $0 != " " })) else { return false }
        return first.verse == 1 && first.at == 0 && first.kind.isPoetry
    }

    /// FNV-1a, 32 bits, over `text`'s UTF-16 code units, in hex.
    public static func checksum(_ text: String) -> String {
        var value: UInt32 = 0x811C_9DC5
        for unit in text.utf16 {
            value = (value ^ UInt32(unit)) &* 0x0100_0193
        }
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 8 - hex.count) + hex
    }
}

/// A chapter's opening, from its title: "Psalms 23" is Psalm, 23.
public struct ChapterOpening: Sendable, Hashable {
    public let book: String
    public let number: Int

    /// Nil when `title` isn't a book and a chapter.
    /// (Dart's `^(.*[^\s]) +(\d{1,3})$` on the trimmed title.)
    public init?(title: String?) {
        let title = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = title.lastIndex(of: " ") else { return nil }
        let digits = title[title.index(after: space)...]
        guard (1...3).contains(digits.utf8.count),
              digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
              let number = Int(digits) else { return nil }
        var book = title[..<space]
        while book.last == " " { book.removeLast() }
        guard let last = book.last, !last.isWhitespace else { return nil }
        // One of the Psalms is a psalm.
        self.book = book == "Psalms" ? "Psalm" : String(book)
        self.number = number
    }
}

/// One Bible's layout file.
public struct BibleLayout: Sendable, Hashable {
    private let chapters: [String: ChapterLayout]

    /// The version of the file's format this reads. A file of another is as
    /// good as none.
    public static let format = 1

    public func chapter(_ title: String?) -> ChapterLayout? {
        chapters[(title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    public init?(json: Data) {
        guard let document = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              document["format"] as? Int == Self.format,
              let chapters = document["chapters"] as? [String: Any] else { return nil }
        self.chapters = chapters.compactMapValues { value in
            guard let row = value as? [String], row.count == 2 else { return nil }
            return ChapterLayout(check: row[0], breaks: row[1])
        }
    }

    /// The layout the app carries for the Bible whose source slug is `slug`,
    /// or nil when it has none. Such a Bible reads as one paragraph to a
    /// chapter.
    @concurrent
    public static func bundled(slug: String) async -> BibleLayout? {
        guard let url = Bundle.main.url(forResource: slug, withExtension: "json", subdirectory: "layout"),
              let data = try? Data(contentsOf: url) else { return nil }
        return BibleLayout(json: data)
    }
}

extension Library {
    /// The slug of `sourceID` when it is a Bible, which is what its layout
    /// file is named for; nil for every other work.
    /// (Dart's `DatabaseService.bibleSlug`.)
    public func bibleSlug(source sourceID: Int) async throws -> String? {
        try await database.read { db in
            try String.fetchOne(db, sql: """
                SELECT s.slug FROM sources s
                JOIN source_types st ON s.source_type_id = st.id
                WHERE s.id = ? AND st.slug = 'scripture'
                """, arguments: [sourceID])
        }
    }
}
