// Opt-in verification through the real installer and reader segmentation.
// COUNCIL_EEBO_PACKS=... COUNCIL_EEBO_BASELINE_PACKS=... swift test --filter EeboReleaseTests
import Foundation
import GRDB
import Testing
@testable import CouncilCore

@Suite(.enabled(if: ProcessInfo.processInfo.environment["COUNCIL_EEBO_PACKS"] != nil), .serialized)
struct EeboReleaseTests {
    @Test(arguments: [false, true])
    func actualFragmentsPreserveTheLibraryAndEveryNewWord(upgrade: Bool) async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = try #require(env["COUNCIL_EEBO_PACKS"])
        let root = FileManager.default.temporaryDirectory.appending(path: "council-eebo-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let corpus = try Corpus.initialize(in: root,
            bundledArchive: Repo.root.appending(path: "assets/theology.db.gz"))

        func installAll(_ path: String) async throws {
            let packs = PackService(corpus: corpus, fetcher: EeboFiles(directory: path),
                manifestURL: URL(string: "https://release.invalid/manifest.json")!)
            let manifest = try await packs.fetchManifest()
            for collection in manifest.collections {
                try await packs.install(collection, from: manifest, idSpace: CorpusConstants.idSpace)
            }
            let installed = try await corpus.database.read { db in
                Dictionary(uniqueKeysWithValues: try Row.fetchAll(db,
                    sql: "SELECT id, sha256 FROM installed_fragments").map { row in
                    (row["id"] as String, row["sha256"] as String)
                })
            }
            #expect(installed == Dictionary(uniqueKeysWithValues: manifest.fragments.map { ($0.id, $0.sha256) }))
        }

        if upgrade { try await installAll(try #require(env["COUNCIL_EEBO_BASELINE_PACKS"])) }
        let snapshot = root.appending(path: "before.db")
        let saved = try DatabaseQueue(path: snapshot.path)
        try corpus.database.backup(to: saved)
        try saved.close()
        try await installAll(directory)
        try await corpus.database.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS before_install", arguments: [snapshot.path])
            defer { try? db.execute(sql: "DETACH DATABASE before_install") }
            for table in ["sources", "content_units", "content_chunks"] {
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM (SELECT * FROM before_install.\(table) EXCEPT SELECT * FROM main.\(table))") == 0,
                    "\(table) must stay unchanged")
            }
        }

        let records = try JSONDecoder().decode([EeboRecord].self,
            from: Data(contentsOf: Repo.root.appending(path: "tools/data/eebo_units.json")))
        let library = Library(database: corpus.database)
        let shelf = try await library.shelf()
        var unitsRead = 0, paragraphMarks = 0
        var dotGaps = 0, uncertainGaps = 0, foreignGaps = 0
        let dots = try NSRegularExpression(pattern: "·+")
        for record in records {
            let source = try #require(shelf.first { $0.title == record.title })
            let sections = try await library.sections(ofSource: source.id)
            #expect(sections.count == record.units.count)
            for (section, wanted) in zip(sections, record.units) {
                let unit = try #require(try await library.contentUnit(id: section.id))
                #expect(unit.title == wanted.title)
                #expect(unit.content == wanted.content)
                #expect(unit.id > 188463)
                let text = unit.content as NSString
                let segments = SegmentedPassage(unit.content).segments
                #expect(!segments.isEmpty)
                var end = 0
                for segment in segments {
                    #expect(segment.start >= end)
                    #expect(segment.end <= text.length)
                    #expect(text.substring(with: NSRange(location: end, length: segment.start - end))
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        "\(record.title) / \(wanted.title)")
                    end = segment.end
                }
                #expect(text.substring(from: end).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                unitsRead += 1
                paragraphMarks += unit.content.filter { $0 == "¶" }.count
                uncertainGaps += unit.content.components(separatedBy: "[…]").count - 1
                foreignGaps += unit.content.components(separatedBy: "〈in non-Latin alphabet〉").count - 1
                dotGaps += dots.numberOfMatches(in: unit.content,
                    range: NSRange(unit.content.startIndex..., in: unit.content))
            }
        }
        #expect(unitsRead == 759)
        #expect(paragraphMarks == 386)
        #expect(dotGaps == 374)
        #expect(uncertainGaps == 125)
        #expect(foreignGaps == 10)
        try await corpus.database.write { db in
            let coverage = try #require(try Row.fetchOne(db, sql: """
                SELECT count(*) AS chunks, count(DISTINCT c.content_unit_id) AS units,
                  sum(CASE WHEN e.chunk_id IS NULL OR length(e.vector)!=384 THEN 1 ELSE 0 END) AS missing
                FROM content_chunks c JOIN content_units u ON u.id=c.content_unit_id
                LEFT JOIN chunk_embeddings e ON e.chunk_id=c.id WHERE u.id>188463
                """))
            #expect(coverage["chunks"] as Int == 2803)
            #expect(coverage["units"] as Int == 759)
            #expect(coverage["missing"] as Int == 0)
            try db.execute(sql: "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)")
            try db.execute(sql: "INSERT INTO spelling_fts(spelling_fts) VALUES('integrity-check')")
        }
        let retrieval = Retrieval(database: corpus.database)
        let magnify = try await retrieval.search("magnify", limit: 40)
        #expect(magnify.contains { $0.id == 188479 })
        let cases = try JSONDecoder().decode([EeboSearchCase].self,
            from: Data(contentsOf: Repo.root.appending(path: "shared/search/cases.json")))
        for item in cases {
            let source = try #require(shelf.first { $0.title == item.source })
            let scope = LibraryScope(kind: .work, name: item.source, sourceIds: [source.id])
            let found = try await retrieval.search(item.modernPhrase, within: scope)
            #expect(found.contains { $0.content.contains(item.phrase) })
            let ask = try await retrieval.retrieve("Explain \(item.modern)", within: scope)
            #expect(!ask.rows.isEmpty)
            #expect(ask.rows.allSatisfy { $0.sourceId == source.id })
            #expect(QuoteCheck.match(item.phrase, item.text).kind == .exact)
            #expect(QuoteCheck.match(item.modernPhrase, item.text).kind == .near)
        }
    }
}

private struct EeboRecord: Decodable {
    let title: String
    let units: [Unit]
    struct Unit: Decodable { let title: String; let content: String }
}

private struct EeboSearchCase: Decodable {
    let source: String, modern: String, phrase: String, modernPhrase: String, text: String
}

private struct EeboFiles: PackFetcher {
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
