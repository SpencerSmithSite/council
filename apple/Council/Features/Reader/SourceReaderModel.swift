import CouncilCore
import Observation
import SwiftUI

/// One section of the work, fetched: its row, its segments and its marks.
nonisolated struct LoadedSection: Sendable {
    let unit: ContentUnitRow
    let passage: SegmentedPassage
    var highlights: [Highlight]
    /// False when they couldn't be read, which isn't the same as having none.
    var highlightsRead = true
    /// Nil where the work's citations don't open.
    var proofs: SectionProofs?
}

/// The Scripture a section cites, for `PassageText` to open.
nonisolated struct SectionProofs: Sendable {
    let style: ProofTextStyle
    let texts: [ProofText]

    /// Nil where its work's citations don't open, or where that can't be
    /// read: the section still can.
    @concurrent
    static func read(_ unit: ContentUnitRow, in library: Library) async -> SectionProofs? {
        await read([unit], in: library)[unit.id]
    }

    /// By unit id. How a work cites is asked once for all its sections here.
    @concurrent
    static func read(_ units: [ContentUnitRow], in library: Library) async -> [Int: SectionProofs] {
        var out: [Int: SectionProofs] = [:]
        for (work, sections) in Dictionary(grouping: units, by: \.sourceId) {
            guard let work, let style = try? await library.proofTextStyle(source: work) else { continue }
            for unit in sections {
                out[unit.id] = SectionProofs(style: style, texts: ProofTexts.find(in: unit.content, style: style))
            }
        }
        return out
    }
}

/// The continuous reader's data: the work's running order, the sections
/// fetched so far, and the scroll position.
///
/// Flutter's `SourceReaderScreen` holds one section's text at a time ("loading
/// every section's text would mean holding a whole Bible in memory to read one
/// chapter of it"). The native reader scrolls the whole work, so it holds the
/// titles of every section and fetches text in small batches around whatever
/// comes on screen (`Library.contentUnits(ids:)`, with their highlights in the
/// same pass). A section not yet fetched stands in at about the height its text
/// will have (`ReaderPrefetch`), so the page moves little if it is seen.
@Observable @MainActor
final class SourceReaderModel {
    enum Phase: Equatable {
        case loading
        case ready
        case empty
        /// A pack change took the work out of the corpus while it was open.
        case removed
        case failed(String)
    }

    let sourceID: Int
    let title: String
    /// The work's author, for reading history; nil until loaded, or if it has none.
    private(set) var author: String?
    let initialUnitID: Int?

    private(set) var phase: Phase = .loading
    private(set) var sections: [SectionHeader] = []
    private(set) var loaded: [Int: LoadedSection] = [:]
    /// Sections whose text couldn't be read, for the page to say so and offer
    /// to try again, rather than show a spinner for good.
    private(set) var unread: Set<Int> = []

    /// The scroll view's position, by section id, anchored at the top: where
    /// the reader is. Set to jump; read to know which section is at the top.
    var scrollPosition = ScrollPosition(idType: Int.self)

    @ObservationIgnored private var indexByID: [Int: Int] = [:]
    @ObservationIgnored private var inFlight: Set<Int> = []
    @ObservationIgnored private var library: Library?
    @ObservationIgnored private var annotations: AnnotationStore?
    /// The `AppModel.contentRevision` the work was read at.
    @ObservationIgnored private var revision: Int?
    /// Bumped by `reload`, so a fetch that set out before it doesn't land
    /// text the corpus has since replaced.
    @ObservationIgnored private var generation = 0
    /// The sections in the lazy stack now.
    @ObservationIgnored private var onScreen: Set<Int> = []
    /// Fetched sections off screen whose marks may have changed since: read
    /// again when they come back.
    @ObservationIgnored private var staleMarks: Set<Int> = []
    /// Counts reads of the marks, so one begun before a change to them can't
    /// put the page back as it was.
    @ObservationIgnored private var marksRead = 0

    /// How long each section is, by id; empty if that couldn't be read, when
    /// every section counts as a chapter's length.
    @ObservationIgnored private var lengths: [Int: Int] = [:]

    /// How long section `id` is, in characters, for its stand-in's height; nil
    /// until the page has come to rest where it opened, when every stand-in
    /// is the same height.
    ///
    /// The lazy stack appears to find a far-off section by the average height
    /// of those it has seen, and stand-ins of many heights move that average
    /// while it is still looking: opening the KJV at Psalm 119, it drew
    /// 1 Chronicles first and took twice as long to arrive.
    func length(of id: Int) -> Int? { hasOpened ? lengths[id] ?? ReaderPrefetch.unknownLength : nil }

    /// Every stand-in's height until then.
    nonisolated static let openingStandInHeight: CGFloat = 900

