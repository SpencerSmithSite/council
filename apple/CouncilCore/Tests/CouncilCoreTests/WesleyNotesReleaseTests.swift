// Opt-in check of built release files through the real pack installer.
// COUNCIL_WESLEY_PACKS=/absolute/path/to/packs swift test --filter WesleyNotesReleaseTests
import Foundation
import GRDB
import Testing
@testable import CouncilCore

@Suite(.enabled(if: ProcessInfo.processInfo.environment["COUNCIL_WESLEY_PACKS"] != nil))
struct WesleyNotesReleaseTests {
    @Test func builtNotesInstallAndKeepEveryWordSelectable() async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = try #require(env["COUNCIL_WESLEY_PACKS"])
        let root = FileManager.default.temporaryDirectory.appending(path: "council-wesley-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Repo.root.appending(path: "assets/theology.db.gz")
        let corpus = try Corpus.initialize(in: root, bundledArchive: archive)

        func install(_ path: String) async throws {
            let service = PackService(corpus: corpus, fetcher: LocalRelease(directory: path),
                                      manifestURL: URL(string: "https://release.invalid/manifest.json")!)
            let manifest = try await service.fetchManifest()
            let collection = try #require(manifest.collection("tradition-methodist"))
            try await service.install(collection, from: manifest, idSpace: CorpusConstants.idSpace)
        }

        if let baseline = env["COUNCIL_WESLEY_BASELINE_PACKS"] { try await install(baseline) }
        let oldUnits = try await corpus.database.read { db in
            Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql:
                "SELECT id, content FROM content_units ORDER BY id").map { row in
                (row["id"] as Int, row["content"] as String)
            })
        }
        try await install(directory)
        let library = Library(database: corpus.database)
        let shelf = try await library.shelf()
        let source = try #require(shelf.first { $0.title == "Explanatory Notes upon the New Testament" })
        #expect(source.author == "John Wesley")
        let sections = try await library.sections(ofSource: source.id)
        #expect(sections.count == 349)
        let records = try JSONDecoder().decode([UnitsRecord].self, from:
            Data(contentsOf: Repo.root.appending(path: "tools/data/wesley_notes_units.json")))
        let expected = try #require(records.first).units
        #expect(expected.count == sections.count)
        for (section, wanted) in zip(sections, expected) {
            let unit = try #require(try await library.contentUnit(id: section.id))
            #expect(unit.title == wanted.title)
            #expect(unit.content == wanted.content)
            let text = unit.content as NSString
            let segments = SegmentedPassage(unit.content).segments
            #expect(!segments.isEmpty)
            var end = 0
            for segment in segments {
                #expect(segment.start >= end)
                #expect(segment.end <= text.length)
                #expect(text.substring(with: NSRange(location: end, length: segment.start - end))
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(wanted.title): reader must retain every word")
                end = segment.end
            }
            #expect(text.substring(from: end).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        try await corpus.database.write { db in
            for (id, content) in oldUnits {
                #expect(try String.fetchOne(db, sql: "SELECT content FROM content_units WHERE id = ?", arguments: [id]) == content)
            }
            #expect(try Int.fetchOne(db, sql: """
                SELECT count(*) FROM content_chunks c
                JOIN content_units u ON u.id = c.content_unit_id WHERE u.source_id = ?
                """, arguments: [source.id]) == 1650)
            #expect(try Int.fetchOne(db, sql: """
                SELECT count(DISTINCT c.content_unit_id) FROM content_chunks c
                JOIN content_units u ON u.id = c.content_unit_id WHERE u.source_id = ?
                """, arguments: [source.id]) == 349)
            #expect(try Int.fetchOne(db, sql: """
                SELECT count(*) FROM content_chunks c
                JOIN content_units u ON u.id = c.content_unit_id
                LEFT JOIN chunk_embeddings e ON e.chunk_id = c.id
                WHERE u.source_id = ? AND (e.chunk_id IS NULL OR length(e.vector) != 384)
                """, arguments: [source.id]) == 0)
            #expect(try Int.fetchOne(db, sql: """
                SELECT count(*) FROM content_fts f JOIN content_units cu ON cu.id = f.rowid
                WHERE content_fts MATCH '"no neuters in this war"' AND cu.source_id = ?
                """, arguments: [source.id]) == 1)
            try db.execute(sql: "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)")
        }
    }
}

private struct UnitsRecord: Decodable {
    let units: [Unit]
    struct Unit: Decodable { let title: String; let content: String }
}

private struct LocalRelease: PackFetcher {
    let directory: String
    func get(_ url: URL) async throws -> (status: Int, body: Data) {
        (200, try Data(contentsOf: URL(filePath: directory).appending(path: url.lastPathComponent)))
    }
    func download(_ url: URL, to destination: URL, progress: @Sendable (Int) -> Void) async throws -> Int {
        let data = try Data(contentsOf: URL(filePath: directory).appending(path: url.lastPathComponent))
        try data.write(to: destination)
        progress(data.count)
        return 200
    }
}
