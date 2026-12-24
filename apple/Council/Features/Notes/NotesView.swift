import CouncilCore
import SwiftUI
import UniformTypeIdentifiers

/// Everything the reader has written or marked, newest first. Mirrors
/// `NotesScreen` in lib/src/screens/notes_screen.dart.
///
/// Notes and highlights have separate lists, with unplaced entries from
/// replaced works grouped by work in their own list.
///
/// Notes are ordered by when they were last written in (`allNotes`), so a note
/// the reader came back to is live again; highlights by when they were made.
/// Tapping a note opens it in the editor; tapping a highlight opens its
/// passage, as Flutter's `ContentDetailScreen` push does.
///
/// The search field is new: Flutter has none. It filters the list showing by
/// the words of the note, the quotation, the reference and the work.
///
/// Export, in the toolbar, writes every note, highlight and bookmark to one
/// Markdown file (`NotesExportButton`).
struct NotesView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case notes, highlights, unplaced
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .notes: "Notes"
            case .highlights: "Highlights"
            case .unplaced: "Unplaced"
            }
        }
    }

    @Environment(AppModel.self) private var model

    @State private var kind: Kind = .notes
    /// Nil until the first load finishes.
    @State private var notes: [Note]?
    @State private var highlights: [Highlight]?
    @State private var unplacedNotes: [Note] = []
    @State private var unplacedHighlights: [Highlight] = []
    @State private var unplacedBookmarks: [Bookmark] = []
    @State private var loadError: String?
    @State private var query = ""
    /// The Mac's Export button was pressed (`notesExporter`).
    @State private var exportRequested = false

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        content
            .quietNavigationTitle("Notes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .councilScreenBackground()
            .quietMeasure()
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .principal) { kindPicker }
                #endif
                // Both lists and the bookmarks go in one file, so it's the
                // page's action rather than either list's.
                ToolbarItem(placement: .primaryAction) { NotesExportButton(requested: $exportRequested) }
            }
            .notesExporter(requested: $exportRequested)
            .searchable(text: $query, prompt: "Search saved entries")
            // Every highlight or note write, from any screen, moves the
            // revision, so a note edited in the reader's sheet or deleted in
            // its editor is reflected here without a pull to refresh.
            .task(id: NotesKey(ready: model.annotations != nil, revision: model.annotationsRevision)) {
                await load()
            }
    }

    /// Notes or Highlights. In the bar's centre on iPhone and iPad; on the
    /// Mac beside the page's title, where it is the page's own control
    /// rather than a third shape in the toolbar beside the search field and
    /// the sidebar button, which it was shorter than.
    private var kindPicker: some View {
        Picker("Show", selection: $kind) {
            ForEach(Kind.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// The Mac's page header, with the Notes/Highlights switch.
    private var pageHeader: QuietPageHeader<some View> {
        QuietPageHeader("Notes", subtitle: subtitle) {
            #if os(macOS)
            kindPicker
                .controlSize(.large)
            #endif
        }
    }

    private var subtitle: Text? {
        switch kind {
        case .notes:
            guard let count = notes?.count, count > 0 else { return nil }
            return Text(count == 1 ? "1 note" : "\(count) notes")
        case .highlights:
            guard let count = highlights?.count, count > 0 else { return nil }
            return Text(count == 1 ? "1 highlight" : "\(count) highlights")
        case .unplaced:
            return nil
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.annotations == nil {
            // The user database failed to open, or the app is still starting.
            switch model.state {
            case .preparing:
                ProgressView()
                    .quietPageHeader(pageHeader)
            default:
                ContentUnavailableView {
                    Label("Notes Unavailable", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Your notes and highlights couldn’t be opened.")
                } actions: {
                    if model.userDataUnavailable {
                        Button("Try Again") { Task { await model.retryUserData() } }
                    }
                }
                .quietPageHeader(pageHeader)
            }
        } else if let loadError {
            ContentUnavailableView("Notes Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
                .quietPageHeader(pageHeader)
        } else {
            switch kind {
            case .notes: notesList
            case .highlights: highlightsList
            case .unplaced: unplacedList
            }
        }
    }

    @ViewBuilder
    private var notesList: some View {
        if let notes {
            let shown = notes.filter { matches([$0.body, $0.quote, $0.reference, $0.sourceTitle]) }
            if notes.isEmpty {
                QuietEmptyState("No notes yet",
                                message: Text("While reading, tap a verse or paragraph and choose Note to write about it."))
                    .quietPageHeader(pageHeader)
            } else if shown.isEmpty {
                QuietEmptyState("Nothing found",
                                message: Text("Nothing here matches “\(trimmedQuery)”."))
                    .quietPageHeader(pageHeader)
            } else {
                List {
                    pageHeader.listRow()
                    ForEach(shown) { note in
                        NavigationLink(value: ReadingRoute.note(id: note.id)) {
                            NoteRow(note: note)
                        }
                        .deleteWithConfirmation(title: "Delete this note?") {
                            try await delete(note: note)
                        }
                        .quietListRow()
                    }
                }
                .refreshable { await load() }
            }
        } else {
            ProgressView()
                .quietPageHeader(pageHeader)
        }
    }

    @ViewBuilder
    private var highlightsList: some View {
        if let highlights {
            let shown = highlights.filter { matches([$0.quote, $0.reference, $0.sourceTitle]) }
            if highlights.isEmpty {
                QuietEmptyState("Nothing highlighted yet",
                                message: Text("Tap a verse or paragraph while reading, then choose a colour."))
                    .quietPageHeader(pageHeader)
            } else if shown.isEmpty {
                QuietEmptyState("Nothing found",
                                message: Text("Nothing here matches “\(trimmedQuery)”."))
                    .quietPageHeader(pageHeader)
            } else {
                List {
                    pageHeader.listRow()
                    ForEach(shown) { highlight in
                        NavigationLink(value: ReadingRoute.passage(id: highlight.contentUnitId)) {
                            HighlightRow(highlight: highlight)
                        }
                        .deleteWithConfirmation(title: "Delete this highlight?") {
                            try await delete(highlight: highlight)
                        }
                        .quietListRow()
                    }
                }
                .refreshable { await load() }
            }
        } else {
            ProgressView()
                .quietPageHeader(pageHeader)
        }
    }

    @ViewBuilder
    private var unplacedList: some View {
        let unknown = "Unknown work"
        let notes = Dictionary(grouping: unplacedNotes.filter {
            matches([$0.body, $0.quote, $0.sourceTitle])
        }) { $0.sourceTitle ?? unknown }
        let highlights = Dictionary(grouping: unplacedHighlights.filter {
            matches([$0.quote, $0.sourceTitle])
        }) { $0.sourceTitle ?? unknown }
        let bookmarks = Dictionary(grouping: unplacedBookmarks.filter {
            matches([$0.title, $0.preview, $0.source])
        }, by: \.source)
        let works = Set(notes.keys).union(highlights.keys).union(bookmarks.keys)
        if works.isEmpty {
            if trimmedQuery.isEmpty {
                QuietEmptyState("No unplaced entries", message: Text(
                    "Notes, highlights and bookmarks from replaced passages appear here when their original passage cannot be found."))
                    .quietPageHeader(pageHeader)
            } else {
                QuietEmptyState("Nothing found", message: Text("Nothing here matches “\(trimmedQuery)”."))
                    .quietPageHeader(pageHeader)
            }
        } else {
            List {
                pageHeader.listRow()
                ForEach(works.sorted(), id: \.self) { work in
                    Section(work) {
                        ForEach(notes[work] ?? []) { note in
                            NavigationLink(value: ReadingRoute.note(id: note.id)) { NoteRow(note: note) }
                                .quietListRow()
                        }
                        ForEach(highlights[work] ?? []) { highlight in
                            HighlightRow(highlight: highlight)
                                .deleteWithConfirmation(title: "Delete this highlight?") {
                                    try await delete(highlight: highlight)
                                }
                                .quietListRow()
                        }
                        ForEach(bookmarks[work] ?? []) { bookmark in
                            VStack(alignment: .leading) {
                                Label(bookmark.title, systemImage: "bookmark")
                                if let preview = bookmark.preview { Text(preview).foregroundStyle(.secondary) }
                            }
                            .deleteWithConfirmation(title: "Delete this bookmark?") {
                                try await delete(unplacedBookmark: bookmark)
                            }
                            .quietListRow()
                        }
                    }
                }
            }
            .refreshable { await load() }
        }
    }

    private func matches(_ fields: [String?]) -> Bool {
        let needle = trimmedQuery
        guard !needle.isEmpty else { return true }
        return fields.contains { $0?.localizedStandardContains(needle) == true }
    }

    // MARK: - Data

    private func load() async {
        guard let store = model.annotations else { return }
        do {
            // All of them: the list is searched as it stands, so one that
            // stopped at some number would find nothing in the older ones.
            notes = try await store.allNotes(limit: -1, unplaced: false)
            highlights = try await store.allHighlights(limit: -1, unplaced: false)
            unplacedNotes = try await store.allNotes(limit: -1, unplaced: true)
            unplacedHighlights = try await store.allHighlights(limit: -1, unplaced: true)
            unplacedBookmarks = try await store.unplacedBookmarks()
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }

    // Removed from the list once it is gone from the database, and not
    // before: a row that left while its note stayed would say it was deleted.
    // A failure is said by `deleteWithConfirmation`. The write's change
    // notification then reloads the list, which agrees.

    private func delete(note: Note) async throws {
        guard let store = model.annotations else { return }
        try await store.deleteNote(id: note.id)
        // Nor may words of it that never got saved bring it back.
        NoteDrafts().removeAll(for: note.id)
        withAnimation {
            notes?.removeAll { $0.id == note.id }
            unplacedNotes.removeAll { $0.id == note.id }
        }
    }

    private func delete(highlight: Highlight) async throws {
        guard let store = model.annotations else { return }
        try await store.deleteHighlight(id: highlight.id)
        withAnimation {
            highlights?.removeAll { $0.id == highlight.id }
            unplacedHighlights.removeAll { $0.id == highlight.id }
        }
    }

    private func delete(unplacedBookmark bookmark: Bookmark) async throws {
        guard let store = model.annotations else { return }
        try await store.deleteUnplacedBookmark(contentID: bookmark.contentId)
        withAnimation { unplacedBookmarks.removeAll { $0.id == bookmark.id } }
    }
}

private struct NotesKey: Hashable {
    let ready: Bool
    let revision: Int
}

/// "Romans 8:28 · The Holy Bible · Yesterday", leaving out what's missing.
/// Flutter's `_caption`.
private func caption(reference: String?, source: String?, date: Date) -> String {
    [reference, source, RelativeDate.format(date)]
        .compactMap { $0?.isEmpty == false ? $0 : nil }
        .joined(separator: " · ")
}

/// Where and when, in at most two lines. On one line when it fits; else the
/// section title has the first line to itself, cut short if it must, and
/// the work and the date take the second. Some works' section titles are
/// whole sentences (*On the Incarnation*'s ran to six lines), and cutting
/// the caption as one piece lost the work's name instead.
private struct EntryCaption: View {
    let reference: String?
    let source: String?
    let date: Date
    @Environment(\.councilPalette) private var palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(caption(reference: reference, source: source, date: date))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                if let reference, !reference.isEmpty {
                    Text(reference)
                        .lineLimit(1)
                }
                Text(caption(reference: nil, source: source, date: date))
                    .lineLimit(1)
            }
        }
        .font(.quietMeta)
        .foregroundStyle(palette.secondaryLabel)
        .accessibilityElement(children: .combine)
    }
}

/// A note: what the reader wrote, the quotation it's about, and where and
/// when. The reader's own words lead, because they're what the list is
/// scanned for.
private struct NoteRow: View {
    let note: Note
    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs + QuietSpace.xxs) {
            // The reader's own words, in the reading face.
            Text(note.body.isEmpty ? "No text" : note.body)
                .font(.councilReading())
                .foregroundStyle(note.body.isEmpty ? palette.secondaryLabel : palette.text)
                .lineLimit(2)
            if let quote = note.quote, !quote.isEmpty {
                Text("“\(quote)”")
                    .font(.councilReadingItalic())
                    .foregroundStyle(palette.secondaryLabel)
                    .lineLimit(2)
            }
            EntryCaption(reference: note.reference, source: note.sourceTitle, date: note.updatedAt)
        }
    }
}

/// A highlight: its colour, the words marked, and where and when.
private struct HighlightRow: View {
    let highlight: Highlight
    @Environment(\.councilPalette) private var palette
    @ScaledMetric(relativeTo: .body) private var swatchHeight = 36

    var body: some View {
        HStack(alignment: .top, spacing: QuietSpace.m) {
            let colour = HighlightColour.fromID(highlight.colour)
            Capsule()
                .fill(colour.color(dark: palette.brightness == .dark))
                // A hairline so the pale light-mode washes still show on a
                // white row.
                .strokeBorder(palette.separator, lineWidth: 0.5)
                .frame(width: 4, height: swatchHeight)
                .accessibilityLabel(colour.label)
            VStack(alignment: .leading, spacing: QuietSpace.xs + QuietSpace.xxs) {
                Text(highlight.quote)
                    .font(.councilReading(size: 16))
                    .foregroundStyle(palette.text)
                    .lineLimit(3)
                EntryCaption(reference: highlight.reference, source: highlight.sourceTitle,
                             date: highlight.createdAt)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Export

/// Every note, highlight and bookmark as one Markdown file (`NotesExport`),
/// handed to the share sheet on iPhone and iPad, so it can go to Files, Mail,
/// Notes or AirDrop, and to a Save panel on the Mac, where exporting means
/// saving a file. The Flutter app's `exportNotes` does the same with
/// Android's share sheet and a Save dialog on Windows and Linux.
///
/// On the Notes toolbar, where the system draws it in Liquid Glass with the
/// bar's other controls, and as a row in Settings (`style: .row`). On the Mac
/// the button only asks: the screen it's on carries `.notesExporter` with the
/// same binding, outside the toolbar, which presents the panel.
struct NotesExportButton: View {
    enum Style { case toolbar, row }

    var style: Style = .toolbar
    /// Set when the Mac's button is pressed; unused on iPhone and iPad,
    /// where the share link presents itself.
    @Binding var requested: Bool

    @Environment(AppModel.self) private var model

    private var label: some View {
        switch style {
        case .toolbar: Label("Export", systemImage: "square.and.arrow.up")
        case .row: Label("Export Notes, Highlights & Bookmarks", systemImage: "square.and.arrow.up")
        }
    }

    var body: some View {
        if let annotations = model.annotations {
            #if os(iOS)
            ShareLink(item: NotesExportFile(source: NotesExportSource(annotations: annotations,
                                                                      bookmarks: model.bookmarks)),
                      preview: SharePreview("Council notes", image: Image(systemName: "doc.text"))) {
                label
            }
            #else
            Button {
                requested = true
            } label: {
                label
            }
            .help("Export your notes, highlights and bookmarks as one Markdown file")
            #endif
        } else {
            // The user database didn't open: nothing to export.
            Button {} label: { label }
                .disabled(true)
        }
    }
}

extension View {
    /// Presents the Mac's Save panel for an export when `requested` turns
    /// true (`NotesExportButton`). Nothing on iPhone and iPad.
    func notesExporter(requested: Binding<Bool>) -> some View {
        #if os(macOS)
        modifier(NotesExporter(requested: requested))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct NotesExporter: ViewModifier {
    @Binding var requested: Bool

    @Environment(AppModel.self) private var model
    @State private var document: MarkdownDocument?
    @State private var filename = ""
    @State private var exporting = false
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: requested) { _, asked in
                guard asked else { return }
                requested = false
                Task { await prepare() }
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: .councilMarkdown,
                          defaultFilename: filename) { result in
                if case .failure(let error) = result { failure = error.localizedDescription }
                document = nil
            }
            .alert("Couldn’t Export", isPresented: Binding(get: { failure != nil },
                                                          set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    /// Builds the file before the panel opens, so a read that fails says so
    /// instead of saving an empty file.
    private func prepare() async {
        guard let annotations = model.annotations else { return }
        let source = NotesExportSource(annotations: annotations, bookmarks: model.bookmarks)
        let now = Date()
        do {
            document = MarkdownDocument(text: try await source.markdown(at: now))
            filename = NotesExport.filename(exportedAt: now)
            exporting = true
        } catch {
            failure = error.localizedDescription
        }
    }
}
#endif

/// Where an export's contents come from: every note and highlight, not the
/// first 1,000 and 500 the Notes lists load, and the bookmarks.
nonisolated struct NotesExportSource: Sendable {
    let annotations: AnnotationStore
    let bookmarks: BookmarkStore

    func markdown(at date: Date) async throws -> String {
        // SQLite reads a negative LIMIT as none.
        let notes = try await annotations.allNotes(limit: -1)
        let highlights = try await annotations.allHighlights(limit: -1)
        let unplaced = try await annotations.unplacedBookmarks()
        return NotesExport.markdown(notes: notes, highlights: highlights,
                                    bookmarks: bookmarks.bookmarks() + unplaced, exportedAt: date)
    }
}

/// The export as something the share sheet can send: a `.md` file, written
/// to the temporary folder only once the reader picks where it goes.
nonisolated struct NotesExportFile: Transferable, Sendable {
    let source: NotesExportSource

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .councilMarkdown) { file in
            let now = Date()
            let text = try await file.source.markdown(at: now)
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "Export", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: NotesExport.filename(exportedAt: now))
            try Data(text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// The export as a document for the Mac's Save panel.
nonisolated struct MarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.councilMarkdown] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension UTType {
    /// Markdown, by its `.md` extension: the system's own type where it has
    /// one, so the file opens in the reader's Markdown editor.
    nonisolated static let councilMarkdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
}

extension View {
    /// A Delete swipe action and context menu item that ask first, as
    /// Flutter's `_confirmDelete` does ("This cannot be undone."). `message`
    /// is for screens whose Flutter dialog words it differently (Chat
    /// History's "The whole thread will be removed.").
    ///
    /// The swipe button is tinted red rather than given the destructive role:
    /// a destructive swipe action slides the row away before the question is
    /// answered, and a Cancel would then have to bring it back.
    func deleteWithConfirmation(title: LocalizedStringKey, message: LocalizedStringKey = "This cannot be undone.",
                                perform: @escaping @MainActor () async throws -> Void) -> some View {
        modifier(DeleteWithConfirmation(title: title, message: message, perform: perform))
    }
}

private struct DeleteWithConfirmation: ViewModifier {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let perform: @MainActor () async throws -> Void
    @State private var asking = false
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing) {
                Button {
                    asking = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(.red)
            }
            .contextMenu {
                Button(role: .destructive) {
                    asking = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            // On the row, so on iPad and Mac it points at what is going.
            .confirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        do { try await perform() } catch { failed = true }
                    }
                }
            } message: {
                Text(message)
            }
            .alert("This Couldn’t Be Deleted", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Nothing was removed. Try again.")
            }
    }
}

#Preview {
    NavigationStack { NotesView() }
        .environment(AppModel())
}
