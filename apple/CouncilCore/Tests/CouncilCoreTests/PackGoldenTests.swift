// Mirrors test/pack_golden_test.dart.

import CryptoKit
import Foundation
import GRDB
import Testing
@testable import CouncilCore

/// The pack golden fixtures in shared/golden/packs/, replayed through the real
/// PackService.
///
/// This app reimplements pack download, verification and merge, and has to end
/// up with exactly the database the Flutter app ends up with. The fixtures are
/// the contract: a tiny bundled core, packs cut from it by
/// tools/build_packs.py, and the expected tables after every step of every
/// scenario in `scenarios.json`. The Flutter app's test/pack_golden_test.dart
/// replays the same file; if this fails after a change to PackService, either
/// the change is a regression or the fixtures were regenerated
/// (`python3 tools/build_pack_goldens.py`) and this side has to follow. See the
/// README there for what each file is.
///
/// Fragments are served by a fetcher reading the scenario's directory, so
/// download, checksum, gunzip, ATTACH and merge all run for real against the
/// fixture bytes; only the socket is replaced. The database is a
/// `DatabasePool` on a temporary file with the corpus's own configuration, so
/// WAL and foreign-keys-off are what is being tested, as in the app.
@Suite struct PackGoldenTests {
    static let plan: OrderedJSON = readJSON("scenarios.json")
    static let appIdSpace: Int = plan["appIdSpace"]!.int
    static let baseState: OrderedJSON = readJSON(plan["baseState"]!.string)
    static let tables: [String] = baseState["tables"]!.keys
    static let scenarioNames: [String] = plan["scenarios"]!.array.map { $0["name"]!.string }

    static func readJSON(_ relative: String) -> OrderedJSON {
        // swiftlint:disable:next force_try
        try! OrderedJSON.parse(Data(contentsOf: Repo.golden("packs").appending(path: relative)))
    }

    // MARK: - The fixtures

    @Test func fixturesDescribeThisBuildOfTheApp() {
        // A fixture for another id space or embedding model would be testing a
        // gate this app does not have. Regenerate after changing either.
        #expect(Self.appIdSpace == CorpusConstants.idSpace)
        #expect(Self.plan["appEmbeddingModel"]?.string == CorpusConstants.embeddingModel)
        let published = Self.readJSON("manifest.json")
        #expect(published["idSpace"]?.int == CorpusConstants.idSpace)
        #expect(published["embeddingModel"]?.string == CorpusConstants.embeddingModel)
    }

    @Test func checksumsMatchTheirFilesButForTheOneCorruptedOnPurpose() throws {
        var mismatched: [String] = []
        for scenario in Self.plan["scenarios"]!.array {
            let dir = scenario["dir"]!.string
            let manifest = try PackManifest.parse(Data(contentsOf: Repo.golden("packs").appending(path: dir).appending(path: "manifest.json")))
            for fragment in manifest.fragments {
                let bytes = try Data(contentsOf: Repo.golden("packs").appending(path: dir).appending(path: fragment.file))
                let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                if digest != fragment.sha256 || bytes.count != fragment.bytes {
                    let path = dir == "." ? fragment.file : "\(dir)/\(fragment.file)"
                    if !mismatched.contains(path) { mismatched.append(path) }
                }
            }
        }
        #expect(mismatched == ["negative/checksum-mismatch/f-beta.db.gz"])
    }

    @Test func theBundledCoreLoadsToTheBaseState() async throws {
        let harness = try await Harness()
        try await harness.expectState(Self.plan["baseState"]!.string, where: "base")
    }

    // MARK: - Scenarios

