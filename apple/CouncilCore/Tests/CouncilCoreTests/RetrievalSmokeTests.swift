import Foundation
import GRDB
import Testing
@testable import CouncilCore

// Retrieval with the real semantic engine, end to end: WordPiece, the ONNX
// encoder and the vector index composed by `SemanticSearch`, fed to
// `Retrieval` as the app wires them. Not held to the fixture exactly (that is
// RetrievalGoldenTests, which ranks from recorded vectors because the two
// apps' ONNX Runtimes differ slightly); this checks the composition works and
// lands where Flutter's does. Also covers the lexical-only degradation.

/// The real semantic engine, loaded once for the suite.
private actor LiveSemantic {
    static let shared = LiveSemantic()
    static let modelURL = Repo.asset("model/model_quantized.onnx")
    static let vocabularyURL = Repo.asset("model/vocab.txt")

    private var load: Task<SemanticSearch, any Error>?

    /// Fails the calling test, rather than skipping it, when the model is
    /// missing: it is gitignored, and CI fetches it, so a missing model on CI
    /// is a broken setup that must not pass as green.
    static func get() async throws -> SemanticSearch {
        do {
            return try await shared.loaded()
        } catch QueryEncoder.Error.modelNotFound(let url) {
            Issue.record("""
                The embedding model is missing at \(url.path(percentEncoded: false)). \
                It is gitignored; run tools/fetch_model.sh from the repository root.
                """)
            throw QueryEncoder.Error.modelNotFound(url)
        }
    }

    private func loaded() async throws -> SemanticSearch {
        if let load { return try await load.value }
        let task = Task {
            try await SemanticSearch.load(modelURL: Self.modelURL, vocabularyURL: Self.vocabularyURL,
                                          database: GoldenCorpus.database)
        }
        load = task
        return try await task.value
    }
}

/// A spread of query kinds: a reference, a keyword, a pure-meaning question,
/// a scoped question, and the two whose vectors differ most between the apps'
/// runtimes (`ent-catholic`, whose scope gives way to the whole library in the core corpus,
/// and `edge-long`).
private let smokeQueryIDs: Set<String> = [
    "ref-john-3-16", "kw-baptism", "sem-person-saved", "ent-kjv-work", "ent-catholic", "edge-long",
]
private let smokeQueries = GoldenSearch.queries.filter { smokeQueryIDs.contains($0.id) }

@Suite("Retrieval smoke and degradation")
struct RetrievalSmokeTests {
    @Test func smokeQueriesArePresent() {
        #expect(smokeQueries.count == smokeQueryIDs.count)
    }

    @Test func liveIndexHoldsEveryEmbeddedChunk() async throws {
        let semantic = try await LiveSemantic.get()
        #expect(semantic.vectorCount == GoldenSearch.fixture.corpus.vectorIndexLength)
    }

    @Test("real encoder end to end", arguments: smokeQueries)
    func liveRetrieval(_ golden: GoldenQuery) async throws {
        let semantic = try await LiveSemantic.get()
        let retrieval = Retrieval(database: GoldenCorpus.database, semantic: semantic)
        let rag = try await retrieval.retrieve(golden.query, limit: GoldenSearch.fixture.parameters.ragLimit)

        #expect(rag.semanticAvailable)
        #expect(rag.semantic.isEmpty == golden.rag.semantic.isEmpty)
        #expect(!rag.rows.isEmpty)

        // The semantic list should be substantially the Flutter one: at least
        // 80% of the units shared. Measured: identical membership for all of
        // these (cosine >= 0.99997 even for the runtime outliers).
        let shared = Set(rag.semantic).intersection(golden.rag.semantic).count
        #expect(Double(shared) >= 0.8 * Double(golden.rag.semantic.count),
                "\(shared) of \(golden.rag.semantic.count) semantic units shared")

