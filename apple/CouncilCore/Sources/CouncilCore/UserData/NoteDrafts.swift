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
    /// One write of an editor's: the words, and the time it gives the note as
    /// its last change. Together they tell it from a write of the same words
    /// by another window.
    struct Write: Codable, Sendable, Equatable {
        let body: String
        let stamp: String

        init(body: String, stamp: String = DartDateTime.string(from: Date())) {
            self.body = body
            self.stamp = stamp
        }
    }

    /// Whose words these are: each editor has one draft of its own, so that one
    /// window closing can't drop or replace what another window kept.
    public let id: String
    public let noteID: Int
    /// The words, trimmed as they are stored.
    public let body: String
    /// The stored words these were typed over, trimmed. If the note says
    /// anything else by now, someone has written in it since, and these don't
    /// replace it. Nil to replace whatever is there.
    public let base: String?
    /// The time the note had as `base` was read or written by this editor. The
    /// same words at another time are another window's as well, and stay. Nil
    /// in a draft from before this was kept: see `follows`.
    let baseStamp: String?
    /// The editor's own earlier writes that were still under way when these
    /// words were kept. If the note is as one of those left it, nobody else
    /// wrote it: the write got there and the reader had already taken it back,
    /// by typing on or by clearing the note. Nil in a draft from before this
    /// was kept, which then replaces nothing but its `base`.
    let writes: [Write]?

    let contentUnitId: Int?
    let unplaced: Int
    let charStart: Int?
    let charEnd: Int?
    let quote: String?
    let sourceTitle: String?
    let unitTitle: String?
    let reference: String?

    public init(id: String = UUID().uuidString, note: Note, body: String, base: String?) {
        self.init(id: id, note: note, body: body, base: base, baseStamp: nil, writes: [])
    }

    init(id: String = UUID().uuidString, note: Note, body: String, base: String?, baseStamp: String? = nil,
         writes: [Write]) {
        self.id = id
        noteID = note.id
        self.body = body
        self.base = base
        self.baseStamp = baseStamp
        self.writes = writes.isEmpty ? nil : writes
        contentUnitId = note.contentUnitId
        unplaced = note.unplaced ? 1 : note.needsPlacement ? 2 : 0
        charStart = note.charStart
        charEnd = note.charEnd
        quote = note.quote
        sourceTitle = note.sourceTitle
        unitTitle = note.unitTitle
        reference = note.reference
    }

    /// Whether these words were typed over `stored`, last changed at `stamp`, so
    /// may take its place.
    func follows(_ stored: String, stamp: String) -> Bool {
        if base == nil { return true }
        if base == stored {
            // Nothing to take the place of.
            if stored.isEmpty || baseStamp == stamp { return true }
            // Whose the stored words are isn't known of an earlier version's
            // draft: it changes them, as it always did, but doesn't clear them.
            if baseStamp == nil, !body.isEmpty { return true }
        }
        return writes?.contains(Write(body: stored, stamp: stamp)) == true
    }
}

/// The drafts waiting, in preferences: a second place to write when the first
/// one won't take them. Several for a note when several editors had it open.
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

    /// The drafts of one note, the latest kept last.
    public func drafts(for noteID: Int) -> [NoteDraft] {
        all().filter { $0.noteID == noteID }
    }

    /// Keeps `draft` in place of the one with its id, and of `others`, whose
    /// words it took up.
    public func keep(_ draft: NoteDraft, replacing others: [NoteDraft] = []) {
        store(all().filter { $0.id != draft.id && !others.contains($0) } + [draft])
    }

    /// Lets go of these, exactly: one that says something else by now stays.
    public func remove(_ gone: [NoteDraft]) {
        let drafts = all()
        let kept = drafts.filter { !gone.contains($0) }
        if kept.count != drafts.count { store(kept) }
    }

    /// Lets go of one editor's own draft.
    public func remove(id: String) {
        remove(all().filter { $0.id == id })
    }

    /// Lets go of every draft of a note the reader has deleted.
    public func removeAll(for noteID: Int) {
        remove(drafts(for: noteID))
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
    ///
    /// A note that was deleted is made again where its draft says it was, which
    /// may be a passage that has since moved or gone, so `migrations` are run
    /// again after. They change nothing that is already in its place.
    public func recover(in store: AnnotationStore, placedBy migrations: UnitIdMigrations,
                        bookmarks: BookmarkStore) async throws {
        let waiting = all()
        guard !waiting.isEmpty else { return }
        for draft in waiting {
            if (try? await store.save(draft)) != nil { remove([draft]) }
        }
        try await migrations.apply(to: store.database, bookmarks: bookmarks)
    }
}

