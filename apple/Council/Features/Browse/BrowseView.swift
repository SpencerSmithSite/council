import CouncilCore
import SwiftUI

/// Browse: add and remove bodies of source material. The native counterpart
/// of `BrowseScreen` in lib/src/screens/browse_screen.dart, over
/// `PackLibrary` (Flutter's `PackProvider`).
///
/// The app ships the King James Bible and nothing else. Scripture is what
/// every tradition here argues about, and it makes the app useful before
/// anything has been downloaded; everything else is chosen here.
///
/// One view in every place it appears, as in Flutter (`embedded` there only
/// decided who painted the background and the back button, which the
/// navigation stack does for us): the Browse tab, and pushed from Settings'
/// Content Packs row, from the shelf's "Add More to Your Library" and from
/// the Ask tab's coverage notice. Pushed copies use a plain
/// `NavigationLink { BrowseView() }`; the view needs nothing from its caller.
/// The Collections section passes its search text in (`query:`), so that it
/// outlives the view: the Mac's sidebar builds a section's view afresh each
/// time it is chosen. Pushed copies keep their own.
///
/// A grouped `Form`, top to bottom as Flutter lays it out:
///
/// 1. Why the list couldn't load, or why the last download failed, in the
///    error colour (Flutter's error text).
/// 2. What ships with the app (`_BundledNotice`), stepped aside while
///    searching because it is about the whole library, not a result.
/// 3. The manifest's collections grouped by kind in Flutter's order
///    (`CollectionGroup.grouping`, Flutter's `_grouped`): each with its name,
///    description, what it would cost to add now, and its action.
///
/// Offline, with no manifest, Flutter shows only the error. Here the
/// installed collections are still listed from the local record
/// (`PackLibrary.installedNames`), each with Remove, which is what
/// `PackProvider.refresh`'s own comment says a reader offline should have.
///
/// Refreshes when it appears and on pull, as Flutter refreshes in
/// `initState` and through its `RefreshIndicator`. `.searchable` filters by
/// name and description, and by the titles and authors of the works inside
/// each collection as the bundled catalogue lists them
/// (`PackCollection.matches(_:in:)`, Flutter's `_matching`). A collection
/// found only by a work inside it says which. The field is pinned open under
/// the title on iPhone and iPad, as Search's is: by default it stayed folded
/// away until the page was pulled down, and nothing said it was there (#334).
///
/// Choosing a collection opens its page (`PackDetailView`, Flutter's
/// `PackDetailScreen`): every work in it under its author, before anything
/// is downloaded.
struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    /// The search text when the caller holds it, else the view's own.
    private let heldQuery: Binding<String>?
    @State private var ownQuery = ""

    /// Whether a collection's page links its authors to theirs. Not in
    /// Settings, whose stack has no reader for the page to open works in.
    private let linksAuthors: Bool

    init(query: Binding<String>? = nil, linksAuthors: Bool = true) {
        heldQuery = query
        self.linksAuthors = linksAuthors
    }

    private var queryBinding: Binding<String> { heldQuery ?? $ownQuery }
    private var query: String { queryBinding.wrappedValue }

    private var library: PackLibrary { model.packLibrary }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searching: Bool { !trimmedQuery.isEmpty }

    /// The collection whose page is open.
    @State private var openCollection: PackCollection?

    var body: some View {
        content
            .quietNavigationTitle("Collections")
            .councilScreenBackground(grouped: true)
            .quietMeasure()
            #if os(iOS)
            .searchable(text: queryBinding, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search packs")
            #else
            .searchable(text: queryBinding, prompt: "Search packs")
            #endif
            .navigationDestination(item: $openCollection) { collection in
                PackDetailView(collection: collection, linksAuthors: linksAuthors)
            }
            // Waits for the pack service, which arrives a moment after the
            // corpus opens on a cold launch.
            .task(id: library.attached) { await library.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .preparing:
            ContentUnavailableView {
                Label("Preparing the Library", systemImage: "books.vertical")
            } description: {
                Text("Setting up the library for the first time.")
            } actions: {
                ProgressView()
            }
            .quietPageHeader(pageHeader)
        case .failed(let message):
            ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
                .quietPageHeader(pageHeader)
        case .ready:
            form
        }
    }

    /// The Mac's page header.
    private var pageHeader: QuietPageHeader<EmptyView> {
        QuietPageHeader("Collections", subtitle: Text("Add scripture, creeds, the Fathers and more to your library."))
    }

    // MARK: - The list

    /// A grouped form on iPhone and iPad. On the Mac a list of cards, as
    /// every other section's page is, under the page's header: a Mac form
    /// draws its groups as boxes of its own, which beside the Library's
    /// and Notes' cards read as a second design.
    @ViewBuilder
    private var container: some View {
        #if os(macOS)
        List {
            pageHeader.listRow()
            sections
        }
        #else
        Form {
            sections
        }
        .formStyle(.grouped)
        #endif
    }

    private var form: some View {
        container
            .refreshable { await library.refresh() }
            .overlay {
                if searching, nothingMatches {
                    ContentUnavailableView {
                        Label("No Results", systemImage: "magnifyingglass")
                    } description: {
                        Text("No packs match “\(trimmedQuery)”.")
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 480)
            #endif
    }

    @ViewBuilder
    private var sections: some View {
        if let error = library.error {
            Section {
                Label {
                    Text(error).foregroundStyle(palette.error)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.error)
                }
                .font(.quietSecondary)
            }
            .quietListRow()
        }

        if !searching, !library.collectionsToUpdate.isEmpty {
            Section {
                UpdatesNotice()
            }
            .quietListRow()
        }

        if !searching {
            Section {
                BundledNotice()
            }
            .quietListRow()
        }

        if let manifest = library.manifest {
            ForEach(CollectionGroup.grouping(manifest.collections.filter { $0.matches(query, in: library.catalogue) })) { group in
                Section {
                    ForEach(group.collections, id: \.id) { collection in
                        CollectionRow(
                            id: collection.id,
                            name: collection.name,
                            description: collection.description,
                            bytesToInstall: library.bytesToInstall(collection),
                            bytesToUpdate: library.bytesToUpdate(collection),
                            works: library.catalogue?.works(in: collection.id).count ?? 0,
                            // Which works the search found, when the
                            // collection's own name and description didn't
                            // match, so a result says why it is there.
                            matchedWorks: searching && !collection.matches(query)
                                ? library.catalogue?.works(in: collection.id, matching: query) ?? []
                                : [],
                            install: { Task { await library.install(collection) } },
                            open: { openCollection = collection }
                        )
                        .quietListRow()
                    }
                } header: {
                    QuietLabel(verbatim: group.heading)
                        .quietListHeader()
                }
            }
            if manifest.collections.isEmpty, !searching {
                Section {
                    Text("No additional content is published yet.")
                        .foregroundStyle(palette.secondaryLabel)
                }
                .quietListRow()
            }
        } else if library.loading {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            .quietListRow()
        } else if !offlineInstalled.isEmpty {
            // No manifest (offline, or the catalogue is down): what is
            // installed, from the local record, so it can still be removed.
            Section {
                ForEach(offlineInstalled, id: \.id) { entry in
                    CollectionRow(id: entry.id, name: entry.name, description: "",
                                  bytesToInstall: 0, bytesToUpdate: 0, install: nil, open: nil)
                        .quietListRow()
                }
            } header: {
                QuietLabel("Installed")
                    .quietListHeader()
            } footer: {
                Text("Connect to the internet to see what else can be added.")
                    .quietListHeader()
            }
        }
    }

    /// Installed collections by name, for the list shown without a manifest.
    private var offlineInstalled: [(id: String, name: String)] {
        library.installedNames
            .map { (id: $0.key, name: $0.value) }
            .filter { PackCollection(id: $0.id, name: $0.name, fragments: []).matches(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var nothingMatches: Bool {
        if let manifest = library.manifest {
            return !manifest.collections.contains { $0.matches(query, in: library.catalogue) }
        }
        return !library.loading && offlineInstalled.isEmpty
    }
}

/// What ships with the app (Flutter's `_BundledNotice`). Stated rather than
/// assumed: a reader looking at a library of things to download should see
/// what they already have without working it out from the absence of a
/// download button.
private struct BundledNotice: View {
    @Environment(\.councilPalette) private var palette

    var body: some View {
        Label {
            Text("The King James Bible is included with the app and is always available offline.")
                .foregroundStyle(palette.secondaryLabel)
        } icon: {
            Image(systemName: "book")
                .foregroundStyle(palette.secondaryLabel)
        }
        .font(.quietMeta)
    }
}

/// Newer text for collections the reader already has (Flutter's
/// `_UpdatesNotice`). Installed collections otherwise only offer Remove, so a
/// corrected fragment never reached anyone who had the old one. Offered
/// rather than done behind the reader's back: it can be a large download.
private struct UpdatesNotice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    private var library: PackLibrary { model.packLibrary }

    var body: some View {
        let count = library.collectionsToUpdate.count
        // An update in progress, as distinct from a new collection
        // downloading beside it, which leaves the offer standing.
        let busyName = library.collectionsToUpdate.first { library.isBusy($0.id) }?.name
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            Label {
                Group {
                    if let busyName {
                        Text("Updating \(busyName)…")
                    } else {
                        Text("Updated text is ready for \(count == 1 ? "one of your collections" : "\(count) of your collections") (\(PackManifest.formatBytes(library.updateBytes))). Your highlights and notes stay on the words you marked.")
                    }
                }
                .foregroundStyle(palette.text)
            } icon: {
                Image(systemName: "book.pages")
                    .foregroundStyle(palette.accent)
            }
            .font(.quietSecondary)
            Button(count == 1 ? "Update" : "Update All", systemImage: "arrow.down.circle") {
                Task { await library.updateAll() }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(palette.accent)
            .disabled(busyName != nil || library.removingID != nil)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// "17 works", or "1 work".
private func worksCount(_ n: Int) -> String {
    n == 1 ? "1 work" : "\(n) works"
}

/// One collection (Flutter's `_PackTile`): the name with, at its trailing
/// edge, a check when installed or what adding it would cost now; the
/// description; then how many works it holds, which opens its page, and the
/// one action that applies (`CollectionAction`).
///
/// The name and description are a button of their own that opens the page,
/// as is the count, so the action buttons beside them keep their own taps in
/// a list row.
private struct CollectionRow: View {
    let id: String
    let name: String
    let description: String
    let bytesToInstall: Int
    /// What updating it would download now; above zero only when installed
    /// and the catalogue offers newer text.
    let bytesToUpdate: Int
    /// How many works the bundled catalogue lists in it.
    var works: Int = 0
    /// The works the search matched, when the name and description didn't.
    var matchedWorks: [PackWork] = []
    /// Nil where there is no manifest to install from (the offline list).
    let install: (() -> Void)?
    /// Opens the collection's page; nil in the offline list.
    let open: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var library: PackLibrary { model.packLibrary }
    private var installed: Bool { library.isInstalled(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            if let open {
                Button(action: open) { summary }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the works in this collection.")
            } else {
                summary
            }

            CollectionFooter {
                if works > 0, let open {
                    Button(action: open) {
                        HStack(spacing: 2) {
                            Text(worksCount(works))
                            Image(systemName: "chevron.forward")
                                .imageScale(.small)
                        }
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } action: {
                CollectionAction(id: id, name: name, bytesToInstall: bytesToInstall,
                                 bytesToUpdate: bytesToUpdate, install: install)
            }
        }
    }

    /// The name, status and description, which open the page.
    private var summary: some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            header
            if !description.isEmpty {
                Text(description)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
                    .lineSpacing(2)
            }
            if !matchedWorks.isEmpty {
                Text(includes)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// "Includes The Pilgrim's Progress and The Holy War", naming at most two.
    private var includes: String {
        let names = matchedWorks.prefix(2).map(\.title)
        let rest = matchedWorks.count - names.count
        if rest > 0 { return "Includes \(names.joined(separator: ", ")) and \(rest) more" }
        return "Includes \(names.joined(separator: " and "))"
    }

    /// Name and status side by side, stacked at accessibility text sizes so
    /// a long name isn't squeezed into a sliver beside the size.
    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(name)
                .font(.quietRowTitle)
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if installed {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(palette.accent)
                    .imageScale(.large)
            } else if install != nil {
                // What it costs *now*. Zero is common and honest: someone
                // holding Church Fathers already has everything Augustine
                // needs, and quoting a download that won't happen would be a
                // routine small lie.
                Text(bytesToInstall == 0 ? "Already downloaded" : PackManifest.formatBytes(bytesToInstall))
                    .font(.quietMeta)
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
    }
}

/// A collection's facts (its count of works, or on its page the count,
/// authors and size) with its action (`CollectionAction`): on one line when
/// both fit at their full width, and otherwise the action on a line of its
/// own under the facts, at the trailing edge. Flutter does the same with an
/// `OverflowBar` (`_PackTile`, `PackDetailScreen`).
///
/// Before 2026-12-21 the two shared one `HStack`, which squeezed the buttons
/// instead of moving them: on a 6.1-inch iPhone "Remove" hyphenated and
/// "Update · 29.7 MB" took three lines beside "357 works".
struct CollectionFooter<Facts: View, Action: View>: View {
    let facts: Facts
    let action: Action

    init(@ViewBuilder facts: () -> Facts, @ViewBuilder action: () -> Action) {
        self.facts = facts()
        self.action = action()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: QuietSpace.s) {
                facts
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: QuietSpace.s)
                action
            }
            VStack(alignment: .trailing, spacing: QuietSpace.s) {
                facts
                    .frame(maxWidth: .infinity, alignment: .leading)
                action
            }
        }
    }
}

/// The one action that applies to a collection, on its row, on its page and
/// on the page of an author whose works it holds
/// (Flutter's `_PackActions`).
///
/// - Busy: progress, and no button. Downloading shows how far it has got,
///   indeterminate until the first bytes arrive so it doesn't sit empty
///   looking stalled while the request connects; removing is a spinner.
/// - Installed: Remove, confirmed first, because re-downloading costs the
///   reader data; beside it Update, when the catalogue offers newer text.
/// - Costs bytes: Download.
/// - Already present through another collection (zero bytes): no button at
///   all, as in Flutter. The header already reads "Already downloaded", and
///   offering a download that would fetch nothing was the bug Flutter fixed.
///
/// While any collection is busy every other button is disabled: one
/// operation at a time, because two concurrent merges would interleave
/// writes to the same tables and index (`PackService`'s rule).
///
/// `prominent` is the page's version: Liquid Glass buttons, the Download one
/// filled, as the page's one call to action. The rows keep bordered capsules,
/// so a list of forty doesn't become forty bright buttons.
struct CollectionAction: View {
    let id: String
    let name: String
    let bytesToInstall: Int
    let bytesToUpdate: Int
    let install: (() -> Void)?
    var prominent = false

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    @State private var confirmingRemoval = false

    private var library: PackLibrary { model.packLibrary }
    private var installed: Bool { library.isInstalled(id) }
    private var busy: Bool { library.isBusy(id) }
    private var progress: Double { library.progress(of: id) }
    /// Downloads run side by side (their merges take turns inside
    /// `PackService`), but a removal holds everything: it works out which
    /// fragments no other collection needs, and one still downloading isn't
    /// recorded yet. So Download waits only on a removal, and Remove waits on
    /// everything.
    private var downloadBlocked: Bool { library.removingID != nil }
    private var removeBlocked: Bool { library.busy }

    var body: some View {
        content
            .confirmationDialog("Remove \(name)?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Task { await library.uninstall(id) }
                }
            } message: {
                Text("Anything also included in another collection you have downloaded will be kept.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if busy {
            if library.removingID == id {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Removing…").foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
            } else if progress > 0 {
                ProgressView(value: progress) {
                    Text("Downloading…").foregroundStyle(palette.secondaryLabel)
                } currentValueLabel: {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
                .frame(maxWidth: 220)
            } else {
                // A spinner rather than an indeterminate bar: iOS draws that
                // as an empty, motionless track, which reads as stalled.
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Downloading…").foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
            }
        } else if installed {
            // Side by side when both fit on one line, one above the other
            // when they don't. Never squeezed: a squeezed bordered button
            // wraps its title, which hyphenated "Re-move" and set
            // "Update · 29.7 MB" on three lines on a 6.1-inch iPhone
            // (reported 2026-12-21).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { installedButtons(lineLimit: 1) }
                VStack(alignment: .trailing, spacing: 8) {
                    // The last resort, at the largest text sizes on the
                    // narrowest phones: a title may take a second line here
                    // rather than be cut off, breaking only between words.
                    installedButtons(lineLimit: 2)
                }
            }
        } else if let install, bytesToInstall > 0 {
            styled(Button("Download", systemImage: "arrow.down.circle", action: install), filled: true)
                .tint(palette.accent)
                .disabled(downloadBlocked)
                .lineLimit(1)
        }
    }

    /// Update, when the catalogue offers newer text, and Remove.
    @ViewBuilder
    private func installedButtons(lineLimit: Int) -> some View {
        // Newer text for what the reader already has: see UpdatesNotice.
        if let install, bytesToUpdate > 0 {
            styled(Button("Update · \(PackManifest.formatBytes(bytesToUpdate))",
                          systemImage: "arrow.down.circle", action: install), filled: false)
                .tint(palette.accent)
                .disabled(downloadBlocked)
                .lineLimit(lineLimit)
        }
        styled(Button("Remove", systemImage: "trash", role: .destructive) {
            confirmingRemoval = true
        }, filled: false)
        // The red for the fill and for the symbol: a `Form` row draws a
        // label's icon in the accent, so without the foreground style
        // only the title would be red.
        .tint(palette.error)
        .foregroundStyle(palette.error)
        .disabled(removeBlocked)
        .lineLimit(1)
    }

    @ViewBuilder
    private func styled(_ button: some View, filled: Bool) -> some View {
        Group {
            if prominent {
                if filled {
                    button.buttonStyle(.glassProminent)
                } else {
                    button.buttonStyle(.glass)
                }
            } else {
                button
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .labelStyle(ActionLabelStyle())
    }
}

/// An action's symbol and title, side by side at their own widths.
///
/// A `Form` row otherwise gives a button's label the list's own style, which
/// sets the symbol in a column as wide as the row icons'. `ViewThatFits`
/// doesn't count that column when it asks a button how wide it wants to be,
/// so Update and Remove were judged to fit beside the works count and then
/// cut short ("Upd…", "Rem…"; seen in the iPhone 17 simulator, 2026-12-21).
private struct ActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            // Only once a button has a line to itself and still doesn't fit:
            // "Download" at the largest text size on a 375-point phone.
            configuration.title
                .minimumScaleFactor(0.7)
        }
    }
}

/// One collection's page (Flutter's `PackDetailScreen`): what it is, what it
/// would cost, and every work in it under its author, so a reader can see
/// exactly what they would get before downloading it.
///
/// The list comes from the bundled catalogue, so it is there offline and for
/// collections not yet installed. One published after this build has no
/// entry there, and its page shows the description alone.
///
/// Laid out as Browse is: a grouped form on iPhone and iPad, a list of cards
/// on the Mac. Each author's works are one section; on the Mac one card,
/// since a card per title would make 338 cards of Church Fathers.
struct PackDetailView: View {
    let collection: PackCollection
    /// See `BrowseView.linksAuthors`.
    var linksAuthors = true

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    private var library: PackLibrary { model.packLibrary }

    private var groups: [PackWorkGroup] {
        library.catalogue?.worksByAuthor(in: collection.id) ?? []
    }

    var body: some View {
        container
            .navigationTitle(collection.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .councilScreenBackground(grouped: true)
            .quietMeasure()
    }

    @ViewBuilder
    private var container: some View {
        #if os(macOS)
        // No page header: a pushed page keeps its title in the bar beside
        // Back (`quietNavigationTitle`'s rule).
        List {
            sections
        }
        #else
        Form {
            sections
        }
        .formStyle(.grouped)
        #endif
    }

    @ViewBuilder
    private var sections: some View {
        let groups = groups
        if let error = library.error(for: collection.id) {
            Section {
                Label {
                    Text(error).foregroundStyle(palette.error)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.error)
                }
                .font(.quietSecondary)
            }
            .quietListRow()
        }
        Section {
            VStack(alignment: .leading, spacing: QuietSpace.m) {
                if !collection.description.isEmpty {
                    Text(collection.description)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.text)
                        .lineSpacing(2)
                }
                CollectionFooter {
                    Text(facts(groups))
                        .font(.quietMeta)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryLabel)
                } action: {
                    CollectionAction(
                        id: collection.id,
                        name: collection.name,
                        bytesToInstall: library.bytesToInstall(collection),
                        bytesToUpdate: library.bytesToUpdate(collection),
                        install: { Task { await library.install(collection) } },
                        prominent: true
                    )
                }
            }
        }
        .quietListRow()

        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            Section {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(group.works.enumerated()), id: \.offset) { index, work in
                        if index > 0 { Divider() }
                        workRow(work)
                            .padding(.vertical, QuietSpace.s)
                    }
                }
                .quietListRow()
                #else
                ForEach(Array(group.works.enumerated()), id: \.offset) { _, work in
                    workRow(work)
                }
                .quietListRow()
                #endif
            } header: {
                sectionHeader(for: group, among: groups.count)
                    .quietListHeader()
            }
        }
    }

    /// A section's heading, which where it names an author opens their page:
    /// that lists what the other collections hold by them too.
    @ViewBuilder
    private func sectionHeader(for group: PackWorkGroup, among count: Int) -> some View {
        let label = QuietLabel(verbatim: heading(for: group, among: count))
        if linksAuthors, count > 1, let author = LibraryAuthor.pageName(group.author) {
            NavigationLink(value: ReadingRoute.author(author)) {
                HStack(spacing: QuietSpace.xs) {
                    label
                    Image(systemName: "chevron.forward")
                        .font(.quietMeta)
                        .imageScale(.small)
                        .foregroundStyle(palette.secondaryLabel)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every work by this author.")
        } else {
            label
        }
    }

    private func workRow(_ work: PackWork) -> some View {
        Text(work.title)
            .font(.quietSecondary)
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A section's heading: the author, or "Church documents" for the
    /// confessions and decrees that have none. A collection that is all one
    /// group just says "Contents", since the author would only repeat the
    /// title.
    private func heading(for group: PackWorkGroup, among count: Int) -> String {
        if count == 1 { return "Contents" }
        return group.author ?? "Church documents"
    }

    /// "17 works · 3 authors · 5.3 MB".
    private func facts(_ groups: [PackWorkGroup]) -> String {
        let works = groups.reduce(0) { $0 + $1.works.count }
        let authors = groups.filter { $0.author != nil }.count
        var parts: [String] = []
        if works > 0 { parts.append(worksCount(works)) }
        if authors > 1 { parts.append("\(authors) authors") }
        if library.isInstalled(collection.id) {
            parts.append("Downloaded")
        } else {
            let bytes = library.bytesToInstall(collection)
            parts.append(bytes == 0 ? "Already downloaded" : PackManifest.formatBytes(bytes))
        }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack { BrowseView() }
        .environment(AppModel())
}