        // And so should the answer.
        let sharedFinal = Set(rag.rows.map(\.id)).intersection(golden.rag.final).count
        #expect(Double(sharedFinal) >= 0.8 * Double(golden.rag.final.count),
                "\(sharedFinal) of \(golden.rag.final.count) final units shared")
    }

    @Test func encodeMatchesTheEncoderOnTokenizedInput() async throws {
        let semantic = try await LiveSemantic.get()
        let golden = try #require(smokeQueries.first)
        let vector = try semantic.encode(golden.query)
        #expect(vector.count == QueryEncoder.dims)
        #expect(vector == (try semantic.encoder.embed(tokenIds: golden.tokenIds)))
    }

    // MARK: - When the engine loads

    private static let question = "How is a person saved?"
    private static let limit = GoldenSearch.fixture.parameters.ragLimit

    @Test func theEngineLoadsForTheFirstQuestionAndNotBefore() async throws {
        let loader = CountingLoader()
        let retrieval = Retrieval(database: GoldenCorpus.database, loadSemantic: { await loader.load() })
        _ = try await retrieval.search("baptism", limit: Self.limit)
        // Collections added and removed before anyone asks cost nothing either.
        await retrieval.contentDidChange()
        #expect(await loader.loads == 0)

        let rag = try await retrieval.retrieve(Self.question, limit: Self.limit)
        #expect(rag.semanticAvailable)
        #expect(rag.semantic == [1])
        #expect(await loader.loads == 1)
    }

    /// Asked together while the load is held back, so an answer without the
    /// semantic ranking is one that didn't wait.
    @Test(.timeLimit(.minutes(1))) func questionsWaitForOneLoadAndShareIt() async throws {
        let loader = CountingLoader()
        await loader.hold()
        let retrieval = Retrieval(database: GoldenCorpus.database, loadSemantic: { await loader.load() })
        async let first = retrieval.retrieve(Self.question, limit: Self.limit)
        async let second = retrieval.retrieve(Self.question, limit: Self.limit)
        try await loader.waitForLoads(1)
        await loader.release()
        let answers = try await [first, second]
        #expect(answers.map(\.semantic) == [[1], [1]])
        #expect(try await retrieval.retrieve(Self.question, limit: Self.limit).semantic == [1])
        #expect(await loader.loads == 1)
    }

    @Test func theEngineLoadsAgainAfterTheLibraryChanges() async throws {
        let loader = CountingLoader()
        let retrieval = Retrieval(database: GoldenCorpus.database, loadSemantic: { await loader.load() })
        await retrieval.semanticEngine()
        await retrieval.contentDidChange()
        await retrieval.contentDidChange()
        // Not until it is needed.
        #expect(await loader.loads == 1)
        #expect(try await retrieval.retrieve(Self.question, limit: Self.limit).semantic == [2])
        #expect(await loader.loads == 2)
    }

    /// The engine reads the corpus as it loads. A collection added meanwhile
    /// must not stay out of it until the app is next opened.
    @Test(.timeLimit(.minutes(1))) func aChangeDuringALoadLeavesNoOldEngineBehind() async throws {
        let loader = CountingLoader()
        await loader.hold()
        let retrieval = Retrieval(database: GoldenCorpus.database, loadSemantic: { await loader.load() })
        async let before = retrieval.retrieve(Self.question, limit: Self.limit)
        try await loader.waitForLoads(1)
        await retrieval.contentDidChange()
        async let after = retrieval.retrieve(Self.question, limit: Self.limit)
        try await loader.waitForLoads(2)
        await loader.release()
        let answers = try await [before, after]
        #expect(answers.map(\.semantic) == [[1], [2]])
        #expect(try await retrieval.retrieve(Self.question, limit: Self.limit).semantic == [2])
        #expect(await loader.loads == 2)
    }

    @Test func aLoadThatFailsIsTriedAgain() async throws {
        let loader = CountingLoader()
        await loader.setFails(true)
        let retrieval = Retrieval(database: GoldenCorpus.database, loadSemantic: { await loader.load() })
        #expect(try await retrieval.retrieve(Self.question, limit: Self.limit).semanticAvailable == false)
        await loader.setFails(false)
        #expect(try await retrieval.retrieve(Self.question, limit: Self.limit).semantic == [2])
    }

    // MARK: - Lexical-only degradation

    @Test func tryLoadReturnsNilWithoutTheModel() async {
        let semantic = await SemanticSearch.tryLoad(
            modelURL: URL(filePath: "/nonexistent/model_quantized.onnx"),
            vocabularyURL: LiveSemantic.vocabularyURL,
            database: GoldenCorpus.database)
        #expect(semantic == nil)
    }

    @Test func tryLoadReturnsNilWithoutAnIndex() async throws {
        // A database with no chunk tables: the model loads, the index can't.
        try #require(FileManager.default.fileExists(atPath: LiveSemantic.modelURL.path(percentEncoded: false)))
        let semantic = await SemanticSearch.tryLoad(
            modelURL: LiveSemantic.modelURL,
            vocabularyURL: LiveSemantic.vocabularyURL,
            database: try DatabaseQueue())
        #expect(semantic == nil)
    }

    /// Without a semantic engine, chat retrieval is the lexical and tag
    /// engines alone, as in the Flutter app when `tryLoad` returns null.
    @Test(arguments: GoldenSearch.queries)
    func lexicalOnly(_ golden: GoldenQuery) async throws {
        let retrieval = Retrieval(database: GoldenCorpus.database)
        let limit = GoldenSearch.fixture.parameters.ragLimit
        let rag = try await retrieval.retrieve(golden.query, limit: limit)

        #expect(!rag.semanticAvailable)
        #expect(rag.semantic.isEmpty)
        // No semantic engine means no scope lookup for it either.
        #expect(rag.allowedUnitIds == nil)
        // The lexical stages don't depend on the semantic engine.
        #expect(rag.lexicalCalls.map(\.ids) == golden.rag.lexicalCalls.map(\.ids))
        #expect(rag.tagRows.map(\.id) == golden.rag.tagIds)
        #expect(rag.proximityCall?.ids == golden.rag.proximity?.ids)
        #expect(rag.fused == HybridRanker.fuse(lexical: golden.rag.lexical, semantic: [],
                                               tags: golden.rag.tagIds,
                                               proximity: golden.rag.proximity?.ids ?? [],
                                               limit: limit * 4))
        #expect(rag.rows.count <= limit)
        // Every row was ranked, or is a chapter the question names, which
        // leads whatever the rankings found (`ScriptureReference`).
        let named = Set(rag.scripture.flatMap(\.ids))
        #expect(Set(rag.rows.map(\.id)).isSubset(of: Set(rag.fused).union(named)))
        #expect(rag.scripture.map(\.ids) == golden.rag.scripture.map(\.ids))
        #expect(Array(rag.rows.prefix(named.count)).map(\.id) == rag.scripture.flatMap(\.ids))
    }

    /// The units a scope admits are kept from one question to the next, and
    /// must follow the library when it changes.
    @Test func aScopeAdmitsWhatIsInstalledNow() async throws {
        let copy = try DatabaseQueue()
        try GoldenCorpus.database.backup(to: copy)
        let retrieval = Retrieval(database: copy, semantic: FixedRanker(units: []))
        let question = try #require(GoldenSearch.queries.first { $0.id == "ent-kjv-work" }).query
        let before = try #require(try await retrieval.retrieve(question, limit: 5).allowedUnitIds)
        #expect(!before.isEmpty)
        #expect(try await retrieval.retrieve(question, limit: 5).allowedUnitIds == before)

        let added = 99_000_001
        try await copy.write { db in
            try db.execute(sql: """
                INSERT INTO content_units (id, source_id, unit_type, unit_number, title, content, sequence)
                SELECT \(added), source_id, unit_type, 9999, 'Added', content, 9999
                FROM content_units WHERE id = 23558
                """)
        }
        await retrieval.contentDidChange()
        #expect(try await retrieval.retrieve(question, limit: 5).allowedUnitIds == before.union([added]))
    }

    @Test func recogniserIsCachedUntilInvalidated() async throws {
        let retrieval = Retrieval(database: GoldenCorpus.database)
        let first = try await retrieval.recogniser()
        let again = try await retrieval.recogniser()
        await retrieval.invalidateRecogniser()
        let fresh = try await retrieval.recogniser()
        // Same content either way; the point is that each call answers.
        let query = "Scripture on prayer"
        #expect(first.recognise(query) == again.recognise(query))
        #expect(fresh.recognise(query) == first.recognise(query))
    }
}

