import Foundation
import CryptoKit
import GRDB
import Testing
@testable import CouncilCore

private struct SpellingCase: Decodable, Sendable {
    let word: String, modern: String, source: String, url: String, unit: String
    let text: String, phrase: String, modernPhrase: String
    let author: String, date: String
}

@Suite struct SearchSpellingTests {
    private static let cases = try! JSONDecoder().decode([SpellingCase].self,
        from: Data(contentsOf: Repo.root.appending(path: "shared/search/cases.json")))

    @Test func knownWholeWordsOnly() throws {
        let data = try JSONDecoder().decode(SpellingData.self,
            from: Data(contentsOf: Repo.root.appending(path: "shared/search/spelling.json")))
        for (old, modern) in data.variants {
            #expect(SearchSpelling.normalize(old) == modern)
            #expect(SearchSpelling.normalize(modern) == modern)
        }
        #expect(SearchSpelling.normalize("Vertue HEAUEN sinne iustifie loue") == "Virtue HEAVEN sin justify love")
        let untouched = "true clue duel bee doe wee sin sincere lover loue_more éloue loue\u{301} Νίκαια ὁμοούσιος"
        #expect(SearchSpelling.normalize(untouched) == untouched)
    }

    @Test func ambiguousVsAndPowreStayUnchanged() {
        for original in ["vs", "vs.", "VS", "Calvin vs Arminius", "John 3, vs. 16",
                         "powre", "Powre out thy wrath", "POWRE"] {
            #expect(SearchSpelling.normalize(original) == original)
        }
        #expect(SearchSpelling.word("vs") == "vs")
        #expect(SearchSpelling.word("powre") == "powre")
        #expect(QueryShaping.ftsMatchQuery("powre") == "\"powre\"*")
    }

    @Test func realPassagesSearchAndAskKeepTheirOriginalText() async throws {
        let harness = try await Harness()
        defer { harness.close() }
        let before = try await harness.contents()
        for (i, item) in Self.cases.enumerated() {
            let scope = LibraryScope(kind: .work, name: item.source, sourceIds: [900001 + i])
            for query in [item.modern, item.modernPhrase, item.word] {
                let found = try await harness.retrieval.search(query, within: scope)
                #expect(found.map(\.id).contains(900001 + i), "\(query)")
                #expect(found.allSatisfy { $0.sourceId == 900001 + i })
                #expect(found.first?.content == item.text)
            }
            let ask = try await harness.retrieval.retrieve("Explain \(item.modern)", within: scope)
            #expect(ask.rows.map(\.id).contains(900001 + i))
            #expect(ask.rows.first?.content == item.text)
            #expect(QuoteCheck.match(item.phrase, item.text).kind == .exact)
            #expect(QuoteCheck.match(item.modernPhrase, item.text).kind == .near)
            let hits = SearchHits(mode: .prefixes([item.modern])).ranges(in: item.text)
            #expect(!hits.isEmpty)
            for range in hits {
                let original = (item.text as NSString).substring(with: NSRange(location: range.lowerBound, length: range.count))
                #expect(SearchSpelling.normalize(original).lowercased().hasPrefix(item.modern))
            }
        }
        #expect(try await harness.contents() == before)
        try await harness.corpus.database.write { db in
            try db.execute(sql: "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)")
            try db.execute(sql: "INSERT INTO spelling_fts(spelling_fts) VALUES('integrity-check')")
            try SpellingIndex.prepare(db)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM spelling_fts WHERE rowid >= 900001") == Self.cases.count)
        }
    }

    @Test func literalLinesLeadAndIndexChangesRollBack() async throws {
        let harness = try await Harness()
        defer { harness.close() }
        // The Jewel case (index 4) is the one this test was written around.
        let item = Self.cases[4]
        try await harness.corpus.database.write { db in
            try db.execute(sql: "INSERT INTO content_units(id, source_id, unit_type, sequence, title, content) VALUES(900100,900005,'section',2,'Modern witness',?)",
                arguments: [SearchSpelling.normalize(item.text)])
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
        }
        let scope = LibraryScope(kind: .work, name: item.source, sourceIds: [900005])
        let found = try await harness.retrieval.search("\"\(item.modernPhrase)\"", within: scope)
        #expect(found.map(\.id) == [900100, 900005])
        do {
            try await harness.corpus.database.write { db in
                try SpellingIndex.remove(db, where: "u.id = ?", arguments: [900001])
                throw TestFailure.rollback
            }
            Issue.record("Expected transaction rollback")
        } catch TestFailure.rollback {}
        #expect(try await harness.retrieval.search("virtue", within: LibraryScope(kind: .work, name: "Homilies", sourceIds: [900001])).count == 1)
        try await harness.corpus.database.write { db in
            try SpellingIndex.remove(db, where: "u.id = ?", arguments: [900001])
            #expect(try Int.fetchOne(db, sql: "SELECT rowid FROM spelling_fts WHERE spelling_fts MATCH 'virtue' AND rowid=900001") == nil)
            try SpellingIndex.add(db, where: "id = ?", arguments: [900001])
        }
        #expect(try await harness.retrieval.search("virtue", within: LibraryScope(kind: .work, name: "Homilies", sourceIds: [900001])).count == 1)
    }

    @Test func semanticQueriesEncodeLikeTheirModernSpelling() async throws {
        let semantic = try await SemanticSearch.load(modelURL: Repo.asset("model/model_quantized.onnx"),
            vocabularyURL: Repo.asset("model/vocab.txt"), database: GoldenCorpus.database)
        #expect(try semantic.encode("heauen loue iustifie") == semantic.encode("heaven love justify"))
    }

