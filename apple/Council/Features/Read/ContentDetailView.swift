import CouncilCore
import SwiftUI

/// One passage on its own: its text (markable, as in the reader), where it
/// comes from, its tags, a bookmark, Share, and a way into the whole work.
/// Mirrors the single-passage path of `ContentDetailScreen` in
/// lib/src/screens/content_detail_screen.dart.
///
/// This is where someone lands to check a citation, so, in Flutter's order,
/// the passage's provenance (`_Provenance`) comes first, then "Read in
/// Context", which answers the question provenance raises (having been told
/// where a passage comes from, the next thing wanted is to see it there),
/// then the passage itself, then its topics. A chapter-long passage would
/// otherwise push the way into the work far below the fold.
struct ContentDetailView: View {
    let contentID: Int

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.councilPalette) private var palette

    private enum Phase {
        case loading
        case loaded(LoadedSection, tags: [Tag])
        /// A bookmark or citation can outlive the passage it points at:
        /// corpus pruning removes units.
        case missing
        /// The library couldn't be read just now, which says nothing about
        /// whether the passage is in it.
        case failed
    }

    @State private var phase: Phase = .loading
    @State private var selection = PassageSelection()
    /// The Scripture it cites, where a tap opens it.
    @State private var proofs: SectionProofs?
    /// Counts reads of the marks, so an older one can't undo a newer.
    @State private var marksRead = 0
    @State private var isBookmarked = false
    /// Set where the passage is a chapter of the Bible.
    @State private var page: BiblePage?

    var body: some View {
        content
            .navigationTitle(navigationTitle)
            .navigationSubtitle(selection.subtitle(otherwise: ""))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // Pushed detail, and the selection toolbar wants the bottom edge.
            .toolbar(.hidden, for: .tabBar)
            #endif
            .toolbar {
                if case .loaded(let section, _) = phase {
                    ToolbarItem(placement: .primaryAction) {
                        Button(isBookmarked ? "Remove Bookmark" : "Bookmark",
                               systemImage: isBookmarked ? "bookmark.fill" : "bookmark") {
                            toggleBookmark(section.unit)
                        }
                    }
                    // The whole passage, as Flutter's share button sends it.
                    // Stood down while verses are selected: the selection's
                    // own Share is then the one that means something, and two
                    // Share buttons on screen would leave the reader guessing
                    // which sends what.
                    if selection.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(item: shareText(section.unit),
                                      subject: Text(nonEmpty(section.unit.title) ?? "From Council")) {
                                Label("Share Passage", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .passageActions(selection)
            .passageBookmarkCommand(bookmarkCommand)
            .councilScreenBackground(grouped: true)
            .task(id: LoadKey(ready: model.library != nil, revision: model.contentRevision)) { await load() }
            .task(id: model.annotationsRevision) { await reloadHighlights() }
            .task(id: model.bookmarksRevision) {
                isBookmarked = model.bookmarks.isBookmarked(contentID)
            }
    }

    /// What the passage is read for: the library opening, or a collection
    /// being added, updated or removed.
    private struct LoadKey: Equatable {
        let ready: Bool
        let revision: Int
    }

    /// Bookmarks ▸ Add Bookmark, once the passage is loaded.
    private var bookmarkCommand: PassageBookmark? {
        guard case .loaded(let section, _) = phase else { return nil }
        return PassageBookmark(isBookmarked: isBookmarked) { toggleBookmark(section.unit) }
    }

    private var navigationTitle: String {
        if case .loaded(let section, _) = phase {
            return section.unit.title ?? section.unit.sourceTitle ?? "Passage"
        }
        return "Passage"
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing:
            ContentUnavailableView(
                "This Passage Is No Longer Available", systemImage: "text.badge.xmark",
                description: Text("It may have been removed from the library. Saved links to it can be deleted."))
        case .failed:
            ContentUnavailableView {
                Label("Library Unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The library couldn't be read just now.")
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        case .loaded(let section, let tags):
            passageList(section, tags: tags)
        }
    }

    private func passageList(_ section: LoadedSection, tags: [Tag]) -> some View {
        let unit = section.unit
        let source = PassageSource(unitID: unit.id, unitTitle: unit.title, sourceTitle: unit.sourceTitle,
                                   passage: section.passage, content: unit.content)
        return List {
            Section {
                ProvenanceView(unit: unit)
                    .quietListRow()
                if let sourceID = unit.sourceId {
                    // 71 units carry a source_id with no row in `sources`, so
                    // the title can genuinely be missing; the work is still
                    // readable straight through, only its name is unknown.
                    NavigationLink(value: ReadingRoute.source(id: sourceID,
                                                              title: nonEmpty(unit.sourceTitle) ?? "Source",
                                                              unitID: unit.id)) {
                        Label("Read in Context", systemImage: "book.pages")
                            .foregroundStyle(palette.text)
                    }
                    .quietListRow()
                }
                if let author = LibraryAuthor.pageName(LibraryScope.writer(of: unit.sourceId,
                                                                      creditedTo: unit.sourceAuthor)) {
                    NavigationLink(value: ReadingRoute.author(author)) {
                        Label("Works by \(author)", systemImage: "person")
                            .foregroundStyle(palette.text)
                    }
                    .quietListRow()
                }
            } header: {
                if let kind = unitLabel(unit) { QuietLabel(verbatim: kind) }
            }

            Section {
                PassageText(
                    passage: section.passage,
                    proofs: proofs?.texts ?? [],
                    highlights: section.highlights,
                    selected: selection.indices(inUnit: unit.id),
                    onTap: { index in
                        selection.toggle(index, in: source, highlights: section.highlights)
                    },
                    onProof: { selection.open($0, style: proofs?.style) },
                    tapOpensProofs: selection.isEmpty,
                    menu: { index in
                        selection.include(index, in: source, highlights: section.highlights)
                        return selection.menu(store: model.annotations, ask: { router?.ask(about: $0) })
                    },
                    copy: selection.copyCommand,
                    page: page
                )
                .padding(.vertical, QuietSpace.xs)
                .quietListRow()
            }

            if !tags.isEmpty {
                Section {
                    ForEach(tags) { tag in
                        LabeledContent {
                            if let category = nonEmpty(tag.category) {
                                Text(category.capitalized)
                                    .foregroundStyle(palette.secondaryLabel)
                            }
                        } label: {
                            Text(tag.name)
                                .foregroundStyle(palette.text)
                        }
                        .quietListRow()
                    }
                } header: {
                    QuietLabel("Topics")
                }
            }
        }
    }

    /// "Article 4", "Question 12": Flutter's header line over the passage,
    /// from `unit_type` and `unit_number` (`_formatUnitType`).
    private func unitLabel(_ unit: ContentUnitRow) -> String? {
        let type = Self.formatUnitType(unit.unitType ?? "")
        let label = [type, unit.unitNumber.map(String.init)].compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " ")
        return label.isEmpty ? nil : label
    }

    private static func formatUnitType(_ type: String) -> String? {
        switch type {
        case "article": "Article"
        case "qa": "Question"
        case "section": "Section"
        case "chapter": "Chapter"
        case "canon": "Canon"
        // Guarded, as in Dart: a pack may carry an empty unit_type.
        case "": nil
        default: type.prefix(1).uppercased() + type.dropFirst()
        }
    }

    private func load() async {
        guard let library = model.library else { return }
        do {
            async let unit = library.contentUnit(id: contentID)
            async let tags = library.tags(forUnit: contentID)
            let row = try await unit
            let found = (try? await tags) ?? []
            guard !Task.isCancelled else { return }
            guard let row else {
                selection.clear()
                phase = .missing
                return
            }
            let passage = await Self.segment(row.content)
            let page = await Self.page(for: row, in: library)
            marksRead += 1
            let reading = marksRead
            let read = await anchoredHighlights(row.content, passage)
            let cited = await SectionProofs.read(row, in: library)
            guard !Task.isCancelled else { return }
            proofs = cited
            var highlights = read ?? []
            if case .loaded(let shown, _) = phase {
                if shown.unit.content != row.content {
                    // Verses chosen in wording that has since been corrected.
                    selection.clear()
                } else if read == nil {
                    // The marks couldn't be read, but these are still right.
                    highlights = shown.highlights
                }
            }
            self.page = page
            phase = .loaded(LoadedSection(unit: row, passage: passage, highlights: highlights), tags: found)
            // Marked or cleared while this was reading.
            if reading != marksRead { await reloadHighlights() }
        } catch {
            if Task.isCancelled { return }
            // What is on screen can still be read.
            if case .loaded = phase { return }
            phase = .failed
        }
    }

    /// How `unit` is set if it is a chapter of the Bible: as in the reader, but
    /// with every verse's number, since no numeral opens it here.
    private static func page(for unit: ContentUnitRow, in library: Library) async -> BiblePage? {
        guard let sourceID = unit.sourceId, ChapterOpening(title: unit.title) != nil,
              let slug = try? await library.bibleSlug(source: sourceID) else { return nil }
        let layout = await BibleLayout.bundled(slug: slug)
        return BiblePage(content: unit.content, layout: layout?.chapter(unit.title), numeral: nil)
    }

    private func reloadHighlights() async {
        marksRead += 1
        let reading = marksRead
        guard case .loaded(var section, let tags) = phase, model.annotations != nil else { return }
        guard let highlights = await anchoredHighlights(section.unit.content, section.passage),
              // A later read has the newer marks.
              reading == marksRead, highlights != section.highlights,
              // Text read again meanwhile came with marks of its own.
              case .loaded(let shown, _) = phase, shown.unit.content == section.unit.content else { return }
        section.highlights = highlights
        phase = .loaded(section, tags: tags)
        selection.update(highlights: highlights, forUnit: contentID)
    }

    /// This passage's highlights where their quotes now are, any that the
    /// corpus's corrections moved stored again.
    /// Nil when they couldn't be read.
    private func anchoredHighlights(_ content: String, _ passage: SegmentedPassage) async -> [Highlight]? {
        guard let store = model.annotations else { return nil }
        let passages = [contentID: AnchoringPassage(content: content, passage: passage)]
        return (try? await store.anchoredHighlights(for: passages))?[contentID]
    }

    private func toggleBookmark(_ unit: ContentUnitRow) {
        isBookmarked = model.toggleBookmark(contentID: contentID,
                                            title: unit.title ?? "Untitled",
                                            source: unit.sourceTitle ?? "Unknown Source",
                                            preview: BookmarkPreview.text(unit.content))
    }

    /// Flutter's `_shareContent` copies this to the clipboard; here it goes
    /// to the share sheet, which has Copy among its actions.
    private func shareText(_ unit: ContentUnitRow) -> String {
        PassageCitation.sharedPassage(title: unit.title, content: unit.content, sourceTitle: unit.sourceTitle)
    }

    @concurrent
    private nonisolated static func segment(_ content: String) async -> SegmentedPassage {
        SegmentedPassage(content)
    }
}

private func nonEmpty(_ text: String?) -> String? {
    guard let text, !text.isEmpty else { return nil }
    return text
}

/// Where this text came from: Flutter's `_Provenance`.
///
/// Most sources name a published edition and a URL; a handful are legacy
/// entries whose text is genuine but whose origin was never recorded, and
/// nobody can verify those. Presenting both alike would quietly lend the
/// second the credibility of the first, so the second says so, in the error
/// colour.
private struct ProvenanceView: View {
    let unit: ContentUnitRow
    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            Text(nonEmpty(unit.sourceTitle) ?? "Unknown source")
                .font(.quietRowTitle)
                .foregroundStyle(palette.text)

            if let tradition = nonEmpty(unit.tradition) {
                Text(tradition)
                    .font(.councilStyle(.caption).weight(.medium))
                    .foregroundStyle(palette.onAccentContainer)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(palette.accentContainer, in: .capsule)
            }

            let facts = [unit.sourceAuthor, unit.dateComposed, unit.license].compactMap(nonEmpty)
            if !facts.isEmpty {
                Text(facts.joined(separator: " · "))
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
            }

            if let address = nonEmpty(unit.sourceURL) {
                if let url = URL(string: address), url.scheme?.hasPrefix("http") == true {
                    Link(destination: url) {
                        Label(address, systemImage: "link")
                            .font(.quietMeta)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .councilLink()
                } else {
                    Label(address, systemImage: "link")
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                        .textSelection(.enabled)
                }
            } else {
                Label("The origin of this text was never recorded, so it can't be checked against a published edition.",
                      systemImage: "questionmark.circle")
                    .font(.quietMeta)
                    .foregroundStyle(palette.error)
            }
        }
        .padding(.vertical, 4)
    }
}
