// Ported from lib/src/services/packs/pack_service.dart.
//
// shared/golden/packs/README.md is the contract this is held to: the fixtures
// there are replayed by PackGoldenTests.swift and by the Flutter app's
// test/pack_golden_test.dart, and both must end with the same database.

import CryptoKit
import Foundation
import GRDB

/// Downloads content and merges it into the corpus.
///
/// Two layers, because the reader and the file system want different things.
/// The reader wants overlapping ways to find text — by author, by era, by
/// tradition — and the same work belongs to several of them. The file system
/// wants each body of text published and stored exactly once.
///
/// So **fragments** are the unit that is downloaded, stored and reference
/// counted, and **collections** are lists of fragment ids. Installing a
/// collection fetches the fragments not already present; removing one drops
/// only the fragments no other installed collection still needs. Nothing is
/// ever downloaded or deleted twice, and adding a new way to browse costs no
/// bytes at all.
///
/// Several installs may run at once, as the reader can start a second
/// download while the first is going (Flutter's `PackService` allows the
/// same). A fragment two of them need is fetched once, by whichever asked
/// first (`InFlightFragments`), and merges take turns because GRDB runs one
/// write at a time. An uninstall must not overlap an install: it decides what
/// no other collection needs from the collections recorded as installed, and
/// one still downloading is not recorded yet. `PackLibrary` holds removals
/// until every download has finished.
public final class PackService: Sendable {
    /// The corpus being merged into. Any GRDB writer: the app passes the
    /// corpus's `DatabasePool`; tests may pass a queue.
    public let database: any DatabaseWriter

    /// Scratch space for archives and expanded fragments while they install.
    /// Emptied after every fragment, whether it installed or not.
    public let workspace: URL

    /// Where the published manifest lives. Fragment URLs are derived from it.
    /// Overridable so tests can serve real fragments from fixture files.
    public let manifestURL: URL

    private let fetcher: any PackFetcher

    /// Fragments being fetched right now, so that two collections sharing one
    /// fetch it once instead of downloading it twice into the same workspace
    /// file names and then failing to merge rows that are already there.
    private let inFlight = InFlightFragments()

    /// Invoked after content is added or removed.
    ///
    /// Semantic search holds the vectors in memory as a snapshot taken at
    /// startup, so without this newly installed text is found by lexical search
    /// and ignored by semantic search — an install that looks successful with
    /// quietly worse answers.
    private let onContentChanged: (@Sendable () async -> Void)?

    /// The workspace folder's name inside the app-support directory, as the
    /// Flutter app names it.
    public static let workspaceDirectoryName = "packs"

    /// `<supportDirectory>/packs`, where the Flutter app keeps its workspace.
    public static func workspace(in supportDirectory: URL) -> URL {
        supportDirectory.appending(path: workspaceDirectoryName, directoryHint: .isDirectory)
    }

    public init(
        database: any DatabaseWriter,
        workspace: URL,
        fetcher: any PackFetcher = URLSessionPackFetcher(),
        manifestURL: URL = PackEndpoints.defaultManifestURL,
        onContentChanged: (@Sendable () async -> Void)? = nil
    ) {
        self.database = database
        self.workspace = workspace
        self.fetcher = fetcher
        self.manifestURL = manifestURL
        self.onContentChanged = onContentChanged
    }

    /// A service merging into `corpus`, with its workspace beside the corpus
    /// file as in the Flutter app.
    public convenience init(
        corpus: Corpus,
        fetcher: any PackFetcher = URLSessionPackFetcher(),
        manifestURL: URL = PackEndpoints.defaultManifestURL,
        onContentChanged: (@Sendable () async -> Void)? = nil
    ) {
        self.init(
            database: corpus.database,
            workspace: Self.workspace(in: corpus.directory),
            fetcher: fetcher,
            manifestURL: manifestURL,
            onContentChanged: onContentChanged
        )
    }

    // MARK: - Bookkeeping

