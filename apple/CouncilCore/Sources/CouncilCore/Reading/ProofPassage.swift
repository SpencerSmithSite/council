// Port of lib/src/services/proof_passages.dart, held to it by the `passages`
// of shared/golden/proof-texts/proof-texts.json.
//
// The words a proof text points at, looked up in the library. They come from
// the King James Version, which every install has and whose numbers these
// works' citations follow. A book it hasn't got (Sirach, 2 Maccabees) comes
// from a Bible on the device that has it, and where none does, the reader is
// told which would.

import Foundation
import GRDB

/// One verse as the sheet shows it.
public struct ProofVerse: Sendable, Hashable, Identifiable {
    public let number: Int
    public let text: String
    public var id: Int { number }
}

/// A chapter cited, and its verses in the runs they are cited in: "John
/// 16:13, 16-18" is two.
public struct ProofChapter: Sendable, Hashable, Identifiable {
    public let title: String
    public let unitID: Int
    public let runs: [[ProofVerse]]
    public var id: Int { unitID }
}

public struct ProofPassage: Sendable, Hashable {
    /// The Bible the words are from; nil where no Bible on the device has the
    /// book.
    public let bible: Bible?
    /// In order. Without runs, the chapter is there but not the verse: these
    /// works misprint a number now and then.
    public let chapters: [ProofChapter]

    public struct Bible: Sendable, Hashable {
        public let id: Int
        public let title: String
    }

    public var hasWords: Bool { chapters.contains { !$0.runs.isEmpty } }

    /// The Bibles here with books outside the 66, in the order they are asked,
    /// and what to call them where none is on the device.
    static let apocryphaBibles: [(slug: String, name: String)] = [
        ("the-holy-bible-world-english-bible", "the World English Bible"),
        ("the-septuagint-brenton-s-english-translation", "Brenton\u{2019}s Septuagint"),
        ("the-holy-bible-douay-rheims-challoner-revision", "the Douay-Rheims"),
    ]

    /// What to tell a reader when no Bible here has `proof`'s book.
    public static func noBible(for proof: ProofText) -> String {
        guard let book = proof.references.first?.book, ProofTexts.isApocryphal(book) else {
            return "Council couldn\u{2019}t look this verse up."
        }
        let names = apocryphaBibles.map(\.name)
        return "\(book.name) isn\u{2019}t in the King James Version here, and no Bible you have downloaded has it. "
            + "T\(names[0].dropFirst()), \(names[1]) and \(names[2]) do: they are in Library."
    }
}

extension Library {
    /// How the work `sourceID` cites Scripture, or nil where its citations
    /// don't open (`ProofTextStyle.of`).
    public func proofTextStyle(source sourceID: Int) async throws -> ProofTextStyle? {
        try await database.read { db in
            try Row.fetchOne(db, sql: """
                SELECT s.slug, st.slug AS type
                FROM sources s JOIN source_types st ON st.id = s.source_type_id
                WHERE s.id = ?
                """, arguments: [sourceID]).flatMap { row in
                ProofTextStyle.of(type: row.lenientString("type"), slug: row.lenientString("slug"))
            }
        }
    }

    /// The words of `proof`, cited by a work of `style`.
    public func proofPassage(_ proof: ProofText, style: ProofTextStyle) async throws -> ProofPassage {
        guard let first = proof.references.first else { return ProofPassage(bible: nil, chapters: []) }
        var slugs = [ScripturePassage.kjvSourceSlug]
        if ProofTexts.isApocryphal(first.book) {
            slugs = ProofPassage.apocryphaBibles.map(\.slug)
            if style.latin { slugs.reverse() }
        }
        for slug in slugs {
            if let passage = try await proofPassage(proof.references, in: slug) { return passage }
        }
        return ProofPassage(bible: nil, chapters: [])
    }

    private func proofPassage(_ references: [ScriptureReference], in slug: String) async throws -> ProofPassage? {
        guard let first = references.first else { return nil }
        let titles = (first.chapter...max(first.chapter, first.endChapter ?? first.chapter))
            .map { "\(first.book.name) \($0)" }
        let rows = try await database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT cu.id, cu.title, cu.content, s.id AS bible_id, s.title AS bible
                FROM content_units cu JOIN sources s ON s.id = cu.source_id
                WHERE s.slug = ? AND cu.title IN (\(SQLList.marks(titles.count)))
                ORDER BY cu.id
                """, arguments: StatementArguments([slug] + titles)).map { row in
                (id: row.lenientInt("id") ?? 0, title: row.lenientString("title"),
                 content: row.lenientString("content") ?? "",
                 bible: ProofPassage.Bible(id: row.lenientInt("bible_id") ?? 0,
                                           title: row.lenientString("bible") ?? "The Holy Bible"))
            }
        }
        guard let bible = rows.first?.bible else { return nil }
        let chapters = titles.compactMap { title -> ProofChapter? in
            guard let row = rows.first(where: { $0.title == title }) else { return nil }
            let runs = Self.verses(of: references, isFirst: title == titles.first, isLast: title == titles.last)
                .map { Self.verses(ScripturePassage.verseLines(in: row.content, first: $0.first, last: $0.last)) }
            return ProofChapter(title: title, unitID: row.id, runs: runs.filter { !$0.isEmpty })
        }
        return ProofPassage(bible: bible, chapters: chapters)
    }

    /// The runs of verses that `references` take from one of their chapters,
    /// the last nil to its end.
    private static func verses(of references: [ScriptureReference], isFirst: Bool,
                               isLast: Bool) -> [(first: Int, last: Int?)] {
        guard let run = references.first, run.endChapter != nil else {
            return references.map { ($0.verse ?? 1, $0.verse == nil ? nil : $0.endVerse ?? $0.verse) }
        }
        return [(isFirst ? run.verse ?? 1 : 1, isLast ? run.endVerse : nil)]
    }

    private static func verses(_ lines: String) -> [ProofVerse] {
        lines.split(separator: "\n").compactMap { line in
            guard let number = ScripturePassage.verseNumber(String(line)), let stop = line.firstIndex(of: ".")
            else { return nil }
            return ProofVerse(number: number, text: line[line.index(after: stop)...]
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
