import Foundation
import GRDB
import Testing
@testable import CouncilCore

/// A prepared copy only, produced by tools/benchmark_search_spelling.py.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["COUNCIL_SPELLING_BENCH"] != nil))
struct SearchSpellingBenchmarkTests {
    @Test func measureFullCorpus() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["COUNCIL_SPELLING_BENCH"])
        let database = try DatabasePool(path: path, configuration: Corpus.configuration())
        let retrieval = Retrieval(database: database)
        let beforePages = try await database.read { try Int.fetchOne($0, sql: "PRAGMA page_count")! }
        let queries = ["virtue", "heaven", "sin", "justify", "love", "heauen", "iustifie", "loue",
            "\"all love of virtue\"", "\"from heaven laugh at their enterprises\"",
            "\"He was made man that we might be made God\"", "justification by faith", "baptism", "grace"]
        var timings: [String: [String: Double]] = [:]
        var resultIDs: [String: [String: [Int]]] = [:]
        for stage in ["before", "after"] {
            if stage == "after" {
                let start = Date.timeIntervalSinceReferenceDate
                try await database.write { try SpellingIndex.prepare($0) }
                timings["build"] = ["seconds": Date.timeIntervalSinceReferenceDate - start]
            }
            var measured: [String: Double] = [:]
            var ids: [String: [Int]] = [:]
            for query in queries {
                _ = try await retrieval.search(query, limit: 40)
                var samples: [Double] = []
                for _ in 0..<7 {
                    let start = Date.timeIntervalSinceReferenceDate
                    let rows = try await retrieval.search(query, limit: 40)
                    samples.append((Date.timeIntervalSinceReferenceDate - start) * 1000)
                    ids[query] = rows.map(\.id)
                }
                measured[query] = samples.sorted()[samples.count / 2]
            }
            timings[stage] = measured
            resultIDs[stage] = ids
        }
        let pages = try await database.read { db in
            ["pageSize": try Int.fetchOne(db, sql: "PRAGMA page_size")!,
             "pages": try Int.fetchOne(db, sql: "PRAGMA page_count")!,
             "beforePages": beforePages,
             "indexedUnits": try Int.fetchOne(db, sql: "SELECT count(*) FROM spelling_fts")!,
             "ftsBytes": try Int.fetchOne(db, sql: "SELECT coalesce(sum(length(block)),0) FROM spelling_fts_data")!]
        }
        let report: [String: Any] = ["engine": "Swift Retrieval / system SQLite", "timingsMS": timings,
            "index": pages, "resultIDs": resultIDs]
        let output = URL(filePath: path).deletingPathExtension().appendingPathExtension("swift.json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        print("SPELLING_BENCHMARK: \(output.path)")
        #expect(pages["indexedUnits", default: 0] > 0)
    }
}
