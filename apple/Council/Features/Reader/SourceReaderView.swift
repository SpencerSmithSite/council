import CouncilCore
import SwiftUI

/// Read a work straight through: every section in one continuous scroll.
/// Mirrors `SourceReaderScreen` in lib/src/screens/source_reader_screen.dart,
/// which pages one section at a time; see apple/PLAN.md, Phase 3, for why this
/// one scrolls.
///
/// Each section is its title and its `PassageText`; tapping verses selects
/// them and brings up the selection toolbar (`passageActions`). The section
/// at the top of the screen is the reading position: it names the subtitle,
/// takes the bookmark button, and is saved as Flutter saves it
/// (`reading_position_<sourceId>`, a section index), so the next visit opens
/// there.
struct SourceReaderView: View {
    let sourceID: Int
    let title: String
    /// Open at the section holding this unit. Takes precedence over the saved
    /// reading position.
    var initialUnitID: Int?
    /// The search this was opened from: its words are marked in the opening
    /// section, and the first is scrolled into view.
    var find: SearchHits?
    /// Where in the opening section to open, in UTF-16 units: the place a
    /// verse sheet's row points to.
    var initialOffset: Int?

    @Environment(AppModel.self) private var model
    @Environment(ReaderStyle.self) private var style
    @Environment(\.isLookUp) private var isLookUp

    @State private var reader: SourceReaderModel
    @State private var selection = PassageSelection()
    /// Whether reading on finished a chapter (`ChapterReading`).
    @State private var chapters = ChapterReading()
    @State private var contentsIndex: ContentsIndex?
    @State private var showingContents = false
    @State private var showingControls = false
    @State private var bookmarked: Set<Int> = []
    /// The search's marks in the opening section, cleared when the reader
    /// starts selecting: by then they've done their job, and a mark over a
    /// verse being highlighted would hide the colour chosen.
    @State private var found: [Range<Int>] = []
    /// The search's words in the opening section's title, which FTS also
    /// searches: for a section found by its title alone, the only marks.
    @State private var foundInTitle: [Range<Int>] = []
    @State private var reveal = FindReveal()
    @State private var follow = SpeakingFollow()
    /// Whether the work is a Bible, whose chapters are set as the pages of a
    /// book, and where its paragraphs and lines of poetry begin.
    @State private var isBible = false
    @State private var bibleLayout: BibleLayout?
    /// Whether this is a Bible the verse sheet can answer for.
    @State private var verseNumbers: VerseNumbers?
    /// The reading plans through this work, so the last section of a day's
    /// portion can offer to mark it read.
    @State private var plans: [ReadingPlan] = []
    @State private var dayEnds = PlanDayEnds()
    /// The section a portion was just marked read at, the plan as it was,
    /// and what to say there.
    @State private var marked: (sectionID: Int, plan: ReadingPlan, day: Int, text: String)?

