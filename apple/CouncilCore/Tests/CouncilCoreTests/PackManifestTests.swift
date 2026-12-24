// Mirrors test/pack_manifest_test.dart and test/pack_embedding_guard_test.dart,
// plus the HTTP failure paths of PackService.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

/// Parsing the published manifest, and the arithmetic the library screen shows.
@Suite struct PackManifestTests {
    static let body = """
      {
        "corpusVersion": 5,
        "idSpace": 2,
        "fragments": [
          {"id": "f-augustine", "file": "f-augustine.db.gz", "bytes": 4194304,
           "sha256": "aa", "sources": 44, "units": 2496, "chunks": 7179},
          {"id": "f-chrysostom", "file": "f-chrysostom.db.gz", "bytes": 6291456,
           "sha256": "bb", "sources": 36, "units": 2932, "chunks": 9704}
        ],
        "collections": [
          {"id": "author-augustine", "kind": "author", "name": "Augustine of Hippo",
           "description": "The complete Augustine.", "fragments": ["f-augustine"]},
          {"id": "nicene", "kind": "era", "name": "Nicene Writers",
           "description": "", "fragments": ["f-augustine", "f-chrysostom"]}
        ]
      }
      """

    @Test func readsFragmentsCollectionsAndTheIdSpace() throws {
        let manifest = try PackManifest.parse(Self.body)
        #expect(manifest.corpusVersion == 5)
        #expect(manifest.idSpace == 2)
        #expect(manifest.fragments.count == 2)
        #expect(manifest.collections.count == 2)
        #expect(manifest.collections.first?.kind == .author)
        #expect(manifest.fragment("f-augustine")?.units == 2496)
        #expect(manifest.embeddingModel == nil)
    }

    @Test func costIsEverythingWhenNothingIsInstalled() throws {
        let manifest = try PackManifest.parse(Self.body)
        let nicene = try #require(manifest.collection("nicene"))
        #expect(manifest.bytesToInstall(nicene, installed: [:]) == 4194304 + 6291456)
        #expect(PackManifest.formatBytes(manifest.bytesToInstall(nicene, installed: [:])) == "10.0 MB")
    }

    @Test func costIsOnlyTheMissingFragmentWhenOneIsHeld() throws {
        // The whole reason fragments exist: a reader who already has Augustine
        // must not be quoted — or charged — for him a second time.
        let manifest = try PackManifest.parse(Self.body)
        let nicene = try #require(manifest.collection("nicene"))
        #expect(manifest.bytesToInstall(nicene, installed: ["f-augustine": "aa"]) == 6291456)
        #expect(manifest.bytesToInstall(nicene, installed: ["f-augustine": "aa", "f-chrysostom": "bb"]) == 0)
    }

    @Test func staleFragmentsAreTheInstalledOnesOfferedInANewVersion() throws {
        // Mirrors test/pack_manifest_test.dart. A corrected corpus reaches a
        // reader who already has the text only if the library can see it.
        let manifest = try PackManifest.parse(Self.body)
        #expect(manifest.staleFragments(installedChecksums: [:]).isEmpty)
        #expect(manifest.staleFragments(installedChecksums: ["f-augustine": "aa"]).isEmpty)
        #expect(manifest.staleFragments(installedChecksums: ["f-augustine": "old"]) == ["f-augustine"])
        // Installed before checksums were recorded: can't be shown current.
        #expect(manifest.staleFragments(installedChecksums: ["f-chrysostom": String?.none]) == ["f-chrysostom"])
        // No longer in the catalogue: nothing to update it to.
        #expect(manifest.staleFragments(installedChecksums: ["f-gone": "zz"]).isEmpty)
    }

    @Test func updateCostIsOnlyTheStaleFragments() throws {
        let manifest = try PackManifest.parse(Self.body)
        let nicene = try #require(manifest.collection("nicene"))
        let augustine = try #require(manifest.collection("author-augustine"))
        let held: [String: String?] = ["f-augustine": "old", "f-chrysostom": "bb"]
        #expect(manifest.fragmentsToFetch(nicene, installed: held) == ["f-augustine"])
        #expect(manifest.bytes(of: manifest.fragmentsToFetch(nicene, installed: held)) == 4194304)
        #expect(manifest.fragmentsToFetch(augustine, installed: held) == ["f-augustine"])
        #expect(manifest.fragmentsToFetch(nicene, installed: ["f-augustine": "aa", "f-chrysostom": "bb"]).isEmpty)
        // Installing over an old copy replaces it, so it is quoted too.
        #expect(manifest.bytesToInstall(nicene, installed: ["f-augustine": "old"]) == 4194304 + 6291456)
    }

