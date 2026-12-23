// Ported from lib/src/services/packs/pack_manifest.dart.

import Foundation

/// One downloadable file: a disjoint slice of the corpus.
///
/// Fragments are never shown to the reader. They exist so that a body of text
/// is published exactly once no matter how many collections reference it.
public struct PackFragment: Equatable, Sendable, Decodable {
    public let id: String
    public let file: String
    /// Size of the compressed file. Drives progress and size display only; it
    /// is never compared with what was downloaded.
    public let bytes: Int
    /// SHA-256 of the compressed `.gz` bytes, lowercase hex.
    public let sha256: String
    public let sources: Int
    public let units: Int
    public let chunks: Int

    public init(id: String, file: String, bytes: Int, sha256: String, sources: Int = 0, units: Int = 0, chunks: Int = 0) {
        self.id = id
        self.file = file
        self.bytes = bytes
        self.sha256 = sha256
        self.sources = sources
        self.units = units
        self.chunks = chunks
    }

    private enum CodingKeys: String, CodingKey { case id, file, bytes, sha256, sources, units, chunks }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        file = try c.decode(String.self, forKey: .file)
        bytes = try c.decode(Int.self, forKey: .bytes)
        sha256 = try c.decode(String.self, forKey: .sha256)
        sources = try c.decodeIfPresent(Int.self, forKey: .sources) ?? 0
        units = try c.decodeIfPresent(Int.self, forKey: .units) ?? 0
        chunks = try c.decodeIfPresent(Int.self, forKey: .chunks) ?? 0
    }
}

/// How collections are grouped in the library.
public enum CollectionKind: String, Sendable, CaseIterable {
    case essential, era, author, tradition, scripture, commentary, other

    /// Anything unrecognised, or absent, is `other`, so a newer catalogue
    /// with a new grouping still loads.
    public init(raw: String) {
        self = CollectionKind(rawValue: raw) ?? .other
    }

    /// The order the library lists its groups in: the comparative baseline
    /// first, then broad periods, then traditions, then individual authors,
    /// then the commentary series.
    /// Someone opening it for the first time should meet "Creeds &
    /// Confessions" before a list of twenty patristic writers.
    ///
    /// `_grouped`'s `order` map in lib/src/screens/browse_screen.dart (Dart
    /// map literals iterate in insertion order).
    public static let libraryOrder: [CollectionKind] = [.essential, .scripture, .era, .tradition, .author, .commentary, .other]

    /// The heading the library gives this group, worded as Flutter words it.
    public var libraryHeading: String {
        switch self {
        case .essential: "Start here"
        case .scripture: "Scripture"
        case .era: "By period"
        case .tradition: "By tradition"
        case .author: "By author"
        case .commentary: "Commentaries"
        case .other: "More"
        }
    }
}

/// One heading of the library and the collections under it.
public struct CollectionGroup: Equatable, Sendable, Identifiable {
    public let kind: CollectionKind
    public let collections: [PackCollection]

    public var id: CollectionKind { kind }
    public var heading: String { kind.libraryHeading }

    /// `collections` grouped by kind in `CollectionKind.libraryOrder`, keeping
    /// the manifest's order within each group and leaving out empty groups.
    /// `_grouped` in lib/src/screens/browse_screen.dart.
    public static func grouping(_ collections: [PackCollection]) -> [CollectionGroup] {
        CollectionKind.libraryOrder.compactMap { kind in
            let members = collections.filter { $0.kind == kind }
            return members.isEmpty ? nil : CollectionGroup(kind: kind, collections: members)
        }
    }
}

/// What the reader actually chooses.
///
/// A collection owns no text — only a list of fragment ids — which is what
/// lets the same work belong to several. Augustine sits in "Augustine of
/// Hippo", "Church Fathers", "Nicene & Post-Nicene Writers" and "Catholic";
/// were those separate files he would be published four times over and
/// downloaded twice by anyone who took two of them.
///
/// (`Collection` in Dart; renamed because Swift's standard library owns that
/// name.)
public struct PackCollection: Hashable, Sendable, Decodable {
    public let id: String
    public let name: String
    public let description: String
    public let kind: CollectionKind
    public let fragments: [String]

    public init(id: String, name: String, description: String = "", kind: CollectionKind = .other, fragments: [String]) {
        self.id = id
        self.name = name
        self.description = description
        self.kind = kind
        self.fragments = fragments
    }