    @Test(arguments: scenarioNames)
    func scenario(_ name: String) async throws {
        let scenario = Self.plan["scenarios"]!.array.first { $0["name"]?.string == name }!
        let harness = try await Harness()

        // A step may be served from a release other than its scenario's: a
        // fragment republished between two installs.
        let scenarioRelease = try await harness.serve(scenario["dir"]!.string)

        for (index, step) in scenario["steps"]!.array.enumerated() {
            let op = step["op"]!.string
            let target = step["collection"]?.string ?? step["fragment"]?.string ?? ""
            let at = "\(name) step \(index + 1) (\(op) \(target))"
            let (release, service, manifest) = if let dir = step["dir"]?.string {
                try await harness.serve(dir)
            } else {
                scenarioRelease
            }
            await release.clearRequests()

            var thrown: (any Error)?
            do {
                switch op {
                case "install":
                    let collection = try #require(manifest.collection(target), "\(at): no such collection")
                    try await service.install(
                        collection,
                        from: manifest,
                        idSpace: step["appIdSpace"]?.int ?? Self.appIdSpace
                    )
                case "uninstall":
                    try await service.uninstall(target)
                case "markStale":
                    try await harness.database.write { db in
                        try db.execute(sql: "UPDATE installed_fragments SET sha256 = 'stale' WHERE id = ?", arguments: [target])
                    }
                default:
                    Issue.record("\(at): unknown op")
                }
            } catch {
                thrown = error
            }

            if let expectedError = step["throws"] {
                switch expectedError["type"]!.string {
                case "PackException":
                    let error = thrown as? PackError
                    #expect(error != nil, "\(at): expected a PackError, got \(String(describing: thrown))")
                    #expect(error?.message == expectedError["message"]?.string, "\(at)")
                case "DatabaseException":
                    // sqflite's DatabaseException in Flutter; GRDB's
                    // DatabaseError here. Matched by substring, as the Flutter
                    // test does, because each wraps SQLite's message its own way.
                    let error = thrown as? DatabaseError
                    #expect(error != nil, "\(at): expected a DatabaseError, got \(String(describing: thrown))")
                    let wanted = expectedError["messageContains"]!.string
                    #expect(error?.message?.contains(wanted) == true, "\(at): \(String(describing: error)) lacks \(wanted)")
                case let other:
                    Issue.record("\(at): unknown error type \(other)")
                }
            } else {
                #expect(thrown == nil, "\(at): should succeed, threw \(String(describing: thrown))")
            }

            if let downloads = step["downloads"] {
                #expect(await release.requests == downloads.array.map(\.string), "\(at): fragments fetched")
            }
            if let state = step["state"] {
                try await harness.expectState(state.string, where: at)
            }

            // Success or failure, nothing is left behind: no attached pack, no
            // archive or expanded database in the workspace.
            let attached = try await harness.database.writeWithoutTransaction { db in
                try String.fetchAll(db, sql: "SELECT name FROM pragma_database_list")
            }
            #expect(!attached.contains("pack"), "\(at): pack left attached")
            let workspace = harness.workspace
            if FileManager.default.fileExists(atPath: workspace.path) {
                let left = try FileManager.default.contentsOfDirectory(atPath: workspace.path)
                #expect(left.isEmpty, "\(at): temporary files left in the workspace: \(left)")
            }
        }
    }
}

// MARK: - Withdrawn fragments

