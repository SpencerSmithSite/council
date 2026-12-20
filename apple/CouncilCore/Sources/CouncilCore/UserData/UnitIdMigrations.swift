import Foundation
import GRDB

/// Maps carried by the app release. Older maps stay in the bundle so readers
/// who skip a release can move through each id space in order.
public struct UnitIdMigrations: Sendable {
    private struct File: Decodable {
        let transitions: [Transition]
    }

    private struct Transition: Decodable {
        let fromIdSpace: Int
        let toIdSpace: Int
        let units: [Move]
    }

    private struct Move: Decodable, Sendable {
        let oldId: Int
        let newId: Int?
        let work: String
        let newWork: String?
        var destinationWork: String { newWork ?? work }
    }

    public enum InvalidMap: Error {
        case idSpace, unitIDs
    }

    private let maps: [[Int: Move]]
    public let corpusIdSpace: Int?

    public init(data: Data, idSpace: Int) throws {
        let transitions = try JSONDecoder().decode(File.self, from: data).transitions
        var maps: [[Int: Move]] = []
        var lastSpace = 0
        for transition in transitions {
            let from = transition.fromIdSpace, to = transition.toIdSpace
            guard from > 0, from >= lastSpace, to > from, to - from == 1, to <= idSpace else {
                throw InvalidMap.idSpace
            }
            lastSpace = to
            var moves: [Int: Move] = [:]
            var destinations = Set<Int>()
            for move in transition.units {
                guard move.oldId > 0, moves[move.oldId] == nil else { throw InvalidMap.unitIDs }
                if let target = move.newId {
                    guard target > move.oldId, destinations.insert(target).inserted else {
                        throw InvalidMap.unitIDs
                    }
                }
                moves[move.oldId] = move
            }
            guard destinations.isDisjoint(with: moves.keys) else { throw InvalidMap.unitIDs }
            maps.append(moves)
        }
        self.maps = maps
        corpusIdSpace = maps.isEmpty ? nil : idSpace
    }

    /// An interruption can leave the database ahead of the preferences.
    /// Retrying is safe because each destination is beyond the old ids and a
    /// bookmark is archived before its preference entry is removed.
    ///
    /// A non-empty work title is checked because older corpora could reuse
    /// a unit ID for another work. A title mismatch may also be a rename.
    /// In either case keep the saved entry under its original title in Unplaced.
    public func apply(to database: UserDatabase, bookmarks: BookmarkStore) async throws {
        for moves in maps {
            let plan = bookmarkPlan(bookmarks.migrationJSON, moves: moves)
            try await database.queue.write { db in
                for table in ["highlights", "notes"] {
                    let ids = try Int.fetchAll(db, sql: """
                        SELECT DISTINCT content_unit_id FROM \(table)
                        WHERE unplaced != 1 AND content_unit_id IS NOT NULL
                        """)
                    for id in ids {
                        guard let move = moves[id] else { continue }
                        if let target = move.newId {
                            try db.execute(sql: """
                                UPDATE \(table) SET content_unit_id = ?, unplaced = 2,
                                  source_title = ?
                                WHERE content_unit_id = ? AND unplaced != 1
                                  AND (source_title IS NULL OR source_title IN ('', ?))
                                """, arguments: [target, move.destinationWork, id, move.work])
                        }
                        try db.execute(sql: """
                            UPDATE \(table) SET unplaced = 1,
                              source_title = coalesce(nullif(source_title, ''), ?)
                            WHERE content_unit_id = ? AND unplaced != 1
                            """, arguments: [move.work, id])
                    }
                }
                for item in plan.unplaced {
                    try db.execute(sql: """
                        INSERT OR IGNORE INTO unplaced_bookmarks
                        (content_unit_id, title, source_title, preview, added_at) VALUES (?, ?, ?, ?, ?)
                        """, arguments: [item.bookmark.contentId, item.bookmark.title, item.work,
                                         item.bookmark.preview, item.addedAt])
                }
            }
            if let active = plan.active {
                bookmarks.storeMigrationJSON(active)
            }
        }
    }

    private func bookmarkPlan(_ json: String?, moves: [Int: Move])
        -> (active: String?, unplaced: [(bookmark: Bookmark, work: String, addedAt: String)]) {
        guard let json, case .array(let entries)? = try? OrderedJSON.parse(Data(json.utf8)) else {
            return (nil, [])
        }
        var occupied = Set(entries.compactMap(Bookmark.init(json:)).map(\.contentId))
        var active: [OrderedJSON] = []
        var unplaced: [(Bookmark, String, String)] = []
        var changed = false
        for entry in entries {
            guard let bookmark = Bookmark(json: entry), let move = moves[bookmark.contentId],
                  case .object(let fields) = entry, case .string(let addedAt)? = entry["addedAt"] else {
                active.append(entry)
                continue
            }
            changed = true
            if let target = move.newId,
               bookmark.source.isEmpty || bookmark.source == move.work,
               occupied.insert(target).inserted {
                active.append(.object(fields.map {
                    switch $0.key {
                    case "contentId": ($0.key, .int(target))
                    case "source": ($0.key, .string(move.destinationWork))
                    default: $0
                    }
                }))
            } else {
                unplaced.append((bookmark, bookmark.source.isEmpty ? move.work : bookmark.source, addedAt))
            }
        }
        return (changed ? OrderedJSON.array(active).migrationJSON : nil, unplaced)
    }
}

// Keep unrelated entries intact, including entries this version cannot read.
private extension OrderedJSON {
    var migrationJSON: String {
        switch self {
        case .null: "null"
        case .bool(let value): value ? "true" : "false"
        case .int(let value): String(value)
        case .double(let value): String(value)
        case .string(let value): DartJSON.quoted(value)
        case .array(let entries): "[" + entries.map(\.migrationJSON).joined(separator: ",") + "]"
        case .object(let fields):
            "{" + fields.map { DartJSON.quoted($0.key) + ":" + $0.value.migrationJSON }.joined(separator: ",") + "}"
        }
    }
}