/// Ranks the same units whatever is asked.
private struct FixedRanker: SemanticRanker {
    let units: [Int]
    func rankedUnits(for query: String, limit: Int, allowedUnitIds: Set<Int>?) async throws -> [Int] { units }
}

/// Loads engines as the app does for `Retrieval`, and counts them. The nth
/// ranks only unit n, so an answer says which load it came from.
private actor CountingLoader {
    private(set) var loads = 0
    private var fails = false
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func setFails(_ fails: Bool) { self.fails = fails }

    /// Keeps every load from finishing until `release`.
    func hold() { holding = true }

    func release() {
        holding = false
        for load in held { load.resume() }
        held = []
    }

    func waitForLoads(_ count: Int) async throws {
        while loads < count { try await Task.sleep(for: .milliseconds(5)) }
    }

    func load() async -> (any SemanticRanker)? {
        loads += 1
        let ranker = fails ? nil : FixedRanker(units: [loads])
        if holding { await withCheckedContinuation { held.append($0) } }
        return ranker
    }
}

// MARK: - Chunk choice

@Suite("Best chunk text")
struct BestChunkTextTests {
    @Test func singleChunkReturnsTheWholeUnit() {
        #expect(Retrieval.bestChunkText(content: "abc def", chunks: [(0, 3)], query: "def") == "abc def")
    }

