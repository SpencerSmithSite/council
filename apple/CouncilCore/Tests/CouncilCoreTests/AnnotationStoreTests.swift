// Covers UserData/AnnotationStore.swift. The highlight and note cases are
// test/annotation_service_test.dart's; the rest cover what the Swift store
// adds (batch reads, the transaction, change notifications) and reading rows
// the Flutter app wrote.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

/// Highlights and notes against a real SQLite, in memory, with the schema the
/// apps ship.
@Suite struct AnnotationStoreTests {
    let database: UserDatabase
    let store: AnnotationStore

    init() throws {
        database = try UserDatabase.inMemory()
        store = AnnotationStore(database: database)
    }

    @discardableResult
    func mark(_ start: Int, _ end: Int, _ colour: String, unit: Int = 23558) async throws -> Highlight {
        try await store.addHighlight(contentUnitId: unit, charStart: start, charEnd: end, colour: colour,
                                     quote: "In the beginning", sourceTitle: nil, unitTitle: "Genesis 1",
                                     reference: "Genesis 1:1")
    }

    // MARK: Anchoring

    /// Corrected text moves a highlight's words; reading it for painting finds
    /// them again, stores the new place, and leaves the note's `updated_at`
    /// alone. A highlight whose words are gone isn't painted but is kept.
    @Test func anchoredHighlightsFollowCorrectedText() async throws {
        let before = "Set this page as your start page.\n\nThe first paragraph , short.\n\nThe marked one."
        let after = "The first paragraph, short.\n\nThe marked one."
        let old = SegmentedPassage(before)
        let marked = old.segments[2]
        let gone = old.segments[0]
        let kept = try await store.addHighlight(
            contentUnitId: 7, charStart: marked.start, charEnd: marked.end, colour: "yellow",
            quote: "The marked one.", sourceTitle: nil, unitTitle: nil, reference: nil)
        try await store.addHighlight(
            contentUnitId: 7, charStart: gone.start, charEnd: gone.end, colour: "blue",
            quote: "Set this page as your start page.", sourceTitle: nil, unitTitle: nil, reference: nil)
        let note = try await store.createNote(
            contentUnitId: 7, charStart: marked.start, charEnd: marked.end, quote: "The marked one.",
            body: "Mine", sourceTitle: nil, unitTitle: nil, reference: nil)

        let passage = AnchoringPassage(content: after, passage: SegmentedPassage(after))
        let shown = try await store.anchoredHighlights(for: [7: passage, 8: passage])
        #expect(shown[8] == [])
        let painted = try #require(shown[7])
        #expect(painted.map(\.id) == [kept.id])
        #expect(painted.first?.charStart == 29)
        #expect(painted.first?.charEnd == 44)

        let stored = try await store.highlights(forUnit: 7)
        #expect(stored.count == 2, "the lost highlight is still there")
        let moved = try #require(stored.first(where: { $0.id == kept.id }))
        #expect(moved.charStart == 29 && moved.charEnd == 44)
        let movedNote = try #require(try await store.note(id: note.id))
        #expect(movedNote.charStart == 29 && movedNote.charEnd == 44)
        #expect(movedNote.updatedAt == note.updatedAt)

        // Settled: a second read finds everything in place and writes nothing.
        #expect(try await store.anchoredHighlights(for: [7: passage])[7] == painted)

        // The lost one's old offsets fall on the first paragraph now. Marking
        // that, or clearing it, leaves a mark never made on it alone.
        let first = passage.passage.segments[0]
        try await store.addHighlight(
            contentUnitId: 7, charStart: first.start, charEnd: first.end, colour: "green",
            quote: "The first paragraph, short.", sourceTitle: nil, unitTitle: nil, reference: nil, on: passage)
        #expect(try await store.highlights(forUnit: 7).count == 3)
        #expect(try await store.removeHighlights(inUnit: 7, charStart: first.start, charEnd: first.end,
                                                 on: passage) == 1)
        #expect(Set(try await store.highlights(forUnit: 7).map(\.colour)) == ["yellow", "blue"])
    }

    @Test func aCorrectedVerseIsFoundByTheNumberInItsReference() async throws {
        let after = "1. Let them confesse before the Lord his kindnesse.\n"
            + "2. For he satisfied the thirstie soule.\n"
            + "3. Let them confesse before the Lord his kindnesse."
        let passage = AnchoringPassage(content: after, passage: SegmentedPassage(after))
        let verse = passage.passage.segments[2]
        // As the text read before: both ends of the verse were misprinted.
        let quote = "Let the confesse before the Lord his kindnes."
        let highlight = try await store.addHighlight(
            contentUnitId: 7, charStart: 88, charEnd: 136, colour: "yellow",
            quote: quote, sourceTitle: nil, unitTitle: nil, reference: "Psalms 107:3")
        let note = try await store.createNote(
            contentUnitId: 7, charStart: 88, charEnd: 136, quote: quote,
            body: "Mine", sourceTitle: nil, unitTitle: nil, reference: "Psalms 107:3")

        let painted = try #require(try await store.anchoredHighlights(for: [7: passage])[7])
        #expect(painted.map(\.id) == [highlight.id])
        #expect(painted.first?.charStart == verse.start)
        #expect(painted.first?.charEnd == verse.end)
        let movedNote = try #require(try await store.note(id: note.id))
        #expect(movedNote.charStart == verse.start)
        #expect(movedNote.charEnd == verse.end)

        // Settled: a second read finds both in place and writes nothing.
        #expect(try await store.anchoredHighlights(for: [7: passage])[7] == painted)
        #expect(try await store.note(id: note.id) == movedNote)
    }

    @Test func anchoredHighlightsFollowTheNewPassageOrderOnFirstRead() async throws {
        let alpha = "The alpha paragraph."
        let beta = "The beta paragraph."
        let before = SegmentedPassage(alpha + "\n\n" + beta)
        let first = before.segments[0]
        let second = before.segments[1]
        let alphaMark = try await store.addHighlight(
            contentUnitId: 7, charStart: first.start, charEnd: first.end, colour: "yellow",
            quote: alpha, sourceTitle: nil, unitTitle: nil, reference: nil)
        let betaMark = try await store.addHighlight(
            contentUnitId: 7, charStart: second.start, charEnd: second.end, colour: "blue",
            quote: beta, sourceTitle: nil, unitTitle: nil, reference: nil)
        #expect(try await store.highlights(forUnit: 7).map(\.id) == [alphaMark.id, betaMark.id])

        let after = beta + "\n\n" + alpha
        let passage = AnchoringPassage(content: after, passage: SegmentedPassage(after))
        let shown = try #require(try await store.anchoredHighlights(for: [7: passage])[7])
        #expect(shown.map(\.id) == [betaMark.id, alphaMark.id])
        #expect(shown.map(\.charStart) == passage.passage.segments.map(\.start))
        #expect(try await store.highlights(forUnit: 7).map(\.id) == shown.map(\.id))
    }

    /// A mark whose new place couldn't be stored is still the one on the page
    /// there, so it is what clearing those words takes.
    @Test func clearingGoesByWhereThePageShowsAMark() async throws {
        let alpha = "The alpha paragraph."
        let beta = "The beta paragraph."
        try await store.addHighlight(
            contentUnitId: 7, charStart: 0, charEnd: 20, colour: "yellow",
            quote: alpha, sourceTitle: nil, unitTitle: nil, reference: nil)
        let after = beta + "\n\n" + alpha
        let passage = AnchoringPassage(content: after, passage: SegmentedPassage(after))
        let (first, second) = (passage.passage.segments[0], passage.passage.segments[1])
        #expect(try await store.removeHighlights(inUnit: 7, charStart: first.start, charEnd: first.end,
                                                 on: passage) == 0)
        #expect(try await store.removeHighlights(inUnit: 7, charStart: second.start, charEnd: second.end,
                                                 on: passage) == 1)
    }

    /// Clearing has to ask for a mark as the page does, reference and all.
    /// Lines of the Geneva Bible as readers marked them and as corrected: the
    /// quote alone takes the first mark for verses 20 and 21 together, and
    /// finds the second nowhere.
    @Test func clearingAsksForAMarkByItsReferenceToo() async throws {
        let altar = "20. Then Noah built an altar to the Lord and tooke of euery cleane beast, and of euery "
            + "cleane foule, and offered burnt offerings vpon the altar.\n"
        let sauour = "a sauour of rest, and the Lord said in his heart, I will hencefoorth curse the ground no "
            + "more for mans cause: for the imagination of mans heart is euill, euen from his youth: neither "
            + "will I smite any more all things liuing, as I haue done."
        let genesis = try await markedBeforeACorrection(
            unit: 7, title: "Genesis 8", verses: [1],
            before: altar + "21. And the Lord smellled " + sauour,
            after: altar + "21. And the Lord smelled " + sauour)
        let (twenty, twentyOne) = (genesis.passage.segments[0], genesis.passage.segments[1])
        #expect(try await store.removeHighlights(inUnit: 7, charStart: twenty.start, charEnd: twenty.end,
                                                 on: genesis) == 0)
        #expect(try await store.removeHighlights(inUnit: 7, charStart: twentyOne.start, charEnd: twentyOne.end,
                                                 on: genesis) == 1)

        let praying = "3. Praying also for vs, that God may open vnto vs the doore of vtterance, to speake ye "
            + "mysterie of Christ: wherefore I am also in bonds,\n"
            + "18. The salutation by the hand of me Paul. Remember my bands. Grace be with you, Amen."
        let colossians = try await markedBeforeACorrection(
            unit: 8, title: "Colossians 4", verses: [0, 2],
            before: "2. Continue in prayer, and watch in the fame with thankesgiuing,\n" + praying
                + " ‘Written from Rome to the Colossians, and sent by Tychicus, and Onesimus.’",
            after: "2. Continue in prayer, and watch in the same with thankesgiuing,\n" + praying)
        let two = colossians.passage.segments[0]
        try await store.addHighlight(
            contentUnitId: 8, charStart: two.start, charEnd: two.end, colour: "yellow", quote: two.text,
            sourceTitle: nil, unitTitle: "Colossians 4", reference: "Colossians 4:2", on: colossians)
        #expect(try await store.highlights(forUnit: 8).map(\.colour) == ["yellow"])
    }

    /// Marks `verses` of `before` green and shows the unit as `after`, which
    /// stores where the mark is now. Returns the passage shown.
    private func markedBeforeACorrection(unit: Int, title: String, verses: [Int], before: String,
                                         after: String) async throws -> AnchoringPassage {
        let segments = SegmentedPassage(before).segments
        let marked = verses.map { segments[$0] }
        let numbers = marked.compactMap(\.number).map(String.init).joined(separator: ", ")
        try await store.addHighlight(
            contentUnitId: unit, charStart: marked[0].start, charEnd: marked[marked.count - 1].end, colour: "green",
            quote: marked.map(\.text).joined(separator: " "), sourceTitle: nil, unitTitle: title,
            reference: "\(title):\(numbers)")
        let passage = AnchoringPassage(content: after, passage: SegmentedPassage(after))
        let shown = try #require(try await store.anchoredHighlights(for: [unit: passage])[unit])
        #expect(shown.map(\.charStart) == [passage.passage.segments[verses[0]].start])
        #expect(shown.map(\.charEnd) == [passage.passage.segments[verses[verses.count - 1]].end])
        return passage
    }

    // MARK: Highlights

    @Test func highlightsRoundTrip() async throws {
        let added = try await mark(0, 57, "yellow")
        let stored = try await store.highlights(forUnit: 23558)
        #expect(stored == [added], "what a write returns equals what a read returns, dates included")
        #expect(stored.first?.colour == "yellow")
        #expect(stored.first?.reference == "Genesis 1:1")
        #expect(stored.first?.sourceTitle == nil)
    }

    /// Two colours over one verse has no meaning the reader could act on, and
    /// leaving the old row would grow the file on every change of mind.
    @Test func recolouringReplacesRatherThanLayers() async throws {
        try await mark(0, 57, "yellow")
        try await mark(0, 57, "green")
        #expect(try await store.highlights(forUnit: 23558).map(\.colour) == ["green"])
    }

    @Test func anOverlappingMarkClearsWhatItCovers() async throws {
        try await mark(0, 57, "yellow")
        try await mark(40, 120, "blue")
        #expect(try await store.highlights(forUnit: 23558).map(\.charStart) == [40])
    }

    @Test func aMarkThatDoesNotOverlapIsLeftAlone() async throws {
        try await mark(0, 57, "yellow")
        // Touching at 57 is not overlapping: the range end is exclusive.
        try await mark(57, 160, "blue")
        #expect(try await store.highlights(forUnit: 23558).count == 2)
    }

    @Test func removalIsByRangeNotById() async throws {
        try await mark(0, 57, "yellow")
        #expect(try await store.removeHighlights(inUnit: 23558, charStart: 10, charEnd: 20) == 1)
        #expect(try await store.highlights(forUnit: 23558).isEmpty)
        #expect(try await store.removeHighlights(inUnit: 23558, charStart: 10, charEnd: 20) == 0)
    }

    @Test func highlightsAreScopedToTheirPassage() async throws {
        try await mark(0, 57, "yellow")
        #expect(try await store.highlights(forUnit: 99999).isEmpty)
        try await mark(0, 57, "blue", unit: 99999)
        #expect(try await store.highlights(forUnit: 23558).map(\.colour) == ["yellow"])
    }

    @Test func deleteHighlightById() async throws {
        let first = try await mark(0, 10, "yellow")
        try await mark(20, 30, "blue")
        try await store.deleteHighlight(id: first.id)
        #expect(try await store.highlights(forUnit: 23558).map(\.colour) == ["blue"])
    }

    @Test func deletingUnplacedEntriesLeavesOtherEntriesIntact() async throws {
        let unplaced = try await mark(0, 10, "yellow", unit: 11)
        let active = try await mark(0, 10, "blue", unit: 12)
        try await database.queue.write { db in
            try db.execute(sql: "UPDATE highlights SET unplaced = 1 WHERE id = ?", arguments: [unplaced.id])
            try db.execute(sql: """
                INSERT INTO unplaced_bookmarks (content_unit_id, title, source_title, added_at)
                VALUES (11, 'First', 'A work', '2026-12-20T12:00:00.000'),
                       (12, 'Second', 'A work', '2026-12-20T12:00:00.000')
                """)
        }
        #expect(try await store.allHighlights(unplaced: true).map(\.id) == [unplaced.id])
        #expect(try await store.unplacedBookmarks().map(\.id) == [11, 12])

        try await store.deleteHighlight(id: unplaced.id)
        try await store.deleteUnplacedBookmark(contentID: 11)

        #expect(try await store.allHighlights().map(\.id) == [active.id])
        #expect(try await store.unplacedBookmarks().map(\.id) == [12])
    }

    @Test func overlapsMatchesTheSQL() {
        let highlight = Highlight(id: 1, contentUnitId: 1, charStart: 10, charEnd: 20, colour: "yellow",
                                  quote: "", sourceTitle: nil, unitTitle: nil, reference: nil,
                                  createdAt: .now, updatedAt: .now)
        #expect(highlight.overlaps(0, 11))
        #expect(highlight.overlaps(19, 30))
        #expect(highlight.overlaps(12, 14))
        #expect(highlight.overlaps(0, 100))
        #expect(!highlight.overlaps(0, 10))
        #expect(!highlight.overlaps(20, 30))
    }

    @Test func aPassageIsOrderedByStartThenAge() async throws {
        try await mark(50, 60, "blue")
        try await mark(0, 10, "yellow")
        try await mark(20, 30, "green")
        #expect(try await store.highlights(forUnit: 23558).map(\.charStart) == [0, 20, 50])
    }

    @Test func batchReadGroupsByUnitInTheSameOrder() async throws {
        try await mark(50, 60, "blue", unit: 1)
        try await mark(0, 10, "yellow", unit: 1)
        try await mark(5, 9, "green", unit: 2)
        let ids = Array(1...1200) // more than one statement's worth
        let grouped = try await store.highlights(forUnits: ids + [1])
        #expect(grouped.count == 1200, "every requested unit has an entry")
        #expect(grouped[1]?.map(\.charStart) == [0, 50])
        #expect(grouped[1] == (try await store.highlights(forUnit: 1)))
        #expect(grouped[2]?.map(\.colour) == ["green"])
        #expect(grouped[3] == [])
        #expect(try await store.highlights(forUnits: []).isEmpty)
    }

    @Test func allHighlightsIsNewestFirstAndLimited() async throws {
        // Written directly so the timestamps differ by more than the clock's
        // resolution; ties fall back to id, newest first.
        try await database.queue.write { db in
            for (index, stamp) in ["2026-09-01T12:00:00.000", "2026-09-03T12:00:00.000",
                                   "2026-09-02T12:00:00.000", "2026-09-03T12:00:00.000"].enumerated() {
                try db.execute(sql: """
                    INSERT INTO highlights (content_unit_id, char_start, char_end, colour, quote,
                                            created_at, updated_at) VALUES (?, 0, 1, 'yellow', '', ?, ?)
                    """, arguments: [index + 1, stamp, stamp])
            }
        }
        #expect(try await store.allHighlights().map(\.contentUnitId) == [4, 2, 3, 1])
        #expect(try await store.allHighlights(limit: 2).map(\.contentUnitId) == [4, 2])
    }

    /// The delete and the insert are one transaction: if the insert fails,
    /// the highlight it would have replaced is still there.
    @Test func aFailedReplacementKeepsTheOldHighlight() async throws {
        try await mark(0, 57, "yellow")
        try await database.queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse BEFORE INSERT ON highlights
                WHEN NEW.colour = 'red' BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        await #expect(throws: DatabaseError.self) { try await mark(0, 57, "red") }
        #expect(try await store.highlights(forUnit: 23558).map(\.colour) == ["yellow"])
    }

    // MARK: Notes

    /// Coming back to an older note makes it live again; it shouldn't stay
    /// buried under something merely created more recently.
    @Test func notesAreNewestFirstByWhenTheyWereLastWrittenIn() async throws {
        let first = try await store.createNote(contentUnitId: 1, charStart: nil, charEnd: nil, quote: "a",
                                               body: "first", sourceTitle: nil, unitTitle: nil, reference: nil)
        try await store.createNote(contentUnitId: 2, charStart: nil, charEnd: nil, quote: "b",
                                   body: "second", sourceTitle: nil, unitTitle: nil, reference: nil)
        try await Task.sleep(for: .milliseconds(5))
        try await store.updateNoteBody(id: first.id, body: "first, revisited")

        #expect(try await store.allNotes().map(\.body) == ["first, revisited", "second"])
        let revisited = try #require(try await store.note(id: first.id))
        #expect(revisited.updatedAt > revisited.createdAt)
        #expect(revisited.createdAt == first.createdAt)
    }

    @Test func theQuotationSurvivesEditingTheBody() async throws {
        let note = try await store.createNote(contentUnitId: 546, charStart: 10, charEnd: 34,
                                              quote: "We believe and confess…", sourceTitle: "Belgic Confession",
                                              unitTitle: "Article 3", reference: "Of the Holy Scripture")
        #expect(note.body == "")
        try await store.updateNoteBody(id: note.id, body: "Compare with Trent.")

        let stored = try await store.notes(forUnit: 546)
        #expect(stored.count == 1)
        #expect(stored.first?.quote == "We believe and confess…")
        #expect(stored.first?.body == "Compare with Trent.")
        #expect(stored.first?.reference == "Of the Holy Scripture")
        #expect(stored.first?.charStart == 10)
        #expect(stored.first?.charEnd == 34)
    }

    @Test func deletingOneLeavesTheRest() async throws {
        let note = try await store.createNote(contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil,
                                              body: "gone", sourceTitle: nil, unitTitle: nil, reference: nil)
        try await store.createNote(contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil,
                                   body: "kept", sourceTitle: nil, unitTitle: nil, reference: nil)
        try await store.deleteNote(id: note.id)

        #expect(try await store.countNotes() == 1)
        #expect(try await store.allNotes().map(\.body) == ["kept"])
        #expect(try await store.note(id: note.id) == nil)
    }

    @Test func aCreatedNoteEqualsItsStoredRow() async throws {
        let note = try await store.createNote(contentUnitId: 7, charStart: 1, charEnd: 2, quote: "q",
                                              body: "b", sourceTitle: "s", unitTitle: "u", reference: "r")
        #expect(try await store.note(id: note.id) == note)
    }

    @Test func allNotesHonoursItsLimit() async throws {
        for index in 0..<5 {
            try await store.createNote(contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil,
                                       body: "\(index)", sourceTitle: nil, unitTitle: nil, reference: nil)
        }
        #expect(try await store.allNotes(limit: 3).count == 3)
        #expect(try await store.allNotes().count == 5)
    }

    // MARK: Interop

    /// Rows as the Flutter app writes them (microsecond and millisecond
    /// stamps, nulls), plus damage it never would: one bad date costs that
    /// date, not the list.
    @Test func readsRowsTheFlutterAppWrote() async throws {
        try await database.queue.write { db in
            try db.execute(sql: """
                INSERT INTO notes (content_unit_id, char_start, char_end, quote, body, source_title,
                                   unit_title, reference, created_at, updated_at) VALUES
                (23558, 0, 57, 'In the beginning', 'Creation ex nihilo', 'KJV', 'Genesis 1', 'Genesis 1:1',
                 '2026-07-20T09:15:02.481233', '2026-07-21T18:00:00.000'),
                (NULL, NULL, NULL, NULL, 'standalone', NULL, NULL, NULL,
                 '2026-07-19T08:00:00.000', 'not a date')
                """)
        }
        // Ordered by the text of `updated_at`, as in Dart, so the damaged
        // value ("n" > "2") sorts first.
        let notes = try await store.allNotes()
        #expect(notes.map(\.body) == ["standalone", "Creation ex nihilo"])
        #expect(notes[0].contentUnitId == nil)
        #expect(notes[0].updatedAt == .distantPast)
        #expect(DartDateTime.string(from: notes[0].createdAt) == "2026-07-19T08:00:00.000")
        let written = notes[1]
        #expect(written.contentUnitId == 23558)
        #expect(written.reference == "Genesis 1:1")
        #expect(written.createdAt == DartDateTime.date(from: "2026-07-20T09:15:02.481233"))
        #expect(DartDateTime.string(from: written.updatedAt) == "2026-07-21T18:00:00.000")
    }

    @Test func writesTimestampsInTheDartLocalFormat() async throws {
        let highlight = try await mark(0, 5, "yellow")
        let stamp = try await database.queue.read { db in
            try String.fetchOne(db, sql: "SELECT created_at FROM highlights WHERE id = ?", arguments: [highlight.id])
        }
        let text = try #require(stamp)
        // yyyy-MM-ddTHH:mm:ss.mmm[uuu], no zone designator.
        #expect(text.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(\d{3})?/) != nil, "\(text)")
        #expect(DartDateTime.string(from: highlight.createdAt) == text)
    }

    // MARK: Changes

    @Test func everyWriteIsAnnounced() async throws {
        var changes = store.changes().makeAsyncIterator()
        // Another store on the same database sees the same notifications.
        var other = AnnotationStore(database: database).changes().makeAsyncIterator()

        let highlight = try await mark(0, 5, "yellow")
        #expect(await changes.next() != nil)
        #expect(await other.next() != nil)

        try await store.deleteHighlight(id: highlight.id)
        #expect(await changes.next() != nil)

        let note = try await store.createNote(contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil,
                                              body: "", sourceTitle: nil, unitTitle: nil, reference: nil)
        #expect(await changes.next() != nil)
        try await store.updateNoteBody(id: note.id, body: "x")
        #expect(await changes.next() != nil)
        try await store.deleteNote(id: note.id)
        #expect(await changes.next() != nil)
        try await mark(0, 5, "yellow")
        #expect(await changes.next() != nil)
        try await store.removeHighlights(inUnit: 23558, charStart: 0, charEnd: 5)
        #expect(await changes.next() != nil)
    }

    /// A burst of writes leaves one pending element, not one per write, and a
    /// write that changes nothing announces nothing.
    @Test func changesAreCoalescedAndOnlyForRealChanges() async throws {
        let stream = store.changes()
        try await mark(0, 5, "yellow")
        try await mark(10, 15, "yellow")
        try await mark(20, 25, "yellow")
        try await store.deleteNote(id: 12345)

        let received = Task {
            var count = 0
            for await _ in stream { count += 1 }
            return count
        }
        try await Task.sleep(for: .milliseconds(50))
        received.cancel()
        #expect(await received.value == 1)
    }
}