    @Test func anOldSpellingDoesNotBoostOtherWords() async throws {
        let harness = try await Harness()
        defer { harness.close() }
        let match = try #require(SearchSpelling.variantMatch("\"light\"*"))
        let ids = try await harness.corpus.database.read { db in
            try Int.fetchAll(db, sql: "SELECT rowid FROM spelling_fts WHERE spelling_fts MATCH ? AND rowid=900001", arguments: [match])
        }
        #expect(ids.isEmpty)
    }

    @Test func realPackLifecycleMaintainsSpellingIndex() async throws {
        let harness = try await Harness()
        defer { harness.close() }
        let packURL = harness.root.appending(path: "source-pack.db")
        let pack = try DatabaseQueue(path: packURL.path, configuration: Corpus.configuration())
        try harness.corpus.database.backup(to: pack)
        try await pack.write { db in
            for table in ["chunk_embeddings", "content_chunks", "content_tags"] {
                try db.execute(sql: "DELETE FROM \(table)")
            }
            try db.execute(sql: "DELETE FROM content_units WHERE id != 900001")
            try db.execute(sql: "DELETE FROM sources WHERE id != 900001")
        }
        try await harness.corpus.database.write { db in
            try SpellingIndex.remove(db, where: "u.id >= 900001", arguments: [])
            try db.execute(sql: "DELETE FROM content_units WHERE id >= 900001")
            try db.execute(sql: "DELETE FROM sources WHERE id >= 900001")
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
        }
        func publishFixture() throws {
            try pack.writeWithoutTransaction { db in try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)") }
            let gzip = Process(), pipe = Pipe()
            gzip.executableURL = URL(filePath: "/usr/bin/gzip")
            gzip.arguments = ["-c", packURL.path]
            gzip.standardOutput = pipe
            try gzip.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            gzip.waitUntilExit()
            #expect(gzip.terminationStatus == 0)
            try bytes.write(to: harness.root.appending(path: "f-spelling.db.gz"))
            let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            let manifest: [String: Any] = ["corpusVersion": CorpusConstants.corpusVersion,
                "idSpace": CorpusConstants.idSpace, "embeddingModel": CorpusConstants.embeddingModel,
                "fragments": [["id": "f-spelling", "file": "f-spelling.db.gz", "bytes": bytes.count,
                    "sha256": sha, "sources": 1, "units": 1, "chunks": 0]],
                "collections": [["id": "spelling", "kind": "tradition", "name": "Spelling fixture", "fragments": ["f-spelling"]]]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: harness.root.appending(path: "manifest.json"))
        }
        try publishFixture()
        let packs = PackService(corpus: harness.corpus, fetcher: FixturePack(directory: harness.root),
            manifestURL: URL(string: "https://fixture.invalid/manifest.json")!)
        func install() async throws {
            let manifest = try await packs.fetchManifest()
            try await packs.install(try #require(manifest.collection("spelling")), from: manifest, idSpace: CorpusConstants.idSpace)
        }
        let scope = LibraryScope(kind: .work, name: Self.cases[0].source, sourceIds: [900001])
        try await install()
        #expect(try await harness.retrieval.search("virtue", within: scope).count == 1)
        #expect(try await harness.contents()[900001] == Self.cases[0].text)
        try await pack.write { try $0.execute(sql: "UPDATE content_units SET title='Updated witness' WHERE id=900001") }
        try publishFixture()
        try await install()
        #expect(try await harness.retrieval.search("virtue", within: scope).count == 1)
        #expect(try await harness.contents()[900001] == Self.cases[0].text)
        try await packs.uninstall("spelling")
        #expect(try await harness.retrieval.search("virtue", within: scope).isEmpty)
        #expect(try await harness.corpus.database.read { try Int.fetchOne($0, sql: "SELECT rowid FROM spelling_fts WHERE rowid=900001") } == nil)
    }

    private struct SpellingData: Decodable { let variants: [String: String] }
    private enum TestFailure: Error { case rollback }
    private struct FixturePack: PackFetcher {
        let directory: URL
        func get(_ url: URL) async throws -> (status: Int, body: Data) {
            (200, try Data(contentsOf: directory.appending(path: url.lastPathComponent)))
        }
        func download(_ url: URL, to destination: URL, progress: @Sendable (Int) -> Void) async throws -> Int {
            let data = try Data(contentsOf: directory.appending(path: url.lastPathComponent))
            try data.write(to: destination)
            progress(data.count)
            return 200
        }
    }
    private final class Harness: Sendable {
        let root: URL
        let corpus: Corpus
        let retrieval: Retrieval
        init() async throws {
            root = FileManager.default.temporaryDirectory.appending(path: "council-spelling-\(UUID())")
            corpus = try Corpus.initialize(in: root, bundledArchive: Repo.asset("theology.db.gz"))
            retrieval = Retrieval(database: corpus.database)
            try await corpus.database.write { db in
                for (i, item) in SearchSpellingTests.cases.enumerated() {
                    try db.execute(sql: "INSERT INTO sources(id, source_type_id, title, slug, author, date_composed, source_url) VALUES(?,1,?,?,?,?,?)",
                        arguments: [900001 + i, item.source, "spelling-\(i)", item.author, item.date, item.url])
                    try db.execute(sql: "INSERT INTO content_units(id, source_id, unit_type, sequence, title, content, provenance) VALUES(?,?,'section',1,?,?,'primary_text')",
                        arguments: [900001 + i, 900001 + i, item.unit, item.text])
                }
                try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
                try SpellingIndex.add(db, where: "id >= 900001")
            }
        }
        func contents() async throws -> [Int: String] {
            try await corpus.database.read { db in
                Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: "SELECT id,content FROM content_units").map { ($0["id"] as Int, $0["content"] as String) })
            }
        }
        func close() { try? FileManager.default.removeItem(at: root) }
    }
}