extension PackGoldenTests {
    /// Not a fixture scenario, so no fixture needs regenerating: the same
    /// steps as the test of that name in test/pack_golden_test.dart. The end
    /// state is still pinned against the fixtures, because with f-beta gone
    /// the content must be golden-alpha's.
    @Test func aWithdrawnFragmentLeavesTheDeviceAndSoDoesACollectionLeftEmpty() async throws {
        let harness = try await Harness()
        let release = FixtureRelease(dir: ".")
        let changes = ChangeCounter()
        let service = PackService(
            database: harness.database,
            workspace: harness.workspace,
            fetcher: release,
            manifestURL: release.manifestURL,
            onContentChanged: { await changes.bump() }
        )
        let manifest = try await service.fetchManifest()
        for id in ["golden-all", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        await changes.reset()

        #expect(try await service.removeWithdrawn(["f-beta"]))
        #expect(await changes.count == 1, "semantic search hears that text left")

        // golden-beta held nothing else, so it goes; golden-all keeps f-alpha.
        #expect(try await service.installedCollections() == ["golden-all"])
        let recorded = try await harness.database.read { db in
            try Row.fetchAll(db, sql: "SELECT collection_id, fragment_id FROM collection_fragments")
                .map { "\($0["collection_id"] as String)/\($0["fragment_id"] as String)" }
        }
        #expect(recorded == ["golden-all/f-alpha"])

        // The content is golden-alpha's alone. Reference rows f-beta brought
        // stay, as they do after an uninstall, so only content tables are
        // compared.
        let expected = Self.readJSON("expected/1-alpha.json")
        let content = ["sources", "content_units", "content_tags", "content_chunks",
                       "chunk_embeddings", "installed_fragments", "fragment_sources"]
        let actual = try await harness.dump(content)
        for table in content {
            #expect(actual.tables[table]?.rows == expected["tables"]?[table]?["rows"]?.array.map(\.array), "table \(table)")
        }
        var wantFTS: [String: [String: String]] = [:]
        for (doc, columns) in expected["fts"]?.members ?? [] {
            wantFTS[doc] = Dictionary(uniqueKeysWithValues: columns.members.map { ($0.key, $0.value.string) })
        }
        #expect(actual.fts == wantFTS)

        // Every later refresh passes the same list; nothing is left to remove.
        #expect(try await service.removeWithdrawn(["f-beta"]) == false)
        #expect(try await service.removeWithdrawn([]) == false)
        #expect(await changes.count == 1)
    }

    /// "Two collections downloading at once share what they both need" in
    /// test/pack_golden_test.dart: the reader pressing Download on a second
    /// collection while the first is still going. The two share f-alpha,
    /// which must be fetched and merged once, and the library must end
    /// exactly as installing them one after the other leaves it.
    @Test func twoCollectionsDownloadingAtOnceShareWhatTheyBothNeed() async throws {
        let harness = try await Harness()
        let (release, service, manifest) = try await harness.serve(".")
        let alpha = try #require(manifest.collection("golden-alpha"))
        let all = try #require(manifest.collection("golden-all"))
        let space = Self.appIdSpace

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await service.install(alpha, from: manifest, idSpace: space) }
            group.addTask { try await service.install(all, from: manifest, idSpace: space) }
            try await group.waitForAll()
        }