    init(sourceID: Int, title: String, initialUnitID: Int? = nil, find: SearchHits? = nil,
         initialOffset: Int? = nil) {
        self.sourceID = sourceID
        self.title = title
        self.initialUnitID = initialUnitID
        self.find = find
        self.initialOffset = initialOffset
        _reader = State(initialValue: SourceReaderModel(sourceID: sourceID, title: title, initialUnitID: initialUnitID))
    }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationSubtitle(selection.subtitle(otherwise: currentTitle))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // The reader is a place to read, not to switch tabs from; the
            // selection toolbar takes the bottom edge while it's up.
            .toolbar(.hidden, for: .tabBar)
            #endif
            // Customisable on iPad; a plain toolbar on the Mac. Pushed onto
            // the Library's stack, whose root has a search field, the Mac's
            // customisable toolbar crashed AppKit in toolbar layout
            // (NSToolbarItemViewer inserting a nil item) every time a work
            // was opened, on apple-native as well (2026-12-10): the same
            // fault as the shelf's own customisable toolbar beside its
            // search field (see `ReadView`).
            #if os(macOS)
            // In a sheet, whose top bar has room only for Back, the same
            // buttons go in the system's bar at its foot, giving way to the
            // passage actions while something is selected.
            .toolbar {
                if !isLookUp {
                    readerToolbar
                } else if selection.isEmpty {
                    ToolbarItemGroup(placement: .automatic) {
                        Group {
                            contentsButton
                            readingControlsButton
                            listenButton
                            bookmarkButton
                        }
                        .sheetFootButtons()
                    }
                }
            }
            #else
            .toolbar(id: "reader") { readerToolbar }
            #endif
            .passageActions(selection)
            // Read-aloud's controls, while this work is being read. Out of
            // the way while verses are selected: the selection's own toolbar
            // takes the bottom edge then.
            .safeAreaInset(edge: .bottom) {
                if model.readAloud.sourceID == sourceID, selection.isEmpty {
                    ReadAloudBar(player: model.readAloud)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.smooth, value: model.readAloud.sourceID == sourceID)
            .passageBookmarkCommand(PassageBookmark(isBookmarked: currentIsBookmarked, toggle: toggleBookmark))
            .sheet(isPresented: $showingContents) {
                if let contentsIndex {
                    ContentsSheet(index: contentsIndex, current: reader.currentIndex) { index in
                        selection.clear()
                        // A jump, even to the next chapter, isn't reading the
                        // one before to its end: nothing settling while it runs
                        // counts, and reading on is measured from where it lands.
                        chapters.jumpBegan()
                        Task {
                            await reader.jump(to: index)
                            // Unless the reader scrolled away before it landed.
                            chapters.jumpLanded(at: reader.scrolledSinceJump ? nil : index)
                        }
                    }
                    .councilTextScale()
                }
            }
            .councilScreenBackground()
            // Keyed on the library being open, as the shelf and the passage
            // screen are: a window restored at launch on a work ("Open in New
            // Window") puts the reader on screen before the corpus is open,
            // and it waited on its spinner for good.
            .task(id: model.library != nil) {
                guard let library = model.library else { return }
                if let slug = try? await library.bibleSlug(source: sourceID) {
                    bibleLayout = await BibleLayout.bundled(slug: slug)
                    isBible = true
                }
                // Before the text is up: a verse picked first would be kept
                // without its Bible, and offer no verse sheet.
                verseNumbers = try? await library.verseNumbers(source: sourceID)
                await reader.load(library: library, annotations: model.annotations, positions: model.readingPositions,
                                  revision: model.contentRevision)
                contentsIndex = ContentsIndex(titles: reader.sections.map(\.title))
                if let find, let unitID = initialUnitID, let unit = reader.loaded[unitID]?.unit {
                    found = find.ranges(in: unit.content)
                    foundInTitle = find.ranges(in: unit.title ?? "")
                }
                await reader.settle()
                await revealFound()
                // A pack change that landed while the work was loading.
                await contentChanged()
            }
            // A pack install, removal or replacement while the work is open:
            // `contentChanged` re-reads it if the corpus moved on since.
            .task(id: model.contentRevision) {
                await contentChanged()
            }
            .onChange(of: selection.isEmpty) { _, empty in
                if !empty {
                    found = []
                    foundInTitle = []
                }
            }
            .task(id: model.annotationsRevision) {
                await reader.reloadHighlights()
                if let unitID = selection.source?.unitID, let section = reader.loaded[unitID] {
                    selection.update(highlights: section.highlights, forUnit: unitID)
                }
            }
            // Read-aloud moved on to another section: bring it on screen,
            // unless the reader has scrolled away to read elsewhere.
            .onChange(of: model.readAloud.position?.unitID) { previous, unitID in
                guard let unitID, model.readAloud.sourceID == sourceID, follow.isFollowing,
                      unitID != reader.currentID, let index = reader.index(of: unitID) else { return }
                // Read Aloud moving on from the section before has read that
                // one to its end. Starting somewhere else is a jump, as from
                // the contents, and finishes nothing.
                let movedOn = previous.flatMap { reader.index(of: $0) } == index - 1
                if !movedOn { chapters.jumpBegan() }
                Task {
                    await reader.jump(to: index)
                    if !movedOn { chapters.jumpLanded(at: reader.scrolledSinceJump ? nil : index) }
                }
            }
            .task(id: model.readingPlansRevision) {
                plans = model.readingPlans.plans().filter { $0.sourceID == sourceID }
            }
            .task(id: model.bookmarksRevision) {
                bookmarked = Set(model.bookmarks.bookmarks().map(\.contentId))
            }
            .task(id: reader.currentIndex) {
                // Throttled: a fling past fifty chapters shouldn't write fifty
                // times. Cancelled and restarted by each new position.
                // A look-up from the verse sheet moves nothing: the reader is
                // still on the Bible page underneath.
                guard !isLookUp, reader.currentIndex != nil,
                      let index = await ReadingPlace.settled(after: .milliseconds(600), current: { reader.currentIndex })
                else { return }
                // Read on into the next section: the one before was read to
                // its end, and today counts as a day read (the widgets'
                // streak). A jump from the contents doesn't count.
                if chapters.settled(at: index) { model.noteChapterRead() }
                model.readingPositions.setPosition(index, forSource: sourceID)
                model.noteReading(sourceID: sourceID, title: title, author: reader.author,
                                  section: reader.sections.indices.contains(index) ? reader.sections[index].title : nil,
                                  index: index)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch reader.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            ContentUnavailableView("No Sections", systemImage: "book",
                                   description: Text("This work has no sections."))
        case .removed:
            ContentUnavailableView("Work Removed", systemImage: "books.vertical",
                                   description: Text("This work is no longer in your library."))
        case .failed(let message):
            ContentUnavailableView("Couldn't Open This Work", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .ready:
            scroll
        }
    }

    private var scroll: some View {
        @Bindable var reader = reader
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(reader.sections) { section in
                    ReaderSection(header: section, loaded: reader.loaded[section.id],
                                  length: reader.length(of: section.id),
                                  unread: reader.unread.contains(section.id),
                                  retry: { Task { await reader.retry(section.id) } },
                                  sourceTitle: title,
                                  bible: verseNumbers.map { .init(id: sourceID, title: title, numbers: $0) },
                                  selection: selection,
                                  opening: isBible ? ChapterOpening(title: section.title) : nil,
                                  setsPage: isBible && ChapterOpening(title: section.title) != nil,
                                  layout: bibleLayout?.chapter(section.title),
                                  store: model.annotations,
                                  found: section.id == initialUnitID ? found : [],
                                  foundInTitle: section.id == initialUnitID ? foundInTitle : [],
                                  anchor: section.id == initialUnitID ? anchor : nil,
                                  reveal: reveal,
                                  speaking: speaking(in: section.id),
                                  onSpeaking: { follow.keepInView($0, reader: reader, geometry: reveal.geometry) },
                                  follow: follow,
                                  planEnds: plansEnding(at: section.id),
                                  marked: marked?.sectionID == section.id
                                      ? marked.map { (plan: $0.plan, day: $0.day, text: $0.text) } : nil,
                                  onMarkRead: { markRead($0.plan, day: $0.day, at: section.id) })
                        .padding(.horizontal, style.horizontalMargin)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                        .onAppear { reader.sectionAppeared(section.id) }
                        .onDisappear { reader.sectionLeft(section.id) }
                        // The sections lie edge to edge, so exactly one runs
                        // across the top of the visible area (`.scrollView`
                        // space starts there, below the bars): that one is
                        // the reading position. Every move is reported, not
                        // only the moment one starts to cross, so a section
                        // already across when its neighbours change height
                        // is still the one named (`ReadingLine`).
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .scrollView)
                        } action: { frame in
                            reader.sectionMoved(section.id, top: Double(frame.minY),
                                                bottom: Double(frame.maxY))
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 24)
        }
        .scrollPosition($reader.scrollPosition, anchor: .top)
        .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in
            reveal.geometry = geometry
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting {
                reader.userScrolled()
                follow.userScrolled()
            }
        }
    }

    /// `initialOffset` as a range long enough to hold a word past any verse
    /// number or blank line it begins with. None for the section's own start,
    /// where the reader opens anyway.
    private var anchor: Range<Int>? {
        initialOffset.flatMap { $0 > 0 ? $0..<($0 + 40) : nil }
    }

    /// Scrolls the first search mark to a quarter of the way down the
    /// screen, unless it's already comfortably in view (a hit in verse 1) or
    /// the reader has started scrolling.
    ///
    /// By offset, from where the mark was laid out: the scroll position can
    /// only name sections, and a hit in Psalm 119 is two thousand points
    /// below the section's top. Waits up to a second for the section's text
    /// to lay out and report.
    private func revealFound() async {
        guard !found.isEmpty || anchor != nil else { return }
        for _ in 0..<20 {
            guard !reader.scrolledSinceJump else { return }
            if let mark = reveal.mark, let top = reveal.textTop, let geometry = reveal.geometry {
                // `containerSize` is the visible area, the bars already left
                // out, and the `.scrollView` space starts at its top, so the
                // mark's on-screen position is the text's top plus the mark.
                let visible = geometry.containerSize.height
                let markY = top + mark.minY
                if markY >= 0, markY + mark.height <= visible * 0.7 { return }
                // `scrollTo(y:)` measures from the top of the visible area,
                // where `contentOffset` measures from under the bar (it is
                // minus the top inset at rest): add the inset back, or it
                // lands that much short (checked: 116 points on an iPhone 17).
                let shift = markY - visible * 0.25
                reader.scrollPosition.scrollTo(y: geometry.contentOffset.y + geometry.contentInsets.top + shift)
                return
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// Re-reads the work after a pack change (`SourceReaderModel.reload`).
    /// A selection or a search's marks only outlast it where the text they
    /// point into came back the same.
    private func contentChanged() async {
        let selectedUnit = selection.source?.unitID
        let selectedText = selectedUnit.flatMap { reader.loaded[$0]?.unit.content }
        let foundText = initialUnitID.flatMap { reader.loaded[$0]?.unit.content }
        // Tried a few times: a pack still being written can keep the first
        // read out, and nothing else would ask again until the next change.
        let revision = model.contentRevision
        var read = await reader.reload(revision: revision)
        for delay in [500, 2000] where !read && reader.isBehind(revision) {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            read = await reader.reload(revision: revision)
        }
        guard read else { return }
        contentsIndex = reader.sections.isEmpty ? nil : ContentsIndex(titles: reader.sections.map(\.title))
        if let selectedUnit, reader.loaded[selectedUnit]?.unit.content != selectedText {
            selection.clear()
        }
        if let initialUnitID, reader.loaded[initialUnitID]?.unit.content != foundText {
            found = []
            foundInTitle = []
        }
    }

    /// The plans with a day to mark whose portion ends with section `id`,
    /// and that day: today's (the first unread, self-paced), or, going by
    /// the date, a missed day being caught up on.
    private func plansEnding(at id: Int) -> [PlanDayEnd] {
        guard !plans.isEmpty else { return [] }
        return dayEnds.ends(of: plans, in: reader.sections, on: .now)[id] ?? []
    }

    private func markRead(_ plan: ReadingPlan, day: Int, at sectionID: Int) {
        withAnimation(.smooth(duration: 0.3)) {
            var read = false
            model.changePlans { read = $0.markRead(plan.id, day: day) }
            plans = model.readingPlans.plans().filter { $0.sourceID == sourceID }
            // Nothing was marked if the plan was stopped in another window.
            guard read else { return }
            marked = (sectionID, plan, day, plan.done + 1 >= plan.days
                      ? String(localized: "Plan read through. Well done.")
                      : String(localized: "Day \(day + 1) of \(plan.days) read"))
        }
    }

    /// The words being read aloud in section `id`, if it's this work's.
    private func speaking(in id: Int) -> Range<Int>? {
        guard let position = model.readAloud.position, position.sourceID == sourceID,
              position.unitID == id else { return nil }
        return position.range
    }

    private var isReadingThis: Bool {
        model.readAloud.sourceID == sourceID
    }

    /// Listen: reads this work from the verses selected, else from the
    /// section at the top. Pauses and resumes once it's reading this work.
    private func listen() {
        let player = model.readAloud
        if isReadingThis, selection.isEmpty {
            player.togglePlayback()
            return
        }
        guard let library = model.library else { return }
        var start = reader.currentIndex ?? 0
        var segment: Int?
        if let unitID = selection.source?.unitID, let index = reader.index(of: unitID) {
            start = index
            segment = selection.indices(inUnit: unitID).min()
            selection.clear()
        }
        follow.resume()
        player.play(sourceID: sourceID, title: title, sections: reader.sections, start: start,
                    segment: segment, library: library)
    }

    private var currentTitle: String {
        guard let index = reader.currentIndex else { return "" }
        return reader.sections[index].title ?? "Section \(index + 1)"
    }

    /// Each item has an id so an iPad's toolbar can be customised. (Not the
    /// Mac's: see `body`.)
    @ToolbarContentBuilder
    private var readerToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "contents", placement: .primaryAction) { contentsButton }
        ToolbarItem(id: "reading-controls", placement: .primaryAction) { readingControlsButton }
        ToolbarItem(id: "listen", placement: .primaryAction) { listenButton }
        ToolbarItem(id: "bookmark", placement: .primaryAction) { bookmarkButton }
    }

    private var contentsButton: some View {
        Button("Contents", systemImage: "list.bullet") {
            showingContents = true
        }
        .disabled(contentsIndex == nil)
    }

    private var readingControlsButton: some View {
        Button("Reading Controls", systemImage: "textformat.size") {
            showingControls = true
        }
        .popover(isPresented: $showingControls) {
            ReadingControlsView()
                .councilTextScale()
                .presentationDetents([.medium])
                // No dimming and the page stays live behind the sheet,
                // so each change can be judged on the text.
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationCompactAdaptation(.sheet)
        }
    }

    private var listenButton: some View {
        let playing = isReadingThis && model.readAloud.isPlaying && selection.isEmpty
        return Button(playing ? "Pause Reading" : "Listen",
                      systemImage: playing ? "pause.circle" : "play.circle") {
            listen()
        }
        .disabled(reader.phase != .ready)
    }

    private var bookmarkButton: some View {
        Button(currentIsBookmarked ? "Remove Bookmark" : "Bookmark",
               systemImage: currentIsBookmarked ? "bookmark.fill" : "bookmark") {
            toggleBookmark()
        }
        .disabled(reader.currentID == nil)
    }

    private var currentIsBookmarked: Bool {
        reader.currentID.map(bookmarked.contains) ?? false
    }

    /// Bookmarks the section at the top, as the passage screen bookmarks a
    /// passage: the same entry (title, work, a preview), so the Bookmarks list
    /// can't tell which screen made it.
    private func toggleBookmark() {
        guard let id = reader.currentID, let index = reader.index(of: id) else { return }
        let section = reader.sections[index]
        let unit = reader.loaded[id]?.unit
        model.toggleBookmark(contentID: id,
                             title: unit?.title ?? section.title ?? "Untitled",
                             source: unit?.sourceTitle ?? title,
                             preview: unit.map { BookmarkPreview.text($0.content) })
    }
}

