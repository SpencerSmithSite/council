// Port of lib/src/services/search/semantic_search.dart: the tokenizer, query
// encoder and vector index composed into one service, loaded non-fatally. The
// Dart class also decides when to load and when to forget the index; here
// `Retrieval` does (`semanticEngine`, `contentDidChange`), and this is
// immutable: a changed library gets a new one.
//
// Golden stage: `rag.semantic`, reached through `Retrieval`.

import Foundation
import GRDB
import os

/// Ranks content units by meaning: the semantic engine chat retrieval fuses
/// with the lexical ones.
///
/// A protocol so retrieval can be handed something other than the live model.
/// The golden tests need that: the Swift encoder runs ONNX Runtime 1.24, the
/// Flutter app 1.15.1, and two of the fixture's query vectors differ between
/// them by more than float noise (shared/golden/search/README.md). Retrieval
/// is held to the fixture exactly by ranking from the *recorded* vectors,
/// which a conformer outside this module supplies, while the production path
/// (`SemanticSearch`) stays the only implementation shipped.
public protocol SemanticRanker: Sendable {
    /// Content unit ids ranked by similarity to `query`, best first, at most
    /// `limit` of them.
    ///
    /// `allowedUnitIds` applies a recognised scope. Both engines must honour
    /// it: scoping only the lexical side lets unscoped semantic hits back in
    /// through fusion, which is how a question about the Council of Trent kept
    /// returning Carthage and Nicaea. An empty set is a scope that admits
    /// nothing and returns nothing; nil is no scope.
    func rankedUnits(for query: String, limit: Int, allowedUnitIds: Set<Int>?) async throws -> [Int]
}

/// Semantic retrieval over the precomputed corpus vectors.
///
/// Kept apart from lexical retrieval on purpose, as in the Flutter app, so
/// the degraded path is explicit: if the model or the index fails to load,
/// `tryLoad` returns nil, `Retrieval` runs without a semantic engine, and
/// search stays lexical rather than Ask failing.
///
/// ## Concurrency
///
/// Everything here is an immutable `Sendable` value, so concurrent queries run
/// in parallel. `rankedUnits` is nonisolated and async, so it encodes and scans
/// off the main actor. The scan is ~180M multiply-adds at the full library's
/// ~468,000 chunks, the work the Flutter app moved off its UI isolate after it
/// stalled the screen on every search.
public final class SemanticSearch: SemanticRanker {
    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Search")

    public let tokenizer: WordPieceTokenizer
    public let encoder: QueryEncoder

    /// A snapshot of the corpus as it was when this loaded.
    private let index: VectorIndex

    /// Compose already-loaded parts. `load` and `tryLoad` are the usual way in.
    public init(tokenizer: WordPieceTokenizer, encoder: QueryEncoder, index: VectorIndex) {
        self.tokenizer = tokenizer
        self.encoder = encoder
        self.index = index
    }

    /// Chunks in the index.
    public var vectorCount: Int { index.count }

    /// Load the vocabulary, the model and the vector index.
    ///
    /// The model costs ~20 MB and the index is read from every embedded chunk,
    /// so call this off the main actor, and not before something needs it.
    public static func load(modelURL: URL, vocabularyURL: URL,
                            database: any DatabaseReader) async throws -> SemanticSearch {
        let tokenizer = try WordPieceTokenizer(vocabularyAt: vocabularyURL)
        let encoder = try QueryEncoder(modelURL: modelURL)
        let index = try await database.read { try VectorIndex.load(from: $0) }
        return SemanticSearch(tokenizer: tokenizer, encoder: encoder, index: index)
    }

    /// `load`, or nil if any part fails, logging why.
    ///
    /// Deliberately non-fatal. Semantic search is an improvement over lexical
    /// search, not a precondition for it, and a device that can't run the
    /// model should still be able to read the library.
    public static func tryLoad(modelURL: URL, vocabularyURL: URL,
                               database: any DatabaseReader) async -> SemanticSearch? {
        do {
            return try await load(modelURL: modelURL, vocabularyURL: vocabularyURL, database: database)
        } catch {
            logger.error("Semantic search unavailable, falling back to lexical: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// WordPiece-tokenize and encode `query` to the model's 384 L2-normalised
    /// floats. Blocks for a few milliseconds of inference; call it off the
    /// main actor.
    ///
    /// Empty input still encodes (`[CLS] [SEP]`), and so still ranks: the
    /// golden `edge-empty` query returns semantic results while the Read tab's
    /// search for the same text returns nothing.
    public func encode(_ query: String) throws -> [Float] {
        try encoder.embed(tokenIds: tokenizer.encode(SearchSpelling.normalize(query)))
    }

    /// Content unit ids ranked by semantic similarity, best first; see
    /// `SemanticRanker.rankedUnits` and `VectorIndex.rankedUnits` (which asks
    /// the index for `limit * 6` chunks, since several chunks of one long
    /// work routinely occupy the top of the list and collapse to one unit).
    public func rankedUnits(for query: String, limit: Int = 30,
                            allowedUnitIds: Set<Int>? = nil) async throws -> [Int] {
        let vector = try encode(query)
        return index.rankedUnits(query: vector, limit: limit, allowedUnitIds: allowedUnitIds)
    }
}
