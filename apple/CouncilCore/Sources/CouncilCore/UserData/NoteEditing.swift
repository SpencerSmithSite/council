// What the note editor does with what is typed, apart from how it looks:
// `NoteEditorView` in the app shows it. Here so that it can be tested.

import Foundation
import Observation
import os

/// One note being written in.
///
/// The words are saved as they are typed. They count as saved only once the
/// database has them, and until then nothing on this side forgets them: words
/// still unsaved as the screen goes away are kept in `NoteDrafts` first.
///
/// The writes of one editor wait for each other, so an older body can't land
/// on top of a newer one. Each says which stored words it was typed over, so
/// it can't land on top of another window's either.
@Observable @MainActor
public final class NoteEditing {
    public enum Phase: Equatable, Sendable {
        case loading
        case editing
        /// Deleted here or elsewhere, or never existed.
        case missing
        /// The database didn't answer, which says nothing about the note.
        case unreadable
    }

    public enum Problem: Equatable, Sendable {
        /// The last write failed: what is on screen is only on screen.
        case notSaved
        /// Another window wrote in the note after these words were begun.
        case changedElsewhere
    }

    public private(set) var phase = Phase.loading
    public private(set) var note: Note?
    /// The field, as typed. What is stored is trimmed.
    public var text = ""
    public private(set) var problem: Problem?
    /// Words typed here another time that were never saved, when the note has
    /// been written in since: the reader chooses what becomes of them.
    public private(set) var earlier: String?

    @ObservationIgnored private var store: AnnotationStore?
    @ObservationIgnored private let drafts: NoteDrafts
    /// This editor's own draft: another window's is not touched from here.
    @ObservationIgnored private let draftID = UUID().uuidString
    /// Earlier drafts whose words are in the field, so they go as it is saved.
    @ObservationIgnored private var takenUp: [NoteDraft] = []
    /// Earlier drafts whose words are in `earlier`, until the reader decides.
    @ObservationIgnored private var undecided: [NoteDraft] = []
    /// The wait before the first retry; later ones wait longer.
    @ObservationIgnored private let retryPause: Duration
    /// The trimmed body as last known to be stored.
    @ObservationIgnored private var savedBody = ""
    /// The time the note had as `savedBody` was read, or was given by the write
    /// of it. Where the note says the same at another time, another window has
    /// saved those words too, and they aren't this one's to take away.
    @ObservationIgnored private var savedStamp = ""
    /// The writes under way, in turn; the last is what the note will say.
    @ObservationIgnored private var pending: [NoteDraft.Write] = []
    private var pendingBody: String? { pending.last?.body }
    /// Counts the writes begun, so each can tell whether it is the latest.
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private var writing: Task<Void, Never>?
    /// The words last left behind are in this editor's own draft, which has to
    /// follow each write until the last of them is in the database.
    @ObservationIgnored private var isKept = false
    /// The draft the field opened with, which an earlier editor may still be
    /// saving.
    @ObservationIgnored private var restored: String?
    /// The note was empty when opened, and nothing but this editor has written
    /// in it since, which is what lets it go again if it is left empty.
    @ObservationIgnored private var openedEmpty = false
    /// Set as the note is deleted from here, so that nothing puts it back.
    @ObservationIgnored private var deleted = false

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Notes")

    public init(drafts: NoteDrafts = NoteDrafts(), retryPause: Duration = .seconds(1)) {
        self.drafts = drafts
        self.retryPause = retryPause
    }

    private var body: String { Self.trimmed(text) }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the field holds words the database doesn't.
    public var isUnsaved: Bool { phase == .editing && body != savedBody }

    // MARK: - Opening

    /// Reads the note. Only the first time, or after a read that failed: once
    /// editing, the field is the truth, and re-reading would move the cursor.
    public func load(id: Int, from store: AnnotationStore) async {
        guard phase == .loading || phase == .unreadable else { return }
        self.store = store
        let found: Note?
        do {
            found = try await store.note(id: id)
        } catch {
            Self.logger.error("Reading a note failed: \(String(describing: error), privacy: .public)")
            if phase == .loading { phase = .unreadable }
            return
        }
        guard phase == .loading || phase == .unreadable else { return }
        guard let found else {
            phase = .missing
            return
        }
        note = found
        text = found.body
        know(found)
        openedEmpty = savedBody.isEmpty
        offerDrafts(of: found)
        phase = .editing
    }

