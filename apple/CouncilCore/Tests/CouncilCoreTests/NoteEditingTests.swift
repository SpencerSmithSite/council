// Covers UserData/NoteEditing.swift and UserData/NoteDrafts.swift: what the
// note editor does with words the database won't take, or that something else
// has overtaken. test/note_editor_test.dart covers Flutter's editor.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

@MainActor @Suite struct NoteEditingTests {
    private let scratch = ScratchDefaults()
    private let database: UserDatabase
    private let store: AnnotationStore

    init() throws {
        database = try UserDatabase.inMemory()
        store = AnnotationStore(database: database)
    }

    private var drafts: NoteDrafts { NoteDrafts(defaults: scratch.defaults) }

    private func note(_ body: String = "") async throws -> Note {
        try await store.createNote(contentUnitId: 7, charStart: 1, charEnd: 9, quote: "The marked one.", body: body,
                                   sourceTitle: "A Work", unitTitle: "One", reference: "One 1")
    }

    /// An editor open on `note`, as `NoteEditorView` opens it.
    private func open(_ note: Note) async -> NoteEditing {
        let editing = NoteEditing(drafts: drafts, retryPause: .milliseconds(1))
        await editing.load(id: note.id, from: store)
        return editing
    }

    private func bodies() async throws -> [String] {
        try await store.allNotes().map(\.body)
    }

    private func refuseWrites(_ refuse: Bool) async throws {
        try await database.queue.write { db in
            if refuse {
                for change in ["UPDATE", "INSERT", "DELETE"] {
                    try db.execute(sql: """
                        CREATE TRIGGER refuse_\(change) BEFORE \(change) ON notes
                        BEGIN SELECT RAISE(ABORT, 'refused'); END
                        """)
                }
            } else {
                for change in ["UPDATE", "INSERT", "DELETE"] { try db.execute(sql: "DROP TRIGGER refuse_\(change)") }
            }
        }
    }

    /// What a launch does with what is waiting.
    private func recover(moves: String = "") async throws {
        let map = #"{"transitions":[{"fromIdSpace":4,"toIdSpace":5,"units":[\#(moves)]}]}"#
        try await drafts.recover(in: store, placedBy: UnitIdMigrations(data: Data(map.utf8), idSpace: 5),
                                 bookmarks: BookmarkStore(defaults: scratch.defaults))
    }

    // MARK: Leaving

    /// Closed before the pause in typing that saves.
    @Test func whatWasJustTypedIsSavedOnLeaving() async throws {
        let editing = await open(try await note("before"))
        editing.text = "before and after "
        editing.leave()
        await editing.settled()
        #expect(try await bodies() == ["before and after"])
        #expect(drafts.all().isEmpty)
    }

    /// The database never takes the words while the editor is there. They are
    /// back in the field when the note is next opened, and saved from there.
    @Test func wordsThatNeverSavedAreBackWhenTheNoteIsOpenedAgain() async throws {
        let note = try await note("before")
        let editing = await open(note)
        try await refuseWrites(true)
        editing.text = "after"
        editing.leave()
        #expect(drafts.drafts(for: note.id).first?.body == "after", "kept before the first try, not after the last")
        await editing.settled()
        #expect(editing.problem == .notSaved)
        #expect(try await bodies() == ["before"])
        try await refuseWrites(false)

        let again = await open(note)
        #expect(again.text == "after")
        #expect(again.isUnsaved)
        again.save()
        await again.settled()
        #expect(try await bodies() == ["after"])
        #expect(drafts.all().isEmpty)
    }

    /// Or saved at the next launch, if nobody opens it.
    @Test func wordsThatNeverSavedAreSavedAtTheNextLaunch() async throws {
        let kept = try await note("before")
        let gone = try await note("short-lived")
        drafts.keep(NoteDraft(note: kept, body: "after", base: "before"))
        drafts.keep(NoteDraft(note: gone, body: "still wanted", base: "short-lived"))
        try await store.deleteNote(id: gone.id)

        try await recover()
        #expect(try await Set(bodies()) == ["after", "still wanted"])
        #expect(drafts.all().isEmpty)
        let again = try #require(try await store.allNotes().first { $0.body == "still wanted" })
        #expect(again.quote == "The marked one.")
        #expect(again.contentUnitId == 7)
    }

