import CouncilCore
import SwiftUI

/// One writer's page: every work of theirs in the library, those on the shelf
/// to read and those that aren't with the collection that would bring them,
/// and a search kept to what they wrote. Flutter's `AuthorScreen`
/// (lib/src/screens/author_screen.dart).
///
/// What is on it is `LibraryAuthor`'s: the shelf and the bundled catalogue, so
/// it is there offline and for an author none of whose works is installed.
///
/// Laid out as a collection's page is (`PackDetailView`): a grouped form on
/// iPhone and iPad, a list of cards on the Mac.
///
/// The search field hands its words to the Search tab
/// (`WindowRouter.search(_:within:)`), as the shelf's does, so there is one
/// page of results; it is there only once there is something to search in.
struct AuthorView: View {
    let name: String

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.councilPalette) private var palette

    /// Nil until the first load finishes.
    @State private var shelf: [ShelfSource]?
    @State private var loadError: String?
    @State private var query = ""
    /// The collection whose page is open.
    @State private var openCollection: PackCollection?

    private var library: PackLibrary { model.packLibrary }

    private var author: LibraryAuthor? {
        guard let shelf else { return nil }
        return LibraryAuthor(name, shelf: shelf, catalogue: library.catalogue ?? PackCatalogue(packs: []),
                             installedFragments: library.installedFragments)
    }

    var body: some View {
        let author = author
        searchable(author, content(author))
            .navigationTitle(Text(verbatim: name))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .councilScreenBackground(grouped: true)
            .quietMeasure()
            .navigationDestination(item: $openCollection) { collection in
                PackDetailView(collection: collection)
            }
            // Again whenever a pack changes what is installed, as the shelf.
            .task(id: LoadKey(ready: model.library != nil, revision: model.contentRevision)) {
                await load()
            }
    }

    private struct LoadKey: Hashable {
        let ready: Bool
        let revision: Int
    }

    @ViewBuilder
    private func searchable(_ author: LibraryAuthor?, _ page: some View) -> some View {
        if let router, let scope = author?.scope {
            page
                #if os(iOS)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text("Search within \(name)"))
                #else
                .searchable(text: $query, prompt: Text("Search within \(name)"))
                #endif
                .onSubmit(of: .search) {
                    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { router.search(text, within: scope) }
                }
        } else {
            page
        }
    }

    @ViewBuilder
    private func content(_ author: LibraryAuthor?) -> some View {
        if let loadError {
            ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else if let author {
            container { sections(author) }
        } else if shelf == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // Their pack removed from under the page, and nothing of theirs in
            // the catalogue.
            QuietEmptyState("Nothing here",
                            message: Text("Nothing by this author is in the library."))
        }
    }

    private func container<Sections: View>(@ViewBuilder _ sections: () -> Sections) -> some View {
        #if os(macOS)
        // No page header: a pushed page keeps its title in the bar beside
        // Back (`quietNavigationTitle`'s rule).
        List { sections() }
        #else
        Form { sections() }
            .formStyle(.grouped)
        #endif
    }

    // MARK: - Sections

    @ViewBuilder
    private func sections(_ author: LibraryAuthor) -> some View {
        Section {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                let facts = ([author.dates].compactMap(\.self) + author.traditions).joined(separator: " · ")
                if !facts.isEmpty {
                    Text(verbatim: facts)
                        .foregroundStyle(palette.text)
                }
                Text(verbatim: counts(author))
                    .foregroundStyle(palette.secondaryLabel)
            }
            .font(.quietSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            // Council's brief note on who the author was. Labelled, because
            // everything else in the library is someone's own words and this
            // isn't.
            if let description = author.description {
                VStack(alignment: .leading, spacing: QuietSpace.xs) {
                    Text(verbatim: description)
                        .foregroundStyle(palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("A note by Council")
                        .foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .quietListRow()

        if !author.shelf.isEmpty {
            Section {
                ForEach(author.shelf) { shelfRow($0) }
            } header: {
                QuietLabel("On your shelf")
                    .quietListHeader()
            }
        }

        ForEach(Array(author.elsewhere.enumerated()), id: \.offset) { index, group in
            Section {
                #if os(macOS)
                // One card, as on a collection's page.
                VStack(alignment: .leading, spacing: 0) {
                    if let id = group.packID {
                        collectionRow(id)
                            .padding(.vertical, QuietSpace.s)
                    }
                    ForEach(Array(group.titles.enumerated()), id: \.offset) { index, title in
                        if index > 0 || group.packID != nil { Divider() }
                        missingRow(title)
                            .padding(.vertical, QuietSpace.s)
                    }
                }
                .quietListRow()
                #else
                // Over the works rather than under them, which can be dozens.
                if let id = group.packID {
                    collectionRow(id)
                        .quietListRow()
                }
                ForEach(Array(group.titles.enumerated()), id: \.offset) { _, title in
                    missingRow(title)
                }
                .quietListRow()
                #endif
            } header: {
                if index == 0 {
                    QuietLabel("Not downloaded")
                        .quietListHeader()
                }
            }
        }
    }

    /// "23 works · 3 on your shelf".
    private func counts(_ author: LibraryAuthor) -> String {
        var parts = [author.workCount == 1 ? "1 work" : "\(author.workCount) works"]
        if !author.shelf.isEmpty, !author.elsewhere.isEmpty {
            parts.append("\(author.shelf.count) on your shelf")
        }
        return parts.joined(separator: " · ")
    }

    /// A work on the device: opens it in the reader, as its row in the Library
    /// does.
    private func shelfRow(_ source: ShelfSource) -> some View {
        NavigationLink(value: ReadingRoute.source(id: source.id, title: source.title)) {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                Text(verbatim: source.title.isEmpty ? "Untitled" : source.title)
                    .font(.quietRowTitle)
                    .foregroundStyle(palette.text)
                Text(verbatim: details(source))
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
            }
            .accessibilityElement(children: .combine)
        }
        .openInNewWindowMenu(.source(id: source.id, title: source.title))
        .quietListRow()
    }

    private func details(_ source: ShelfSource) -> String {
        let units = source.units == 1 ? "1 section" : "\(source.units.formatted()) sections"
        return [source.dateComposed, units]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " · ")
    }

    /// A work that isn't on the device: its name in the quieter ink, with
    /// nothing to tap, since the row at the top of its group says how to have
    /// it.
    private func missingRow(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.quietRowTitle)
            .foregroundStyle(palette.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The collection that brings the works below it: its name and what it
    /// costs, which open its page, and its action.
    ///
    /// The name is a button, as on Browse's rows (`CollectionRow`), so that
    /// Download beside it keeps its own taps in a list row.
    ///
    /// Until the list of collections has loaded (offline since launch) there
    /// is nothing to download from, so the row leads to Collections, which
    /// says so and tries again.
    @ViewBuilder
    private func collectionRow(_ id: String) -> some View {
        if let collection = library.collection(id) {
            let bytes = library.bytesToInstall(collection)
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                CollectionFooter {
                    Button {
                        openCollection = collection
                    } label: {
                        HStack(spacing: 2) {
                            Text(verbatim: bytes > 0
                                 ? "In \(library.name(of: id)) · \(PackManifest.formatBytes(bytes))"
                                 : "In \(library.name(of: id))")
                            Image(systemName: "chevron.forward")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        .font(.quietSecondary)
                        .foregroundStyle(palette.accent)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the works in this collection.")
                } action: {
                    CollectionAction(
                        id: id,
                        name: collection.name,
                        bytesToInstall: bytes,
                        bytesToUpdate: library.bytesToUpdate(collection),
                        install: { Task { await library.install(collection) } }
                    )
                }
                if let error = library.error(for: id) {
                    Text(verbatim: error)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.error)
                }
            }
        } else {
            NavigationLink(value: ReadingRoute.collections) {
                Text(verbatim: "In \(library.name(of: id))")
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
            }
        }
    }

    private func load() async {
        guard let library = model.library else { return }
        do {
            shelf = try await library.shelf()
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack { AuthorView(name: "John Wesley").readingDestinations() }
        .environment(AppModel())
}
