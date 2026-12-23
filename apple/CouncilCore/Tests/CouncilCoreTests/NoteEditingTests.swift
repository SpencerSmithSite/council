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
        #expect(drafts.draft(for: note.id)?.body == "after", "kept before the first try, not after the last")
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

        await drafts.recover(in: store)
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
        #expect(drafts.draft(for: note.id)?.body == "late words")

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

    // MARK: Deleted elsewhere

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
        #expect(editing.note?.id != note.id)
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