    @Test func picksTheChunkWithMostTermsFirstWinningTies() {
        let content = "grace and peace. faith alone. grace through faith."
        let chunks: [(start: Int, end: Int)] = [(0, 16), (17, 29), (30, 51)]
        #expect(Retrieval.bestChunkText(content: content, chunks: chunks, query: "grace faith")
                == "grace through faith.")
        #expect(Retrieval.bestChunkText(content: content, chunks: chunks, query: "peace")
                == "grace and peace.")
        // No term scores: the first chunk still beats the -1 floor.
        #expect(Retrieval.bestChunkText(content: content, chunks: chunks, query: "zzz")
                == "grace and peace.")
    }

    @Test func noUsableTermsReturnsTheWholeUnit() {
        #expect(Retrieval.bestChunkText(content: "ab cd", chunks: [(0, 2), (3, 5)], query: "a b ?") == "ab cd")
    }

    @Test func offsetsAreUTF16AndTermsMatchByCodeUnit() {
        // "é" decomposed: Dart's code-unit `contains` finds "nice" inside it,
        // where Swift's Character comparison would not.
        let content = "Nice\u{301} city. other text."
        let chunks: [(start: Int, end: Int)] = [(0, 11), (12, 23)]
        #expect(Retrieval.bestChunkText(content: content, chunks: chunks, query: "text") == "other text.")
        #expect(Retrieval.bestChunkText(content: content, chunks: chunks, query: "nice") == "Nice\u{301} city.")
        // An emoji is two code units, so offsets after it shift by two.
        let emoji = "😀 grace. faith."
        #expect(Retrieval.bestChunkText(content: emoji, chunks: [(0, 9), (10, 16)], query: "faith") == "faith.")
    }

    @Test func endIsClampedAndEmptyChunksSkipped() {
        let content = "alpha beta"
        #expect(Retrieval.bestChunkText(content: content, chunks: [(6, 6), (6, 999)], query: "beta") == "beta")
    }
}
