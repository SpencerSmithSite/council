import Foundation

/// A work the reader has had open, and where: what Home's "Continue reading"
/// and "Recently" are made of (Flutter's `RecentReading`).
public struct RecentReading: Sendable, Hashable, Identifiable {
    public let sourceID: Int
    /// The work's title, kept so Home can list it without a database query.
    public let title: String
    /// The work's author, if it has one, kept for Home's Recently rows. Nil
    /// in entries written before it was recorded.
    public let author: String?
    /// The section that was open ("Romans 8"), if it had a title.
    public let section: String?
    /// The section's index in the work's running order, as
    /// `ReadingPositionStore` keeps it.
    public let index: Int
    public let at: Date

    public var id: Int { sourceID }

    public init(sourceID: Int, title: String, author: String? = nil, section: String?, index: Int,
                at: Date = .now) {
        self.sourceID = sourceID
        self.title = title
        self.author = author.flatMap { $0.isEmpty ? nil : $0 }
        self.section = section
        self.index = index
        self.at = at
    }

    var json: [String: Any] {
        var out: [String: Any] = [
            "sourceId": sourceID,
            "title": title,
            "index": index,
            "at": Int((at.timeIntervalSince1970 * 1000).rounded()),
        ]
        if let author { out["author"] = author }
        if let section { out["section"] = section }
        return out
    }

    init?(json raw: Any) {
        guard let raw = raw as? [String: Any],
              let id = raw["sourceId"] as? Int,
              let title = raw["title"] as? String,
              let index = raw["index"] as? Int,
              let at = raw["at"] as? Int
        else { return nil }
        self.init(sourceID: id, title: title, author: raw["author"] as? String,
                  section: raw["section"] as? String, index: index,
                  at: Date(timeIntervalSince1970: Double(at) / 1000))
    }
}

/// The works most recently read, newest first, one entry per work.
///
/// Stored under `recent_reading` as a JSON array in a string, exactly as the
/// Flutter app's `RecentReadingStore` writes it, so the Phase 7 migration
/// carries it across. Malformed entries are skipped rather than failing the
/// list.
public struct RecentReadingStore: Sendable {
    public static let key = "recent_reading"
    public static let limit = 8

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func entries() -> [RecentReading] {
        Self.decode(defaults.string(forKey: Self.key))
    }

    /// `recent` less the works `inLibrary` says the library no longer holds:
    /// a collection removed, or a work withdrawn from the library, would
    /// otherwise be offered under Continue reading and open on nothing. Only
    /// a filter on what is shown: the history keeps them, so a work comes
    /// back if its collection is installed again. `RecentReadingStore.held`
    /// in Dart.
    public static func held(
        _ recent: [RecentReading],
        inLibrary: @Sendable (Int) async -> Bool
    ) async -> [RecentReading] {
        var kept: [RecentReading] = []
        for entry in recent where await inLibrary(entry.sourceID) {
            kept.append(entry)
        }
        return kept
    }

    /// Puts `entry` first, replacing any earlier entry for the same work.
    public func note(_ entry: RecentReading) {
        let list = ([entry] + entries().filter { $0.sourceID != entry.sourceID }).prefix(Self.limit)
        guard let data = try? JSONSerialization.data(withJSONObject: list.map(\.json)),
              let text = String(data: data, encoding: .utf8)
        else { return }
        defaults.set(text, forKey: Self.key)
    }

    static func decode(_ stored: String?) -> [RecentReading] {
        guard let data = stored?.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        return raw.compactMap(RecentReading.init(json:))
    }
}