        #expect(await release.requests.sorted() == ["f-alpha.db.gz", "f-beta.db.gz"], "each fragment fetched once")
        try await harness.expectState("expected/2-all.json", where: "both at once")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: harness.workspace.path)) ?? []
        #expect(leftovers.isEmpty, "temporary files left in the workspace")
    }

    /// "Text a collection gains without a download is kept with it" in
    /// test/pack_golden_test.dart: the catalogue lists f-beta in golden-alpha
    /// from now on, and a reader with both collections already has it.
    @Test func textACollectionGainsWithoutADownloadIsKeptWithIt() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        for id in ["golden-alpha", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        try await service.reconcileFragments(with: manifest.listing("golden-alpha", ["f-alpha", "f-beta"]))
        try await service.uninstall("golden-beta")
        #expect(try await service.installedFragments() == ["f-alpha", "f-beta"])
    }

    /// "Text a collection no longer lists goes with the last one that has it"
    /// in test/pack_golden_test.dart: golden-all stops listing f-beta.
    @Test func textACollectionNoLongerListsGoesWithTheLastOneThatHasIt() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        let narrower = manifest.listing("golden-all", ["f-alpha"])
        func install(_ id: String, _ list: PackManifest) async throws {
            try await service.install(try #require(list.collection(id)), from: list, idSpace: Self.appIdSpace)
        }

        // Nothing else holds it, so removing another collection leaves it.
        try await install("golden-all", manifest)
        try await install("golden-all", narrower)
        try await install("golden-alpha", narrower)
        try await service.uninstall("golden-alpha")
        #expect(try await service.installedFragments() == ["f-alpha", "f-beta"])

        // golden-beta does now, so it goes with golden-beta.
        try await install("golden-beta", narrower)
        try await install("golden-all", narrower)
        try await service.uninstall("golden-beta")
        #expect(try await service.installedFragments() == ["f-alpha"])
    }

    /// The catalogue narrows golden-all with nothing to download, and
    /// golden-beta is removed after: "a refresh lets go of text that moved to
    /// another collection" in Dart.
    @Test(arguments: [true, false])
    func aRefreshLetsGoOfTextThatMovedToAnotherCollection(atTheRefresh: Bool) async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        for id in ["golden-all", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        let narrower = manifest.listing("golden-all", ["f-alpha"])
        // Or, where a download kept the refresh from doing it, at the removal.
        if atTheRefresh { try await service.reconcileFragments(with: narrower) }
        try await service.uninstall("golden-beta", manifest: atTheRefresh ? nil : narrower)
        #expect(try await service.installedFragments() == ["f-alpha"])
    }

    /// golden-beta's own text is withdrawn as it comes to list golden-alpha's:
    /// "a collection given other text as its own is withdrawn keeps that" in
    /// Dart.
    @Test func aCollectionGivenOtherTextAsItsOwnIsWithdrawnKeepsThat() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        for id in ["golden-alpha", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        #expect(try await service.removeWithdrawn(["f-beta"], manifest: manifest.listing("golden-beta", ["f-alpha"])))
        #expect(try await service.installedCollections() == ["golden-alpha", "golden-beta"])
        try await service.uninstall("golden-alpha")
        #expect(try await service.installedFragments() == ["f-alpha"])
    }

    /// Listed by nobody: it goes with the last that had it, whichever that is.
    @Test func textNoCollectionListsStaysWithAllThatHadIt() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        for id in ["golden-all", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        let without = manifest.listing("golden-all", ["f-alpha"]).listing("golden-beta", ["f-alpha"])
        for leaving in ["golden-all", "golden-beta"] {
            try await service.reconcileFragments(with: without)
            #expect(try await service.installedFragments() == ["f-alpha", "f-beta"])
            try await service.uninstall(leaving, manifest: without)
        }
        #expect(try await service.installedFragments().isEmpty)
    }

    /// golden-alpha comes to list f-beta before it is here, and golden-beta
    /// then brings it: "text that arrives with one collection is kept for
    /// another that lists it" in Dart.
    @Test func textThatArrivesWithOneCollectionIsKeptForAnother() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        try await service.install(try #require(manifest.collection("golden-alpha")), from: manifest,
                                  idSpace: Self.appIdSpace)
        let wider = manifest.listing("golden-alpha", ["f-alpha", "f-beta"])
        try await service.reconcileFragments(with: wider)
        try await service.install(try #require(wider.collection("golden-beta")), from: wider, idSpace: Self.appIdSpace)
        try await service.uninstall("golden-beta")
        #expect(try await service.installedFragments() == ["f-alpha", "f-beta"])
    }

    @Test func aCollectionIsRecordedWithAllOfItsFragmentsOrNotAtAll() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        let all = try #require(manifest.collection("golden-all"))
        try await harness.database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_beta BEFORE INSERT ON collection_fragments
                WHEN NEW.fragment_id = 'f-beta'
                BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        await #expect(throws: DatabaseError.self) {
            try await service.install(all, from: manifest, idSpace: Self.appIdSpace)
        }
        #expect(try await service.installedCollections().isEmpty)
        let links = try await harness.database.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM collection_fragments")
        }
        #expect(links == 0)
    }

    @Test func aCollectionNamingAFragmentTheCatalogueLacksIsRefused() async throws {
        let harness = try await Harness()
        let (release, service, manifest) = try await harness.serve(".")
        let broken = manifest.listing("golden-alpha", ["f-alpha", "f-gone"])
        let alpha = try #require(broken.collection("golden-alpha"))
        await #expect(throws: PackError.incompleteCollection(name: alpha.name)) {
            try await service.install(alpha, from: broken, idSpace: Self.appIdSpace)
        }
        #expect(await release.requests.isEmpty, "nothing is downloaded first")
        #expect(try await service.installedCollections().isEmpty)
    }

    /// The catalogue is replaced while the old build of f-alpha is still
    /// downloading, and a second collection asks for the new one. It must not
    /// take the old build's arrival for its own.
    @Test func twoBuildsOfAFragmentAreNotTakenForEachOther() async throws {
        let harness = try await Harness()
        let (release, service, manifest) = try await harness.serve(".")
        // The same file under a checksum nothing matches, so asking for it is
        // refused rather than quietly satisfied by the other.
        let newer = PackManifest(
            corpusVersion: manifest.corpusVersion,
            idSpace: manifest.idSpace,
            embeddingModel: manifest.embeddingModel,
            fragments: manifest.fragments.map {
                $0.id == "f-alpha"
                    ? PackFragment(id: $0.id, file: $0.file, bytes: $0.bytes, sha256: String(repeating: "0", count: 64))
                    : $0
            },
            collections: manifest.collections
        )
        let old = try #require(manifest.collection("golden-alpha"))
        let new = try #require(newer.collection("golden-all"))
        let space = Self.appIdSpace
        await release.hold()
        let first = Task { try await service.install(old, from: manifest, idSpace: space) }
        while await release.requests.isEmpty { await Task.yield() }
        let second = Task { try await service.install(new, from: newer, idSpace: space) }
        // Long enough for the second to find the first one downloading.
        try await Task.sleep(for: .milliseconds(200))
        await release.letGo()

        try await first.value
        await #expect(throws: PackError.checksumMismatch) { try await second.value }
        #expect(await release.requests == ["f-alpha.db.gz", "f-alpha.db.gz"])
        #expect(try await service.installedCollections() == ["golden-alpha"])
    }

    /// "A download that fails partway is searched, and cleared up later" in
    /// test/pack_golden_test.dart. The second fragment fails its checksum, so
    /// the first is merged with no collection recorded.
    @Test func aDownloadThatFailsPartwayIsSearchedAndClearedUpLater() async throws {
        let harness = try await Harness()
        let changes = ChangeCounter()
        func serve(_ dir: String) async throws -> (PackService, PackManifest) {
            let release = FixtureRelease(dir: dir)
            let service = PackService(
                database: harness.database,
                workspace: harness.workspace,
                fetcher: release,
                manifestURL: release.manifestURL,
                onContentChanged: { await changes.bump() }
            )
            return (service, try await service.fetchManifest())
        }

        let (broken, brokenList) = try await serve("negative/checksum-mismatch")
        let all = try #require(brokenList.collection("golden-all"))
        await #expect(throws: PackError.checksumMismatch) {
            try await broken.install(all, from: brokenList, idSpace: Self.appIdSpace)
        }
        #expect(await changes.count == 1, "semantic search hears about what did arrive")

        // Never tried again. It goes with the next collection removed, since
        // no other collection has a claim on it.
        let (service, manifest) = try await serve(".")
        let beta = try #require(manifest.collection("golden-beta"))
        try await service.install(beta, from: manifest, idSpace: Self.appIdSpace)
        #expect(try await service.installedFragments() == ["f-alpha", "f-beta"])
        try await service.uninstall("golden-beta")
        #expect(try await service.installedFragments().isEmpty)
    }

    @Test func onlyPlainNamesBecomeFiles() {
        for name in ["f-alpha", "f-alpha.db.gz", "F_1.db"] { #expect(PackService.isPlainName(name)) }
        for name in ["../elsewhere", "/tmp/x", #"..\x"#, "..", "", "a/b", "f alpha", "é"] {
            #expect(!PackService.isPlainName(name), "\(name)")
        }
    }

    /// The test of that name in test/pack_golden_test.dart. A withdrawn
    /// tradition's name rides in every fragment's vocabulary, so it is
    /// deleted outright, but only once nothing on the device is filed under
    /// it. Lutheran holds f-beta's catechism; Eastern Orthodox holds nothing.
    @Test func aWithdrawnTraditionGoesOnceNothingIsFiledUnderItAndStaysGone() async throws {
        let harness = try await Harness()
        let release = FixtureRelease(dir: ".")
        let changes = ChangeCounter()
        let service = PackService(
            database: harness.database,
            workspace: harness.workspace,
            fetcher: release,
            manifestURL: release.manifestURL,
            onContentChanged: { await changes.bump() }
        )
        let manifest = try await service.fetchManifest()
        func slugs() async throws -> [String] {
            try await harness.database.read { db in
                try String.fetchAll(db, sql: "SELECT slug FROM traditions ORDER BY id")
            }
        }
        for id in ["golden-all", "golden-beta"] {
            try await service.install(try #require(manifest.collection(id)), from: manifest, idSpace: Self.appIdSpace)
        }
        await changes.reset()

        #expect(try await service.removeWithdrawn([], traditions: ["lutheran"]) == false,
                "f-beta still files a work under Lutheran")
        #expect(try await slugs() == ["universal", "reformed", "lutheran", "eastern-orthodox"])

        #expect(try await service.removeWithdrawn(["f-beta"], traditions: ["lutheran", "universal"]))
        #expect(try await slugs() == ["universal", "reformed", "eastern-orthodox"],
                "Universal still holds the core creed and Alpha")
        let authors = try await harness.database.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM authors")
        }
        #expect(authors == 1)
        #expect(await changes.count == 1)

        // A catalogue naming Eastern Orthodox: installing f-beta again brings
        // the whole vocabulary back, and the install takes that name out again.
        let later = PackManifest(
            corpusVersion: manifest.corpusVersion,
            idSpace: manifest.idSpace,
            embeddingModel: manifest.embeddingModel,
            fragments: manifest.fragments,
            collections: manifest.collections,
            withdrawnTraditions: ["eastern-orthodox"]
        )
        try await service.install(try #require(later.collection("golden-beta")), from: later, idSpace: Self.appIdSpace)
        #expect(try await slugs() == ["universal", "reformed", "lutheran"])
        #expect(await changes.count == 2)

        #expect(try await service.removeWithdrawn([], traditions: ["eastern-orthodox"]) == false,
                "nothing is left to remove")
    }
}