    private enum CodingKeys: String, CodingKey { case id, name, description, kind, fragments }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        kind = CollectionKind(raw: try c.decodeIfPresent(String.self, forKey: .kind) ?? "")
        fragments = try c.decode([String].self, forKey: .fragments)
    }

    /// Whether the library's search box finds this collection: `query`,
    /// trimmed, appears in the name or the description, ignoring case. An
    /// empty query matches everything.
    ///
    /// The description is searched as well as the name because a reader
    /// looking for the Westminster standards should find the pack that holds
    /// them without knowing it is called "Reformed & Presbyterian": the
    /// description is where the individual works are named. `_matching` in
    /// lib/src/screens/browse_screen.dart (`toLowerCase().contains`).
    public func matches(_ query: String) -> Bool {
        let needle = PackCatalogue.foldForSearch(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if needle.isEmpty { return true }
        return PackCatalogue.foldForSearch(name).contains(needle)
            || PackCatalogue.foldForSearch(description).contains(needle)
    }

    /// `matches`, or a work inside the collection has `query` in its title or
    /// author, as the bundled `catalogue` lists them: what the Collections
    /// search box uses, so a reader looking for the Westminster Confession, or
    /// for Wesley, finds the packs that hold them without knowing what those
    /// packs are called. (`_matching` in lib/src/screens/browse_screen.dart.)
    public func matches(_ query: String, in catalogue: PackCatalogue?) -> Bool {
        if matches(query) { return true }
        return !(catalogue?.works(in: id, matching: query).isEmpty ?? true)
    }
}

/// The published catalogue, for one specific corpus build.
public struct PackManifest: Equatable, Sendable, Decodable {
    /// The corpus these fragments were split from.
    ///
    /// Informational now. It moves whenever the corpus is rebuilt, which is not
    /// the question the app has to answer before merging — see `idSpace`.
    public let corpusVersion: Int

    /// Which assignment of row ids these fragments belong to.
    ///
    /// Fragments keep the ids they were given when they were built, and that is
    /// what makes them safe to merge without renumbering. What has to hold is
    /// that **no id a fragment carries already means something else on this
    /// device** — not that the fragment and the app were built together.
    ///
    /// Those came to the same thing while packs were gated on `corpusVersion`,
    /// and it cost more than it protected: every corpus change, however careful,
    /// was unreachable until the app itself was released again. A rebuild that
    /// only appends leaves every id already in the field meaning exactly what it
    /// meant, so its packs merge safely into an app built against the previous
    /// corpus. `tools/build_packs.py` proves that per build and only advances
    /// this number when a rebuild genuinely reassigns an id.
    public let idSpace: Int

    /// Which embedding model produced the vectors in these packs.
    ///
    /// Vectors from two models are not comparable — the similarity between them
    /// is noise, not a weaker signal — so a pack built with a different model
    /// than this app encodes queries with must be refused. The failure it
    /// prevents is silent: every count and checksum would still be correct and
    /// retrieval would simply start returning irrelevant passages.
    ///
    /// Nil on catalogues published before this was recorded, which all belong
    /// to the original model by definition.
    public let embeddingModel: String?

    public let fragments: [PackFragment]
    public let collections: [PackCollection]

    /// Fragments taken out of the library on purpose, such as a tradition
    /// that no longer meets the library's rules. Any copy a reader installed
    /// before is removed (`PackService.removeWithdrawn`). A fragment that is
    /// merely absent from `fragments` is left alone, so withdrawal is always
    /// said outright. Empty on catalogues that predate it.
    public let withdrawn: Set<String>

    /// Slugs of the traditions those fragments were filed under. Every
    /// fragment carries the whole tradition list, so the names would
    /// otherwise stay on the device (and come back with any older fragment)
    /// after their works are gone. Empty on catalogues that predate it.
    public let withdrawnTraditions: Set<String>

    public init(
        corpusVersion: Int,
        idSpace: Int,
        embeddingModel: String? = nil,
        fragments: [PackFragment],
        collections: [PackCollection],
        withdrawn: Set<String> = [],
        withdrawnTraditions: Set<String> = []
    ) {
        self.corpusVersion = corpusVersion
        self.idSpace = idSpace
        self.embeddingModel = embeddingModel
        self.fragments = fragments
        self.collections = collections
        self.withdrawn = withdrawn
        self.withdrawnTraditions = withdrawnTraditions
    }