    /// The first editor is still trying when the note is opened again and
    /// written in.
    @Test func aLateRetryDoesNotReplaceWhatWasWrittenSince() async throws {
        let note = try await note("before")
        let first = await open(note)
        first.text = "late words"
        let second = await open(note)
        second.text = "newer words"
        second.save()
        await second.settled()

        first.leave()
        await first.settled()
        #expect(try await bodies() == ["newer words"])
        #expect(drafts.drafts(for: note.id).first?.body == "late words")

        // Offered beside the newer ones, and nothing goes until it's decided.
        let third = await open(note)
        #expect(third.text == "newer words")
        #expect(third.earlier == "late words")
        third.addEarlier()
        await third.settled()
        #expect(try await bodies() == ["newer words\n\nlate words"])
        #expect(drafts.all().isEmpty)
    }

    @Test func aNoteMadeAndNeverWrittenInIsDeletedAgain() async throws {
        let untouched = await open(try await note())
        untouched.leave()
        try await eventually { try await self.store.countNotes() == 0 }

        // Not when its passage is only being looked at, nor if something else
        // has written in it.
        let looking = await open(try await note())
        looking.leave(toPassage: true)
        #expect(try await store.countNotes() == 1)
        let shared = try #require(try await store.allNotes().first)
        try await store.updateNoteBody(id: shared.id, body: "from the other window")
        looking.leave()
        await looking.settled()
        #expect(try await bodies() == ["from the other window"])
    }

    /// Written in, saved, and cleared again before leaving.
    @Test(arguments: [true, false])
    func aNewNoteClearedAgainIsNotKept(saved: Bool) async throws {
        let editing = await open(try await note())
        editing.text = "undo me"
        editing.save()
        if saved { await editing.settled() }
        editing.text = ""
        editing.leave()
        await editing.settled()
        #expect(try await store.countNotes() == 0)
        #expect(drafts.all().isEmpty)
    }

    /// The database won't let it go, so the clearing waits for the next launch.
    @Test func aClearedNoteThatCannotBeDeletedStaysCleared() async throws {
        let editing = await open(try await note())
        editing.text = "undo me"
        editing.save()
        await editing.settled()
        try await refuseWrites(true)
        editing.text = ""
        editing.leave()
        await editing.settled()
        #expect(try await bodies() == ["undo me"])
        try await refuseWrites(false)
        try await recover()
        #expect(try await bodies() == [""])
        #expect(drafts.all().isEmpty)
    }

    /// Another window's words in a note this one opened empty are not its to
    /// clear away.
    @Test func aNoteWrittenInByAnotherWindowIsNotLetGo() async throws {
        let note = try await note()
        let one = await open(note)
        one.text = "mine"
        one.save()
        await one.settled()
        try await store.updateNoteBody(id: note.id, body: "from the other window")
        one.text = ""
        one.leave()
        await one.settled()
        #expect(try await bodies() == ["from the other window"])
    }

    // MARK: Taken back while being saved

    /// What the note says when the app goes away just after the write of `body`
    /// that `waiting` was kept over: its words, at its time.
    private func reach(_ body: String, of waiting: [NoteDraft]) async throws {
        let write = try #require(waiting.flatMap { $0.writes ?? [] }.last { $0.body == body })
        try await database.queue.write { db in
            try db.execute(sql: "UPDATE notes SET body = ?, updated_at = ?", arguments: [write.body, write.stamp])
        }
    }

