// Port of the retrieval half of lib/src/services/database_service.dart: the
// Read tab's `search` with its `_searchLike` fallback, `searchByTags`, chat
// retrieval's `searchForRAG` with `_searchScoped`, `_unitsInScope`,
// `_unitsByIds`, `_ensureNamedTraditions`, `_traditionNames` and
// `_bestChunkText`, and the recogniser cache (`recogniser`,
// `invalidateRecogniser`). The SQL is the Dart SQL, ORDER BY included.
//
// Golden stages: `read` and everything under `rag` in
// shared/golden/search/search.json.

import Foundation
import GRDB
import os

/// One lexical query retrieval ran, and what it returned.
///
/// Recorded because which queries ran is part of the behaviour: a scoped
/// search that finds fewer than two rows falls back to an unscoped one, which
/// can fall back to LIKE. Only queries that reached SQLite appear; an empty
/// FTS expression or an empty LIKE needle runs nothing and records nothing.
public struct LexicalCall: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        /// The exact phrase (`phraseMatchQuery`), first of `search`'s three.
        case phrase
        /// Every term close together (`nearMatchQuery`).
        case near
        /// The unscoped FTS5 query (`search`): any term.
        case fts
        /// FTS5 restricted to recognised sources or traditions (`_searchScoped`).
        case ftsScoped
        /// Ask's pairs of words close together (`proximityMatchQuery`), in
        /// the scope the lexical ranking used.
        case proximity
        /// The LIKE fallback (`_searchLike`).
        case like
    }

    public let kind: Kind
    public let limit: Int
    public let rows: [ContentUnitRow]

    public var ids: [Int] { rows.map(\.id) }
}

/// The Read tab's search: the rows, and the queries that produced them.
public struct LexicalSearch: Sendable {
    public let rows: [ContentUnitRow]
    /// `phrase`, `near` and `fts`, each when it has an expression and the
    /// rows so far leave room, then `like` if they found nothing; just `like`
    /// when the query has no FTS terms; empty when it has nothing to search
    /// for at all.
    public let calls: [LexicalCall]
}

/// Chat retrieval's answer, with the stages that led to it.
///
/// The stages are returned rather than thrown away because the UI needs some
/// of them (what the question was scoped to, so a narrowed search can say
/// "searching within Aquinas"; the tags, so the coverage notice reads the
/// question the way retrieval did) and because they are what makes a bad
/// answer diagnosable. The golden tests check every one.
public struct RAGRetrieval: Sendable {
    /// The passages to answer from, best first, each with `content` replaced
    /// by the chunk of the unit that best matches the question.
    public let rows: [ContentUnitRow]

    /// What retrieval was kept inside: the authors, works and traditions the
    /// question named, or with `within`, the reader's chosen author or work
    /// (narrowed to the works the question named inside it, if any).
    public let scope: RecognisedEntities
    /// The author or work the reader chose to keep the answer inside, if any.
    public let within: LibraryScope?
    /// Tag slugs read from the question (`QueryShaping.extractTags`).
    public let tags: [String]

    /// Every lexical query run before fusion, in order.
    public let lexicalCalls: [LexicalCall]
    /// The lexical ranking that was fused: the last call's rows.
    public let lexical: [ContentUnitRow]
    /// The tag engine's ranking (`searchByTags`), empty when there were no tags.
    public let tagRows: [ContentUnitRow]

    /// The FTS5 expression of the proximity ranking
    /// (`QueryShaping.proximityMatchQuery`), empty when the question has
    /// fewer than two terms to pair.
    public let proximityMatch: String
    /// The proximity query, nil when `proximityMatch` is empty and nothing ran.
    public let proximityCall: LexicalCall?

    /// Whether a semantic engine was available. When it wasn't, retrieval was
    /// lexical only, `allowedUnitIds` is nil and `semantic` is empty.
    public let semanticAvailable: Bool
    /// The `limit` semantic ranking was asked for.
    public let semanticLimit: Int
    /// The scope semantic ranking was restricted to: nil for no scope, an
    /// empty set for a scope that admits nothing.
    public let allowedUnitIds: Set<Int>?
    /// The semantic ranking that was fused.
    public let semantic: [Int]

    /// Reciprocal-rank fusion of the three rankings.
    public let fused: [Int]
    /// The scoped queries `_ensureNamedTraditions` ran to give a named
    /// tradition a voice (only when two or more were named).
    public let namedTraditionCalls: [LexicalCall]
    /// The Bible chapters the question names, each looked up in the Bibles it
    /// asks for (the King James when it names none), with the unit found, if
    /// any. The ones found lead `rows`.
    public let scripture: [ScriptureLookup]
}

/// One chapter chat retrieval looked up because the question named it.
public struct ScriptureLookup: Sendable, Hashable {
    /// The chapter title asked for: "Romans 8".
    public let title: String
    /// The unit found: one id, or none.
    public let ids: [Int]
}

