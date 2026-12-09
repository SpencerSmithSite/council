import SwiftUI

/// Top-level navigation, matching the Flutter app's `_Area` enum and drawer in
/// lib/main.dart, in the Quiet design's order: Home (the day's verse and
/// where the reader left off), Library (the shelf), Ask, and Notes, whose
/// section holds Notes, Bookmarks and Chat History. Collections (adding
/// material) is a sidebar tab, and in the compact tab bar is reached from the
/// Library, which links to it. Search gets the system search tab, which the
/// Flutter app folds into the Library.
///
/// Only standard components, so the tab bar on iPhone, the sidebar on iPad and
/// Mac, and their Liquid Glass all come from the system.
///
/// ## Where the Notes section lives
///
/// Notes, Bookmarks and Chat History are a `TabSection`. Where there's room
/// the system does the right thing with it by itself: the sidebar (iPad, Mac)
/// lists them under a Notes heading, and the regular-width iPad tab bar
/// shows the section as one "Notes" item. The compact tab bar (iPhone, and
/// iPad in narrow multitasking) is the problem: it flattens the section into
/// separate tabs, and past five tabs it adds the UIKit-era "More" tab and
/// moves them into it. `defaultVisibility(.hidden, for: .tabBar)` doesn't stop
/// that (checked on the iOS 27.2 simulator, where Phase 0's shell got a More tab).
///
/// So in compact width the three tabs are `.hidden` and a single Notes tab,
/// whose root lists them, takes their place, as Music's Library tab does on
/// iPhone. Every tab stays declared at every width and only visibility
/// changes, so SwiftUI keeps each tab's identity and navigation state across
/// an iPad resize; swapping between two tab lists by size class would rebuild
/// them all.
///
/// The selection has to follow, because UIKit asserts if the selected tab is
/// hidden: see `visibleSelection`. Notes in the sidebar becomes Notes → Notes
/// in the compact tab bar, and back.
///
/// Every feature view is content only. The tab supplies its NavigationStack
/// and the Settings gear, so the same view can also be pushed inside the
/// compact Notes tab's stack without nesting stacks.
///
/// One per window. Requests from its screens and from the menu bar arrive
/// through its `WindowRouter`, so they stay in the window they were made in.
struct RootView: View {
    enum Section: Hashable {
        case home, ask, read, browse, library, search
        case list(LibraryDestination)
    }

    /// What this window was opened on ("Open in New Window"), pushed onto the
    /// Library tab when it first appears.
    var opening: WindowRoute?