    /// The reader took the collection when it was Augustine alone.
    @Test func textAddedToACollectionSinceIsPartOfTheUpdate() throws {
        let manifest = try PackManifest.parse(Self.body)
        let nicene = try #require(manifest.collection("nicene"))
        #expect(manifest.fragmentsToFetch(nicene, installed: ["f-augustine": "aa"]) == ["f-chrysostom"])
        // Installed before checksums were recorded, and no longer known current.
        #expect(manifest.fragmentsToFetch(nicene, installed: ["f-augustine": "aa", "f-chrysostom": String?.none])
            == ["f-chrysostom"])
    }

    @Test func anUnknownFragmentContributesNothingRatherThanThrowing() throws {
        // An older app reading a newer manifest should degrade, not crash.
        let manifest = try PackManifest.parse(Self.body)
        let stale = PackManifest(
            corpusVersion: 5,
            idSpace: 2,
            fragments: manifest.fragments,
            collections: [PackCollection(id: "x", name: "X", fragments: ["f-augustine", "f-new"])]
        )
        #expect(stale.bytesToInstall(stale.collections[0], installed: [:]) == 4194304)
    }

    @Test func aCatalogueWithNoIdSpaceIsReadAsTheFirstOne() throws {
        // Every catalogue published before packs were decoupled from app
        // releases omits the field, and they all belong to the id space that
        // was numbered 1 at the build where the ledger began. Defaulting to 0,
        // or throwing, would make the app refuse content it can install.
        let manifest = try PackManifest.parse("""
            {
              "corpusVersion": 12,
              "fragments": [
                {"id": "f-anglican", "file": "f-anglican.db.gz", "bytes": 40960,
                 "sha256": "cc", "sources": 1, "units": 39, "chunks": 57}
              ],
              "collections": []
            }
            """)
        #expect(manifest.idSpace == 1)
    }

    @Test func optionalFieldsDefaultAsInDart() throws {
        let manifest = try PackManifest.parse("""
            {"corpusVersion": 1, "idSpace": null, "embeddingModel": null,
             "fragments": [{"id": "f", "file": "f.db.gz", "bytes": 1, "sha256": "x"}],
             "collections": [{"id": "c", "name": "C", "kind": "something-new", "fragments": []}]}
            """)
        #expect(manifest.idSpace == 1)
        #expect(manifest.fragments[0] == PackFragment(id: "f", file: "f.db.gz", bytes: 1, sha256: "x"))
        #expect(manifest.collections[0].kind == .other)
        #expect(manifest.collections[0].description == "")
    }

    @Test func aMalformedManifestThrowsRatherThanYieldingAnEmptyCatalogue() {
        // Returning nothing would render as "no content is published yet",
        // which is indistinguishable from a healthy empty library.
        #expect(throws: (any Error).self) { try PackManifest.parse("not json") }
        #expect(throws: (any Error).self) { try PackManifest.parse(#"{"fragments": []}"#) }
    }

    @Test func sizesReadAsTheLibraryShowsThem() {
        #expect(PackManifest.formatBytes(512) == "512 B")
        #expect(PackManifest.formatBytes(1024) == "1 KB")
        #expect(PackManifest.formatBytes(1536) == "2 KB")
        #expect(PackManifest.formatBytes(1024 * 1024) == "1.0 MB")
        #expect(PackManifest.formatBytes(35_546_726) == "33.9 MB")
    }

    @Test func readsTheWithdrawnFragmentsAndNoneFromAnOlderCatalogue() throws {
        #expect(try PackManifest.parse(Self.body).withdrawn.isEmpty)
        let withdrawn = Self.body.replacingOccurrences(
            of: #""idSpace": 2,"#, with: #""idSpace": 2, "withdrawn": ["f-quaker", "f-adventist"],"#)
        #expect(try PackManifest.parse(withdrawn).withdrawn == ["f-quaker", "f-adventist"])
    }

    @Test func readsTheWithdrawnTraditionsAndNoneFromAnOlderCatalogue() throws {
        #expect(try PackManifest.parse(Self.body).withdrawnTraditions.isEmpty)
        let withdrawn = Self.body.replacingOccurrences(
            of: #""idSpace": 2,"#, with: #""idSpace": 2, "withdrawnTraditions": ["adventist", "quaker"],"#)
        #expect(try PackManifest.parse(withdrawn).withdrawnTraditions == ["adventist", "quaker"])
    }

    @Test func embeddingCompatibility() throws {
        let base = try PackManifest.parse(Self.body)
        #expect(base.embeddingsCompatible(with: CorpusConstants.embeddingModel), "no identity is trusted")
        let other = PackManifest(corpusVersion: 1, idSpace: 2, embeddingModel: "other", fragments: [], collections: [])
        #expect(!other.embeddingsCompatible(with: CorpusConstants.embeddingModel))
    }

    @Test func theLibraryGroupsByKindInFluttersOrder() {
        // `_grouped` in browse_screen.dart: essentials, Scripture, periods,
        // traditions, authors, commentaries, the rest; manifest order within a group; no
        // empty groups.
        let collections = [
            PackCollection(id: "a1", name: "Augustine", kind: .author, fragments: []),
            PackCollection(id: "o1", name: "Odds", kind: .other, fragments: []),
            PackCollection(id: "e1", name: "Creeds", kind: .essential, fragments: []),
            PackCollection(id: "a2", name: "Aquinas", kind: .author, fragments: []),
            PackCollection(id: "p1", name: "Nicene", kind: .era, fragments: []),
            PackCollection(id: "c1", name: "Expositor's Bible", kind: .commentary, fragments: []),
        ]
        let groups = CollectionGroup.grouping(collections)
        #expect(groups.map(\.kind) == [.essential, .era, .author, .commentary, .other])
        #expect(groups.map(\.heading) == ["Start here", "By period", "By author", "Commentaries", "More"])
        #expect(groups[2].collections.map(\.id) == ["a1", "a2"])
        #expect(CollectionGroup.grouping([]).isEmpty)
    }

    @Test func theLibrarySearchMatchesNameOrDescription() {
        // `_matching`: trimmed, lowercased, a substring of either field.
        let reformed = PackCollection(id: "r", name: "Reformed & Presbyterian",
                                      description: "Includes the Westminster Confession.", fragments: [])
        #expect(reformed.matches(""))
        #expect(reformed.matches("   "))
        #expect(reformed.matches("reformed"))
        #expect(reformed.matches("  WESTMINSTER "))
        #expect(!reformed.matches("Trent"))
    }
}

/// PackService's gates and its HTTP failure paths, with a stub fetcher.
@Suite struct PackServiceTests {
    let root: URL
    let database: DatabaseQueue

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "council-packs-\(UUID().uuidString)", directoryHint: .isDirectory)
        database = try DatabaseQueue(configuration: Corpus.configuration())
        try database.write { try PackService.createTables($0) }
    }

    func service(_ fetcher: StubFetcher, manifestURL: URL = PackEndpoints.defaultManifestURL) -> PackService {
        PackService(database: database, workspace: PackService.workspace(in: root), fetcher: fetcher, manifestURL: manifestURL)
    }

    static func manifest(embeddingModel: String?, idSpace: Int = CorpusConstants.idSpace) throws -> PackManifest {
        let model = embeddingModel.map { #""embeddingModel": "\#($0)","# } ?? ""
        return try PackManifest.parse("""
            {
              "corpusVersion": 16,
              "idSpace": \(idSpace),
              \(model)
              "fragments": [
                {"id": "f-augustine", "file": "f-augustine.db.gz", "bytes": 1024,
                 "sha256": "aa", "sources": 1, "units": 1, "chunks": 1}
              ],
              "collections": [
                {"id": "author-augustine", "kind": "author", "name": "Augustine of Hippo",
                 "description": "", "fragments": ["f-augustine"]}
              ]
            }
            """)
    }

    // An installed pack's vectors must have been built by the model this app
    // encodes queries with. The failure it guards against is silent: vectors
    // from one model compared against queries from another are noise, and
    // every checksum, row count and fragment record stays correct while
    // semantic retrieval stops working.

    @Test func installedCollectionNamesComeFromTheLocalRecord() async throws {
        // What the library lists offline, with no manifest to name them.
        let packs = service(StubFetcher(status: 200))
        #expect(try await packs.installedCollectionNames().isEmpty)
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO installed_collections (id, name, corpus_version, installed_at)
                VALUES ('author-augustine', 'Augustine of Hippo', 1, '2026-11-04T00:00:00.000')
                """)
        }
        #expect(try await packs.installedCollectionNames() == ["author-augustine": "Augustine of Hippo"])
    }

    @Test func aPackBuiltByADifferentEmbeddingModelIsRefusedBeforeAnyDownload() async throws {
        let fetcher = StubFetcher(status: 200)
        let manifest = try Self.manifest(embeddingModel: "some-other-model-v9")
        await #expect(throws: PackError.incompatibleEmbeddingModel) {
            try await service(fetcher).install(manifest.collections[0], from: manifest)
        }
        #expect(PackError.incompatibleEmbeddingModel.message.contains("Update the app"))
        #expect(await fetcher.requested.isEmpty)
    }

    @Test func aManifestNamingThisBuildsModelGetsPastTheGate() async throws {
        // It then fails on the download, which is the point: not refused for
        // its model.
        let fetcher = StubFetcher(status: 404)
        for model in [CorpusConstants.embeddingModel, nil] {
            let manifest = try Self.manifest(embeddingModel: model)
            await #expect(throws: PackError.downloadFailed(status: 404)) {
                try await service(fetcher).install(manifest.collections[0], from: manifest)
            }
        }
    }

    @Test func anotherIdSpaceIsRefusedBeforeAnyDownload() async throws {
        let fetcher = StubFetcher(status: 200)
        let manifest = try Self.manifest(embeddingModel: nil, idSpace: CorpusConstants.idSpace + 1)
        await #expect(throws: PackError.differentIdSpace) {
            try await service(fetcher).install(manifest.collections[0], from: manifest)
        }
        #expect(await fetcher.requested.isEmpty)
    }

    @Test func catalogueFailuresSayWhatHappened() async throws {
        await #expect(throws: PackError.catalogueUnavailable(status: 503)) {
            try await service(StubFetcher(status: 503)).fetchManifest()
        }
        await #expect(throws: PackError.catalogueTimedOut) {
            try await service(StubFetcher(timesOut: true)).fetchManifest()
        }
        #expect(PackError.catalogueUnavailable(status: 503).message == "Could not reach the library catalogue (HTTP 503).")
    }

    @Test func aDownloadThatTimesOutNamesTheFragmentAndLeavesNothingBehind() async throws {
        let manifest = try Self.manifest(embeddingModel: nil)
        await #expect(throws: PackError.downloadTimedOut(fragment: "f-augustine")) {
            try await service(StubFetcher(timesOut: true)).install(manifest.collections[0], from: manifest)
        }
        #expect(PackError.downloadTimedOut(fragment: "f-augustine").message
            == "Could not start downloading f-augustine: the connection timed out.")
        let workspace = PackService.workspace(in: root)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: workspace.path))?.isEmpty ?? true)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func fragmentURLsReplaceTheFirstManifestJSON() throws {
        let fragment = PackFragment(id: "f", file: "f-x.db.gz", bytes: 1, sha256: "")
        let real = service(StubFetcher(status: 200))
        #expect(real.downloadURL(for: fragment).absoluteString
            == "https://github.com/SpencerSmithSite/council/releases/latest/download/f-x.db.gz")
        // Dart's replaceFirst: only the first occurrence, and a URL without one
        // is left as it is.
        let odd = service(StubFetcher(status: 200), manifestURL: URL(string: "https://h/manifest.json/manifest.json")!)
        #expect(odd.downloadURL(for: fragment).absoluteString == "https://h/f-x.db.gz/manifest.json")
        let none = service(StubFetcher(status: 200), manifestURL: URL(string: "https://h/catalogue")!)
        #expect(none.downloadURL(for: fragment).absoluteString == "https://h/catalogue")
    }

    @Test func timestampsLookLikeDartsToIso8601String() {
        let text = PackService.timestamp(Date(timeIntervalSince1970: 1_800_000_000.25))
        #expect(text.wholeMatch(of: /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.250/) != nil, "\(text)")
        let micro = PackService.timestamp(Date(timeIntervalSince1970: 1_800_000_000.123456))
        #expect(micro.wholeMatch(of: /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}/) != nil, "\(micro)")
    }
}

/// Answers every request with one status, or times out.
actor StubFetcher: PackFetcher {
    let status: Int
    let timesOut: Bool
    private(set) var requested: [URL] = []

    init(status: Int = 200, timesOut: Bool = false) {
        self.status = status
        self.timesOut = timesOut
    }

    func get(_ url: URL) async throws -> (status: Int, body: Data) {
        requested.append(url)
        if timesOut { throw PackFetcherError.timedOut }
        return (status, Data())
    }

    func download(_ url: URL, to destination: URL, progress: @Sendable (Int) -> Void) async throws -> Int {
        requested.append(url)
        if timesOut { throw PackFetcherError.timedOut }
        return status
    }
}
