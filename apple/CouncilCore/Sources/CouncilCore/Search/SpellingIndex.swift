import GRDB

/// A disposable, contentless FTS index of only passages whose spelling folds.
/// The original index continues to serve literal matches. No corpus row moves.
public enum SpellingIndex {
    public static func prepare(_ db: Database) throws {
        guard try db.tableExists("content_units") else { return }
        try db.execute(sql: "CREATE TABLE IF NOT EXISTS spelling_index_state (version INTEGER NOT NULL)")
        let version = try Int.fetchOne(db, sql: "SELECT version FROM spelling_index_state")
        if version == SearchSpelling.version, try db.tableExists("spelling_fts") { return }
        try db.execute(sql: "DROP TABLE IF EXISTS spelling_fts")
        try db.execute(sql: "CREATE VIRTUAL TABLE spelling_fts USING fts5(content, title, variants, content='')")
        try add(db)
        try db.execute(sql: "DELETE FROM spelling_index_state")
        try db.execute(sql: "INSERT INTO spelling_index_state VALUES(?)", arguments: [SearchSpelling.version])
    }

    public static func add(_ db: Database, where predicate: String = "1",
                           arguments: StatementArguments = []) throws {
        guard try db.tableExists("spelling_fts") else { return }
        var after = -1
        while true {
            var args: StatementArguments = [SearchSpelling.indexMatch, after]
            args += arguments
            let rows = try Row.fetchAll(db, sql: "SELECT u.id, u.content, u.title FROM content_units u JOIN content_fts f ON f.rowid = u.id WHERE content_fts MATCH ? AND u.id > ? AND (\(predicate)) ORDER BY u.id LIMIT 200", arguments: args)
            if rows.isEmpty { break }
            for row in rows {
                let content: String = row["content"] ?? ""
                let title: String = row["title"] ?? ""
                let folded = SearchSpelling.normalize(content)
                let foldedTitle = SearchSpelling.normalize(title)
                if folded != content || foldedTitle != title {
                    try db.execute(sql: "INSERT INTO spelling_fts(rowid, content, title, variants) VALUES(?, ?, ?, ?)",
                                   arguments: [row["id"] as Int, folded, foldedTitle, SearchSpelling.variantWords(content + " " + title)])
                }
            }
            after = rows.last!["id"]
        }
    }

    /// Read the indexed tokens before a pack's original units are deleted.
    public static func remove(_ db: Database, where predicate: String,
                              arguments: StatementArguments) throws {
        guard try db.tableExists("spelling_fts") else { return }
        let rows = try Row.fetchAll(db, sql: "SELECT u.id, u.content, u.title FROM content_units u JOIN spelling_fts f ON f.rowid = u.id WHERE \(predicate)", arguments: arguments)
        for row in rows {
            let content: String = row["content"] ?? ""
            let title: String = row["title"] ?? ""
            try db.execute(sql: "INSERT INTO spelling_fts(spelling_fts, rowid, content, title, variants) VALUES('delete', ?, ?, ?, ?)",
                           arguments: [row["id"] as Int, SearchSpelling.normalize(content), SearchSpelling.normalize(title), SearchSpelling.variantWords(content + " " + title)])
        }
    }

    /// Reciprocal rank, without comparing BM25 from differently sized indexes.
    static func fuse(_ rankings: [[ContentUnitRow]], limit: Int) -> [ContentUnitRow] {
        if rankings.count == 1 { return rankings[0] }
        var scores: [Int: Double] = [:]
        var rows: [Int: ContentUnitRow] = [:]
        for ranking in rankings {
            for (index, row) in ranking.enumerated() {
                if rows[row.id] == nil { rows[row.id] = row }
                scores[row.id, default: 0] += 1 / Double(60 + index + 1)
            }
        }
        return scores.keys.sorted { a, b in
            scores[a] == scores[b] ? a < b : scores[a]! > scores[b]!
        }.prefix(limit).compactMap { rows[$0] }
    }
}