    /// Takes what the note says as what these words are typed over.
    private func know(_ note: Note) {
        savedBody = Self.trimmed(note.body)
        savedStamp = DartDateTime.string(from: note.updatedAt)
    }

    /// Puts back words kept for this note and never saved: in the field, where
    /// they were typed over what the note still says, or beside it.
    private func offerDrafts(of note: Note) {
        var waiting = drafts.drafts(for: note.id)
        let same = waiting.filter { $0.body == savedBody }
        waiting.removeAll { $0.body == savedBody }
        // Another window typed the very words the note has. They are its words
        // too, so no other draft takes their place unasked.
        let isShared = !savedBody.isEmpty && !same.isEmpty
        if !isShared,
           let latest = waiting.lastIndex(where: { $0.base != nil && $0.follows(savedBody, stamp: savedStamp) }) {
            let draft = waiting.remove(at: latest)
            text = draft.body
            restored = draft.body
            takenUp = [draft]
        }
        // Nothing to offer in a note cleared before someone wrote in it again.
        drafts.remove(waiting.filter(\.body.isEmpty))
        undecided = waiting.filter { !$0.body.isEmpty }
        earlier = undecided.isEmpty ? nil : undecided.map(\.body).joined(separator: "\n\n")
        // Kept until the reader decides, in case that is after a launch.
        if isShared, earlier != nil { undecided += same } else { drafts.remove(same) }
    }

    /// The reader's database changed: the note may have been deleted or
    /// written in by another window.
    public func storeChanged() async {
        guard phase == .editing, pendingBody == nil, let store, let id = note?.id else { return }
        let found: Note?
        do { found = try await store.note(id: id) } catch { return }
        // A write begun meanwhile sees for itself.
        guard phase == .editing, pendingBody == nil, note?.id == id else { return }
        guard let found else {
            // Unsaved words outlive the note: saving them makes it again.
            if isUnsaved { save() } else { phase = .missing }
            return
        }
        let stored = Self.trimmed(found.body)
        guard stored != savedBody else { return }
        if stored == restored {
            know(found)
            openedEmpty = false
            if problem == .changedElsewhere { problem = nil }
        } else if stored == body {
            // Typed here as well: saved from here too, so that the other
            // window can't clear them away as only its own.
            openedEmpty = false
            save()
        } else if !isUnsaved {
            know(found)
            text = found.body
            openedEmpty = false
        } else {
            problem = .changedElsewhere
        }
    }

    // MARK: - Saving

    /// Writes the body if it has changed. The write outlives the screen.
    ///
    /// `retries` more tries follow a failure, further apart each time, for
    /// when the screen is going away and there is no one left to press Try
    /// Again. A write under way may have no tries left, so then the same words
    /// are queued again behind it.
    public func save(retries: Int = 0) {
        save(retries: retries, replacing: false)
    }

    /// Saves these words over what another window wrote.
    public func keepMine() {
        save(retries: 0, replacing: true)
    }

    /// Takes what another window wrote, and lets go of these words.
    public func takeOther() async {
        guard let store, let id = note?.id, let found = try? await store.note(id: id) else { return }
        note = found
        know(found)
        text = found.body
        problem = nil
        openedEmpty = false
        letGo()
    }

    /// The words in the field are saved, or given up: nothing need keep them.
    private func letGo() {
        isKept = false
        drafts.remove(id: draftID)
        drafts.remove(takenUp)
        takenUp = []
    }

    private func save(retries: Int, replacing: Bool) {
        guard phase == .editing, !deleted, let store else { return }
        let body = body
        guard replacing || body != pendingBody ?? savedBody || (retries > 0 && pendingBody != nil) else {
            // Typed back to what is already stored: nothing is unsaved now.
            if pendingBody == nil {
                problem = nil
                letGo()
            }
            return
        }
        // The same words again are the same write, not another window's.
        let write = pending.last.flatMap { $0.body == body ? $0 : nil } ?? NoteDraft.Write(body: body)
        pending.append(write)
        writes += 1
        let turn = writes
        let previous = writing
        writing = Task {
            await previous?.value
            let problem = await self.write(write, to: store, turn: turn, retries: retries, replacing: replacing)
            self.pending.removeFirst()
            // Unless something newer is on its way, which will say for itself.
            if self.writes == turn { self.problem = problem }
        }
    }