extension AnnotationStore {
    /// Writes `draft` into its note and returns it. A note that has been
    /// deleted is made again, with its quotation, because an update of a note
    /// that isn't there writes nothing and would pass for saved. Nil, with
    /// nothing written, when the note has been written in since the draft was
    /// begun.
    ///
    /// It is made again under its own id, which SQLite gives to no other note
    /// (the table is AUTOINCREMENT). So whatever else is waiting for that note,
    /// a later write or a draft kept for the next launch, finds this one rather
    /// than making a second.
    ///
    /// One transaction, so nothing comes between looking and writing.
    public func save(_ draft: NoteDraft) async throws -> Note? {
        try await save(draft, as: nil)
    }

    /// `write` is the editor's own record of this write, whose time the note is
    /// given. Where another window has saved the same words already, the note
    /// is given a time that is in neither's record: they are both's, and
    /// neither may take them away as only its own. So it is for a draft that
    /// says what another window has saved.
    func save(_ draft: NoteDraft, as write: NoteDraft.Write?) async throws -> Note? {
        let now = DartDateTime.string(from: Date())
        let stamp = write?.stamp ?? now
        return try await database.queue.write { db in
            func read(_ id: Int) throws -> Note? {
                try Row.fetchOne(db, sql: "SELECT * FROM notes WHERE id = ?", arguments: [id]).map(Note.init(row:))
            }
            guard let note = try read(draft.noteID) else {
                try db.execute(sql: """
                    INSERT INTO notes (id, content_unit_id, char_start, char_end, quote, body,
                                       source_title, unit_title, reference, created_at, updated_at, unplaced)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [draft.noteID, draft.contentUnitId, draft.charStart, draft.charEnd, draft.quote,
                                     draft.body, draft.sourceTitle, draft.unitTitle, draft.reference, stamp, stamp,
                                     draft.unplaced])
                return try read(draft.noteID)
            }
            let stored = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let changed = DartDateTime.string(from: note.updatedAt)
            if stored == draft.body {
                let isOwn = write.map { $0.stamp == changed } ?? draft.follows(stored, stamp: changed)
                if isOwn || stored.isEmpty { return note }
                try db.execute(sql: "UPDATE notes SET updated_at = ? WHERE id = ?", arguments: [now, note.id])
                return try read(note.id)
            }
            guard draft.follows(stored, stamp: changed) else { return nil }
            try db.execute(sql: "UPDATE notes SET body = ?, updated_at = ? WHERE id = ?",
                           arguments: [draft.body, stamp, note.id])
            return try read(note.id)
        }
    }

    /// Deletes a note that was made and left with nothing in it. `erased` is
    /// what the editor had saved before the reader cleared it, and `stamp` the
    /// time that gave the note; one that says anything else, or says it at
    /// another time, was written in by something else, and stays.
    public func discardEmptyNote(id: Int, erased: String = "", stamp: String = "") async throws {
        try await database.queue.write { db in
            guard let note = try Row.fetchOne(db, sql: "SELECT * FROM notes WHERE id = ?", arguments: [id])
                .map(Note.init(row:)) else { return }
            let stored = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let changed = DartDateTime.string(from: note.updatedAt)
            guard stored.isEmpty || stored == erased && changed == stamp else { return }
            try db.execute(sql: "DELETE FROM notes WHERE id = ?", arguments: [id])
        }
    }
}