// MARK: - The search index, when text leaves

extension PackGoldenTests {
    /// "Replacing leaves the new words findable and the old ones not" in
    /// test/pack_golden_test.dart, without the changed words: the same text is
    /// put back, so the index must end as it began.
    @Test func takingTextOutLeavesTheRestOfTheIndexAsItWas() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        try await harness.widen()
        let all = try #require(manifest.collection("golden-all"))
        try await service.install(all, from: manifest, idSpace: Self.appIdSpace)
        let before = try await harness.dump([]).fts

        // Small enough here that no rebuild hides a wrong 'delete'. Asked
        // directly, and the index put back, since nothing else shows which it
        // was.
        let unindexed = try await harness.database.write { db in
            let done = try PackService.unindex(db, ["f-alpha", "f-beta"])
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
            return done
        }
        #expect(unindexed)

        try await harness.database.write { db in
            try db.execute(sql: "UPDATE installed_fragments SET sha256 = 'stale'")
        }
        try await service.install(all, from: manifest, idSpace: Self.appIdSpace)
        try await harness.expectIndexTrue()
        #expect(try await harness.dump([]).fts == before)

        #expect(try await service.removeWithdrawn(["f-alpha"]))
        #expect(try await harness.found("Alphaword").isEmpty)
        #expect(try await harness.found("Betaword") == [401])
        try await harness.expectIndexTrue()
    }

    /// "Text that is not what was indexed is noticed, and the index rebuilt"
    /// in test/pack_golden_test.dart.
    @Test func textThatIsNotWhatWasIndexedIsNoticedAndTheIndexRebuilt() async throws {
        let harness = try await Harness()
        let (_, service, manifest) = try await harness.serve(".")
        try await harness.widen()
        let all = try #require(manifest.collection("golden-all"))
        try await service.install(all, from: manifest, idSpace: Self.appIdSpace)

        let unindexed = try await harness.database.write { db in
            try db.execute(sql: "UPDATE content_units SET content = 'Drifted.' WHERE id = 302")
            return try PackService.unindex(db, ["f-alpha"])
        }
        #expect(!unindexed)
        #expect(try await service.removeWithdrawn(["f-alpha"]))
        #expect(try await harness.found("Alphaword").isEmpty)
        try await harness.expectIndexTrue()
    }
}