    /// Bookkeeping, kept in the corpus database so it cannot drift from the
    /// content it describes.
    ///
    /// `collection_fragments` records what each installed collection required,
    /// at the time it was installed. It duplicates the manifest deliberately:
    /// removing a collection has to work out which fragments are still needed
    /// by the others, and that must not depend on being online — nor on the
    /// published manifest still saying what it said last month.
    ///
    /// `installed_collections.corpus_version` holds the **id space** the
    /// collection was installed under, not the corpus version: the column was
    /// named before the two were decoupled, and renaming it would break the
    /// files already on readers' devices.
    public static func createTables(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS installed_collections (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              corpus_version INTEGER NOT NULL,
              installed_at TEXT NOT NULL
            )
            """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS collection_fragments (
              collection_id TEXT NOT NULL,
              fragment_id TEXT NOT NULL,
              PRIMARY KEY (collection_id, fragment_id)
            )
            """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS installed_fragments (
              id TEXT PRIMARY KEY,
              bytes INTEGER NOT NULL,
              units INTEGER NOT NULL,
              installed_at TEXT NOT NULL,
              sha256 TEXT
            )
            """)
        // The checksum is what makes a *republished* fragment distinguishable
        // from the one already installed. Added after the table shipped, so an
        // existing library needs the column bolted on; it is nullable because
        // the fragments already on disk were installed before anything recorded
        // which build they came from, and guessing would be worse than admitting
        // it. A null reads as "unknown, so replace when the catalogue offers
        // one" in `install`.
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('installed_fragments')")
        if !columns.contains("sha256") {
            try db.execute(sql: "ALTER TABLE installed_fragments ADD COLUMN sha256 TEXT")
        }
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS fragment_sources (
              fragment_id TEXT NOT NULL,
              source_id INTEGER NOT NULL,
              PRIMARY KEY (fragment_id, source_id)
            )
            """)
    }

    public func installedCollections() async throws -> Set<String> {
        try await database.read { db in
            Set(try String.fetchAll(db, sql: "SELECT id FROM installed_collections"))
        }
    }

    /// Installed collection id -> the name it was installed under.
    ///
    /// From the local record, so the library can still list, and offer to
    /// remove, what is installed when the manifest can't be fetched.
    /// Flutter's `PackProvider.refresh` means to allow that ("someone offline
    /// should still see, and be able to remove, the content they already
    /// have"), but its screen lists only manifest entries, so offline it shows
    /// nothing; the native library lists these instead.
    public func installedCollectionNames() async throws -> [String: String] {
        try await database.read { db in
            var names: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, name FROM installed_collections") {
                names[row["id"] as String] = row["name"] as String
            }
            return names
        }
    }

    public func installedFragments() async throws -> Set<String> {
        try await database.read { db in
            Set(try String.fetchAll(db, sql: "SELECT id FROM installed_fragments"))
        }
    }

    /// Installed fragment id -> the checksum of the file it came from.
    ///
    /// Nil for anything installed before checksums were recorded. Callers treat
    /// that as "not known to be current" rather than as "current", because the
    /// whole point of asking is to find fragments that need replacing.
    public func installedFragmentChecksums() async throws -> [String: String?] {
        try await database.read { db in
            var result: [String: String?] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, sha256 FROM installed_fragments") {
                result[row["id"] as String] = .some(row["sha256"] as String?)
            }
            return result
        }
    }

    // MARK: - Catalogue

    public func fetchManifest() async throws -> PackManifest {
        let response: (status: Int, body: Data)
        do {
            response = try await fetcher.get(manifestURL)
        } catch PackFetcherError.timedOut {
            throw PackError.catalogueTimedOut
        }
        guard response.status == 200 else {
            throw PackError.catalogueUnavailable(status: response.status)
        }
        return try PackManifest.parse(response.body)
    }

    // MARK: - Install

    /// Install every fragment `collection` needs that is not already present.
    ///
    /// - Parameters:
    ///   - idSpace: The app's id space. A parameter, as in Dart, only so the
    ///     golden tests can bypass the gate and pin what it protects against.
    ///   - onProgress: `(received, total)` in bytes across the whole operation
    ///     rather than per fragment, since the reader chose a collection and
    ///     does not know fragments exist. Called from whatever task is
    ///     downloading; hop to the main actor before touching UI state.
    public func install(
        _ collection: PackCollection,
        from manifest: PackManifest,
        idSpace: Int = CorpusConstants.idSpace,
        onProgress: (@Sendable (_ received: Int, _ total: Int) -> Void)? = nil
    ) async throws {
        guard manifest.idSpace == idSpace else {
            throw PackError.differentIdSpace
        }

        // Vectors built by one embedding model and compared against queries
        // encoded by another are noise, and nothing downstream would notice:
        // every checksum, count and row stays correct while semantic retrieval
        // quietly stops working.
        guard manifest.embeddingsCompatible(with: CorpusConstants.embeddingModel) else {
            throw PackError.incompatibleEmbeddingModel
        }

        // A fragment already present is skipped — unless the catalogue is
        // offering a different file than the one installed, in which case it is
        // replaced.
        //
        // Skipping on presence alone was the reason a corrected corpus could not
        // reach anyone who already had it: the City of God was republished with
        // its actual text instead of its contents page, and every reader holding
        // `f-augustine` would have been told they were up to date and kept the
        // summary. Presence is not currency.
        //
        // An id the manifest does not describe is said before anything is
        // downloaded, not passed over: the collection would be recorded as
        // installed with part of it never fetched, and nothing would offer to
        // repair it.
        let installed = try await installedFragmentChecksums()
        var wanted: [PackFragment] = []
        for id in collection.fragments {
            guard let fragment = manifest.fragment(id) else {
                throw PackError.incompleteCollection(name: collection.name)
            }
            // Nil (installed before checksums were recorded) differs too.
            if let checksum = installed[id], checksum == fragment.sha256 { continue }
            wanted.append(fragment)
        }

        guard wanted.allSatisfy({ Self.isPlainName($0.id) && Self.isPlainName($0.file) }) else {
            throw PackError.unusableName
        }

        let total = wanted.reduce(0) { $0 + $1.bytes }
        var done = 0
        var merged = false

        for fragment in wanted {
            // Torn down inside the same call rather than beforehand, so a
            // download that fails leaves the old copy in place. Replacing
            // content the reader already has should never be able to end with
            // them holding neither.
            let base = done
            do {
                try await ensureFragment(fragment) { received in
                    onProgress?(base + received, total)
                }
            } catch {
                // The ones before it are merged and stay, so that trying again
                // only fetches the rest. Search has to be told about them all
                // the same, and so does any installed collection that lists
                // them. If that fails, the next refresh or removal does it.
                if merged {
                    try? await reconcileFragments(with: manifest)
                    await onContentChanged?()
                }
                throw error
            }
            merged = true
            done += fragment.bytes
            // A fragment fetched for another collection reports no bytes here.
            onProgress?(done, total)
        }

        // Recorded even when every fragment was already present: the collection
        // is what the reader chose, and it has to be removable later.
        //
        // Reached only when every fragment succeeded. A collection whose second
        // fragment fails keeps the first merged and recorded in
        // installed_fragments, but gets no row here; installing it again later
        // fetches only what is missing.
        //
        // All of it or none: a collection recorded with only some of its
        // fragments would let removing another one take the rest.
        let installedAt = Self.timestamp()
        try await database.write { db in
            try db.execute(
                sql: """
                    INSERT OR REPLACE INTO installed_collections (id, name, corpus_version, installed_at)
                    VALUES (?, ?, ?, ?)
                    """,
                // The id space, in the column named corpus_version.
                arguments: [collection.id, collection.name, idSpace, installedAt]
            )
            // Every installed collection's record, not only this one's: another
            // may list text that has just arrived.
            try Self.reconcile(db, listed: manifest.collections)
        }

        // After the merge, because every fragment carries the whole tradition
        // list: one built before a withdrawal brings the withdrawn names back.
        let purged = try await database.write { db in
            try Self.purgeTraditions(db, slugs: manifest.withdrawnTraditions)
        }

        if !wanted.isEmpty || purged { await onContentChanged?() }
    }

    /// Brings the record of which installed collection holds which fragment
    /// into line with what `manifest` lists now.
    /// `PackService.reconcileFragments` in Dart.
    ///
    /// The catalogue can move a fragment into or out of a collection with
    /// nothing to download, so no update is offered and `install` never runs.
    /// Without this, removing one collection would take text that another
    /// shows as its own, or leave text behind that no collection lists any
    /// more.
    public func reconcileFragments(with manifest: PackManifest) async throws {
        try await database.write { db in try Self.reconcile(db, listed: manifest.collections) }
    }

    /// Adds what each of `listed` holds and takes away what it no longer
    /// lists, where an installed collection still does. A fragment that none
    /// lists any more stays on record with every one that had it, and on the
    /// device until the last of them is removed: it is text the reader has,
    /// and may have marked. A collection the catalogue doesn't know keeps its
    /// record.
    private static func reconcile(_ db: Database, listed: [PackCollection]) throws {
        let installed = Set(try String.fetchAll(db, sql: "SELECT id FROM installed_collections"))
        let present = Set(try String.fetchAll(db, sql: "SELECT id FROM installed_fragments"))
        let recorded = try Row.fetchAll(db, sql: "SELECT collection_id, fragment_id FROM collection_fragments")
            .map { (collection: $0["collection_id"] as String, fragment: $0["fragment_id"] as String) }
        let held = listed.filter { installed.contains($0.id) }
        let known = Set(held.map(\.id))
        let kept = Set(held.flatMap(\.fragments)).union(
            recorded.filter { installed.contains($0.collection) && !known.contains($0.collection) }.map(\.fragment))
        for collection in held {
            for id in collection.fragments where present.contains(id) {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO collection_fragments (collection_id, fragment_id) VALUES (?, ?)",
                    arguments: [collection.id, id]
                )
            }
            for link in recorded where link.collection == collection.id && !collection.fragments.contains(link.fragment) {
                guard !present.contains(link.fragment) || kept.contains(link.fragment) else { continue }
                try db.execute(
                    sql: "DELETE FROM collection_fragments WHERE collection_id = ? AND fragment_id = ?",
                    arguments: [collection.id, link.fragment]
                )
            }
        }
    }

    /// Whether `name` is letters, digits, dots, hyphens and underscores only,
    /// starting with a letter or digit. A fragment's id and file become the
    /// names of files in the workspace, and nothing with a path in it is
    /// accepted for one. `_checkNames` in Dart.
    static func isPlainName(_ name: String) -> Bool {
        guard let first = name.utf8.first, isAlphanumeric(first) else { return false }
        return name.utf8.allSatisfy { isAlphanumeric($0) || [".", "_", "-"].contains(UnicodeScalar($0)) }
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"): true
        default: false
        }
    }

    /// Deletes the traditions named by `slugs` once no source is filed under
    /// them, with the author rows filed under them and those authors' works,
    /// as `tools/withdraw_sources.py` does to the corpus. A tradition that
    /// still holds text is kept until that text is gone. Returns whether any
    /// row was deleted. `PackService._purgeTraditions` in Dart.
    static func purgeTraditions(_ db: Database, slugs: Set<String>) throws -> Bool {
        guard !slugs.isEmpty else { return false }
        let ids = try Int64.fetchAll(
            db,
            sql: """
                SELECT id FROM traditions
                WHERE slug IN (\(marks(slugs.count)))
                  AND id NOT IN (
                    SELECT tradition_id FROM sources WHERE tradition_id IS NOT NULL)
                """,
            arguments: StatementArguments(slugs.sorted())
        )
        guard !ids.isEmpty else { return false }
        let scope = marks(ids.count)
        let args = StatementArguments(ids)
        try db.execute(sql: """
            DELETE FROM works WHERE author_id IN (
              SELECT id FROM authors WHERE tradition_id IN (\(scope)))
            """, arguments: args)
        try db.execute(sql: "DELETE FROM authors WHERE tradition_id IN (\(scope))", arguments: args)
        try db.execute(sql: "UPDATE traditions SET parent_id = NULL WHERE parent_id IN (\(scope))", arguments: args)
        try db.execute(sql: "DELETE FROM traditions WHERE id IN (\(scope))", arguments: args)
        return true
    }

    private static func marks(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    /// Brings `fragment` to the build the catalogue offers, unless it already
    /// is one, or is on its way there for another collection.
    ///
    /// Whether it is present is read again here, not taken from when the
    /// collection's install began: another collection may have merged it
    /// since. The read runs inside the shared task, so an install arriving
    /// meanwhile finds that task and waits on it.
    private func ensureFragment(
        _ fragment: PackFragment,
        onProgress: @escaping @Sendable (Int) -> Void
    ) async throws {
        try await inFlight.run(fragment.id, checksum: fragment.sha256) { [self] in
            let installed = try await installedFragmentChecksums()
            if let checksum = installed[fragment.id], checksum == fragment.sha256 { return }
            try await installFragment(fragment, replacing: installed[fragment.id] != nil, onProgress: onProgress)
        }
    }

    private func installFragment(
        _ fragment: PackFragment,
        replacing: Bool,
        onProgress: @Sendable (Int) -> Void
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)

        // Last path component only: the names come from a downloaded manifest,
        // and "../" in one must not place a file outside the workspace. For any
        // name the publisher actually writes this is the name itself.
        let archive = workspace.appending(path: Self.fileName(fragment.file))
        let expanded = workspace.appending(path: Self.fileName(fragment.id) + ".db")

        // Whether or not it worked: a failed install that leaves 100 MB of
        // temporary files behind is its own bug.
        defer {
            try? fm.removeItem(at: archive)
            try? fm.removeItem(at: expanded)
        }

        try await download(fragment, to: archive, onProgress: onProgress)
        try verify(fragment, archive: archive)
        try Gzip.decompress(archive, to: expanded)
        // Only once the replacement is downloaded, checksummed and unpacked.
        // Any failure above this line leaves the reader with the copy they had,
        // and the teardown commits only together with the merge, so a failure
        // in it does too.
        try await merge(fragment, expanded: expanded, replacing: replacing)
    }

    /// The fragment's URL: the manifest URL with its first `manifest.json`
    /// replaced by the file name, exactly as Dart's `replaceFirst` builds it.
    func downloadURL(for fragment: PackFragment) -> URL {
        let base = manifestURL.absoluteString
        guard let range = base.range(of: "manifest.json") else { return manifestURL }
        return URL(string: base.replacingCharacters(in: range, with: fragment.file)) ?? manifestURL
    }

    private func download(
        _ fragment: PackFragment,
        to destination: URL,
        onProgress: @Sendable (Int) -> Void
    ) async throws {
        let status: Int
        do {
            status = try await fetcher.download(downloadURL(for: fragment), to: destination, progress: onProgress)
        } catch PackFetcherError.timedOut {
            throw PackError.downloadTimedOut(fragment: fragment.id)
        }
        guard status == 200 else { throw PackError.downloadFailed(status: status) }
    }

    /// Reject anything whose bytes do not match the manifest.
    ///
    /// A fragment is a database about to be merged into the reader's library,
    /// so a truncated download is not merely useless — it is a partially valid
    /// SQLite file that could merge and leave the library subtly wrong.
    ///
    /// The hash is over the compressed bytes, as published. The manifest's
    /// `bytes` is not checked; the hash already covers it.
    private func verify(_ fragment: PackFragment, archive: URL) throws {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == fragment.sha256 else { throw PackError.checksumMismatch }
    }

    /// The tables a fragment carries, in merge order (`build_packs.REFERENCE_TABLES`).
    ///
    /// Reference rows legitimately overlap — every fragment carries the full
    /// tradition and tag vocabulary, so no source can arrive pointing at a
    /// tradition the app has never seen. Branches come first because
    /// traditions point at them.
    static let referenceTables = ["branches", "traditions", "source_types", "tags", "authors", "works"]

    /// `build_packs.CONTENT_TABLES`, in merge order.
    static let contentTables = ["sources", "content_units", "content_tags", "content_chunks", "chunk_embeddings"]

    private func merge(_ fragment: PackFragment, expanded: URL, replacing: Bool) async throws {
        let installedAt = Self.timestamp()
        try await database.writeWithoutTransaction { db in
            // ATTACH cannot run inside a transaction, so it brackets one.
            try db.execute(sql: "ATTACH DATABASE ? AS pack", arguments: [expanded.path])
            do {
                try db.inTransaction {
                    try Self.mergeAttached(db, fragment: fragment, replacing: replacing, installedAt: installedAt)
                    return .commit
                }
            } catch {
                // Dart detaches in a `finally`, so a DETACH failure there would
                // replace the merge's error. Here the merge's error wins.
                try? db.execute(sql: "DETACH DATABASE pack")
                throw error
            }
            try db.execute(sql: "DETACH DATABASE pack")
        }
    }

    /// The body of the merge transaction, with the fragment attached as `pack`.
    ///
    /// Every copy is a positional `INSERT … SELECT *`, so the pack's tables must
    /// have the app's columns in the app's declaration order. A different count
    /// fails here and rolls back (the golden `reshaped` case); the same count in
    /// a different order is not detected by anything, in either app. Matching
    /// by name would be more correct and also different, so it is not done.
    private static func mergeAttached(_ db: Database, fragment: PackFragment, replacing: Bool, installedAt: String) throws {
        // In the same transaction as the merge, not one of its own. It used to
        // commit first, so a replacement that verified but then failed to merge
        // left the reader holding neither copy.
        //
        // The same teardown `uninstall` performs, minus the collection
        // bookkeeping: the reader is not removing anything, so their
        // collections stay exactly as they were and only the text underneath
        // is exchanged.
        if replacing { try removeFragments(db, [fragment.id]) }

        // OR IGNORE keeps the app's row: a revised description in a newer build
        // of a tradition never arrives, and a new row whose unique name or slug
        // collides with an existing one is dropped silently.
        for table in referenceTables {
            try db.execute(sql: "INSERT OR IGNORE INTO \(table) SELECT * FROM pack.\(table)")
        }

        // Content rows deliberately do *not* use OR IGNORE. Fragments are a
        // partition, so their ids are disjoint and a collision means the
        // fragment and the app disagree about the corpus — which should fail
        // loudly rather than silently drop half of it and report success.
        for table in contentTables {
            try db.execute(sql: "INSERT INTO \(table) SELECT * FROM pack.\(table)")
        }

        // Appended to the existing index rather than rebuilding it. The column
        // list must match the FTS declaration order (content, title).
        try db.execute(sql: """
            INSERT INTO content_fts(rowid, content, title)
            SELECT id, content, title FROM pack.content_units
            """)
        try SpellingIndex.add(db, where: "source_id IN (SELECT id FROM pack.sources)")

        try db.execute(
            sql: """
                INSERT INTO fragment_sources(fragment_id, source_id)
                SELECT ?, id FROM pack.sources
                """,
            arguments: [fragment.id]
        )

        // Every value from the manifest, not from the file. The checksum is
        // what a later catalogue is compared against to decide whether this
        // fragment has been republished since.
        try db.execute(
            sql: """
                INSERT INTO installed_fragments (id, bytes, units, installed_at, sha256)
                VALUES (?, ?, ?, ?, ?)
                """,
            arguments: [fragment.id, fragment.bytes, fragment.units, installedAt, fragment.sha256]
        )
    }

    // MARK: - Uninstall

    /// Remove a collection, keeping any fragment another collection still needs.
    ///
    /// This is the whole reason fragments exist as a separate layer. Someone
    /// with both "Church Fathers" and "Augustine of Hippo" who removes the
    /// former must keep Augustine; someone who removes the latter must keep
    /// everything, since Church Fathers needs it too.
    ///
    /// Reference rows the packs added (traditions, tags, branches) are never
    /// removed.
    ///
    /// With the catalogue to hand (`manifest`) the record of who needs what is
    /// first brought up to date, since it is what decides what goes.
    public func uninstall(_ collectionID: String, manifest: PackManifest? = nil) async throws {
        let changed = try await database.write { db -> Bool in
            if let manifest { try Self.reconcile(db, listed: manifest.collections) }
            let ownFragments = Set(try String.fetchAll(
                db,
                sql: "SELECT fragment_id FROM collection_fragments WHERE collection_id = ?",
                arguments: [collectionID]
            ))

            // What the *other* installed collections still require. Read from
            // the local record rather than the manifest, so this works offline
            // and cannot be changed underneath the reader by a new publication.
            let stillNeeded = Set(try String.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT cf.fragment_id FROM collection_fragments cf
                    JOIN installed_collections ic ON ic.id = cf.collection_id
                    WHERE cf.collection_id != ?
                    """,
                arguments: [collectionID]
            ))

            // Fragments no installed collection needs, this one's and any that
            // a download left behind when it failed partway and was never
            // tried again: nothing else would ever remove those.
            let present = Set(try String.fetchAll(db, sql: "SELECT id FROM installed_fragments"))
            let doomed = ownFragments.union(present).subtracting(stillNeeded)

            try Self.removeFragments(db, doomed.intersection(present))

            try db.execute(sql: "DELETE FROM collection_fragments WHERE collection_id = ?", arguments: [collectionID])
            try db.execute(sql: "DELETE FROM installed_collections WHERE id = ?", arguments: [collectionID])
            return !doomed.isEmpty
        }

        if changed { await onContentChanged?() }
    }

    /// Removes whatever the catalogue has `withdrawn`: the content of every
    /// such fragment the reader holds, whichever collection brought it, and
    /// every installed collection left with nothing in it.
    /// `PackService.removeWithdrawn` in Dart.
    ///
    /// A collection that still holds other fragments stays installed, with
    /// the withdrawn ones struck from its record so that removing it later
    /// reckons with what it actually holds. Highlights and notes on the
    /// removed works stay in the reader's lists, as they do after
    /// `uninstall`.
    ///
    /// The `traditions` they were filed under go too, once nothing is filed
    /// under them (`purgeTraditions`).
    ///
    /// With the catalogue to hand (`manifest`) each collection is first
    /// recorded as holding what it lists now. One whose text has been
    /// withdrawn can have been given other text the reader already has, and
    /// isn't empty then.
    ///
    /// Returns whether anything was removed. Safe to call on every refresh:
    /// once nothing withdrawn is left on the device it changes nothing.
    @discardableResult
    public func removeWithdrawn(_ withdrawn: Set<String>, traditions: Set<String> = [],
                                manifest: PackManifest? = nil) async throws -> Bool {
        guard !withdrawn.isEmpty || !traditions.isEmpty else { return false }
        let (removed, changed) = try await database.write { db -> (Bool, Bool) in
            if let manifest { try Self.reconcile(db, listed: manifest.collections) }
            let present = Set(try String.fetchAll(db, sql: "SELECT id FROM installed_fragments"))
            let doomed = present.intersection(withdrawn)

            var byCollection: [String: Set<String>] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT collection_id, fragment_id FROM collection_fragments") {
                byCollection[row["collection_id"] as String, default: []].insert(row["fragment_id"] as String)
            }
            let installed = Set(try String.fetchAll(db, sql: "SELECT id FROM installed_collections"))
            let emptied = installed.filter { id in
                let fragments = byCollection[id] ?? []
                return !fragments.isEmpty && fragments.subtracting(withdrawn).isEmpty
            }
            let recorded = byCollection.values.contains { !$0.isDisjoint(with: withdrawn) }

            try Self.removeFragments(db, doomed)
            for fragment in withdrawn {
                try db.execute(sql: "DELETE FROM collection_fragments WHERE fragment_id = ?", arguments: [fragment])
            }
            for collection in emptied {
                try db.execute(sql: "DELETE FROM collection_fragments WHERE collection_id = ?", arguments: [collection])
                try db.execute(sql: "DELETE FROM installed_collections WHERE id = ?", arguments: [collection])
            }
            let purged = try Self.purgeTraditions(db, slugs: traditions)
            return (!doomed.isEmpty || !emptied.isEmpty || recorded || purged, !doomed.isEmpty || purged)
        }
        if changed { await onContentChanged?() }
        return removed
    }

    /// Delete `fragments`' content and take it out of the search index.
    /// `PackService._removeFragments` in Dart.
    ///
    /// The index is external-content with no sync triggers, so deleting the
    /// rows alone would leave it pointing at text that is gone, and searches
    /// would return matches that cannot be opened. It is put right here,
    /// inside the caller's transaction, so no commit ever holds an index that
    /// disagrees with the text.
    private static func removeFragments(_ db: Database, _ fragments: Set<String>) throws {
        guard !fragments.isEmpty else { return }
        // First, while the text to take out of the index is still there to
        // read.
        let unindexed = try unindex(db, fragments)
        for fragment in fragments.sorted() {
            try deleteFragment(db, fragmentID: fragment)
        }
        if !unindexed {
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
        }
    }

    /// Take `fragments`' text out of the search index, before it is deleted.
    /// Returns false, having changed nothing, when the caller has to rebuild
    /// the index instead.
    /// `PackService.unindex` in Dart.
    ///
    /// A rebuild reads and indexes everything the reader keeps, which for the
    /// whole library is many seconds of work, repeated for each fragment an
    /// update replaces. FTS5's 'delete' command costs only what is leaving,
    /// but it has to be given exactly the text that was indexed: anything else
    /// corrupts the index silently. That text is still in content_units. A
    /// merge writes both in one transaction from the same rows, and nothing in
    /// the app edits a unit afterwards.
    ///
    /// That is checked rather than trusted, as far as it can be cheaply. The
    /// index keeps how many words it holds of each unit, so the outgoing text
    /// is counted again the same way, and one difference means a rebuild. It
    /// would not notice a word swapped for another. FTS5's own integrity check
    /// would, but it reads the whole library too.
    static func unindex(_ db: Database, _ fragments: Set<String>) throws -> Bool {
        let args = StatementArguments(fragments.sorted())
        let outgoing = """
            FROM content_units WHERE source_id IN (
              SELECT source_id FROM fragment_sources
              WHERE fragment_id IN (\(marks(fragments.count))))
            """

        // Counting and deleting text takes about twice as long as indexing it,
        // so past a third of the library a rebuild of the rest is the quicker
        // way.
        let leaving = try Int.fetchOne(db, sql: "SELECT count(*) \(outgoing)", arguments: args) ?? 0
        let indexed = try Int.fetchOne(db, sql: "SELECT count(*) FROM content_fts_docsize") ?? 0
        guard leaving * 3 <= indexed else { return false }

        // Only the counts are wanted, so it keeps no text and no positions.
        try db.execute(sql: """
            CREATE VIRTUAL TABLE temp.outgoing_fts USING fts5(content, title, content='', detail=none)
            """)
        try db.execute(
            sql: "INSERT INTO temp.outgoing_fts(rowid, content, title) SELECT id, content, title \(outgoing)",
            arguments: args
        )
        let different = try Int.fetchOne(db, sql: """
            SELECT count(*) FROM temp.outgoing_fts_docsize o
            LEFT JOIN main.content_fts_docsize i ON i.id = o.id
            WHERE i.sz IS NOT o.sz
            """)
        try db.execute(sql: "DROP TABLE temp.outgoing_fts")
        guard different == 0 else { return false }

        try db.execute(
            sql: """
                INSERT INTO content_fts(content_fts, rowid, content, title)
                SELECT 'delete', id, content, title \(outgoing)
                """,
            arguments: args
        )
        return true
    }

    /// Delete one fragment's content and bookkeeping, scoped through
    /// `fragment_sources`. Children first.
    private static func deleteFragment(_ db: Database, fragmentID: String) throws {
        try SpellingIndex.remove(db,
            where: "u.source_id IN (SELECT source_id FROM fragment_sources WHERE fragment_id = ?)",
            arguments: [fragmentID])
        let scope = "(SELECT source_id FROM fragment_sources WHERE fragment_id = ?)"
        let args: StatementArguments = [fragmentID]

        try db.execute(sql: """
            DELETE FROM chunk_embeddings WHERE chunk_id IN (
              SELECT c.id FROM content_chunks c
              JOIN content_units u ON c.content_unit_id = u.id
              WHERE u.source_id IN \(scope))
            """, arguments: args)
        try db.execute(sql: """
            DELETE FROM content_chunks WHERE content_unit_id IN (
              SELECT id FROM content_units WHERE source_id IN \(scope))
            """, arguments: args)
        try db.execute(sql: """
            DELETE FROM content_tags WHERE content_unit_id IN (
              SELECT id FROM content_units WHERE source_id IN \(scope))
            """, arguments: args)
        try db.execute(sql: "DELETE FROM content_units WHERE source_id IN \(scope)", arguments: args)
        try db.execute(sql: "DELETE FROM sources WHERE id IN \(scope)", arguments: args)

        try db.execute(sql: "DELETE FROM fragment_sources WHERE fragment_id = ?", arguments: args)
        try db.execute(sql: "DELETE FROM installed_fragments WHERE id = ?", arguments: args)
    }

    // MARK: - Helpers

    private static func fileName(_ name: String) -> String {
        let last = URL(filePath: name).lastPathComponent
        return last.isEmpty || last == "/" || last == ".." ? "_" : last
    }

    /// `DateTime.now().toIso8601String()`: local time, no zone designator,
    /// milliseconds then microseconds only when they are non-zero — the format
    /// the Flutter app wrote into the same columns. Nothing reads it back; it
    /// is kept identical so the two apps' rows look alike.
    static func timestamp(_ date: Date = Date()) -> String {
        // Whole microseconds, as Dart's DateTime holds them, taken from the
        // interval rather than from Calendar's `nanosecond`, which rounds
        // (.25 s can come back as 249,999,999 ns).
        let totalMicros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded(.down))
        let (seconds, remainder) = totalMicros.quotientAndRemainder(dividingBy: 1_000_000)
        let wholeSeconds = remainder < 0 ? seconds - 1 : seconds
        let micros = Int(remainder < 0 ? remainder + 1_000_000 : remainder)

        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents(in: .current, from: Date(timeIntervalSince1970: TimeInterval(wholeSeconds)))
        let ms = micros / 1000
        let us = micros % 1000
        var text = String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ms
        )
        if us != 0 { text += String(format: "%03d", us) }
        return text
    }
}

/// The fragment installs under way, by fragment id: the first install to want
/// a fragment runs it, and any other that wants the same build of it meanwhile
/// waits for that one's result. One that wants another build, from a catalogue
/// fetched since, waits for the first to end, however it ends, and then sees to
/// its own. `PackService._inFlight` in Dart.
///
/// An actor, so the look-up and the registration happen together: nothing
/// suspends between finding no task and registering one.
private actor InFlightFragments {
    private struct Running {
        let checksum: String
        let turn: Int
        let task: Task<Void, any Error>
    }

    private var running: [String: Running] = [:]
    private var turns = 0

    func run(_ id: String, checksum: String, _ body: @escaping @Sendable () async throws -> Void) async throws {
        while let current = running[id] {
            if current.checksum == checksum {
                try await current.task.value
                return
            }
            _ = await current.task.result
            finish(id, turn: current.turn)
        }
        turns += 1
        let turn = turns
        let task = Task { try await body() }
        running[id] = Running(checksum: checksum, turn: turn, task: task)
        defer { finish(id, turn: turn) }
        try await task.value
    }

    /// Takes the ended install off the list. By turn, since whoever hears
    /// first that it ended may have started the next one already.
    private func finish(_ id: String, turn: Int) {
        if running[id]?.turn == turn { running[id] = nil }
    }
}