    private enum CodingKeys: String, CodingKey { case corpusVersion, idSpace, embeddingModel, fragments, collections, withdrawn, withdrawnTraditions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        corpusVersion = try c.decode(Int.self, forKey: .corpusVersion)
        // Absent from catalogues published before packs were decoupled from app
        // releases. Those all belong to the first id space by definition — it
        // was numbered 1 at the build where the ledger began.
        idSpace = try c.decodeIfPresent(Int.self, forKey: .idSpace) ?? 1
        embeddingModel = try c.decodeIfPresent(String.self, forKey: .embeddingModel)
        fragments = try c.decode([PackFragment].self, forKey: .fragments)
        collections = try c.decode([PackCollection].self, forKey: .collections)
        withdrawn = Set(try c.decodeIfPresent([String].self, forKey: .withdrawn) ?? [])
        withdrawnTraditions = Set(try c.decodeIfPresent([String].self, forKey: .withdrawnTraditions) ?? [])
    }

    /// Parse a published `manifest.json`.
    ///
    /// Throws on anything malformed rather than yielding an empty catalogue:
    /// nothing would render as "no content is published yet", which is
    /// indistinguishable from a healthy empty library.
    public static func parse(_ body: Data) throws -> PackManifest {
        try JSONDecoder().decode(PackManifest.self, from: body)
    }

    public static func parse(_ body: String) throws -> PackManifest {
        try parse(Data(body.utf8))
    }

    /// Whether these packs' vectors can be used by an app encoding queries with
    /// `localModel`. Older catalogues carry no identity and are trusted, because
    /// they predate any model change.
    public func embeddingsCompatible(with localModel: String) -> Bool {
        embeddingModel == nil || embeddingModel == localModel
    }

    /// The first fragment with this id, as Dart's linear search returns.
    public func fragment(_ id: String) -> PackFragment? {
        fragments.first { $0.id == id }
    }

    /// The collection with this id, if the catalogue lists it.
    public func collection(_ id: String) -> PackCollection? {
        collections.first { $0.id == id }
    }

    /// The fragments of `collection` that installing or updating it would
    /// download: those not on the device, and those there in another version.
    /// `fragmentsToFetch` in Dart.
    ///
    /// `installed` is `PackService.installedFragmentChecksums()`: fragment id
    /// to the checksum it was installed from, nil for a copy installed before
    /// checksums were recorded, which can't be shown to be current and so
    /// counts as another version. This is the rule `PackService.install`
    /// follows, so what is quoted is what is fetched. A fragment the catalogue
    /// doesn't list is left out: there is nothing to fetch it from.
    public func fragmentsToFetch(_ collection: PackCollection, installed: [String: String?]) -> Set<String> {
        Set(collection.fragments.filter { id in
            guard let offered = fragment(id) else { return false }
            return (installed[id] ?? nil) != offered.sha256
        })
    }

    /// The download those fragments come to.
    public func bytes(of fragmentIDs: Set<String>) -> Int {
        fragmentIDs.reduce(0) { $0 + (fragment($1)?.bytes ?? 0) }
    }

    /// What installing `collection` would actually cost, given what is already
    /// on the device.
    ///
    /// Not a fixed property of the collection: someone who already has "Church
    /// Fathers" pays nothing for "Augustine of Hippo", and the library should
    /// say so rather than quoting a download it will not perform.
    public func bytesToInstall(_ collection: PackCollection, installed: [String: String?]) -> Int {
        bytes(of: fragmentsToFetch(collection, installed: installed))
    }

    /// Installed fragments this catalogue now offers in a different version.
    /// `staleFragments` in Dart.
    ///
    /// `installedChecksums` is `PackService.installedFragmentChecksums()`:
    /// fragment id to the checksum it was installed from, nil for a copy
    /// installed before checksums were recorded (which can't be shown to be
    /// current, so it counts as stale, as `PackService.install` treats it). A
    /// fragment the catalogue no longer lists is left alone.
    public func staleFragments(installedChecksums: [String: String?]) -> Set<String> {
        var stale: Set<String> = []
        for (id, checksum) in installedChecksums {
            if let offered = fragment(id), offered.sha256 != checksum { stale.insert(id) }
        }
        return stale
    }

    /// A size as the library shows it: "10.0 MB", "41 KB", "512 B".
    ///
    /// `formatBytes` in Dart. One decimal place for megabytes, whole kilobytes
    /// rounded half away from zero, as Dart's `toStringAsFixed(1)` and
    /// `round()` do.
    public static func formatBytes(_ bytes: Int) -> String {
        let mb = 1024 * 1024
        if bytes >= mb { return String(format: "%.1f MB", Double(bytes) / Double(mb)) }
        if bytes >= 1024 { return "\(Int((Double(bytes) / 1024).rounded())) KB" }
        return "\(bytes) B"
    }
}