private extension PackManifest {
    /// The same catalogue with `id` holding `fragments`.
    func listing(_ id: String, _ fragments: [String]) -> PackManifest {
        PackManifest(
            corpusVersion: corpusVersion,
            idSpace: idSpace,
            embeddingModel: embeddingModel,
            fragments: self.fragments,
            collections: collections.map {
                $0.id == id
                    ? PackCollection(id: $0.id, name: $0.name, description: $0.description, kind: $0.kind, fragments: fragments)
                    : $0
            }
        )
    }
}

private actor ChangeCounter {
    private(set) var count = 0
    func bump() { count += 1 }
    func reset() { count = 0 }
}

// MARK: - Harness

/// A fresh core database, a workspace, and a way to serve releases.
private final class Harness: Sendable {
    let root: URL
    let database: DatabasePool
    var workspace: URL { PackService.workspace(in: root) }

    deinit { try? FileManager.default.removeItem(at: root) }

    init() async throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "council-pack-golden-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = try DatabasePool(path: root.appending(path: "core.db").path, configuration: Corpus.configuration())
        // The bundled core, then the bookkeeping Corpus.initialize adds.
        let baseSQL = try String(
            contentsOf: Repo.golden("packs").appending(path: PackGoldenTests.plan["baseSql"]!.string),
            encoding: .utf8
        )
        try await database.write { db in
            try db.execute(sql: baseSQL)
            try PackService.createTables(db)
        }
    }

    func serve(_ dir: String) async throws -> (FixtureRelease, PackService, PackManifest) {
        let release = FixtureRelease(dir: dir)
        let service = PackService(
            database: database,
            workspace: workspace,
            fetcher: release,
            manifestURL: release.manifestURL
        )
        return (release, service, try await service.fetchManifest())
    }

    func expectState(_ file: String, where at: String) async throws {
        let expected = PackGoldenTests.readJSON(file)
        let actual = try await dump(PackGoldenTests.tables)
        for table in PackGoldenTests.tables {
            let want = expected["tables"]?[table]
            let got = actual.tables[table]
            #expect(got?.columns == want?["columns"]?.array.map(\.string), "\(at): columns of \(table) differ from \(file)")
            #expect(got?.rows == want?["rows"]?.array.map(\.array), "\(at): table \(table) differs from \(file)")
        }
        var wantFTS: [String: [String: String]] = [:]
        for (doc, columns) in expected["fts"]?.members ?? [] {
            wantFTS[doc] = Dictionary(uniqueKeysWithValues: columns.members.map { ($0.key, $0.value.string) })
        }
        #expect(actual.fts == wantFTS, "\(at): the FTS index differs from \(file)")
        // And the index agrees with content_units — throws if it does not.
        try await database.writeWithoutTransaction { db in
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('integrity-check')")
        }
    }

    /// Enough of a library around the fragments that neither is a third of it,
    /// so they are taken out of the index rather than the index rebuilt.
    func widen() async throws {
        try await database.write { db in
            for id in 1001...1012 {
                try db.execute(
                    sql: """
                        INSERT INTO content_units(id, source_id, unit_type, content, sequence)
                        VALUES(?, 1, 'article', 'Settled text about grace and the Trinity.', ?)
                        """,
                    arguments: [id, id]
                )
            }
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
        }
    }

    func found(_ word: String) async throws -> [Int] {
        try await database.read { db in
            try Int.fetchAll(
                db,
                sql: "SELECT rowid FROM content_fts WHERE content_fts MATCH ? ORDER BY rowid",
                arguments: [word]
            )
        }
    }

    /// With rank 1: without it, FTS5 doesn't compare the index with the text
    /// at all.
    func expectIndexTrue() async throws {
        try await database.write { db in
            try db.execute(sql: "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)")
        }
    }

    /// The view of the database tools/build_pack_goldens.py records: every
    /// table, ordered by all columns left to right, `installed_at` left out;
    /// and the FTS index read from the index itself (fts5vocab), so a missing
    /// or stale entry is a difference.
    func dump(_ tables: [String]) async throws -> (tables: [String: (columns: [String], rows: [[OrderedJSON]])], fts: [String: [String: String]]) {
        try await database.writeWithoutTransaction { db in
            var out: [String: (columns: [String], rows: [[OrderedJSON]])] = [:]
            for table in tables {
                let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info(?)", arguments: [table])
                    .filter { $0 != "installed_at" }
                let order = (1...columns.count).map(String.init).joined(separator: ", ")
                let rows = try Row.fetchAll(db, sql: "SELECT \(columns.joined(separator: ", ")) FROM \(table) ORDER BY \(order)")
                out[table] = (columns, rows.map { row in (0..<columns.count).map { Harness.jsonable(row[$0] as DatabaseValue) } })
            }

            try db.execute(sql: "CREATE VIRTUAL TABLE temp.golden_vocab USING fts5vocab(main, content_fts, instance)")
            defer { try? db.execute(sql: "DROP TABLE temp.golden_vocab") }
            var tokens: [String: [String: [String]]] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT doc, col, term FROM temp.golden_vocab ORDER BY doc, col, offset") {
                let doc = String(row["doc"] as Int64)
                tokens[doc, default: [:]][row["col"] as String, default: []].append(row["term"] as String)
            }
            let fts = tokens.mapValues { $0.mapValues { $0.joined(separator: " ") } }
            return (out, fts)
        }
    }

    private static func jsonable(_ value: DatabaseValue) -> OrderedJSON {
        switch value.storage {
        case .null: .null
        case .int64(let n): .int(Int(n))
        case .double(let d): .double(d)
        case .string(let s): .string(s)
        case .blob(let data): .object([("blob", .string(data.map { String(format: "%02x", $0) }.joined()))])
        }
    }
}

