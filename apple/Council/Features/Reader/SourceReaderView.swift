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

    @Environment(AppModel.self) private var model
    @Environment(ReaderStyle.self) private var style

    @State private var reader: SourceReaderModel
    @State private var selection = PassageSelection()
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

    init(sourceID: Int, title: String, initialUnitID: Int? = nil, find: SearchHits? = nil) {
        self.sourceID = sourceID
        self.title = title
        self.initialUnitID = initialUnitID
        self.find = find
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
            .toolbar(id: "reader") { readerToolbar }
            .passageActions(selection)
            .passageBookmarkCommand(PassageBookmark(isBookmarked: currentIsBookmarked, toggle: toggleBookmark))
            .sheet(isPresented: $showingContents) {
                if let contentsIndex {
                    ContentsSheet(index: contentsIndex, current: reader.currentIndex) { index in
                        selection.clear()
                        Task { await reader.jump(to: index) }
                    }
                }
            }
            .councilScreenBackground()
            // Keyed on the library being open, as the shelf and the passage
            // screen are: a window restored at launch on a work ("Open in New
            // Window") puts the reader on screen before the corpus is open,
            // and it waited on its spinner for good.
            .task(id: model.library != nil) {
                guard let library = model.library else { return }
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
            .task(id: model.bookmarksRevision) {
                bookmarked = Set(model.bookmarks.bookmarks().map(\.contentId))
            }
            .task(id: reader.currentIndex) {
                // Throttled: a fling past fifty chapters shouldn't write fifty
                // times. Cancelled and restarted by each new position.
                guard let index = reader.currentIndex else { return }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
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
                                  sourceTitle: title, selection: selection,
                                  store: model.annotations,
                                  found: section.id == initialUnitID ? found : [],
                                  foundInTitle: section.id == initialUnitID ? foundInTitle : [],
                                  reveal: reveal)
                        .padding(.horizontal, style.horizontalMargin)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                        .onAppear { reader.sectionAppeared(section.id) }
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
            if phase == .interacting { reader.userScrolled() }
        }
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
        guard !found.isEmpty else { return }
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
        guard await reader.reload(revision: model.contentRevision) else { return }
        contentsIndex = reader.sections.isEmpty ? nil : ContentsIndex(titles: reader.sections.map(\.title))
        if let selectedUnit, reader.loaded[selectedUnit]?.unit.content != selectedText {
            selection.clear()
        }
        if let initialUnitID, reader.loaded[initialUnitID]?.unit.content != foundText {
            found = []
            foundInTitle = []
        }
    }

    private var currentTitle: String {
        guard let index = reader.currentIndex else { return "" }
        return reader.sections[index].title ?? "Section \(index + 1)"
    }

    /// Each item has an id so the Mac's toolbar can be customised (View ▸
    /// Customize Toolbar…), and an iPad's with it.
    @ToolbarContentBuilder
    private var readerToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "contents", placement: .primaryAction) {
            Button("Contents", systemImage: "list.bullet") {
                showingContents = true
            }
            .disabled(contentsIndex == nil)
        }

        ToolbarItem(id: "reading-controls", placement: .primaryAction) {
            Button("Reading Controls", systemImage: "textformat.size") {
                showingControls = true
            }
            .popover(isPresented: $showingControls) {
                ReadingControlsView()
                    .presentationDetents([.medium])
                    // No dimming and the page stays live behind the sheet,
                    // so each change can be judged on the text, as in Books.
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationCompactAdaptation(.sheet)
            }
        }

        ToolbarItem(id: "bookmark", placement: .primaryAction) {
            Button(currentIsBookmarked ? "Remove Bookmark" : "Bookmark",
                   systemImage: currentIsBookmarked ? "bookmark.fill" : "bookmark") {
                toggleBookmark()
            }
            .disabled(reader.currentID == nil)
        }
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

/// One section: its title, then its text, or a stand-in of fixed height until
/// the text arrives.
private struct ReaderSection: View {
    let header: SectionHeader
    let loaded: LoadedSection?
    let sourceTitle: String
    let selection: PassageSelection
    let store: AnnotationStore?
    let found: [Range<Int>]
    let foundInTitle: [Range<Int>]
    let reveal: FindReveal

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(ReaderStyle.self) private var style
    @Environment(\.councilPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = header.title, !title.isEmpty {
                Text(FindMarks.attributed(title, marks: foundInTitle, dark: colorScheme == .dark))
                    .font(style.typography.titleFont(dynamicTypeSize))
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            if let loaded {
                passage(loaded)
            } else {
                Color.clear
                    .frame(height: SourceReaderModel.placeholderHeight)
                    .overlay(alignment: .top) {
                        ProgressView().padding(.top, 24)
                    }
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 12)
    }

    private func passage(_ loaded: LoadedSection) -> some View {
        let source = PassageSource(unitID: loaded.unit.id,
                                   unitTitle: loaded.unit.title ?? header.title,
                                   sourceTitle: loaded.unit.sourceTitle ?? sourceTitle,
                                   passage: loaded.passage)
        return PassageText(
            passage: loaded.passage,
            highlights: loaded.highlights,
            selected: selection.indices(inUnit: loaded.unit.id),
            onTap: { index in
                selection.toggle(index, in: source, highlights: loaded.highlights)
            },
            menu: { index in
                selection.include(index, in: source, highlights: loaded.highlights)
                return selection.menu(store: store, ask: { router?.ask(about: $0) })
            },
            copy: selection.copyCommand,
            found: found,
            onFoundLayout: found.isEmpty ? nil : { reveal.mark = $0 }
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { top in
            if !found.isEmpty { reveal.textTop = top }
        }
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