/// Lexical and hybrid retrieval over the corpus.
///
/// An actor for its two pieces of mutable state, the semantic engine (which
/// loads after the corpus, or never) and the recogniser cache. The queries
/// themselves are nonisolated and read through the database's own reader
/// connections, so a Read tab search and a chat retrieval don't queue behind
/// each other, and none of them waits on a pack merge holding the writer.
public actor Retrieval {
    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Search")

    /// The corpus. The app passes `Corpus.database` (a pool, so reads run
    /// concurrently with each other and with a write); tests may pass a queue.
    public nonisolated let database: any DatabaseReader

    /// Optional semantic retrieval. Injected rather than built here so a
    /// device that can't run the model degrades to lexical search instead of
    /// failing, and so tests can rank from recorded query vectors.
    public private(set) var semantic: (any SemanticRanker)?

    /// Built on the first chat retrieval: it reads every source row, wasted
    /// work for a session that never asks a question.
    ///
    /// The *task* is cached, not the value, so two questions asked close
    /// together share one load instead of both reading the whole sources
    /// table, as the Dart code caches the future for the same reason.
    private var recogniserLoad: Task<EntityRecogniser, any Error>?

    /// Counts `contentDidChange`, so work begun before one can tell that what
    /// it read is out of date.
    private var contentChanges = 0
    /// Whether content changed before there was a semantic engine to tell.
    private var changedBeforeSemantic = false

    /// The units the last scoped question's scope admits. A reader who has
    /// chosen what Ask searches asks one question after another inside the
    /// same scope, and it can be most of the library.
    private var lastScope: (entities: RecognisedEntities, units: Set<Int>)?

    public init(database: any DatabaseReader, semantic: (any SemanticRanker)? = nil) {
        self.database = database
        self.semantic = semantic
    }

    /// Install or remove the semantic engine. The app starts lexical and sets
    /// this once `SemanticSearch.tryLoad` finishes.
    ///
    /// It read the corpus while it loaded. If a collection was added or
    /// removed meanwhile, there was no engine yet to hear about it, so it
    /// reads the corpus again here.
    public func setSemantic(_ semantic: (any SemanticRanker)?) async {
        self.semantic = semantic
        guard let semantic, changedBeforeSemantic else { return }
        changedBeforeSemantic = false
        await reload(semantic)
    }

    // MARK: - Content changes

    /// Forget the recogniser, so the next question is scoped against the
    /// content that is actually installed.
    ///
    /// It holds a snapshot of the sources and traditions tables, taken once
    /// and never refreshed. A reader who installed "Augustine of Hippo"
    /// mid-session and then asked "what did Augustine say about grace?" got
    /// an empty scope and an unscoped search, the very bug scoping exists to
    /// fix, until the app was restarted.
    public func invalidateRecogniser() {
        recogniserLoad = nil
    }

    /// Everything to do after packs are installed or removed: hand this to
    /// `PackService`'s `onContentChanged`.
    ///
    /// Both caches, not just the vectors, as the Flutter app's `main.dart`
    /// does. The recogniser holds a snapshot of the sources table, and a
    /// scoped question asked after an install was answered against the
    /// library as it was before it. The vector index is a snapshot too, and
    /// without a reload new text is found lexically and ignored semantically.
    ///
    /// Doesn't throw, because `onContentChanged` can't: the content is
    /// already installed, and a failed reload leaves semantic search on the
    /// previous index, which is logged rather than failing the install.
    public func contentDidChange() async {
        invalidateRecogniser()
        contentChanges += 1
        lastScope = nil
        guard let semantic else {
            changedBeforeSemantic = true
            return
        }
        await reload(semantic)
    }

    private func reload(_ semantic: any SemanticRanker) async {
        do {
            try await semantic.reload()
        } catch {
            Self.logger.error("Semantic index reload failed; keeping the previous index: \(String(describing: error), privacy: .public)")
        }
    }

    /// The entity recogniser, loading it on first use.
    public func recogniser() async throws -> EntityRecogniser {
        let load: Task<EntityRecogniser, any Error>
        if let cached = recogniserLoad {
            load = cached
        } else {
            let database = self.database
            load = Task { try await database.read { try EntityRecogniser.load(from: $0) } }
            recogniserLoad = load
        }
        do {
            return try await load.value
        } catch {
            // A failed load must not be cached, or one transient error leaves
            // every later question answered from the same failure. Only
            // forget it if it is still the cached one: an invalidation and a
            // fresh load may have happened while this one was failing.
            if recogniserLoad == load { recogniserLoad = nil }
            throw error
        }
    }

    // MARK: - Read tab

    /// The Read tab's full-text search (`search(text, limit: 40)` there),
    /// optionally kept inside one author or work.
    public nonisolated func search(_ query: String, limit: Int = 20,
                                   within: LibraryScope? = nil) async throws -> [ContentUnitRow] {
        try await lexicalSearch(query, limit: limit, within: within).rows
    }

    /// `search`, with the queries it ran.
    ///
    /// Three FTS5 queries, best first, each filling the list until it holds
    /// `limit` rows: the exact phrase (`QueryShaping.phraseMatchQuery`), then
    /// every term close together (`nearMatchQuery`), then any term
    /// (`ftsMatchQuery`). A row an earlier query found keeps its place and its
    /// `rank`. Each runs only while there is room, so a phrase with 40
    /// matches costs one query. LIKE runs when the question has no FTS terms
    /// or none of them finds anything.
    ///
    /// Every retrieval query here ends its ORDER BY with `cu.id`. bm25 ties
    /// are real (a Genesis or Psalm query has several), and without a
    /// tie-breaker the order of tied rows is whatever the SQLite build's scan
    /// happens to produce. This app runs on the system SQLite and the Flutter
    /// app on the one `sqlite3_flutter_libs` bundles, and
    /// shared/golden/search holds both to the same order.
    ///
    /// With `within`, every query is kept inside that author's or work's
    /// sources, and nothing outside them is ever returned.
    public nonisolated func lexicalSearch(_ query: String, limit: Int = 20,
                                          within: LibraryScope? = nil) async throws -> LexicalSearch {
        let ftsTerms = QueryShaping.ftsMatchQuery(query)
        if ftsTerms.isEmpty { return try await searchLike(query, limit: limit, within: within, after: []) }

        let filter = Self.sourceFilter(within?.sourceIds)
        let tiers: [(LexicalCall.Kind, String)] = [
            (.phrase, QueryShaping.phraseMatchQuery(query)),
            (.near, QueryShaping.nearMatchQuery(query)),
            (within == nil ? .fts : .ftsScoped, ftsTerms),
        ]
        var rows: [ContentUnitRow] = []
        var seen = Set<Int>()
        var calls: [LexicalCall] = []
        for (kind, match) in tiers where !match.isEmpty && rows.count < limit {
            let found = try await searchFTS(match, filter: filter, limit: limit, literalFirst: kind == .phrase)
            calls.append(LexicalCall(kind: kind, limit: limit, rows: found))
            for row in found where seen.insert(row.id).inserted {
                rows.append(row)
            }
        }

        // FTS5 found nothing: fall back to LIKE.
        if rows.isEmpty { return try await searchLike(query, limit: limit, within: within, after: calls) }
        return LexicalSearch(rows: Array(rows.prefix(limit)), calls: calls)
    }

    /// One FTS5 query, best bm25 first, inside `filter` when it has one.
    private nonisolated func searchFTS(_ match: String, filter: (sql: String, arguments: StatementArguments),
                                       limit: Int, literalFirst: Bool = false) async throws -> [ContentUnitRow] {
        try await database.read { db in
            func run(_ table: String, _ expression: String) throws -> [ContentUnitRow] {
                var arguments: StatementArguments = [expression]
                arguments += filter.arguments
                arguments += [limit]
                return try Self.fetchRows(db, sql: """
                SELECT \(ContentUnitRow.columns), fts.rank
                FROM \(table) fts
                JOIN content_units cu ON fts.rowid = cu.id
                JOIN sources s ON cu.source_id = s.id
                LEFT JOIN traditions t ON s.tradition_id = t.id
                LEFT JOIN source_types st ON s.source_type_id = st.id
                WHERE \(table) MATCH ?\(filter.sql)
                ORDER BY fts.rank, cu.id
                LIMIT ?
                """, arguments: arguments)
            }
            let original = try run("content_fts", match)
            let folded = SearchSpelling.normalize(match)
            var rankings = [original]
            if folded != match { rankings.append(try run("content_fts", folded)) }
            if let variantMatch = SearchSpelling.variantMatch(folded), try db.tableExists("spelling_fts"),
               try Int.fetchOne(db, sql: "SELECT rowid FROM spelling_fts LIMIT 1") != nil {
                rankings.append(try run("spelling_fts", variantMatch))
            }
            if literalFirst && rankings.count > 1 {
                var seen = Set<Int>()
                return Array((original + SpellingIndex.fuse(Array(rankings.dropFirst()), limit: limit))
                    .filter { seen.insert($0.id).inserted }.prefix(limit))
            }
            return SpellingIndex.fuse(rankings, limit: limit)
        }
    }

    /// The LIKE fallback, for a query FTS5 found nothing for.
    ///
    /// Unindexed by nature, so it reads the corpus: the most expensive query
    /// in the app, and the reason for the guard below.
    private nonisolated func searchLike(_ query: String, limit: Int, within: LibraryScope?,
                                        after previous: [LexicalCall]) async throws -> LexicalSearch {
        let needle = DartText.trimmed(query)
        // An empty query is not a search for everything. Without this it
        // becomes LIKE '%%', which matches every unit in the corpus and hands
        // back the first `limit` of them as though they had been found.
        if needle.isEmpty { return LexicalSearch(rows: [], calls: previous) }

        let pattern = "%" + QueryShaping.escapeLike(needle) + "%"
        let filter = Self.sourceFilter(within?.sourceIds)
        var arguments: StatementArguments = [pattern]
        arguments += filter.arguments
        arguments += [limit]
        let rows = try await database.read { [arguments] db in
            try Self.fetchRows(db, sql: """
                SELECT \(ContentUnitRow.columns)
                FROM content_units cu
                JOIN sources s ON cu.source_id = s.id
                LEFT JOIN traditions t ON s.tradition_id = t.id
                LEFT JOIN source_types st ON s.source_type_id = st.id
                WHERE cu.content LIKE ? ESCAPE '\\'\(filter.sql)
                ORDER BY cu.sequence, cu.id
                LIMIT ?
                """, arguments: arguments)
        }
        return LexicalSearch(rows: rows, calls: previous + [LexicalCall(kind: .like, limit: limit, rows: rows)])
    }

    // MARK: - Tags

    /// Units carrying any of `tags` (slugs; spaces become hyphens), most tags
    /// matched first.
    ///
    /// Nearly every tagged unit matches exactly one tag, so `tag_matches`
    /// alone ties almost everything and `cu.id` decides which units survive
    /// the limit.
    ///
    /// `within` keeps the units to a scope, chosen or named in the question.
    public nonisolated func searchByTags(_ tags: [String], limit: Int = 20,
                                         within: RecognisedEntities? = nil) async throws -> [ContentUnitRow] {
        // The Dart code never calls this with no tags; SQLite would accept the
        // empty `IN ()` and match nothing, which this says without a query.
        if tags.isEmpty { return [] }
        let placeholders = Array(repeating: "?", count: tags.count).joined(separator: ",")
        var arguments = StatementArguments()
        for tag in tags {
            // `t.toLowerCase().replaceAll(' ', '-')`, by scalar: `replacing`
            // matches Characters, and a space followed by a combining mark is
            // one Character, which Dart's code-unit replace would still hit.
            let slug = String(String.UnicodeScalarView(
                DartText.lowercased(tag).unicodeScalars.map { $0 == " " ? "-" : $0 }))
            arguments += [slug]
        }
        let filter = Self.scopeFilter(within)
        arguments += filter.arguments
        arguments += [limit]
        return try await database.read { [arguments] db in
            try Self.fetchRows(db, sql: """
                SELECT \(ContentUnitRow.columns), COUNT(ct.tag_id) as tag_matches
                FROM content_units cu
                JOIN content_tags ct ON cu.id = ct.content_unit_id
                JOIN tags tg ON ct.tag_id = tg.id
                JOIN sources s ON cu.source_id = s.id
                LEFT JOIN traditions t ON s.tradition_id = t.id
                LEFT JOIN source_types st ON s.source_type_id = st.id
                WHERE tg.slug IN (\(placeholders))\(filter.sql)
                GROUP BY cu.id
                ORDER BY tag_matches DESC, cu.id
                LIMIT ?
                """, arguments: arguments)
        }
    }

    // MARK: - Chat retrieval

    /// Chat retrieval: the passages to answer `query` from (the chat screen
    /// asks for 6).
    ///
    /// With `within`, every passage comes from that author or work.
    public func searchForRAG(_ query: String, limit: Int = 5,
                             within: LibraryScope? = nil) async throws -> [ContentUnitRow] {
        try await retrieve(query, limit: limit, within: within).rows
    }

    /// `searchForRAG`, with every stage of it.
    ///
    /// Full-text search (scoped to what the question named, when it named
    /// something), tag search and semantic search, fused by reciprocal rank,
    /// spread across sources and traditions, balanced across the traditions a
    /// comparison named, and each passage cut to its best-matching chunk.
    ///
    /// `within` is the reader's own choice of author or work, and unlike a
    /// scope read from the question it is a hard limit: nothing outside it is
    /// searched, and a thin result stays thin rather than falling back to the
    /// whole library. A question naming works inside it ("what does the
    /// Institutes say…" while kept to Calvin) narrows it further.
    ///
    /// A scope the question names holds for every ranking alike, so that
    /// "what did Augustine say about baptism?" is answered from Augustine. The
    /// whole library answers only when none of them finds anything in it, and
    /// never in place of an author or a Bible the question named that is on the
    /// device: then nothing found is the answer (`authorsAnswering`,
    /// `biblesAnswering`).
    public func retrieve(_ query: String, limit: Int = 5, within: LibraryScope? = nil) async throws -> RAGRetrieval {
        // When a question names an author, work or tradition, that is a
        // constraint rather than another term to match. Without this, "what
        // did Aquinas say about Mary?" ranks passages about Mary by whoever
        // wrote most about her, and a question about the Council of Trent
        // returns Carthage and Nicaea.
        // Only the reader's own words name anybody, not a passage they pasted.
        let pasted = try await pastedText(in: query, within: within)
        let recognised = pasted.named
        let scope = within.map { Self.narrow(recognised, to: $0) } ?? recognised

        // A passage asked of a Bible that hasn't got it is answered by saying
        // so, not from the rest of that Bible or in another's words.
        if try await passageNotIn(pasted.asked, named: recognised, within: within) != nil {
            return RAGRetrieval(
                rows: [], scope: scope, within: within, tags: [], lexicalCalls: [], lexical: [], tagRows: [],
                proximityMatch: "", proximityCall: nil, semanticAvailable: self.semantic != nil,
                semanticLimit: limit * 4, allowedUnitIds: nil, semantic: [], fused: [], namedTraditionCalls: [],
                scripture: [])
        }

        // Inside a scope, the words that named it are left out of the search:
        // the scope already says "Augustine", and as a search term inside his
        // works it ranks the letters addressed to him above what he wrote.
        let terms = QueryShaping.scopedTerms(query, named: recognised)
        let scopedMatch = QueryShaping.orMatch(terms)

        // Which words and which scope the proximity ranking uses: the ones the
        // lexical ranking it is fused with ended up using.
        var proximityTerms = terms
        var proximityScope: RecognisedEntities? = scope

        let isScoped = within != nil || !scope.isEmpty
        var lexicalCalls: [LexicalCall] = []
        var ftsResults: [ContentUnitRow]
        if isScoped {
            let scoped = try await searchScoped(scopedMatch, scope: scope, limit: limit * 4)
            if let scoped { lexicalCalls.append(scoped) }
            ftsResults = scoped?.rows ?? []
        } else {
            let unscoped = try await lexicalSearch(query, limit: limit * 2)
            lexicalCalls += unscoped.calls
            ftsResults = unscoped.rows
        }

        let tags = QueryShaping.extractTags(query)
        var tagResults = tags.isEmpty
            ? [] : try await searchByTags(tags, limit: limit, within: isScoped ? scope : nil)

        // Semantic ranking, when the model is available. This is what lets a
        // question be answered by passages that share its meaning but not its
        // words: "how is a person saved?" against confessional language about
        // justification, which lexical search structurally can't reach.
        //
        // A scope that admits no units is not the same as no scope: it is an
        // empty set, and semantic search returns nothing for it. In the core
        // corpus that is every tradition but Scripture.
        let semantic = self.semantic
        let semanticLimit = limit * 4
        var allowedUnitIds: Set<Int>?
        var semanticUnits: [Int] = []
        if let semantic {
            allowedUnitIds = !isScoped ? nil : try await unitsInScope(scope)
            semanticUnits = try await semantic.rankedUnits(
                for: query, limit: semanticLimit, allowedUnitIds: allowedUnitIds)
        }

        // A named scope should narrow the answer, not empty it, so where it
        // holds nothing for the question the whole library answers: a
        // tradition none of whose works is on the device, say. Not so a chosen
        // one: an empty answer from Calvin is the honest one when the reader
        // asked for only Calvin, and as honest when they asked it by naming
        // him, or a Bible (Captain, 2026-12-25).
        let authorAnswers = try await holdsUnits(within == nil ? scope.authorSourceIds : [])
        let isBibleAsked = within == nil && !scope.bibles.isEmpty
        let bibleAnswers = try await !bibles(among: isBibleAsked ? scope.sourceIds : []).isEmpty
        if isScoped, within == nil, !authorAnswers, !bibleAnswers,
           ftsResults.isEmpty, tagResults.isEmpty, semanticUnits.isEmpty {
            let unscoped = try await lexicalSearch(query, limit: limit * 2)
            lexicalCalls += unscoped.calls
            ftsResults = unscoped.rows
            tagResults = tags.isEmpty ? [] : try await searchByTags(tags, limit: limit)
            if let semantic {
                allowedUnitIds = nil
                semanticUnits = try await semantic.rankedUnits(for: query, limit: semanticLimit, allowedUnitIds: nil)
            }
            proximityScope = nil
        }
        if !isScoped { proximityScope = nil }
        if proximityScope == nil { proximityTerms = QueryShaping.ftsTerms(query) }

        // Passages holding two of the question's words close together: what
        // finds the line a question paraphrases (`proximityMatchQuery`).
        let proximityMatch = QueryShaping.proximityMatchQuery(proximityTerms)
        var proximityCall: LexicalCall?
        if !proximityMatch.isEmpty {
            if let proximityScope {
                proximityCall = try await searchScoped(proximityMatch, scope: proximityScope,
                                                       limit: limit * 4, kind: .proximity)
            } else {
                let rows = try await searchFTS(proximityMatch, filter: Self.sourceFilter(nil), limit: limit * 4)
                proximityCall = LexicalCall(kind: .proximity, limit: limit * 4, rows: rows)
            }
        }
        let proximityRows = proximityCall?.rows ?? []

        // Fuse the rankings by reciprocal rank. BM25 and cosine sit on
        // incomparable scales, so rank position is what can be combined
        // without calibrating either distribution.
        var byId: [Int: ContentUnitRow] = [:]
        for row in ftsResults + tagResults + proximityRows where byId[row.id] == nil {
            byId[row.id] = row
        }
        let missing = semanticUnits.filter { byId[$0] == nil }
        for row in try await unitsByIds(missing) {
            byId[row.id] = row
        }

        // Four rankings, not lists appended to one another. Tag matching and
        // proximity are engines of their own and are handed over as such, so
        // a unit two of them found is promoted for being agreed on rather than
        // for appearing twice in the same list.
        let fused = HybridRanker.fuse(
            lexical: ftsResults.map(\.id),
            semantic: semanticUnits,
            tags: tagResults.map(\.id),
            proximity: proximityRows.map(\.id),
            limit: limit * 4
        )
        let combined = fused.compactMap { byId[$0] }

        // Spread the results across sources and traditions before truncating.
        // Relevance order alone fills every slot from whichever tradition the
        // corpus holds most of, which for a comparative question is the wrong
        // answer even when each passage is relevant. Keyed by code units, as
        // the Dart map is.
        let selected = HybridRanker.diversify(
            combined,
            sourceOf: { $0.sourceTitle.map(ExactString.init) },
            traditionOf: { $0.tradition.map(ExactString.init) },
            limit: limit
        )

        // A question naming two traditions is asking for a comparison, and an
        // answer drawn entirely from one of them doesn't answer it. Diversity
        // quotas alone can't guarantee this: they cap how many slots a
        // tradition may take, but if the other tradition never reaches the
        // candidate pool there is nothing to fill the remainder with, and the
        // backfill hands the slots straight back. This became a live failure
        // when Aquinas was added: 14 million characters of Catholic material
        // against 0.79 million Lutheran meant "how do Catholics and Lutherans
        // differ on baptism" returned six Catholic passages and no Lutheran.
        let (balanced, namedTraditionCalls) = try await ensureNamedTraditions(
            scopedMatch, scope: scope, selected: selected, limit: limit)

        // A question that names a passage of Scripture ("Romans 8 and the
        // Holy Spirit", "what does Jas 2:24 mean?") is about that passage
        // before anything else, and neither ranking can be trusted to find
        // it: "Romans" is a word in every chapter's title, and "8" is no term
        // at all. The chapters it names lead, each cut to the verses cited
        // when it cites some, and the rest follow in the order they were
        // ranked.
        //
        // Unless the question also names an author ("What did Luther say about
        // Romans 8:1?"). Then the passages are the author's, all `limit` of
        // them, and the verse is what they are about: it comes as well as them
        // and marked `isAskedAbout`, never in the place of one, and it is no
        // answer when there are none.
        let references = ScriptureReference.findAll(pasted.asked)
        var (named, scripture) = try await namedScripture(references, named: recognised.bibles, within: within)
        let citedCount = named.count
        // A passage the reader pasted is what the question is about in the same
        // way (`PastedText`), and comes next, ahead of those it cites itself. One
        // that isn't by the author who is asked, or in the only Bibles that are,
        // is marked as well.
        if !DartText.equal(pasted.asked, query) {
            (named, scripture) = try await namedScripture(
                references + ScriptureReference.findAll(query), named: recognised.bibles, within: within)
        }
        let keepsTo = authorAnswers || bibleAnswers && scope.traditionIds.isEmpty
            && scope.sourceIds.allSatisfy(scope.bibles.contains)
        let namedIDs = Set(named.map(\.unitID))
        let quoted = pasted.passages.filter { !namedIDs.contains($0.id) }
        let quotedIDs = Set(quoted.map(\.id))
        typealias Item = (row: ContentUnitRow, verses: String?)
        func leading(_ row: ContentUnitRow, _ text: String?, isAskedAbout: Bool) -> Item {
            var row = row
            row.isAskedAbout = isAskedAbout
            return (row: row, verses: text)
        }
        func isTheirs(_ row: ContentUnitRow) -> Bool {
            !keepsTo || row.sourceId.map { scope.sourceIds.contains($0) } ?? false
        }
        let verses = named.map { leading($0.row, $0.verseLines, isAskedAbout: authorAnswers) }
        let cited = Array(verses.prefix(citedCount))
        let citedInIt = Array(verses.dropFirst(citedCount))
        let about = quoted.filter { !isTheirs($0) }.map { leading($0, $0.content, isAskedAbout: true) }
        let theirs = quoted.filter(isTheirs).map { leading($0, $0.content, isAskedAbout: false) }
        let others: [Item] = balanced
            .filter { !namedIDs.contains($0.id) && !quotedIDs.contains($0.id) }
            .map { (row: $0, verses: nil) }
        var answers: [Item] = authorAnswers ? [] : cited
        answers += theirs
        if !authorAnswers { answers += citedInIt }
        answers += others
        answers = Array(answers.prefix(limit))
        var ordered: [Item] = []
        if !answers.isEmpty {
            let first = authorAnswers ? 0 : citedCount
            if authorAnswers { ordered += cited }
            ordered += answers.prefix(first)
            ordered += about
            if authorAnswers { ordered += citedInIt }
            ordered += answers.dropFirst(first)
        }

        // Replace each unit's full text with the chunk that best matches the
        // query. A unit can be 162 KB; handing the model its first N
        // characters means the relevant passage is usually not in the window.
        // A chapter cited by verse carries the verses instead, and a pasted
        // passage the part that was pasted.
        let chunked = try await withBestChunks(ordered.filter { $0.verses == nil }.map(\.row), query: query)
        var chunkedByID: [Int: ContentUnitRow] = [:]
        for row in chunked { chunkedByID[row.id] = row }
        let rows = ordered.map { item in
            item.verses.map { item.row.withContent($0) } ?? chunkedByID[item.row.id] ?? item.row
        }

        return RAGRetrieval(
            rows: rows,
            scope: scope,
            within: within,
            tags: tags,
            lexicalCalls: lexicalCalls,
            lexical: ftsResults,
            tagRows: tagResults,
            proximityMatch: proximityMatch,
            proximityCall: proximityCall,
            semanticAvailable: semantic != nil,
            semanticLimit: semanticLimit,
            allowedUnitIds: allowedUnitIds,
            semantic: semanticUnits,
            fused: fused,
            namedTraditionCalls: namedTraditionCalls,
            scripture: scripture
        )
    }

    /// What `question` has pasted into it, what it has `asked` besides, and whom
    /// that names (`PastedText`): everything that says whom a question asks, or for
    /// which passage of Scripture, goes by those. Each passage's content is cut to
    /// where the pasted words begin. `within` keeps the passages to the reader's
    /// choice, though one outside it is still known for a pasted one.
    private nonisolated func pastedText(in question: String, within: LibraryScope? = nil) async throws
        -> (asked: String, named: RecognisedEntities, passages: [ContentUnitRow]) {
        let probes = PastedText.probes(question)
        var hits: [Int: Int] = [:]
        var works: [Int: Int] = [:]
        if !probes.isEmpty {
            let found = try await database.read { db in
                try probes.flatMap { probe in
                    try Row.fetchAll(db, sql: """
                        SELECT cu.id, cu.source_id
                        FROM content_fts fts
                        JOIN content_units cu ON fts.rowid = cu.id
                        WHERE content_fts MATCH ?
                        ORDER BY fts.rowid
                        LIMIT 200
                        """, arguments: [probe]).map { (id: $0["id"] as Int, work: $0["source_id"] as Int?) }
                }
            }
            for (id, work) in found {
                hits[id, default: 0] += 1
                works[id] = work
            }
        }
        let likeliest = hits.keys.sorted { a, b in
            hits[a]! == hits[b]! ? a < b : hits[a]! > hits[b]!
        }
        let isWithin = { (id: Int) -> Bool in
            guard let within else { return true }
            guard let work = works[id] else { return false }
            return within.sourceIds.contains(work)
        }
        let candidates = OrderedSet(likeliest.prefix(PastedText.maxCandidates)
            + likeliest.filter(isWithin).prefix(PastedText.maxCandidates))

        var rows: [Int: ContentUnitRow] = [:]
        var covers: [Int: PastedCover] = [:]
        for row in try await unitsByIds(candidates.elements) {
            guard let cover = PastedText.cover(question, row.content) else { continue }
            rows[row.id] = row
            covers[row.id] = cover
        }
        let choose = { (isAllowed: (Int) -> Bool) -> [Int] in
            PastedText.choose(covers.filter { isAllowed($0.key) }
                .map { (id: $0.key, date: rows[$0.key]?.dateComposed, cover: $0.value) })
        }
        let words = PastedText.ownWords(question, choose { _ in true }.compactMap { covers[$0] })
        return (
            asked: words.all,
            named: PastedText.named(try await recogniser(), words),
            passages: choose(isWithin).compactMap { id in
                guard let row = rows[id], let cover = covers[id] else { return nil }
                let end = min(cover.end, cover.start + AskQuoteCheck.excerptLength)
                return row.withContent(AskQuoteCheck.excerpt(
                    row.content, QuoteMatch(.exact, range: cover.start..<end)))
            }
        )
    }

    /// The authors a question named who have works on the device, and so the
    /// only ones `searchForRAG` answers it from.
    public func authorsAnswering(_ query: String) async throws -> [String] {
        let named = try await pastedText(in: query).named
        return try await holdsUnits(named.authorSourceIds) ? named.authors : []
    }

    /// The Bibles a question asks that are on the device, as a sentence names
    /// them ("the Darby Translation"). It is answered from them in the same way.
    public func biblesAnswering(_ query: String) async throws -> [String] {
        try await bibles(among: pastedText(in: query).named.sourceIds)
    }

    /// The Bibles `question` names, in its order.
    func biblesNamed(_ question: String) async throws -> [Int] {
        try await pastedText(in: question).named.bibles
    }

    private static let bibleTitle = "The Holy Bible: "
    /// Brenton's, which is a Bible though its title doesn't begin as theirs do.
    private static let septuagint = "The Septuagint"

    private nonisolated func bibles(among sourceIds: [Int]) async throws -> [String] {
        if sourceIds.isEmpty { return [] }
        let titles = try await database.read { db in
            try String.fetchAll(db, sql: """
                SELECT title FROM sources WHERE id IN (\(Self.marks(sourceIds.count)))
                AND (substr(title, 1, \(Self.bibleTitle.count)) = '\(Self.bibleTitle)'
                    OR substr(title, 1, \(Self.septuagint.count)) = '\(Self.septuagint)')
                AND EXISTS (SELECT 1 FROM content_units WHERE source_id = sources.id)
                ORDER BY id
                """, arguments: StatementArguments(sourceIds))
        }
        return titles.map { title in
            if title.hasPrefix(Self.septuagint) { return "the \(title.dropFirst(4))" }
            let name = String(title.dropFirst(Self.bibleTitle.count))
            // "Young's Literal Translation" has its article already.
            let first = name.prefix(while: { $0 != " " })
            return first.hasSuffix("'s") || first.hasSuffix("\u{2019}s") ? name : "the \(name)"
        }
    }

    /// Whether any of `sourceIds` has text on the device, whatever it says.
    private nonisolated func holdsUnits(_ sourceIds: [Int]) async throws -> Bool {
        if sourceIds.isEmpty { return false }
        return try await database.read { db in
            try Row.fetchOne(db, sql: """
                SELECT 1 FROM content_units WHERE source_id IN (\(Self.marks(sourceIds.count))) LIMIT 1
                """, arguments: StatementArguments(sourceIds)) != nil
        }
    }

    /// The most passages of Scripture a question may put ahead of retrieval,
    /// each of them in every Bible it names.
    public static let maxNamedScripture = 3

    /// The chapters of `references` (`ScriptureReference.findAll`), the first
    /// `maxNamedScripture` distinct ones that exist, in the Bibles it asks for
    /// (`biblesFor`); with every lookup made.
    private nonisolated func namedScripture(
        _ references: [ScriptureReference], named: [Int], within: LibraryScope?
    ) async throws -> ([ScripturePassage], [ScriptureLookup]) {
        if references.isEmpty { return ([], []) }
        let bibles = try await biblesFor(named, within: within)
        let orKingJames = try await givesWay(named, within: within)
        var found: [ScripturePassage] = []
        var lookups: [ScriptureLookup] = []
        var chapters = Set<String>()
        for reference in references {
            if chapters.count >= Self.maxNamedScripture { break }
            if chapters.contains(reference.chapterTitle) { continue }
            let passages = try await passages(of: reference, in: bibles, orKingJames: orKingJames,
                                                  lookups: &lookups)
            if passages.isEmpty { continue }
            chapters.insert(reference.chapterTitle)
            // Two psalms of one Bible can be one of another's.
            for passage in passages where !found.contains(where: { $0.unitID == passage.unitID }) {
                found.append(passage)
            }
        }
        return (found, lookups)
    }

    /// What `retrieve` puts first for `query`.
    func namedScripture(_ query: String, within: LibraryScope? = nil) async throws -> [ScripturePassage] {
        let named = try await pastedText(in: query, within: within).named.bibles
        return try await namedScripture(ScriptureReference.findAll(query), named: named, within: within).0
    }

    /// What a question asks a Bible for that it hasn't got: the passages, and
    /// the Bibles on the device it names, as a sentence names them ("the Darby
    /// Translation").
    public struct PassageNotFound: Sendable, Equatable {
        public let passages: [String]
        public let bibles: [String]
    }

    /// `PassageNotFound` for `query`. Nil when one of them has one of the
    /// passages, or when somebody else is asked about them.
    public func passageNotFound(_ query: String, within: LibraryScope? = nil) async throws -> PassageNotFound? {
        let pasted = try await pastedText(in: query, within: within)
        return try await passageNotIn(pasted.asked, named: pasted.named, within: within)
    }

    /// As `passageNotFound`, for what the question has `asked`.
    private nonisolated func passageNotIn(_ asked: String, named: RecognisedEntities,
                                          within: LibraryScope?) async throws -> PassageNotFound? {
        guard !named.bibles.isEmpty, named.traditionIds.isEmpty,
              named.sourceIds.allSatisfy(named.bibles.contains) else { return nil }
        var passages: [String] = []
        let references = ScriptureReference.findAll(asked)
        for reference in references where !passages.contains(reference.display) {
            passages.append(reference.display)
        }
        if passages.isEmpty { return nil }
        let here = try await onDevice(named.bibles, within: within)
        if here.isEmpty { return nil }
        guard try await namedScripture(references, named: named.bibles, within: within).0.isEmpty else { return nil }
        return PassageNotFound(passages: passages, bibles: here.map { NamedBible.name($0.title) })
    }

    /// What `query` asks for that some Bible it names hasn't got, whatever else
    /// answers it: "John 3:16 and Romans 3:28 in Webster's Bible" where it has
    /// only the one, or "Romans 3:28 in the King James and the Septuagint".
    /// Passages that the same Bibles lack are together.
    public func passagesLacking(_ query: String, within: LibraryScope? = nil) async throws -> [PassageNotFound] {
        if ScriptureReference.findAll(query).isEmpty { return [] }
        let pasted = try await pastedText(in: query, within: within)
        return try await lacking(ScriptureReference.findAll(pasted.asked), in: pasted.named.bibles, within: within)
    }

    private nonisolated func lacking(_ references: [ScriptureReference], in named: [Int],
                                     within: LibraryScope?) async throws -> [PassageNotFound] {
        let here = try await onDevice(named, within: within)
        if here.isEmpty { return [] }
        let isMixed = Self.isMixed(try await biblesFor(named, within: within))
        var lacking: [PassageNotFound] = []
        var seen = Set<String>()
        var lookups: [ScriptureLookup] = []
        for reference in references where seen.insert(reference.display).inserted {
            var bibles: [String] = []
            for bible in here {
                let found = try await passages(of: reference, inOne: bible.slug, isMixed: isMixed, lookups: &lookups)
                if found.isEmpty { bibles.append(NamedBible.name(bible.title)) }
            }
            if bibles.isEmpty { continue }
            if let at = lacking.firstIndex(where: { $0.bibles == bibles }) {
                lacking[at] = PassageNotFound(passages: lacking[at].passages + [reference.display], bibles: bibles)
            } else {
                lacking.append(PassageNotFound(passages: [reference.display], bibles: bibles))
            }
        }
        return lacking
    }

    /// The Bibles `named`, inside `within` when the reader chose one, that have
    /// text on the device.
    private nonisolated func onDevice(
        _ named: [Int], within: LibraryScope?
    ) async throws -> [(slug: String, title: String)] {
        let wanted = named.filter { within?.sourceIds.contains($0) ?? true }
        if wanted.isEmpty { return [] }
        return try await database.read { db in
            try wanted.compactMap { id in
                try Row.fetchOne(db, sql: """
                    SELECT slug, title FROM sources WHERE id = ?
                    AND EXISTS (SELECT 1 FROM content_units WHERE source_id = sources.id)
                    """, arguments: [id])
                    .map { (slug: $0["slug"] as String, title: $0["title"] as String) }
            }
        }
    }

    /// Whether a passage that isn't in the Bibles it is looked up in is taken
    /// from the King James: where the question named none that is on the device,
    /// and the reader didn't choose other works. One it named that hasn't got
    /// the passage (the Septuagint has no Romans) is said not to (Captain,
    /// 2026-12-26).
    private nonisolated func givesWay(_ named: [Int], within: LibraryScope?) async throws -> Bool {
        if within != nil { return false }
        return try await onDevice(named, within: nil).isEmpty
    }

    /// The Bibles a passage is taken from, by slug: the ones the question
    /// `named`, or else the one the reader chose to keep to, or else the King
    /// James. None where the reader chose works that hold no Bible.
    private nonisolated func biblesFor(_ named: [Int], within: LibraryScope?) async throws -> [String] {
        let wanted = named.filter { within?.sourceIds.contains($0) ?? true }
        if wanted.isEmpty, within == nil { return [ScripturePassage.kjvSourceSlug] }
        let ids = wanted.isEmpty ? within?.sourceIds ?? [] : wanted
        let bibles = try await database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, slug, title FROM sources WHERE id IN (\(Self.marks(ids.count))) ORDER BY id
                """, arguments: StatementArguments(ids))
                .filter { EntityRecogniser.isBible($0["title"]) }
                .map { (id: $0["id"] as Int, slug: $0["slug"] as String) }
        }
        if wanted.isEmpty {
            let king = bibles.first { $0.slug == ScripturePassage.kjvSourceSlug }
            return (king ?? bibles.first).map { [$0.slug] } ?? []
        }
        return wanted.compactMap { id in bibles.first { $0.id == id }?.slug }
    }

    /// `reference` in each of `bibles` that has it, as that Bible numbers it; or
    /// where none of them does, in the King James if `orKingJames` (`givesWay`).
    private nonisolated func passages(
        of reference: ScriptureReference, in bibles: [String], orKingJames: Bool,
        lookups: inout [ScriptureLookup]
    ) async throws -> [ScripturePassage] {
        let isMixed = Self.isMixed(bibles)
        var found: [ScripturePassage] = []
        for slug in bibles {
            found += try await passages(of: reference, inOne: slug, isMixed: isMixed, lookups: &lookups)
        }
        if !found.isEmpty || !orKingJames || bibles == [ScripturePassage.kjvSourceSlug] { return found }
        let row = try await chapter(reference.chapterTitle, in: ScripturePassage.kjvSourceSlug)
        lookups.append(ScriptureLookup(title: reference.chapterTitle, ids: row.map { [$0.id] } ?? []))
        return row.flatMap { Self.passage(reference, in: $0) }.map { [$0] } ?? []
    }

    /// Whether `bibles` number the Psalms differently from each other. Side by
    /// side, they show the same psalm rather than the same number.
    private static func isMixed(_ bibles: [String]) -> Bool {
        bibles.contains(where: GreekPsalm.bibles.contains) && !bibles.allSatisfy(GreekPsalm.bibles.contains)
    }

    /// `reference` in the Bible whose slug is `slug`, beside others when
    /// `isMixed`. Empty where it hasn't got it.
    private nonisolated func passages(
        of reference: ScriptureReference, inOne slug: String, isMixed: Bool, lookups: inout [ScriptureLookup]
    ) async throws -> [ScripturePassage] {
        if isMixed, GreekPsalm.bibles.contains(slug) {
            return try await greekPassages(of: reference, in: slug, lookups: &lookups)
        }
        let row = try await chapter(reference.chapterTitle, in: slug)
        lookups.append(ScriptureLookup(title: reference.chapterTitle, ids: row.map { [$0.id] } ?? []))
        return row.flatMap { Self.passage(reference, in: $0) }.map { [$0] } ?? []
    }

    /// A King James `reference` in a Bible that numbers the Psalms as the Greek
    /// does. Its verses come with the one before and the one after, because a few
    /// psalms also divide their verses differently.
    private nonisolated func greekPassages(
        of reference: ScriptureReference, in slug: String, lookups: inout [ScriptureLookup]
    ) async throws -> [ScripturePassage] {
        var found: [ScripturePassage] = []
        for psalm in GreekPsalm.of(reference) {
            let there = psalm.reference
            let row = try await chapter(there.chapterTitle, in: slug)
            lookups.append(ScriptureLookup(title: there.chapterTitle, ids: row.map { [$0.id] } ?? []))
            guard let row else { continue }
            guard let verses = there.versesInFirstChapter, there.book.name == "Psalms" else {
                if let passage = Self.passage(there, in: row) { found.append(passage) }
                continue
            }
            var shift = psalm.shift ?? 0
            if psalm.shift == nil {
                let here = try await chapter(reference.chapterTitle, in: ScripturePassage.kjvSourceSlug)
                shift = ScripturePassage.verseCount(in: row.content)
                    - ScripturePassage.verseCount(in: here?.content ?? "")
            }
            let lines = ScripturePassage.verseLines(in: row.content, first: verses.first + shift - 1,
                                                    last: verses.last.map { $0 + shift + 1 })
            if !lines.isEmpty {
                found.append(ScripturePassage(reference: there.shifted(by: shift), row: row, verseLines: lines))
            }
        }
        return found
    }

    /// The passage `text` is, where all it holds is a Bible reference, with or
    /// without a Bible to take it from: "Rom 3:28", "Romans 3:28 in the Geneva
    /// Bible". What Search goes straight to, inside `within` when the reader
    /// chose one.
    public func searchedPassage(_ text: String, within: LibraryScope? = nil) async throws -> ScripturePassage? {
        var named: [Int] = []
        let reference: ScriptureReference
        if let whole = ScriptureReference.parse(text) {
            reference = whole
        } else {
            if ScriptureReference.findAll(text).isEmpty { return nil }
            let names = try await recogniser()
            guard let rest = names.withoutBible(text), let beside = ScriptureReference.parse(rest) else { return nil }
            reference = beside
            named = names.recognise(text).bibles
        }
        let bibles = try await biblesFor(named, within: within)
        var lookups: [ScriptureLookup] = []
        return try await passages(of: reference, in: Array(bibles.prefix(1)),
                                  orKingJames: givesWay(named, within: within), lookups: &lookups).first
    }

    /// `reference`, which the reader typed in `question`, in the Bible it names or
    /// the one chosen with `within`, or else in the King James. Nil when that is
    /// a Bible on the device that hasn't got it. Works without a Bible are asked
    /// about the King James's words.
    public func passageToPin(_ reference: ScriptureReference, from question: String,
                             within: LibraryScope? = nil) async throws -> ScripturePassage? {
        let named = try await biblesNamed(question)
        let bibles = try await biblesFor(named, within: within)
        // Of two that number it differently, the one whose number was typed.
        for slug in bibles.filter({ !GreekPsalm.bibles.contains($0) }) + bibles.filter(GreekPsalm.bibles.contains) {
            if let passage = try await scripturePassage(reference, in: slug) { return passage }
        }
        if named.isEmpty, within != nil, !bibles.isEmpty { return nil }
        return try await onDevice(named, within: within).isEmpty ? scripturePassage(reference) : nil
    }

    /// `reference` in the Bible whose slug is `bible`, the bundled King James
    /// Version unless another is given: its chapter's row, and the lines of the
    /// verses it cites. Nil when that Bible isn't on the device or has no such
    /// chapter, or the chapter no such verse ("Romans 3:99").
    public nonisolated func scripturePassage(
        _ reference: ScriptureReference, in bible: String = ScripturePassage.kjvSourceSlug
    ) async throws -> ScripturePassage? {
        try await chapter(reference.chapterTitle, in: bible).flatMap { Self.passage(reference, in: $0) }
    }

    private nonisolated func chapter(_ title: String, in bible: String) async throws -> ContentUnitRow? {
        try await database.read { db in
            try Self.fetchRows(db, sql: """
                SELECT \(ContentUnitRow.columns)
                FROM content_units cu
                JOIN sources s ON cu.source_id = s.id
                LEFT JOIN traditions t ON s.tradition_id = t.id
                LEFT JOIN source_types st ON s.source_type_id = st.id
                WHERE s.slug = ? AND cu.title = ?
                ORDER BY cu.id
                LIMIT 1
                """, arguments: [bible, title])
        }.first
    }

    private static func passage(_ reference: ScriptureReference, in row: ContentUnitRow) -> ScripturePassage? {
        guard let verses = reference.versesInFirstChapter else {
            return ScripturePassage(reference: reference, row: row, verseLines: nil)
        }
        let lines = ScripturePassage.verseLines(in: row.content, first: verses.first, last: verses.last)
        return lines.isEmpty ? nil : ScripturePassage(reference: reference, row: row, verseLines: lines)
    }

    /// An FTS5 `match` restricted to particular sources or traditions, or nil
    /// when the expression is empty and nothing was run.
    ///
    /// Sources OR traditions: naming both ("what does the Belgic Confession
    /// say, and Reformed teaching generally") should widen the scope, not
    /// demand a passage satisfy both at once.
    private nonisolated func searchScoped(_ match: String, scope: RecognisedEntities,
                                          limit: Int,
                                          kind: LexicalCall.Kind = .ftsScoped) async throws -> LexicalCall? {
        if match.isEmpty { return nil }
        // A scope with no works in it admits nothing, rather than everything.
        if scope.isEmpty { return nil }
        let rows = try await searchFTS(match, filter: Self.scopeFilter(scope), limit: limit)
        return LexicalCall(kind: kind, limit: limit, rows: rows)
    }

    /// ` AND (…)` for a scope and its arguments, or nothing for no scope.
    private static func scopeFilter(_ scope: RecognisedEntities?) -> (sql: String, arguments: StatementArguments) {
        guard let scope else { return ("", []) }
        if scope.isEmpty { return ("\n  AND 0", []) }
        var clauses: [String] = []
        var arguments: StatementArguments = []
        if !scope.sourceIds.isEmpty {
            clauses.append("s.id IN (\(marks(scope.sourceIds.count)))")
            arguments += StatementArguments(scope.sourceIds)
        }
        if !scope.traditionIds.isEmpty {
            clauses.append("s.tradition_id IN (\(marks(scope.traditionIds.count)))")
            arguments += StatementArguments(scope.traditionIds)
        }
        return ("\n  AND (\(clauses.joined(separator: " OR ")))", arguments)
    }

    /// The content unit ids a recognised scope admits.
    private func unitsInScope(_ scope: RecognisedEntities) async throws -> Set<Int> {
        if let lastScope, lastScope.entities == scope { return lastScope.units }
        let changes = contentChanges
        let units = try await readUnits(in: scope)
        if changes == contentChanges { lastScope = (scope, units) }
        return units
    }

    private nonisolated func readUnits(in scope: RecognisedEntities) async throws -> Set<Int> {
        var clauses: [String] = []
        var arguments = StatementArguments()
        if !scope.sourceIds.isEmpty {
            clauses.append("s.id IN (\(Self.marks(scope.sourceIds.count)))")
            arguments += StatementArguments(scope.sourceIds)
        }
        if !scope.traditionIds.isEmpty {
            clauses.append("s.tradition_id IN (\(Self.marks(scope.traditionIds.count)))")
            arguments += StatementArguments(scope.traditionIds)
        }
        if clauses.isEmpty { return [] }

        let scopeClause = clauses.joined(separator: " OR ")
        return try await database.read { [arguments] db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT cu.id FROM content_units cu
                JOIN sources s ON cu.source_id = s.id
                WHERE \(scopeClause)
                """, arguments: arguments)
            var ids = Set<Int>()
            while let row = try rows.next() {
                if let id = row.lenientInt("id") { ids.insert(id) }
            }
            return ids
        }
    }

    /// Fetch units the semantic ranking found that the lexical pass didn't.
    ///
    /// LEFT JOIN on `sources`, unlike the FTS queries, so a unit whose source
    /// row is missing still comes back. Unordered, as in Dart: the rows go
    /// into a map keyed by id, and the fused ranking supplies the order.
    private nonisolated func unitsByIds(_ ids: [Int]) async throws -> [ContentUnitRow] {
        if ids.isEmpty { return [] }
        return try await database.read { db in
            try Self.fetchRows(db, sql: """
                SELECT \(ContentUnitRow.columns)
                FROM content_units cu
                LEFT JOIN sources s ON cu.source_id = s.id
                LEFT JOIN traditions t ON s.tradition_id = t.id
                LEFT JOIN source_types st ON s.source_type_id = st.id
                WHERE cu.id IN (\(Self.marks(ids.count)))
                """, arguments: StatementArguments(ids))
        }
    }

    /// Guarantee that every tradition the question named is actually present.
    ///
    /// Only acts when the question named more than one: a question about a
    /// single tradition should be answered from it, and one that named none
    /// has no comparison to balance.
    private nonisolated func ensureNamedTraditions(
        _ scopedMatch: String,
        scope: RecognisedEntities,
        selected: [ContentUnitRow],
        limit: Int
    ) async throws -> (rows: [ContentUnitRow], calls: [LexicalCall]) {
        if scope.traditionIds.count < 2 { return (selected, []) }

        let names = try await traditionNames(scope.traditionIds)
        let present = Set(selected.map { $0.tradition.map(ExactString.init) })
        let missing = names.filter { !present.contains(ExactString($0.name)) }
        if missing.isEmpty { return (selected, []) }

        var result = selected
        var calls: [LexicalCall] = []
        for entry in missing {
            guard let call = try await searchScoped(
                scopedMatch, scope: RecognisedEntities(traditionIds: [entry.id]), limit: 2)
            else { continue }
            calls.append(call)
            guard let first = call.rows.first else { continue }

            // Displace the lowest-ranked passage from whichever tradition is
            // most over-represented, so the comparison gains a voice without
            // the answer growing or a thinly represented tradition losing its
            // only one.
            //
            // Counted in first-seen order, and the earliest of equal counts
            // wins, as Dart's `reduce((a, b) => a.value >= b.value ? a : b)`
            // over an insertion-ordered map picks it.
            var order: [ExactString?] = []
            var counts: [ExactString?: Int] = [:]
            for row in result {
                let tradition = row.tradition.map(ExactString.init)
                if counts[tradition] == nil { order.append(tradition) }
                counts[tradition, default: 0] += 1
            }
            var crowded = order[0]
            for tradition in order.dropFirst() where counts[tradition]! > counts[crowded]! {
                crowded = tradition
            }

            let victim = result.lastIndex { $0.tradition.map(ExactString.init) == crowded }
            if result.count >= limit, let victim {
                result[victim] = first
            } else if result.count < limit {
                result.append(first)
            }
        }
        return (result, calls)
    }

    /// Names of the given traditions, in the order SQLite returns them.
    ///
    /// The Dart query has no ORDER BY and its result is a map iterated in row
    /// order, which decides which missing tradition `_ensureNamedTraditions`
    /// tries first. Kept verbatim: an `id IN (...)` lookup on the integer
    /// primary key walks the sorted IN list on both SQLite builds, so rows
    /// come back by ascending id either way.
    private nonisolated func traditionNames(_ ids: [Int]) async throws -> [(id: Int, name: String)] {
        if ids.isEmpty { return [] }
        let rows = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT id, name FROM traditions WHERE id IN (\(Self.marks(ids.count)))",
                             arguments: StatementArguments(ids))
                .compactMap { row -> NamedTradition? in
                    guard let id = row.lenientInt("id"), let name = row.lenientString("name") else { return nil }
                    return NamedTradition(id: id, name: name)
                }
        }
        return rows.map { ($0.id, $0.name) }
    }

    private struct NamedTradition: Sendable {
        let id: Int
        let name: String
    }

    /// `rows`, each with its content replaced by `bestChunkText`, the chunk
    /// table read in one transaction.
    private nonisolated func withBestChunks(_ rows: [ContentUnitRow], query: String) async throws -> [ContentUnitRow] {
        if rows.isEmpty { return [] }
        return try await database.read { db in
            try rows.map { row in
                let chunks = try Row.fetchAll(db, sql: """
                    SELECT char_start, char_end FROM content_chunks WHERE content_unit_id = ? ORDER BY sequence
                    """, arguments: [row.id])
                    .map { (start: $0.lenientInt("char_start") ?? 0, end: $0.lenientInt("char_end") ?? 0) }
                return row.withContent(Self.bestChunkText(content: row.content, chunks: chunks, query: query))
            }
        }
    }

    /// The text of the chunk of `content` that best matches `query`.
    ///
    /// Scoring is term overlap, which is crude but adequate: the unit has
    /// already been selected, so this only has to choose between a handful
    /// of slices of one document. Semantic scoring happens earlier, at the
    /// point units are selected.
    ///
    /// Dart string semantics throughout, since the golden `finalContent` was
    /// measured on them: chunk offsets index UTF-16 code units, the text is
    /// lowercased code point by code point, and a term is found by code-unit
    /// search (Swift's `contains` compares Characters, so "nice" would not be
    /// found in a decomposed "nicé", where Dart finds it). The first chunk
    /// with the highest score wins.
    static func bestChunkText(content: String, chunks: [(start: Int, end: Int)], query: String) -> String {
        if chunks.count <= 1 { return content }

        // `query.toLowerCase().split(RegExp(r'[^a-z0-9]+'))
        //      .where((t) => t.length > 2).toSet()`
        var terms = Set<[UInt16]>()
        var current: [UInt16] = []
        for unit in DartText.lowercased(SearchSpelling.normalize(query)).utf16 {
            if (unit >= 0x61 && unit <= 0x7A) || (unit >= 0x30 && unit <= 0x39) {
                current.append(unit)
            } else {
                if current.count > 2 { terms.insert(current) }
                current.removeAll(keepingCapacity: true)
            }
        }
        if current.count > 2 { terms.insert(current) }
        if terms.isEmpty { return content }

        let units = Array(content.utf16)
        var best: String?
        var bestScore = -1

        for chunk in chunks {
            let end = min(max(chunk.end, 0), units.count)
            // Dart's `substring` throws on a negative start; skip such a
            // chunk instead of failing the whole retrieval.
            guard chunk.start >= 0, chunk.start < end else { continue }

            // A slice that splits a surrogate pair decodes the lone half as
            // U+FFFD, one code unit as the half was, so lengths still agree
            // with Dart's.
            let text = String(decoding: units[chunk.start..<end], as: UTF16.self)
            let lower = Array(DartText.lowercased(SearchSpelling.normalize(text)).utf16)

            var score = 0
            for term in terms where Self.containsCodeUnits(lower, term) {
                score += 1
            }
            if score > bestScore {
                bestScore = score
                best = text
            }
        }
        return best ?? content
    }

    private static func containsCodeUnits(_ haystack: [UInt16], _ needle: [UInt16]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return needle.isEmpty }
        let first = needle[0]
        for start in 0...(haystack.count - needle.count) where haystack[start] == first {
            var matched = true
            for offset in 1..<needle.count where haystack[start + offset] != needle[offset] {
                matched = false
                break
            }
            if matched { return true }
        }
        return false
    }

    // MARK: - Helpers

    /// A chosen scope as recognised entities: its works, or just the ones
    /// the question named among them when it named any. Traditions the
    /// question named are dropped, since the reader has already said whose
    /// voice they want; keeping them would widen the scope (sources OR
    /// traditions) past what was chosen.
    static func narrow(_ recognised: RecognisedEntities, to within: LibraryScope) -> RecognisedEntities {
        let allowed = Set(within.sourceIds)
        let named = recognised.sourceIds.filter(allowed.contains)
        return RecognisedEntities(sourceIds: named.isEmpty ? within.sourceIds : named,
                                  traditionIds: [], labels: [within.name])
    }

    /// ` AND cu.source_id IN (…)` and its arguments, or nothing for no scope.
    private static func sourceFilter(_ sourceIds: [Int]?) -> (sql: String, arguments: StatementArguments) {
        guard let sourceIds else { return ("", []) }
        // An empty scope admits nothing, rather than everything.
        if sourceIds.isEmpty { return ("\n  AND 0", []) }
        return ("\n  AND cu.source_id IN (\(marks(sourceIds.count)))", StatementArguments(sourceIds))
    }

    private static func marks(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }

    private static func fetchRows(_ db: Database, sql: String, arguments: StatementArguments) throws -> [ContentUnitRow] {
        let cursor = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        var rows: [ContentUnitRow] = []
        while let row = try cursor.next() {
            rows.append(ContentUnitRow(row: row))
        }
        return rows
    }
}