/// A scenario directory served as if it were the published release. Records
/// which fragment files were requested, in order.
private actor FixtureRelease: PackFetcher {
    let dir: String
    private(set) var requests: [String] = []

    init(dir: String) { self.dir = dir }

    nonisolated var manifestURL: URL { URL(string: "https://golden.invalid/\(dir)/manifest.json")! }

    func clearRequests() { requests.removeAll() }

    /// Between these, a download is asked for but none arrives.
    private var held = false
    func hold() { held = true }
    func letGo() { held = false }

    private func file(for url: URL) -> URL? {
        let name = url.lastPathComponent
        if name != "manifest.json" { requests.append(name) }
        let file = Repo.golden("packs").appending(path: dir).appending(path: name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func get(_ url: URL) async throws -> (status: Int, body: Data) {
        guard let file = file(for: url) else { return (404, Data()) }
        return (200, try Data(contentsOf: file))
    }

    func download(_ url: URL, to destination: URL, progress: @Sendable (Int) -> Void) async throws -> Int {
        guard let file = file(for: url) else { return 404 }
        while held { try await Task.sleep(for: .milliseconds(5)) }
        let bytes = try Data(contentsOf: file)
        // In 1 KB chunks, as the Flutter test's MockClient streams them.
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let sink = try FileHandle(forWritingTo: destination)
        defer { try? sink.close() }
        var sent = 0
        while sent < bytes.count {
            let end = min(sent + 1024, bytes.count)
            try sink.write(contentsOf: bytes[sent..<end])
            sent = end
            progress(sent)
        }
        return 200
    }
}

// MARK: - Reading the fixtures

extension OrderedJSON {
    var int: Int {
        guard case .int(let n) = self else { fatalError("expected an int, got \(self)") }
        return n
    }

    var string: String {
        guard case .string(let s) = self else { fatalError("expected a string, got \(self)") }
        return s
    }

    var array: [OrderedJSON] {
        guard case .array(let items) = self else { fatalError("expected an array, got \(self)") }
        return items
    }

    var members: [(key: String, value: OrderedJSON)] {
        guard case .object(let members) = self else { fatalError("expected an object, got \(self)") }
        return members
    }

    var keys: [String] { members.map(\.key) }
}
