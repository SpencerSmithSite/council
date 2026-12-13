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
/// name and description (`PackCollection.matches`, Flutter's `_matching`).
struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    /// The search text when the caller holds it, else the view's own.
    private let heldQuery: Binding<String>?
    @State private var ownQuery = ""

    init(query: Binding<String>? = nil) {
        heldQuery = query
    }

    private var queryBinding: Binding<String> { heldQuery ?? $ownQuery }
    private var query: String { queryBinding.wrappedValue }

    private var library: PackLibrary { model.packLibrary }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searching: Bool { !trimmedQuery.isEmpty }

    var body: some View {
        content
            .quietNavigationTitle("Collections")
            .councilScreenBackground(grouped: true)
            .quietMeasure()
            .searchable(text: queryBinding, prompt: "Search packs")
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
            ForEach(CollectionGroup.grouping(manifest.collections.filter { $0.matches(query) })) { group in
                Section {
                    ForEach(group.collections, id: \.id) { collection in
                        CollectionRow(
                            id: collection.id,
                            name: collection.name,
                            description: collection.description,
                            bytesToInstall: library.bytesToInstall(collection),
                            bytesToUpdate: library.bytesToUpdate(collection),
                            install: { Task { await library.install(collection) } }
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
                                  bytesToInstall: 0, bytesToUpdate: 0, install: nil)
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
            return !manifest.collections.contains { $0.matches(query) }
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
        let busyName = library.busyID.flatMap { library.collection($0)?.name }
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
            .disabled(library.busyID != nil)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// One collection (Flutter's `_PackTile`): the name with, at its trailing
/// edge, a check when installed or what adding it would cost now; the
/// description; then the one action that applies.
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
private struct CollectionRow: View {
    let id: String
    let name: String
    let description: String
    let bytesToInstall: Int
    /// What updating it would download now; above zero only when installed
    /// and the catalogue offers newer text.
    let bytesToUpdate: Int
    /// Nil where there is no manifest to install from (the offline list).
    let install: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var confirmingRemoval = false

    private var library: PackLibrary { model.packLibrary }
    private var installed: Bool { library.isInstalled(id) }
    private var busy: Bool { library.busyID == id }
    private var blocked: Bool { library.busyID != nil && !busy }

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            header
            if !description.isEmpty {
                Text(description)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
                    .lineSpacing(2)
            }
            action
        }
        .confirmationDialog("Remove \(name)?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task { await library.uninstall(id) }
            }
        } message: {
            Text("Anything also included in another collection you have downloaded will be kept.")
        }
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

    @ViewBuilder
    private var action: some View {
        if busy {
            if library.busyIsRemoval {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Removing…").foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else if library.progress > 0 {
                ProgressView(value: library.progress) {
                    Text("Downloading…").foregroundStyle(palette.secondaryLabel)
                } currentValueLabel: {
                    Text(library.progress, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
                .padding(.top, 4)
            } else {
                // A spinner rather than an indeterminate bar: iOS draws that
                // as an empty, motionless track, which reads as stalled.
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Downloading…").foregroundStyle(palette.secondaryLabel)
                }
                .font(.quietMeta)
                .padding(.top, 4)
            }
        } else if installed {
            HStack(spacing: 8) {
                // Newer text for what the reader already has: see UpdatesNotice.
                if let install, bytesToUpdate > 0 {
                    Button("Update · \(PackManifest.formatBytes(bytesToUpdate))",
                           systemImage: "arrow.down.circle", action: install)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(palette.accent)
                        .disabled(blocked)
                }
                Button("Remove", systemImage: "trash", role: .destructive) {
                    confirmingRemoval = true
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                // The red for the fill and for the symbol: a `Form` row draws a
                // label's icon in the accent, so without the foreground style
                // only the title would be red.
                .tint(palette.error)
                .foregroundStyle(palette.error)
                .disabled(blocked)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else if let install, bytesToInstall > 0 {
            Button("Download", systemImage: "arrow.down.circle", action: install)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(palette.accent)
                .disabled(blocked)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

#Preview {
    NavigationStack { BrowseView() }
        .environment(AppModel())
}