    /// What went wrong, or nil once the words are in the database.
    private func write(_ write: NoteDraft.Write, to store: AnnotationStore, turn: Int, retries: Int,
                       replacing: Bool) async -> Problem? {
        let body = write.body
        for attempt in 0...retries {
            if attempt > 0 { try? await Task.sleep(for: retryPause * attempt) }
            guard !deleted, let note else { return nil }
            do {
                let draft = NoteDraft(note: note, body: body, base: replacing ? nil : savedBody,
                                      baseStamp: savedStamp, writes: [])
                guard let saved = try await store.save(draft, as: write) else { return .changedElsewhere }
                self.note = saved
                savedBody = body
                // Not the note's own time, which is another where the words are
                // another window's as well.
                savedStamp = write.stamp
                if self.body == body, turn == writes {
                    letGo()
                } else if isKept || !takenUp.isEmpty {
                    // Newer words wait their turn, and were typed over these
                    // now. They can be the same as these, with others between.
                    keepDraft()
                }
                return nil
            } catch {
                Self.logger.error("Saving a note failed: \(String(describing: error), privacy: .public)")
            }
        }
        return .notSaved
    }

    /// The write under way, if any: for the tests, and for whatever has to
    /// come after it.
    func settled() async {
        await writing?.value
    }

    // MARK: - Leaving

    /// The app is going to the background, perhaps for good.
    public func setDown() {
        guard phase == .editing else { return }
        keepDraft()
        save()
    }

    /// The screen is going away: unsaved words are kept, then written. A note
    /// that was made by opening this screen and has nothing in it, never
    /// written in or cleared again, is deleted, unless it is only its passage
    /// being looked at.
    public func leave(toPassage: Bool = false) {
        guard phase == .editing, let store, let note else { return }
        if body.isEmpty, openedEmpty, earlier == nil, !toPassage, !note.unplaced {
            // Kept as cleared, in case the database won't have it.
            if isWaiting { keepDraft() } else { letGo() }
            deleted = true
            phase = .missing
            let previous = writing
            writing = Task {
                await previous?.value
                for attempt in 0...3 {
                    if attempt > 0 { try? await Task.sleep(for: retryPause * attempt) }
                    do {
                        try await store.discardEmptyNote(id: note.id, erased: savedBody, stamp: savedStamp)
                        return letGo()
                    } catch {
                        Self.logger.error("Letting an empty note go failed: \(String(describing: error), privacy: .public)")
                    }
                }
            }
        } else {
            keepDraft()
            save(retries: 3)
        }
    }

    /// Whether the database could still end up with something other than what
    /// the field says. While a write is under way it always could, even with
    /// the field back at what is stored: the write may be of words since taken
    /// back, and the one that puts these back may fail.
    private var isWaiting: Bool { pendingBody != nil || body != savedBody }

    private func keepDraft() {
        guard isWaiting, let note else { return }
        isKept = true
        drafts.keep(NoteDraft(id: draftID, note: note, body: body, base: savedBody, baseStamp: savedStamp,
                              writes: pending),
                    replacing: takenUp)
        takenUp = []
    }

    /// Deletes the note. It is back in the editor if that fails.
    public func delete() async throws {
        guard let store, let note else { return }
        let before = phase
        // So nothing writes to it while it goes, or makes it again after.
        deleted = true
        phase = .missing
        await settled()
        do {
            try await store.deleteNote(id: note.id)
            letGo()
            drafts.remove(undecided)
        } catch {
            Self.logger.error("Deleting a note failed: \(String(describing: error), privacy: .public)")
            deleted = false
            phase = before
            throw error
        }
    }

    // MARK: - Earlier words

    /// Adds the earlier words after what the note says now.
    public func addEarlier() {
        guard let words = earlier else { return }
        earlier = nil
        takenUp += undecided
        undecided = []
        text = body.isEmpty ? words : body + "\n\n" + words
        keepDraft()
        save()
    }

    public func discardEarlier() {
        earlier = nil
        drafts.remove(undecided)
        undecided = []
    }
}