    /// Whether the page has come to rest where it opened.
    private(set) var hasOpened = false

    init(sourceID: Int, title: String, initialUnitID: Int?) {
        self.sourceID = sourceID
        self.title = title
        self.initialUnitID = initialUnitID
    }

    /// The id of the section at the top of the screen.
    ///
    /// Told by the sections themselves (`sectionMoved`) where it can be:
    /// the scroll position's own view id lagged when scrolling back, still
    /// naming Romans 9 with the end of Romans 8 filling the screen.
    var currentID: Int? {
        if let topID, indexByID[topID] != nil { return topID }
        return scrollPosition.viewID(type: Int.self) ?? openingID
    }

    /// The section last seen across the top edge of the visible area; nil
    /// after a jump until the section landed on reports in.
    private(set) var topID: Int?

    /// Where the sections sit, from the top of the visible area, and which
    /// of them are on screen.
    @ObservationIgnored private var laidOut = ReadingLine.Sections<Int>()

    /// Section `id` was laid out at `top...bottom`; the section at the top is
    /// decided again from every section on screen, so one already across the
    /// line when its neighbours change height is still found (`ReadingLine`).
    func sectionMoved(_ id: Int, top: Double, bottom: Double) {
        laidOut.moved(id, to: ReadingLine.Span(top: top, bottom: bottom))
        findTop()
    }

    /// Section `id` left the lazy stack; its last position no longer says
    /// anything.
    func sectionLeft(_ id: Int) {
        laidOut.left(id)
        onScreen.remove(id)
    }

    private func findTop() {
        if let at = laidOut.section(at: Self.readingLine), topID != at { topID = at }
    }

    /// How far below the top of the visible area a section must reach to be
    /// the one being read: a hair, so a heading that has just gone under
    /// the bar has taken over.
    private static let readingLine: Double = 1

    var currentIndex: Int? {
        currentID.flatMap { indexByID[$0] }
    }

    /// Where the reader opened, until the scroll view reports a position.
    private var openingID: Int?

    func index(of id: Int) -> Int? { indexByID[id] }