extension EnvironmentValues {
    /// Set inside the verse sheet, where a work is looked into rather
    /// than read: the saved place, Continue Reading and the reading streak
    /// stay as they were. Looking up Titus must not lose Romans.
    @Entry var isLookUp = false
}

/// Room for text on its way: as tall as that much of it is likely to be at the
/// width offered (`ReaderPrefetch.height`). A layout, so the height is right
/// the first time: one worked out from a width measured afterwards would
/// change under the lazy stack.
private struct StandInLayout: Layout {
    /// Nil for the height every stand-in has while the page is opening.
    let characters: Int?
    let advance: CGFloat
    let lineHeight: CGFloat
    /// Room for the spinner, or for saying the text couldn't be read.
    private static let least: CGFloat = 120

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let height = characters.map {
            ReaderPrefetch.height(characters: $0, advance: advance, lineHeight: lineHeight, width: width)
        } ?? SourceReaderModel.openingStandInHeight
        return CGSize(width: width, height: max(height, Self.least))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// One section: its title, then its text, or until that arrives a stand-in of
/// about the same height.
private struct ReaderSection: View {
    let header: SectionHeader
    let loaded: LoadedSection?
    /// How long its text is, in characters; nil while the page is opening.
    let length: Int?
    /// Whether the text couldn't be read, and how to try again.
    let unread: Bool
    let retry: () -> Void
    let sourceTitle: String
    let bible: PassageSource.Bible?
    let selection: PassageSelection
    /// The book and chapter, where the section is a chapter of the Bible.
    let opening: ChapterOpening?
    /// Whether the text is a Bible's, and where its breaks are if known.
    let setsPage: Bool
    let layout: ChapterLayout?
    let store: AnnotationStore?
    let found: [Range<Int>]
    let foundInTitle: [Range<Int>]
    let anchor: Range<Int>?
    let reveal: FindReveal
    let speaking: Range<Int>?
    let onSpeaking: (CGRect) -> Void
    let follow: SpeakingFollow
    /// The plans whose day's portion ends with this section.
    let planEnds: [PlanDayEnd]
    /// The plan (as it was) whose portion was just marked read here, the
    /// day, and what to say.
    let marked: (plan: ReadingPlan, day: Int, text: String)?
    let onMarkRead: (PlanDayEnd) -> Void

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(ReaderStyle.self) private var style
    @Environment(\.councilPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var currentDynamicTypeSize
    // The system's own step: the reader applies its size itself.
    @Environment(\.councilSystemDynamicTypeSize) private var systemDynamicTypeSize
    private var dynamicTypeSize: DynamicTypeSize { systemDynamicTypeSize ?? currentDynamicTypeSize }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let numeral = self.numeral
            if let opening, numeral != nil {
                // The numeral says which chapter, and is the heading; the
                // book is named where it begins.
                if opening.number == 1 {
                    Text(opening.book)
                        .font(style.typography.titleFont(dynamicTypeSize))
                        .foregroundStyle(palette.text)
                        .accessibilityHidden(true)
                }
            } else if let title = header.title, !title.isEmpty {
                Text(FindMarks.attributed(title, marks: foundInTitle, dark: colorScheme == .dark))
                    .font(style.typography.titleFont(dynamicTypeSize))
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            if let loaded {
                passage(loaded, numeral: numeral)
                    // A psalm of one or two lines still clears its numeral.
                    .frame(minHeight: numeral.map { $0.baseline + 8 }, alignment: .top)
                    .overlay(alignment: .topLeading) {
                        if let numeral, let opening { figures(numeral, opening) }
                    }
                    .accessibilityElement(children: .contain)
                ForEach(planEnds) { end in
                    PlanEnd(plan: end.plan, day: end.day, done: nil) { onMarkRead(end) }
                }
                if let marked {
                    // The same block, the button giving way to the
                    // confirmation, so the page above doesn't move.
                    PlanEnd(plan: marked.plan, day: marked.day, done: marked.text) {}
                }
            } else {
                StandInLayout(characters: length, advance: style.typography.averageAdvance(dynamicTypeSize),
                              lineHeight: style.typography.lineHeight(dynamicTypeSize)) { Color.clear }
                    .overlay(alignment: .top) {
                        if unread {
                            VStack(spacing: 12) {
                                Text("This section couldn't be opened.")
                                    .foregroundStyle(palette.secondaryLabel)
                                Button("Try Again", action: retry)
                                    .buttonStyle(.glass)
                            }
                            .padding(.top, 24)
                        } else {
                            ProgressView().padding(.top, 24)
                        }
                    }
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 12)
    }

    /// The chapter's number, let into the top of its text; nil where the
    /// text is too large or the page too narrow for it, and the chapter's
    /// name stands above instead.
    private var numeral: DroppedNumeral? {
        guard let opening, loaded?.passage.kind ?? .verse == .verse else { return nil }
        let type = style.typography.chapterType(dynamicTypeSize, text: PlatformColor(palette.text),
                                                accent: PlatformColor(palette.accent))
        return DroppedNumeral(opening.number, beside: type, startsWithPoetry: layout?.startsWithPoetry ?? false,
                              widest: sizeClass == .compact ? 120 : 170) {
            ReaderTypography.displayFont($0)
        }
    }

    private func figures(_ numeral: DroppedNumeral, _ opening: ChapterOpening) -> some View {
        Text(verbatim: "\(numeral.number)")
            .font(.custom("InstrumentSerif-Regular", fixedSize: numeral.size))
            .foregroundStyle(palette.text)
            // A search that matched the chapter's name.
            .background(foundInTitle.isEmpty ? Color.clear : Color(FindMarks.colour(dark: colorScheme == .dark)))
            .fixedSize()
            .alignmentGuide(.top) { $0[.firstTextBaseline] - numeral.baseline }
            .allowsHitTesting(false)
            .accessibilityLabel("\(opening.book) \(opening.number)")
            .accessibilityAddTraits(.isHeader)
            .accessibilitySortPriority(1)
    }

    private func passage(_ loaded: LoadedSection, numeral: DroppedNumeral?) -> some View {
        let source = PassageSource(unitID: loaded.unit.id,
                                   unitTitle: loaded.unit.title ?? header.title,
                                   sourceTitle: loaded.unit.sourceTitle ?? sourceTitle,
                                   passage: loaded.passage,
                                   content: loaded.unit.content,
                                   bible: bible)
        return PassageText(
            passage: loaded.passage,
            proofs: loaded.proofs?.texts ?? [],
            highlights: loaded.highlights,
            selected: selection.indices(inUnit: loaded.unit.id),
            onTap: { index in
                selection.toggle(index, in: source, highlights: loaded.highlights)
            },
            onProof: { selection.open($0, style: loaded.proofs?.style) },
            tapOpensProofs: selection.isEmpty,
            menu: { index in
                selection.include(index, in: source, highlights: loaded.highlights)
                return selection.menu(store: store, ask: { router?.ask(about: $0) })
            },
            copy: selection.copyCommand,
            found: found,
            onFoundLayout: found.isEmpty && anchor == nil ? nil : { reveal.mark = $0 },
            anchor: anchor,
            speaking: speaking,
            onSpeakingLayout: speaking == nil ? nil : onSpeaking,
            page: setsPage ? BiblePage(content: loaded.unit.content, layout: layout, numeral: numeral) : nil
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { top in
            if !found.isEmpty || anchor != nil { reveal.textTop = top }
            if speaking != nil { follow.textTop = top }
        }
    }
}

/// A plan with a day whose portion ends at a section, for `PlanEnd`.
struct PlanDayEnd: Identifiable {
    let plan: ReadingPlan
    let day: Int
    var id: String { plan.id }
}

/// Which sections end a day's portion, kept until the plans, the running order
/// or the date change. Every section on the page asks, each time the page is
/// drawn, and finding a year's readings among a Bible's 1,189 titles is too
/// much to do again for each.
@MainActor
private final class PlanDayEnds {
    private struct Key: Equatable {
        let plans: [ReadingPlan]
        let sections: [SectionHeader]
        let day: Date
    }
    private var key: Key?
    private var found: [Int: [PlanDayEnd]] = [:]

    func ends(of plans: [ReadingPlan], in sections: [SectionHeader], on now: Date) -> [Int: [PlanDayEnd]] {
        let key = Key(plans: plans, sections: sections, day: Calendar.current.startOfDay(for: now))
        if key == self.key { return found }
        let titles = sections.map(\.title)
        found = [:]
        for plan in plans {
            guard let today = plan.day(on: now) else { continue }
            let calendar = ReadingSchedule.forPlan(plan)
            // A day ends with the end of its last reading.
            func end(of day: Int) -> Int? {
                guard !plan.isRead(day),
                      let last = plan.readings(day, titles: titles, schedule: calendar).last?.sections.upperBound,
                      sections.indices.contains(last - 1) else { return nil }
                return sections[last - 1].id
            }
            // Today's first, then the missed days of a plan by the date,
            // the earliest first: one day of a plan to a section.
            var days: [Int: Int] = [:]
            if let id = end(of: today) { days[id] = today }
            if let dateDay = plan.dateDay(now) {
                for day in 0..<max(0, min(dateDay, plan.days)) {
                    if let id = end(of: day), days[id] == nil { days[id] = day }
                }
            }
            for (id, day) in days { found[id, default: []].append(PlanDayEnd(plan: plan, day: day)) }
        }
        self.key = key
        return found
    }
}

/// At the foot of the last section of a day's portion: a short rule in the
/// accent, which plan this was the reading for, and Mark as Read in Liquid
/// Glass. Set quietly after the text, where the reader arrives at it.
private struct PlanEnd: View {
    @Environment(\.councilPalette) private var palette
    let plan: ReadingPlan
    /// The day (0 for the first) this portion is.
    let day: Int
    /// What to say once the portion is marked, in the button's place.
    let done: String?
    let markRead: () -> Void

    var body: some View {
        VStack(spacing: QuietSpace.l) {
            Rectangle()
                .fill(palette.accent)
                .frame(width: 24, height: 1)
                .accessibilityHidden(true)
            Text("The end of day \(day + 1) in \(plan.name)")
                .font(.quietSecondary)
                .foregroundStyle(palette.secondaryLabel)
                .multilineTextAlignment(.center)
            ZStack {
                // Always laid out, so the block keeps its height when the
                // confirmation replaces it.
                Button("Mark as Read", systemImage: "checkmark", action: markRead)
                    .font(.quietSecondary.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .opacity(done == nil ? 1 : 0)
                    .disabled(done != nil)
                    .accessibilityHidden(done != nil)
                if let done {
                    Label(done, systemImage: "checkmark")
                        .font(.quietSecondary.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, QuietSpace.xxl)
    }
}

/// Where the opening section's first search mark is, for `revealFound`.
///
/// A plain class, not observed, on purpose: the scroll geometry and the
/// text's position change on every frame of a scroll, and nothing should
/// re-render for them. They're read once, when the reader opens.
@MainActor
final class FindReveal {
    /// The first mark, in the passage text's coordinates.
    var mark: CGRect?
    /// The passage text's top, in the scroll view's coordinates.
    var textTop: CGFloat?
    var geometry: ScrollGeometry?
}

/// The preview a bookmark carries: Flutter's `_getPreview`, whitespace
/// collapsed and cut at 100 characters.
enum BookmarkPreview {
    static func text(_ content: String) -> String {
        let cleaned = content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let units = Array(cleaned.utf16)
        guard units.count > 100 else { return cleaned }
        return String(decoding: units[0..<100], as: UTF16.self) + "..."
    }
}

/// Keeps the words being read aloud on screen as they move down the page,
/// until the reader scrolls away to read something else: then it lets them
/// be, and picks up again when they press Listen.
///
/// A plain class, not observed, for the reason `FindReveal` is one: the
/// text's position changes on every frame of a scroll.
@MainActor
final class SpeakingFollow {
    /// The speaking section's text top, in the scroll view's coordinates.
    var textTop: CGFloat?
    private(set) var isFollowing = true

    func userScrolled() { isFollowing = false }
    func resume() { isFollowing = true }

    /// `mark` (in the passage text's coordinates) has moved: scroll it to a
    /// third of the way down if it has left the comfortable middle of the
    /// screen, above the player bar.
    func keepInView(_ mark: CGRect, reader: SourceReaderModel, geometry: ScrollGeometry?) {
        guard isFollowing, let textTop, let geometry else { return }
        let visible = geometry.containerSize.height
        let top = textTop + mark.minY
        if top >= visible * 0.08, top + mark.height <= visible * 0.72 { return }
        let shift = top - visible * 0.3
        reader.scrollPosition.scrollTo(y: geometry.contentOffset.y + geometry.contentInsets.top + shift)
    }
}

/// Read-aloud's controls, floating over the foot of the reader in Liquid
/// Glass: what is being read, back and forward a verse or paragraph, play
/// and pause, the speed, and stop.
struct ReadAloudBar: View {
    let player: ReadAloudPlayer
    @Environment(\.councilPalette) private var palette

    var body: some View {
        @Bindable var player = player
        GlassEffectContainer {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.sectionTitle.isEmpty ? player.workTitle : player.sectionTitle)
                        .font(.quietSecondary.weight(.semibold))
                        .foregroundStyle(palette.text)
                    Text(status)
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                Button("Back", systemImage: "backward.fill") { player.skipBack() }
                    .frame(width: 36, height: 36)
                Button(player.isPlaying ? "Pause" : "Play",
                       systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    player.togglePlayback()
                }
                .font(.councilStyle(.title2))
                .frame(width: 44, height: 44)
                .contentTransition(.symbolEffect(.replace))
                Button("Forward", systemImage: "forward.fill") { player.skipForward() }
                    .frame(width: 36, height: 36)
                Menu {
                    Picker("Speed", selection: $player.rate) {
                        ForEach(ReadAloudSettings.rates, id: \.self) { rate in
                            Text(ReadAloudSettings.label(rate)).tag(rate)
                        }
                    }
                } label: {
                    Text(ReadAloudSettings.label(player.rate))
                        .font(.quietSecondary.weight(.medium).monospacedDigit())
                        .frame(minWidth: 40, minHeight: 36)
                }
                .menuIndicator(.hidden)
                .accessibilityLabel("Speed")
                .accessibilityValue(ReadAloudSettings.label(player.rate))
                Button("Stop Reading", systemImage: "xmark") { player.stop() }
                    .font(.quietSecondary)
                    .frame(width: 32, height: 32)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .tint(palette.accent)
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var status: String {
        switch player.status {
        case .loading: String(localized: "Preparing…")
        case .paused: String(localized: "Paused")
        case .failed(let message): message
        case .playing, .idle: player.voice?.name ?? ""
        }
    }
}