    @Environment(AppModel.self) private var model
    @State private var router = WindowRouter()
    @State private var selection: Section = .home
    /// The Search tab's query. Here rather than in `SearchView` so another
    /// screen's request (`WindowRouter.pendingSearch`) can set it and switch
    /// tabs in one place, whether or not the Search tab has been opened yet.
    @State private var searchQuery = ""
    @FocusState private var searchFieldFocused: Bool
    /// What the Ask tab has been asked to do (`WindowRouter.pendingAsk`),
    /// held here for the same reason as `searchQuery`: the request has to
    /// reach `ChatView` whether or not it has appeared yet. `ChatView` clears
    /// it.
    @State private var askRequest: AskRequest?
    /// The Ask tab's stack: citations push passages onto it, and an Ask
    /// request pops it back to the transcript.
    @State private var askPath = NavigationPath()
    /// The Library tab's stack, so a window opened on a work can open it there.
    @State private var readPath = NavigationPath()
    @State private var openedOpening = false
    /// The compact Notes tab's stack. A `NavigationPath` rather than
    /// `[LibraryDestination]`: a stack bound to a typed array can only push
    /// that type, and the lists inside it push `ReadingRoute`s.
    @State private var libraryPath = NavigationPath()
    /// The list at the bottom of `libraryPath`, which the path can't be asked.
    @State private var libraryList: LibraryDestination?
    /// The stacks of the tabs with no reason to be reached from outside
    /// (Home, Collections, Search and the sidebar's lists), kept here only so that they
    /// survive a trip to another section: see `kept(_:in:)`.
    @State private var otherPaths: [Section: NavigationPath] = [:]
    #if os(macOS)
    /// When the section showing last changed, for `kept(_:in:)`.
    @State private var pathGate = PathGate()
    #endif

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house", value: .home) {
                NavigationStack(path: keptPath(for: .home)) { HomeView().settingsToolbar().readingDestinations() }
            }
            Tab("Library", systemImage: "books.vertical", value: .read) {
                NavigationStack(path: kept($readPath, in: .read)) { ReadView().settingsToolbar().readingDestinations() }
            }
            // Sidebar only: in the compact tab bar a sixth tab would make a
            // More tab, so there Collections is reached from the Library.
            Tab("Collections", systemImage: "square.grid.2x2", value: .browse) {
                NavigationStack(path: keptPath(for: .browse)) { BrowseView().settingsToolbar().readingDestinations() }
            }
            .hidden(isCompact)
            Tab("Ask", systemImage: "bubble.left.and.text.bubble.right", value: .ask) {
                NavigationStack(path: kept($askPath, in: .ask)) {
                    ChatView(request: $askRequest, path: $askPath).settingsToolbar().readingDestinations()
                }
            }

            // Compact width only: the tab bar's stand-in for the section below.
            Tab("Notes", systemImage: "note.text", value: .library) {
                LibraryView(path: $libraryPath, list: $libraryList)
            }
            .hidden(!isCompact)

            // Values spelled out as `Section.x`: TabSection's builder is generic
            // over its own selection type, so `.list(...)` alone can't be inferred.
            TabSection("Notes") {
                ForEach(LibraryDestination.allCases) { destination in
                    Tab(destination.title, systemImage: destination.systemImage,
                        value: Section.list(destination)) {
                        NavigationStack(path: keptPath(for: .list(destination))) { destination.content.settingsToolbar().readingDestinations() }
                    }
                    .hidden(isCompact)
                }
            }

            Tab(value: .search, role: .search) {
                NavigationStack(path: keptPath(for: .search)) {
                    SearchView(query: $searchQuery)
                        .searchFocused($searchFieldFocused)
                        .settingsToolbar()
                        .readingDestinations()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // First-run setup, over the app (OnboardingGate decides who sees it).
        .onboardingPresentation()
        // The once-per-launch update check, and its sheet.
        .updateLaunchOffer()
        // What couldn't come across from the Flutter app this one replaced.
        .migrationNotice()
        .environment(router)
        .focusedSceneValue(router)
        .onAppear {
            guard let opening, !openedOpening else { return }
            openedOpening = true
            selection = .read
            readPath.append(opening.readingRoute)
        }
        // A section chosen from the menu bar (View ▸ Ask, ⌘1, …).
        .onChange(of: router.pendingSection) { _, section in
            guard let section else { return }
            router.pendingSection = nil
            show(section)
        }
        // Another screen asked for a search (the shelf's "Search Passages
        // for …"): run it in the Search tab.
        .onChange(of: router.pendingSearch) { _, query in
            guard let query else { return }
            searchQuery = query
            model.recentSearches.record(query)
            router.pendingSearch = nil
            selection = .search
        }
        // Edit ▸ Search the Library: the Search tab, ready to type in. The
        // field can only take focus once the tab is on screen.
        .onChange(of: router.searchFieldRequest) {
            selection = .search
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                searchFieldFocused = true
            }
        }
        // The reader's Ask, a thread chosen in Chat History, or New
        // Conversation: show it in the Ask tab, back at its transcript if a
        // citation had been opened there.
        .onChange(of: router.pendingAsk) { _, request in
            guard let request else { return }
            askRequest = request
            askPath = NavigationPath()
            router.pendingAsk = nil
            selection = .ask
        }
        #if os(iOS)
        // The iPhone tab bar shrinks while reading down a list, as in Music
        // and News, and comes back on scrolling up.
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: sizeClass, initial: true) { _, _ in
            adoptVisibleSelection()
        }
        #endif
    }

    /// Whether the tab bar is the compact one, which gets one Notes tab in
    /// place of the Notes section. Never on the Mac, whose window always has room.
    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// `selection` mapped onto a tab that is visible at this width: a list
    /// becomes the compact Notes tab with that list pushed, and that tab
    /// becomes the list it has pushed (or Notes), and Collections becomes
    /// Library, which links to it.
    ///
    /// The TabView is only ever shown this, never `selection` itself, because
    /// UIKit asserts if the selected tab is hidden, even for one frame, and a
    /// resize hides tabs in the same update that changes the width, before
    /// `onChange` could move the selection.
    private var visibleSelection: Section {
        switch selection {
        case .list where isCompact: .library
        case .library where !isCompact: .list(libraryList ?? .notes)
        case .browse where isCompact: .read
        default: selection
        }
    }

    /// Switches to `section`, by way of the compact Notes tab when it's one of
    /// the lists and the tab bar is the compact one.
    private func show(_ section: Section) {
        if case .list(let destination) = section, isCompact {
            libraryPath = NavigationPath([destination])
            libraryList = destination
            selection = .library
        } else {
            selection = section
        }
    }

    /// `path` for the stack in `section`'s tab, as the stacks can use it.
    ///
    /// On the Mac the sidebar's TabView doesn't keep each section's stack to
    /// its own path: a push in Read (opening a work), the reader's Back and
    /// the empty path a stack writes as the section changes all came through
    /// the Ask tab's binding, whichever section was showing (checked
    /// 2026-12-08 on macOS 27 by logging every read and write). So, bound to
    /// its own path, Read kept nothing: the reader open in Read was gone
    /// after a visit to Ask, by the sidebar, the View menu or ⌘2 alike, and
    /// ignoring the writes while a tab was hidden didn't help. Here every
    /// stack reads and writes the path of the section showing, whichever
    /// binding it was given.
    ///
    /// As the section changes the stack also writes the path back empty, a
    /// few milliseconds after the switch, and shows the section's root. That
    /// write is dropped, and the path the section had is emptied and put
    /// back a moment later, without animation, so the stack pushes it again.
    /// A real pop (Back) never comes within a quarter of a second of a
    /// switch, and this window's own changes to a path (an Ask request
    /// popping Ask to its transcript, a window opened on a work) set the
    /// state directly anyway.
    ///
    /// On iOS each tab's stack does keep to its own path, so there the
    /// binding is the path itself, deaf only while its tab isn't showing.
    private func kept(_ path: Binding<NavigationPath>, in section: Section) -> Binding<NavigationPath> {
        #if os(macOS)
        Binding {
            pathGate.note(visibleSelection)
            return currentPath(for: visibleSelection)
        } set: { newPath in
            let visible = visibleSelection
            if newPath.count < currentPath(for: visible).count, pathGate.justSwitched {
                if pathGate.claimRepair() {
                    let kept = currentPath(for: visible)
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) { setPath(NavigationPath(), for: visible) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withTransaction(quiet) { setPath(kept, for: visible) } }
                }
                return
            }
            setPath(newPath, for: visible)
        }
        #else
        Binding { path.wrappedValue } set: { newPath in
            guard visibleSelection == section else { return }
            path.wrappedValue = newPath
        }
        #endif
    }

    #if os(macOS)
    private func currentPath(for section: Section) -> NavigationPath {
        switch section {
        case .ask: askPath
        case .read: readPath
        case .library: libraryPath
        default: otherPaths[section] ?? NavigationPath()
        }
    }

    private func setPath(_ newPath: NavigationPath, for section: Section) {
        switch section {
        case .ask: askPath = newPath
        case .read: readPath = newPath
        case .library: libraryPath = newPath
        default: otherPaths[section] = newPath
        }
    }
    #endif

    /// `kept(_:in:)` for a tab whose stack lives in `otherPaths`.
    private func keptPath(for section: Section) -> Binding<NavigationPath> {
        kept(Binding { otherPaths[section] ?? NavigationPath() } set: { otherPaths[section] = $0 }, in: section)
    }

    private var tabSelection: Binding<Section> {
        Binding { visibleSelection } set: { selection = $0 }
    }

    /// After a resize, make the mapping real, so the reader comes back to the
    /// same list at either width: Bookmarks in the sidebar becomes Notes →
    /// Bookmarks in the tab bar, and Notes → Bookmarks becomes Bookmarks again.
    private func adoptVisibleSelection() {
        let visible = visibleSelection
        switch (selection, visible) {
        case (.list(let destination), .library):
            libraryPath = NavigationPath([destination])
            libraryList = destination
        case (.library, .list):
            libraryPath = NavigationPath()
            libraryList = nil
        default:
            break
        }
        selection = visible
    }
}

#Preview {
    RootView()
        .environment(AppModel())
}

#if os(macOS)
/// Remembers when a window's section last changed, so `RootView.kept(_:in:)`
/// can tell a stack going away from a pop. A plain class, not observed: it's
/// noted while the body reads the path, and must not cause another update.
private final class PathGate {
    private var visible: RootView.Section?
    private var switchedAt = Date.distantPast
    private var repaired = false

    /// True the first time it's asked after a switch: the section's path is
    /// put back once, not for every empty write that follows.
    func claimRepair() -> Bool {
        guard !repaired else { return false }
        repaired = true
        return true
    }

    func note(_ section: RootView.Section) {
        guard section != visible else { return }
        if visible != nil { switchedAt = .now; repaired = false }
        visible = section
    }

    /// Within a quarter of a second of a switch: the stack's empty write came
    /// 10 to 20 ms after it in the log; a person's Back can't come this soon.
    var justSwitched: Bool { Date.now.timeIntervalSince(switchedAt) < 0.25 }
}
#endif

