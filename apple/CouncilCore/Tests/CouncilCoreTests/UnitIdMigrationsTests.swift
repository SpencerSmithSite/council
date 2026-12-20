import Foundation
import GRDB
import Testing
@testable import CouncilCore

struct UnitIdMigrationsTests {
    private struct Input: Decodable {
        let idSpace: Int
        let oldText: String
        let newText: String
        let quote: String
        let unplacedQuote: String
    }

    @Test func upgradesSavedWorkAndResolvesAnchorsAtNewIDs() async throws {
        let directory = try temporaryDirectory()
        let suite = "Council.UnitIdMigrations.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let bookmarks = BookmarkStore(defaults: defaults)
        let fixture = try Data(contentsOf: Repo.golden("unit-id-migrations/input.json"))
        let input = try JSONDecoder().decode(Input.self, from: fixture)
        let userURL = directory.appending(path: UserDatabase.fileName)
        let oldDatabase = try UserDatabase.open(at: userURL)
        let oldStore = AnnotationStore(database: oldDatabase)
        let oldRange = (input.oldText as NSString).range(of: input.quote)
        for (id, quote, range) in [(11, input.quote, oldRange),
                                  (12, input.unplacedQuote, NSRange(location: 0, length: input.unplacedQuote.utf16.count))] {
            try await oldStore.addHighlight(contentUnitId: id, charStart: range.location, charEnd: NSMaxRange(range),
                colour: "yellow", quote: quote, sourceTitle: nil, unitTitle: nil, reference: nil)
            try await oldStore.createNote(contentUnitId: id, charStart: range.location, charEnd: NSMaxRange(range),
                quote: quote, body: "My note \(id)", sourceTitle: nil, unitTitle: nil, reference: nil)
        }
        try await oldStore.addHighlight(contentUnitId: 11, charStart: 0, charEnd: 5,
            colour: "yellow", quote: input.unplacedQuote, sourceTitle: nil, unitTitle: nil, reference: nil)
        try await oldStore.createNote(contentUnitId: 11, charStart: 0, charEnd: 5,
            quote: input.unplacedQuote, body: "An older note", sourceTitle: nil, unitTitle: nil, reference: nil)
        for id in [11, 12, 13, 21, 113] {
            bookmarks.add(contentId: id, title: "Section \(id)", source: id == 21 ? "Another work" : "The Homilies",
                          preview: "Preview \(id)")
        }
        try await oldDatabase.queue.write { db in
            try db.execute(sql: """
                ALTER TABLE highlights DROP COLUMN unplaced;
                ALTER TABLE notes DROP COLUMN unplaced;
                DROP TABLE unplaced_bookmarks;
                PRAGMA user_version = 2;
                """)
        }
        try oldDatabase.queue.close()

        let archive = Repo.asset(CorpusConstants.bundledArchiveName)
        do {
            let previous = try Corpus.initialize(in: directory, bundledArchive: archive)
            try await previous.database.write { db in
                try db.execute(sql: "CREATE TABLE old_download (id INTEGER)")
            }
            try previous.database.close()
        }
        let user = try UserDatabase.open(at: userURL)
        let store = AnnotationStore(database: user)
        let migrations = try UnitIdMigrations(data: fixture, idSpace: input.idSpace)
        try await migrations.apply(to: user, bookmarks: bookmarks)
        try await migrations.apply(to: user, bookmarks: bookmarks)
        #expect(try await store.notes(forUnit: 12).isEmpty)
        #expect(try await store.highlights(forUnit: 12).isEmpty)
        #expect(try await store.notes(forUnit: 11).isEmpty)
        #expect(try await store.notes(forUnit: 110).isEmpty)
        #expect(!bookmarks.isBookmarked(12))
        #expect(bookmarks.isBookmarked(210))

        let corpus = try Corpus.initialize(in: directory, bundledArchive: archive,
                                           migrationIdSpace: migrations.corpusIdSpace)
        try await corpus.database.write { db in
            #expect(try !db.tableExists("old_download"))
            try db.execute(sql: """
                INSERT OR REPLACE INTO content_units(id, source_id, unit_type, sequence, title, content)
                VALUES (210, 1, 'section', 1, 'Replacement', ?)
                """, arguments: [input.newText])
        }
        let text = try #require(try await Library(database: corpus.database).contentUnit(id: 210)?.content)
        let anchored = try await store.anchoredHighlights(for: [
            210: AnchoringPassage(content: text, passage: SegmentedPassage(text))
        ])
        #expect(anchored[210]?.count == 1)
        #expect(try await store.notes(forUnit: 210).map(\.body) == ["My note 11"])
        #expect(try await store.allNotes(unplaced: true).count == 2)
        #expect(anchored[210]?.first?.charStart == (text as NSString).range(of: input.quote).location)

        let notes = try await store.allNotes().sorted { $0.id < $1.id }
        let highlights = try await store.allHighlights().sorted { $0.id < $1.id }
        let unplaced = try await store.unplacedBookmarks()
        let actual: [String: Any] = [
            "notes": notes.map { n -> [Any] in
                [n.id, json(n.contentUnitId), json(n.charStart), json(n.charEnd),
                 json(n.quote), n.body, json(n.sourceTitle), n.unplaced]
            },
            "highlights": highlights.map { h -> [Any] in
                [h.id, h.contentUnitId, h.charStart, h.charEnd, h.quote, json(h.sourceTitle), h.unplaced]
            },
            "bookmarks": bookmarks.bookmarks().map(\.contentId).sorted(),
            "unplacedBookmarks": unplaced.map { [$0.contentId, $0.title, $0.source, json($0.preview)] as [Any] },
        ]
        let expectedData = try Data(contentsOf: Repo.golden("unit-id-migrations/expected.json"))
        let expected = try JSONSerialization.jsonObject(with: expectedData)
        #expect(try JSONSerialization.data(withJSONObject: actual, options: .sortedKeys)
                == JSONSerialization.data(withJSONObject: expected, options: .sortedKeys))
    }

    private func json<T>(_ value: T?) -> Any {
        if let value { return value }
        return NSNull()
    }
}