    /// Lets every change to a note through but the ones to `body`.
    private func refuseWrites(of body: String?) async throws {
        try await database.queue.write { db in
            try db.execute(sql: "DROP TRIGGER IF EXISTS refuse_body")
            guard let body else { return }
            try db.execute(sql: """
                CREATE TRIGGER refuse_body BEFORE UPDATE ON notes WHEN NEW.body = '\(body)'
                BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
    }

    /// The words taken back are saved, and the ones put back in their place
    /// aren't. It is those that are waiting when the note is next opened, or at
    /// the next launch. `saves` puts them back with a write already asked for.
    @Test(arguments: [true, false], [true, false])
    func wordsPutBackAreKeptUntilTheyAreSaved(saves: Bool, atLaunch: Bool) async throws {
        let note = try await note("old")
        let editing = await open(note)
        try await refuseWrites(of: "old")
        editing.text = "taken back"
        editing.save()
        editing.text = "old"
        if saves { editing.save() }
        editing.leave()
        // As if the app went away now, before either write.
        #expect(drafts.drafts(for: note.id).map(\.body) == ["old"])
        await editing.settled()
        #expect(try await bodies() == ["taken back"])
        #expect(drafts.drafts(for: note.id).map(\.body) == ["old"])

        try await refuseWrites(of: nil)
        if atLaunch {
            try await recover()
        } else {
            let again = await open(note)
            #expect(again.text == "old")
            #expect(again.earlier == nil)
            again.save()
            await again.settled()
        }
        #expect(try await bodies() == ["old"])
        #expect(drafts.all().isEmpty)
    }

    /// The app goes away as soon as the first write is in, before the draft has
    /// followed it: what the note says is this editor's own, since taken back.
    /// Cleared, in a new note or an old one, is taken back too. Of two writes,
    /// either can be the last one in.
    @Test(arguments: ["old", ""], ["old", "", "new"])
    func wordsTakenBackDoNotReturn(before: String, after: String) async throws {
        let note = try await note(before)
        for (typed, reached, atLaunch) in [(["taken back"], "taken back", true), (["taken back"], "taken back", false),
                                           (["one", "two"], "one", true), (["one", "two"], "two", true)] {
            try await store.updateNoteBody(id: note.id, body: before)
            let editing = await open(note)
            for text in typed {
                editing.text = text
                editing.save()
            }
            editing.text = after
            editing.setDown()
            let waiting = drafts.all()
            await editing.settled()
            #expect(try await bodies() == [after])
            #expect(drafts.all().isEmpty)

            try await reach(reached, of: waiting)
            for draft in waiting { drafts.keep(draft) }
            if atLaunch { try await recover() }
            let again = await open(note)
            #expect(again.text == after)
            #expect(again.earlier == nil)
            again.save()
            await again.settled()
            #expect(try await bodies() == [after])
            #expect(drafts.all().isEmpty)
        }
    }

    /// The same, but another window has written in the note by then. Its words
    /// stay, and this one's are offered beside them if there are any.
    @Test(arguments: ["old", "", "new"])
    func wordsTakenBackDoNotReplaceAnotherWindows(after: String) async throws {
        let note = try await note("old")
        let editing = await open(note)
        editing.text = "taken back"
        editing.save()
        editing.text = after
        editing.setDown()
        let waiting = drafts.all()
        await editing.settled()

        try await store.updateNoteBody(id: note.id, body: "from the other window")
        for draft in waiting { drafts.keep(draft) }
        try await recover()
        #expect(try await bodies() == ["from the other window"])
        let again = await open(note)
        #expect(again.text == "from the other window")
        #expect(again.earlier == (after.isEmpty ? nil : after))
    }

    /// A draft kept by a version that didn't note what was being saved.
    @Test func anEarlierDraftIsStillRead() throws {
        let written = #"[{"id":"a","noteID":3,"body":"kept","base":"old","unplaced":0}]"#
        scratch.defaults.set(Data(written.utf8), forKey: NoteDrafts.key)
        let draft = try #require(drafts.drafts(for: 3).first)
        #expect(draft.body == "kept")
        #expect(draft.follows("old", stamp: "2026-12-24T09:00:00.000"))
        #expect(!draft.follows("kept", stamp: "2026-12-24T09:00:00.000"))
        // Nor whose the words were it was typed over, so it doesn't clear them.
        let clear = #"[{"id":"b","noteID":4,"body":"","base":"old","unplaced":0}]"#
        scratch.defaults.set(Data(clear.utf8), forKey: NoteDrafts.key)
        let cleared = try #require(drafts.drafts(for: 4).first)
        #expect(!cleared.follows("old", stamp: "2026-12-24T09:00:00.000"))
        #expect(cleared.follows("", stamp: "2026-12-24T09:00:00.000"))
    }

    /// The other window wrote the very words that were taken back here. They
    /// are its words too, so a clear or a change that was still waiting doesn't
    /// take them away, whichever of the two was saved last.
    @Test(arguments: ["old", "", "new"], [true, false])
    func wordsTakenBackDoNotReplaceTheSameFromAnotherWindow(after: String, theirsLast: Bool) async throws {
        let note = try await note("before")
        let editing = await open(note)
        editing.text = "Amen"
        editing.save()
        editing.text = after
        editing.setDown()
        let waiting = drafts.all()
        await editing.settled()

        // As if neither write had been made yet.
        try await store.updateNoteBody(id: note.id, body: "before")
        let mine = try #require(waiting.first?.writes?.first)
        let writes = [mine, NoteDraft.Write(body: "Amen", stamp: "2026-12-24T09:00:00.000001")]
        for write in theirsLast ? writes : writes.reversed() {
            let draft = NoteDraft(note: note, body: write.body, base: "before")
            _ = try #require(try await store.save(draft, as: write))
        }
        for draft in waiting { drafts.keep(draft) }
        try await recover()
        #expect(try await bodies() == ["Amen"])
        let again = await open(note)
        #expect(again.text == "Amen")
        #expect(again.earlier == (after.isEmpty ? nil : after))
    }

    /// A new note open in two windows, with the same words saved from both.
    /// Clearing it in one and closing that window leaves them to the other,
    /// whichever saved last, and when the database won't have the clearing
    /// until the next launch.
    @Test(arguments: [true, false], [true, false])
    func aNoteClearedInOneWindowKeepsTheSameWordsOfAnother(clearedSavedLast: Bool, refused: Bool) async throws {
        let note = try await note()
        let cleared = await open(note)
        let other = await open(note)
        cleared.text = "same words"
        other.text = "same words"
        for editing in clearedSavedLast ? [other, cleared] : [cleared, other] {
            editing.save()
            await editing.settled()
        }
        if refused { try await refuseWrites(true) }
        cleared.text = ""
        cleared.leave()
        await cleared.settled()
        if refused {
            try await refuseWrites(false)
            try await recover()
        }
        #expect(try await bodies() == ["same words"])
        // Nothing of the clearing is offered or done later.
        let again = await open(note)
        #expect(again.text == "same words")
        #expect(again.earlier == nil)
        #expect(drafts.all().isEmpty)
    }

    /// The same when the clearing is saved while the window stays open: it
    /// asks first, as over any words of another window's.
    @Test func clearingWordsAnotherWindowSavedTooAsksFirst() async throws {
        let note = try await note("before")
        let one = await open(note)
        let two = await open(note)
        for editing in [one, two] {
            editing.text = "same words"
            editing.save()
            await editing.settled()
        }
        await one.storeChanged()
        one.text = ""
        one.save()
        await one.settled()
        #expect(one.problem == .changedElsewhere)
        #expect(try await bodies() == ["same words"])
        one.keepMine()
        await one.settled()
        #expect(one.problem == nil)
        #expect(try await bodies() == [""])
        #expect(drafts.all().isEmpty)
    }

    /// Typed in both windows and saved from one: the other hears of it before
    /// it has saved, and its words are its own all the same.
    @Test func wordsTypedInBothWindowsAreBothWindows() async throws {
        let note = try await note()
        let one = await open(note)
        let two = await open(note)
        one.text = "same words"
        two.text = "same words"
        one.save()
        await one.settled()
        await two.storeChanged()
        await two.settled()
        #expect(!two.isUnsaved)
        await one.storeChanged()
        one.text = ""
        one.leave()
        await one.settled()
        #expect(try await bodies() == ["same words"])
    }

    /// One window that follows another's words may change or clear them.
    @Test func wordsFollowedFromAnotherWindowCanBeCleared() async throws {
        let note = try await note("before")
        let one = await open(note)
        let two = await open(note)
        one.text = "one"
        one.save()
        await one.settled()
        await two.storeChanged()
        two.text = ""
        two.save()
        await two.settled()
        #expect(two.problem == nil)
        #expect(try await bodies() == [""])
    }

    /// Two drafts left by windows that closed: one says what the note says, the
    /// other would clear or change it. The first keeps the words, whether the
    /// note is opened or Council is launched again. Recovered after the other,
    /// it still has them to offer.
    @Test(arguments: ["", "new"], [true, false])
    func aWaitingDraftOfTheSameWordsKeepsThem(after: String, sameFirst: Bool) async throws {
        for atLaunch in [true, false] {
            let note = try await note("before")
            let mine = NoteDraft.Write(body: "Amen")
            _ = try #require(try await store.save(NoteDraft(note: note, body: "Amen", base: "before"), as: mine))
            let waiting = [NoteDraft(note: note, body: "Amen", base: "before"),
                           NoteDraft(note: note, body: after, base: "before", writes: [mine])]
            for draft in sameFirst ? waiting : waiting.reversed() { drafts.keep(draft) }
            if atLaunch, sameFirst { try await recover() }
            let again = await open(note)
            #expect(again.text == "Amen")
            #expect(again.earlier == (after.isEmpty ? nil : after))
            again.discardEarlier()
            #expect(drafts.all().isEmpty)
            #expect(try await store.note(id: note.id)?.body == "Amen")
        }
        guard !sameFirst else { return }
        let note = try await note("before")
        let mine = NoteDraft.Write(body: "Amen")
        _ = try #require(try await store.save(NoteDraft(note: note, body: "Amen", base: "before"), as: mine))
        drafts.keep(NoteDraft(note: note, body: after, base: "before", writes: [mine]))
        drafts.keep(NoteDraft(note: note, body: "Amen", base: "before"))
        try await recover()
        let again = await open(note)
        #expect(again.text == after)
        #expect(again.earlier == "Amen")
    }

    /// Saved twice from here and by nobody else, they are still only this
    /// window's to take back.
    @Test func theSameWriteTwiceIsStillItsEditors() async throws {
        let note = try await note("before")
        let write = NoteDraft.Write(body: "Amen")
        for _ in 1...2 {
            _ = try await store.save(NoteDraft(note: note, body: "Amen", base: "before"), as: write)
        }
        drafts.keep(NoteDraft(note: note, body: "", base: "before", writes: [write]))
        try await recover()
        #expect(try await bodies() == [""])
        #expect(drafts.all().isEmpty)
    }

    /// The same words on both sides of others: the first time they are saved
    /// isn't the end of it.
    @Test func wordsSavedTwiceAreKeptUntilTheSecondTime() async throws {
        let note = try await note("old")
        let editing = await open(note)
        try await database.queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_body BEFORE UPDATE ON notes WHEN OLD.body = 'between'
                BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        for text in ["mine", "between", "mine"] {
            editing.text = text
            editing.save()
        }
        editing.leave()
        await editing.settled()
        #expect(try await bodies() == ["between"])
        try await refuseWrites(of: nil)
        try await recover()
        #expect(try await bodies() == ["mine"])
        #expect(drafts.all().isEmpty)
    }

    /// Words written in a new note, taken back before they were saved, with a
    /// database that then won't let the note go.
    @Test(arguments: [true, false])
    func aNewNoteClearedWhileBeingSavedStaysCleared(begun: Bool) async throws {
        let editing = await open(try await note())
        try await database.queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_body BEFORE DELETE ON notes BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        editing.text = "undo me"
        editing.save()
        if begun { await Task.yield() }
        editing.text = ""
        editing.leave()
        await editing.settled()
        #expect(try await store.countNotes() == 1)
        try await refuseWrites(of: nil)
        try await recover()
        #expect(try await bodies() == [""])
        #expect(drafts.all().isEmpty)
    }

    // MARK: Two windows' drafts

    /// The stored words change before either window has seen it. One has typed;
    /// the other hasn't, or has typed too.
    @Test(arguments: [true, false], ["", "from B"])
    func aWindowClosingLeavesTheOthersWords(firstLeaves: Bool, otherWords: String) async throws {
        let note = try await note("old")
        let a = await open(note)
        let b = await open(note)
        try await store.updateNoteBody(id: note.id, body: "other")
        a.text = "from A"
        if !otherWords.isEmpty { b.text = otherWords }
        for editing in firstLeaves ? [a, b] : [b, a] {
            editing.leave()
            await editing.settled()
        }
        #expect(try await bodies() == ["other"])
        let kept = Set(drafts.drafts(for: note.id).map(\.body))
        #expect(kept == Set(["from A", otherWords]).subtracting([""]))

        // And a launch, where they still don't replace what is there.
        try await recover()
        let again = await open(note)
        #expect(again.text == "other")
        #expect(again.earlier?.contains("from A") == true)
        #expect(otherWords.isEmpty || again.earlier?.contains(otherWords) == true)
        again.discardEarlier()
        #expect(drafts.all().isEmpty)
    }

    /// The same two windows, with a database that takes nothing.
    @Test func twoWindowsWordsAreBothKeptWhenNothingCanBeSaved() async throws {
        let note = try await note("old")
        let a = await open(note)
        let b = await open(note)
        a.text = "from A"
        b.text = "from B"
        try await refuseWrites(true)
        for editing in [a, b] { editing.leave() }
        for editing in [a, b] { await editing.settled() }
        try await refuseWrites(false)
        #expect(drafts.drafts(for: note.id).map(\.body) == ["from A", "from B"])
        let again = await open(note)
        #expect(again.text == "from B")
        #expect(again.earlier == "from A")
        again.addEarlier()
        await again.settled()
        #expect(try await bodies() == ["from B\n\nfrom A"])
        #expect(drafts.all().isEmpty)
    }

    /// Words kept, then written on: the earlier version isn't offered again.
    @Test func wordsWrittenOnAfterAFailureLeaveNoDraft() async throws {
        let note = try await note("old")
        let editing = await open(note)
        try await refuseWrites(true)
        editing.text = "a"
        editing.setDown()
        await editing.settled()
        #expect(drafts.drafts(for: note.id).map(\.body) == ["a"])
        try await refuseWrites(false)
        editing.text = "a b"
        editing.save()
        await editing.settled()
        #expect(drafts.all().isEmpty)
    }

    // MARK: Deleted elsewhere

    /// Deleted elsewhere, saved again, written on and left before the first of
    /// the two writes: one note, however often it is recovered.
    @Test func aNoteMadeAgainIsMadeOnce() async throws {
        let note = try await note("before")
        let editing = await open(note)
        try await store.deleteNote(id: note.id)
        editing.text = "first"
        editing.save()
        editing.text = "second"
        editing.leave()
        let waiting = drafts.all()
        await editing.settled()
        #expect(try await bodies() == ["second"])
        #expect(drafts.all().isEmpty)
        for _ in 0..<2 {
            try await recover()
            #expect(try await bodies() == ["second"])
        }
        // As if the app had gone away between the two writes.
        try await store.updateNoteBody(id: note.id, body: "first")
        for draft in waiting { drafts.keep(draft) }
        for _ in 0..<2 {
            try await recover()
            #expect(try await store.countNotes() == 1)
        }
    }

    /// Its passage went, or moved, in the update that recovers it.
    @Test func aNoteMadeAgainAtLaunchIsPlacedLikeTheOthers() async throws {
        for (move, unit, unplaced) in [(#"{"oldId":7,"newId":null,"work":"A Work"}"#, 7, true),
                                       (#"{"oldId":7,"newId":70,"work":"A Work"}"#, 70, false)] {
            let gone = try await note("before")
            drafts.keep(NoteDraft(note: gone, body: "still wanted", base: "before"))
            try await store.deleteNote(id: gone.id)
            try await recover(moves: move)
            let again = try #require(try await store.note(id: gone.id))
            #expect(again.contentUnitId == unit)
            #expect(again.unplaced == unplaced)
            #expect(again.needsPlacement == !unplaced)
            try await store.deleteNote(id: gone.id)
        }
    }

    /// Deleted between typing and the write, which then updates no row.
    @Test func wordsTypedInANoteDeletedElsewhereMakeItAgainOnce() async throws {
        let note = try await note("before")
        let editing = await open(note)
        editing.text = "first"
        try await store.deleteNote(id: note.id)
        editing.save()
        editing.text = "second"
        editing.save()
        await editing.settled()
        #expect(try await bodies() == ["second"])
        // Under its own id, so nothing else waiting for it makes another.
        #expect(editing.note?.id == note.id)
        #expect(editing.note?.quote == "The marked one.")
        #expect(editing.problem == nil)
    }

    @Test func aNoteDeletedElsewhereClosesOnlyIfNothingIsUnsaved() async throws {
        let note = try await note("before")
        let idle = await open(note)
        let busy = await open(note)
        busy.text = "still typing"
        try await store.deleteNote(id: note.id)
        await idle.storeChanged()
        #expect(idle.phase == .missing)
        await busy.storeChanged()
        await busy.settled()
        #expect(busy.phase == .editing)
        #expect(try await bodies() == ["still typing"])
    }

    /// Deleted here, with a write still on its way.
    @Test func aNoteDeletedHereIsNotMadeAgain() async throws {
        let editing = await open(try await note("before"))
        editing.text = "after"
        editing.save()
        try await editing.delete()
        editing.leave()
        await editing.settled()
        #expect(try await store.countNotes() == 0)
        #expect(drafts.all().isEmpty)
    }

    @Test func aDeletionThatFailsLeavesTheEditorAsItWas() async throws {
        let editing = await open(try await note("before"))
        try await refuseWrites(true)
        await #expect(throws: DatabaseError.self) { try await editing.delete() }
        #expect(editing.phase == .editing)
        try await refuseWrites(false)
        editing.text = "after"
        editing.save()
        await editing.settled()
        #expect(try await bodies() == ["after"])
    }

    // MARK: Written in elsewhere

    @Test func twoWindowsDoNotOverwriteEachOther() async throws {
        let note = try await note("before")
        let one = await open(note)
        let two = await open(note)
        one.text = "one"
        one.save()
        await one.settled()

        // With nothing unsaved the other window follows.
        await two.storeChanged()
        #expect(two.text == "one")

        two.text = "two"
        one.text = "one again"
        one.save()
        await one.settled()
        two.save()
        await two.settled()
        #expect(two.problem == .changedElsewhere)
        #expect(try await bodies() == ["one again"])
        two.keepMine()
        await two.settled()
        #expect(two.problem == nil)
        #expect(try await bodies() == ["two"])
    }

    // MARK: Reading

    /// A read that failed says nothing about whether the note is there.
    @Test func aNoteThatCouldNotBeReadIsNotCalledDeleted() async throws {
        let note = try await note("before")
        try await database.queue.write { db in try db.execute(sql: "ALTER TABLE notes RENAME TO away") }
        let editing = await open(note)
        #expect(editing.phase == .unreadable)
        try await database.queue.write { db in try db.execute(sql: "ALTER TABLE away RENAME TO notes") }
        await editing.load(id: note.id, from: store)
        #expect(editing.phase == .editing)
        #expect(editing.text == "before")
    }

    private func eventually(_ holds: () async throws -> Bool) async throws {
        for _ in 0..<200 {
            if try await holds() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("never happened")
    }
}