    /// Loads the running order and the first batch of text, then opens at
    /// the section holding `initialUnitID`, else where this work was left
    /// (`ReadingPositionStore`), as Flutter's `_load` does: a named unit that
    /// isn't in the work any more (a citation kept across a pack change)
    /// falls through to the saved place rather than to nothing.
    func load(library: Library, annotations: AnnotationStore?, positions: ReadingPositionStore,
              revision: Int) async {
        guard phase == .loading else { return }
        self.library = library
        self.annotations = annotations
        self.revision = revision
        do {
            let sections = try await library.sections(ofSource: sourceID)
            guard !sections.isEmpty else {
                phase = .empty
                return
            }
            self.sections = sections
            lengths = (try? await library.sectionLengths(ofSource: sourceID)) ?? [:]
            author = try? await library.source(id: sourceID)?.author
            indexByID = Dictionary(sections.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })

            let asked = initialUnitID.flatMap { indexByID[$0] }
            let start = min(max(asked ?? positions.position(forSource: sourceID), 0), sections.count - 1)
            // Text first, so the section the reader lands on is laid out at
            // its real height before the scroll view first measures it.
            await fetch(window(around: start))
            openingID = sections[start].id
            scrollPosition = ScrollPosition(id: sections[start].id, anchor: .top)
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Reads the work again after a pack install, removal or replacement
    /// changed the corpus (`AppModel.contentRevision`, `revision` its value
    /// now): the running order, and the text around the reader, which a
    /// replaced pack may have rewritten. Returns whether it re-read anything;
    /// nothing is done for the revision the work was already read at, or
    /// before the first load has finished.
    ///
    /// The new text is fetched before anything is swapped, so the page
    /// changes in one step. A reader whose section is still in the work stays
    /// where they are, scroll offset and all; one whose section went is put
    /// at the same place in the running order. A work the change took out of
    /// the corpus says so (`removed`), and comes back if a later change
    /// returns it.
    @discardableResult
    func reload(revision: Int) async -> Bool {
        guard let library, phase != .loading, revision != self.revision else { return false }
        let previous = self.revision
        self.revision = revision
        generation += 1
        let keptID = currentID
        let keptIndex = currentIndex ?? 0
        do {
            let fresh = try await library.sections(ofSource: sourceID)
            // A newer change began while this one was reading.
            guard revision == self.revision else { return true }
            guard !fresh.isEmpty else {
                sections = []
                indexByID = [:]
                loaded = [:]
                unread = []
                openingID = nil
                topID = nil
                // So nothing (the bookmark button) still names a section.
                scrollPosition = ScrollPosition(idType: Int.self)
                phase = .removed
                return true
            }
            let freshIndex = Dictionary(fresh.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            let kept = keptID.flatMap { freshIndex[$0] }
            let start = kept ?? min(keptIndex, fresh.count - 1)
            let freshLengths = (try? await library.sectionLengths(ofSource: sourceID)) ?? [:]
            let around = Self.window(around: start, in: fresh, lengths: freshLengths)
            let marks = marksRead
            let fetched = try await Self.fetch(around, library: library, annotations: annotations)
            guard revision == self.revision else { return true }
            sections = fresh
            lengths = freshLengths
            indexByID = freshIndex
            loaded = fetched
            unread = Set(around).subtracting(fetched.keys)
            // Marked or cleared while this was reading.
            staleMarks = marks == marksRead ? [] : Set(fetched.keys)
            readMissingMarks(in: fetched)
            if !staleMarks.isEmpty { Task { await readMarks(of: staleMarks.intersection(onScreen)) } }
            if phase != .ready {
                openingID = fresh[start].id
                scrollPosition = ScrollPosition(id: fresh[start].id, anchor: .top)
                phase = .ready
            } else if kept == nil {
                openingID = fresh[start].id
                topID = nil
                scrollPosition.scrollTo(id: fresh[start].id, anchor: .top)
            }
        } catch {
            guard revision == self.revision else { return true }
            // Not read at this revision after all, so the next chance is taken.
            self.revision = previous
            // A reader already on the page keeps it rather than trading the
            // text for an error.
            if phase != .ready { phase = .failed(error.localizedDescription) }
            return false
        }
        return true
    }

    /// Whether the page is still at an earlier `AppModel.contentRevision`.
    func isBehind(_ revision: Int) -> Bool { phase != .loading && self.revision != revision }

    /// Jumps to a section (the contents sheet), fetching its batch first so
    /// it lands at its true height.
    func jump(to index: Int) async {
        guard sections.indices.contains(index) else { return }
        let id = sections[index].id
        await fetch(window(around: index))
        // A pack change can have replaced the running order meanwhile.
        guard indexByID[id] != nil else { return }
        openingID = id
        topID = nil
        scrollPosition.scrollTo(id: id, anchor: .top)
        await settle()
    }

    /// Set by the first touch after a jump, so `settle` never pulls the page
    /// out from under a reader who has started scrolling.
    @ObservationIgnored private(set) var scrolledSinceJump = false

    func userScrolled() { scrolledSinceJump = true }

    /// Scrolls to the section opened or jumped to again, a few times over the
    /// next half second, until the reader touches the screen.
    ///
    /// A lazy stack positions a far-off section from *estimated* heights for
    /// everything above it, and the sections around the landing place then
    /// lay out (and fetch) at their real heights, which moves the target. In
    /// the 1,189-chapter KJV a first jump to Psalm 119 came to rest at verse
    /// 56; scrolling again once the neighbours have their true heights lands
    /// on the heading. Revelation 22 and second visits were already exact.
    func settle() async {
        // However this ends, and even if the work couldn't be read: a later
        // `reload` that brings it back doesn't settle.
        defer { opened() }
        guard let target = openingID else { return }
        scrolledSinceJump = false
        for delay in [60, 180, 400] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !scrolledSinceJump, openingID == target else { return }
            scrollPosition.scrollTo(id: target, anchor: .top)
        }
        // Before the pause below, so the page is still when it ends.
        opened()
        // While the neighbours took their real heights, one above the target
        // could cross the top edge for a moment and report itself, and the
        // target, already at the top, never reported again: opening Morning
        // and Evening at 14 December saved the 13th's morning as the place.
        // Once the page has come to rest on the target, that is the place.
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        if !scrolledSinceJump, openingID == target { topID = target }
    }

    /// The page is where it opened: stand-ins take their own heights, and the
    /// rest of the text around the reader is fetched.
    private func opened() {
        guard !hasOpened else { return }
        hasOpened = true
        for id in onScreen { fetchAround(id) }
    }

    /// A section came on screen: it may be the one at the top now, and it
    /// and its neighbours should be fetched.
    func sectionAppeared(_ id: Int) {
        laidOut.appeared(id)
        onScreen.insert(id)
        findTop()
        if staleMarks.contains(id) { Task { await readMarks(of: staleMarks.intersection(onScreen)) } }
        fetchAround(id)
    }

    private func fetchAround(_ id: Int) {
        guard let index = indexByID[id] else { return }
        let wanted = window(around: index).filter { loaded[$0] == nil && !inFlight.contains($0) }
        guard !wanted.isEmpty else { return }
        Task { await fetch(wanted) }
    }

    /// Re-reads the highlights of the sections on screen, after the store
    /// announces a write (`AppModel.annotationsRevision`), and of the others
    /// when they come back to it: a long sitting can have fetched hundreds.
    func reloadHighlights() async {
        guard !loaded.isEmpty else { return }
        marksRead += 1
        staleMarks = Set(loaded.keys)
        await readMarks(of: staleMarks.intersection(onScreen))
    }

    private func readMarks(of ids: Set<Int>) async {
        guard let annotations else { return }
        let passages = loaded.filter { ids.contains($0.key) }
            .mapValues { AnchoringPassage(content: $0.unit.content, passage: $0.passage) }
        guard !passages.isEmpty else { return }
        let (started, reading) = (generation, marksRead)
        guard let highlights = try? await annotations.anchoredHighlights(for: passages),
              // Text or marks changed meanwhile: whoever changed them reads
              // them again, and these belong to what was there before.
              started == generation, reading == marksRead else { return }
        staleMarks.subtract(ids)
        for (id, marks) in highlights where loaded[id] != nil {
            if loaded[id]?.highlights != marks { loaded[id]?.highlights = marks }
            loaded[id]?.highlightsRead = true
        }
    }

    /// Marks that couldn't be read with their text are asked for once more
    /// shortly, and again whenever their section comes back on screen.
    private func readMissingMarks(in fetched: [Int: LoadedSection]) {
        let missing = Set(fetched.filter { !$0.value.highlightsRead }.keys)
        guard !missing.isEmpty else { return }
        staleMarks.formUnion(missing)
        Task {
            try? await Task.sleep(for: .seconds(1))
            await readMarks(of: missing)
        }
    }

    /// Fetches section `id` and those around it again (Try Again).
    func retry(_ id: Int) async {
        guard let index = indexByID[id] else { return }
        let ids = window(around: index)
        unread.subtract(ids)
        await fetch(ids)
    }

    /// With no lengths, only the nearest few, until the page has opened
    /// (`length(of:)`): a short psalm's many neighbours, all arriving at
    /// once, move the average too.
    private func window(around index: Int) -> [Int] {
        Self.window(around: index, in: sections, lengths: hasOpened ? lengths : [:])
    }

    private static func window(around index: Int, in sections: [SectionHeader], lengths: [Int: Int]) -> [Int] {
        ReaderPrefetch.window(around: index, count: sections.count) { lengths[sections[$0].id] }?
            .map { sections[$0].id } ?? []
    }

    private func fetch(_ ids: [Int]) async {
        let wanted = ids.filter { loaded[$0] == nil && !inFlight.contains($0) }
        guard let library, !wanted.isEmpty else { return }
        let started = generation
        inFlight.formUnion(wanted)
        defer { inFlight.subtract(wanted) }
        let marks = marksRead
        // A second try before saying it can't be read: the first can meet the
        // database busy with a pack being added.
        var fetched = try? await Self.fetch(wanted, library: library, annotations: annotations)
        if fetched == nil, started == generation {
            try? await Task.sleep(for: .milliseconds(500))
            fetched = try? await Self.fetch(wanted, library: library, annotations: annotations)
        }
        guard started == generation else { return }
        let read = fetched ?? [:]
        for (id, section) in read {
            loaded[id] = section
        }
        unread.subtract(read.keys)
        unread.formUnion(wanted.filter { read[$0] == nil })
        // Marked or cleared while this was reading.
        if marks != marksRead { staleMarks.formUnion(read.keys) }
        readMissingMarks(in: read)
        let stale = staleMarks.intersection(onScreen)
        if !stale.isEmpty { await readMarks(of: stale) }
    }

    /// The query and the segmentation, off the main actor: segmenting a long
    /// chapter is real work, and a batch is several of them.
    @concurrent
    private nonisolated static func fetch(_ ids: [Int], library: Library,
                                          annotations: AnnotationStore?) async throws -> [Int: LoadedSection] {
        let rows = try await library.contentUnits(ids: ids)
        let passages = rows.mapValues { AnchoringPassage(content: $0.content, passage: SegmentedPassage($0.content)) }
        // Anchored rather than read as stored: a corrected passage's text can
        // have moved out from under its highlights' offsets.
        let highlights = try? await annotations?.anchoredHighlights(for: passages)
        let proofs = await SectionProofs.read(Array(rows.values), in: library)
        var out: [Int: LoadedSection] = [:]
        for (id, row) in rows {
            out[id] = LoadedSection(unit: row, passage: passages[id]?.passage ?? SegmentedPassage(row.content),
                                    highlights: highlights?[id] ?? [],
                                    highlightsRead: highlights != nil || annotations == nil,
                                    proofs: proofs[id])
        }
        return out
    }
}
