// Words typed in a note that aren't in the reader's database yet, kept where
// a failing database can't lose them. Flutter keeps its editor open until the
// write is acknowledged (lib/src/screens/note_editor_screen.dart); a Mac
// window, or a sheet closed by the system, can go away at any moment, so here
// the words are kept first and the screen may go.

import Foundation
import GRDB

/// What was typed in one note, and enough of the note to make it again should
/// it have been deleted meanwhile.
public struct NoteDraft: Codable, Sendable, Equatable {
    public let noteID: Int
    /// The words, trimmed as they are stored.
    public let body: String
    /// The stored words these were typed over, trimmed. If the note says
    /// anything else by now, someone has written in it since, and these don't
    /// replace it. Nil to replace whatever is there.
    public let base: String?

    let contentUnitId: Int?
    let unplaced: Int
    let charStart: Int?
    let charEnd: Int?
    let quote: String?
    let sourceTitle: String?
    let unitTitle: String?
    let reference: String?

    public init(note: Note, body: String, base: String?) {
        noteID = note.id
        self.body = body
        self.base = base
        contentUnitId = note.contentUnitId
        unplaced = note.unplaced ? 1 : note.needsPlacement ? 2 : 0
        charStart = note.charStart
        charEnd = note.charEnd
        quote = note.quote
        sourceTitle = note.sourceTitle
        unitTitle = note.unitTitle
        reference = note.reference
    }
}

/// The drafts waiting, in preferences: a second place to write when the first
/// one won't take them. One for each note.
///
/// `Sendable` for the reason `BookmarkStore` is.
public struct NoteDrafts: Sendable {
    static let key = "note_drafts"

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func all() -> [NoteDraft] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([NoteDraft].self, from: data)) ?? []
    }

    public func draft(for noteID: Int) -> NoteDraft? {
        all().first { $0.noteID == noteID }
    }

    public func keep(_ draft: NoteDraft) {
        store(all().filter { $0.noteID != draft.noteID } + [draft])
    }

    /// Lets go of a note's draft; with `body`, only if that is what it says,
    /// so that saving some words never drops later ones.
    public func remove(_ noteID: Int, saying body: String? = nil) {
        let drafts = all()
        let kept = drafts.filter { $0.noteID != noteID || (body != nil && $0.body != body) }
        if kept.count != drafts.count { store(kept) }
    }

    private func store(_ drafts: [NoteDraft]) {
        if drafts.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(drafts) {
            defaults.set(data, forKey: Self.key)
        }
    }

    /// Saves what an earlier run couldn't. For launch, once the reader's
    /// database is open. A draft whose note has been written in since stays,
    /// for the editor to offer when that note is next opened.
    public func recover(in store: AnnotationStore) async {
        for draft in all() {
            if (try? await store.save(draft)) != nil {
                remove(draft.noteID, saying: draft.body)
            }
        }
    }
}

extension AnnotationStore {
    /// Writes `draft` into its note and returns the note it is in: the same
    /// one or, where that has been deleted, a new one with the same quotation,
    /// because an update of a note that isn't there writes nothing and would
    /// pass for saved. Nil, with nothing written, when the note has been
    /// written in since the draft was begun.
    ///
    /// One transaction, so nothing comes between looking and writing, and two
    /// tries can't both find the note missing.
    public func save(_ draft: NoteDraft) async throws -> Note? {
        let stamp = DartDateTime.string(from: Date())
        return try await database.queue.write { db in
            func read(_ id: Int) throws -> Note? {
                try Row.fetchOne(db, sql: "SELECT * FROM notes WHERE id = ?", arguments: [id]).map(Note.init(row:))
            }
            guard let note = try read(draft.noteID) else {
                try db.execute(sql: """
                    INSERT INTO notes (content_unit_id, char_start, char_end, quote, body,
                                       source_title, unit_title, reference, created_at, updated_at, unplaced)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [draft.contentUnitId, draft.charStart, draft.charEnd, draft.quote, draft.body,
                                     draft.sourceTitle, draft.unitTitle, draft.reference, stamp, stamp, draft.unplaced])
                return try read(Int(db.lastInsertedRowID))
            }
            let stored = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if stored == draft.body { return note }
            if let base = draft.base, stored != base { return nil }
            try db.execute(sql: "UPDATE notes SET body = ?, updated_at = ? WHERE id = ?",
                           arguments: [draft.body, stamp, note.id])
            return try read(note.id)
        }
    }

    /// Deletes a note that was made and never written in, unless it says
    /// something by now.
    public func discardEmptyNote(id: Int) async throws {
        try await database.queue.write { db in
            guard let body = try String.fetchOne(db, sql: "SELECT body FROM notes WHERE id = ?", arguments: [id]),
                  body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            try db.execute(sql: "DELETE FROM notes WHERE id = ?", arguments: [id])
        }
    }
}
