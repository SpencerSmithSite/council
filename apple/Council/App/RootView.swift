import CouncilCore
import SwiftUI

/// Top-level navigation, matching the Flutter app's `_Area` enum and drawer in
/// lib/main.dart, in the Quiet design's order: Home (the day's verse and
/// where the reader left off), Library (the shelf), Ask, and Notes, whose
/// section holds Notes, Bookmarks and Chat History. Collections (adding
/// material) is a sidebar tab. The compact tab bar has no room for it (a
/// sixth tab makes a More tab), so on iPhone it is the Library's: a button in
/// the Library's toolbar pushes it (`ReadingRoute.collections`), and
/// choosing Collections from the keyboard or narrowing an iPad that showed it
/// opens it there. Search gets the system search tab, which the Flutter app
/// folds into the Library.
///
/// Only standard components, so the tab bar on iPhone, the sidebar on iPad and
/// Mac, and their Liquid Glass all come from the system.
///
/// ## The Mac's sidebar
///
/// On the Mac the sections are a `NavigationSplitView` whose sidebar is a
/// plain `List`, not the TabView's sidebar: that one always draws its icons
/// and selection in the system accent, ignoring `.tint` and `.listItemTint`
/// (tried 2026-12-09 on macOS 27), and the sidebar's icons are to follow the
/// theme's accent, Quiet's being the one the user picked. The list's own
/// selection can't follow it either (a sidebar draws it in the system
/// accent), so the rows are buttons that draw their own highlight
/// (`MacSidebarRow`), and the list gives back what the selection did: the
/// arrow keys move between rows while it has focus. The rows and their
/// order are the TabView's, and ⌘1–⌘7 reach them through the same
/// `WindowRouter`. The detail shows one section at a time, in a stack bound
/// to that section's own path, so a section keeps its place (a work open in
/// Library) across a visit to another.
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
    @Environment(\.councilPalette) private var palette
    @State private var router = WindowRouter()
    @State private var selection: Section = .home
    /// The Search tab's query. Here rather than in `SearchView` so another
    /// screen's request (`WindowRouter.pendingSearch`) can set it and switch
    /// tabs in one place, whether or not the Search tab has been opened yet.
    @State private var searchQuery = ""
    /// The author or work the Search tab searches within, here for the same
    /// reason: the shelf's "Search Within…" sets it.
    @State private var searchScope: LibraryScope?
    @FocusState private var searchFieldFocused: Bool
    #if os(macOS)
    /// Whether the Mac's sidebar has keyboard focus, for its arrow keys.
    @FocusState private var sidebarFocused: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.sidebarRowSize) private var sidebarRowSize
    #endif
    /// What the Ask tab has been asked to do (`WindowRouter.pendingAsk`),
    /// held here for the same reason as `searchQuery`: the request has to
    /// reach `ChatView` whether or not it has appeared yet. `ChatView` clears
    /// it.
    @State private var askRequest: AskRequest?
    /// The Ask tab's stack: citations push passages onto it, and an Ask
    /// request pops it back to the transcript.
    @State private var askPath = NavigationPath()
    /// The conversation on screen in Ask and its unsent draft, kept here so
    /// that choosing another section doesn't end them (on the Mac each
    /// section's view is built afresh when it is chosen).
    @State private var askSession = ChatSession()
    @State private var askDraft = ""
    /// Library's search text and starred-only filter, and Collections'
    /// search text, kept here for the same reason.
    @State private var shelfQuery = ""
    @State private var shelfStarredOnly = false
    @State private var collectionsQuery = ""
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

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        answeringAuthors(navigation)
        // First-run setup, over the app (OnboardingGate decides who sees it).
        .onboardingPresentation()
        // The once-per-launch update check, and its sheet.
        .updateLaunchOffer()
        // What couldn't come across from the Flutter app this one replaced.
        .migrationNotice()
        // Their own notes and chats, if the database holding them won't open.
        .userDataNotice()
        // Read-aloud started with a cloud voice not yet allowed.
        .asksBeforeCloudVoice(model.readAloud, inSettings: false)
        .environment(router)
        .focusedSceneValue(router)
        .onAppear {
            guard let opening, !openedOpening else { return }
            openedOpening = true
            selection = .read
            readPath.append(opening.readingRoute)
        }
        // A reading-plan reminder was tapped: Home, and the day's reading
        // opened on it when the reminder named one plan's. Initial, for the
        // tap that launched the app before this window was built.
        .onChange(of: model.reminderTap, initial: true) { _, tap in
            guard let tap else { return }
            model.reminderTap = nil
            selection = .home
            otherPaths[.home] = tap.route.map { NavigationPath([$0]) } ?? NavigationPath()
            guard tap.route == nil, let opening = tap.opening else { return }
            Task {
                if let route = await model.route(to: opening) { otherPaths[.home] = NavigationPath([route]) }
            }
        }
        // Back in front, perhaps on another day: the reminders ahead move on,
        // and anything a widget changed meanwhile (a day marked read) shows.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.sharedPlansChanged()
            case .background:
                // Leaving: the widgets catch up with whatever changed here.
                model.widgets.refresh()
            default:
                break
            }
        }
        // A widget was tapped: Home, and what the widget showed opened on it.
        .onOpenURL { url in
            guard let link = WidgetLink(url: url) else { return }
            Task { await open(link) }
        }
        #if os(macOS)
        // A widget's link goes to a window already open rather than a new one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #endif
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
        // The shelf's "Search Within…": the Search tab, kept to that author
        // or work, ready to type in.
        .onChange(of: router.pendingSearchScope) { _, scope in
            guard let scope else { return }
            searchScope = scope
            router.pendingSearchScope = nil
            selection = .search
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                searchFieldFocused = true
            }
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

    /// What the author pages ask of the window. Apart from `body`'s own long
    /// chain, which the compiler has to type-check as one expression.
    private func answeringAuthors(_ content: some View) -> some View {
        content
        // An author's page asked for a search of their works. The Search tab
        // goes back to its results, since the page may be open in it.
        .onChange(of: router.pendingScopedSearch) { _, search in
            guard let search else { return }
            router.pendingScopedSearch = nil
            searchScope = search.scope
            searchQuery = search.text
            model.recentSearches.record(search.text)
            otherPaths[.search] = NavigationPath()
            selection = .search
        }
        // A shelf row's "Works by…".
        .onChange(of: router.pendingLibraryRoute) { _, route in
            guard let route else { return }
            router.pendingLibraryRoute = nil
            readPath.append(route)
        }
    }

    /// Carries out a widget's tap: Home, with the reader, a plan's days or
    /// the catechism's answer opened on it.
    private func open(_ link: WidgetLink) async {
        selection = .home
        switch link {
        case .home, .plan:
            otherPaths[.home] = NavigationPath()
        case .planDays(let id):
            // On a cold launch the list needs the library for its readings,
            // and doesn't look again once the library opens.
            otherPaths[.home] = NavigationPath()
            guard await model.openedLibrary() != nil else { return }
            otherPaths[.home] = NavigationPath([ReadingRoute.planDays(id: id)])
        case .reader(let sourceID, _, let unitID):
            // The work's own title, never the link's: a link is only an
            // address, and the reader saves the title it opens with.
            otherPaths[.home] = NavigationPath()
            guard let library = await model.openedLibrary(),
                  let source = try? await library.source(id: sourceID)
            else { return }
            otherPaths[.home] = NavigationPath([ReadingRoute.source(id: sourceID, title: source.title, unitID: unitID)])
        case .catechismAnswer:
            otherPaths[.home] = NavigationPath()
            model.revealCatechismAnswer = true
        case .devotional:
            otherPaths[.home] = NavigationPath()
            let choice = UserDefaults.standard.string(forKey: DailyDevotionals.key)
            guard let reading = DailyDevotionals.bundled?.reading(
                    for: .now, choice: choice == DailyDevotionals.off ? nil : choice),
                  let library = await model.openedLibrary(),
                  (try? await library.source(id: reading.sourceID)) != nil
            else { return }
            otherPaths[.home] = NavigationPath([ReadingRoute.source(
                id: reading.sourceID, title: reading.sourceTitle, unitID: reading.unitID,
                find: reading.find.map { SearchHits(mode: .phrase($0)) })])
        }
    }

    @ViewBuilder private var navigation: some View {
        #if os(macOS)
        splitView
        #else
        tabs
        #endif
    }

    #if os(iOS)
    /// A tab's title and symbol, the symbol in outline as in the Quiet
    /// mockup: a tab bar otherwise fills every icon.
    private struct TabLabel: View {
        let title: LocalizedStringKey
        let systemImage: String

        init(_ title: LocalizedStringKey, systemImage: String) {
            self.title = title
            self.systemImage = systemImage
        }

        var body: some View {
            Label(title, systemImage: systemImage)
                .environment(\.symbolVariants, .none)
        }
    }

    private var tabs: some View {
        TabView(selection: tabSelection) {
            Tab(value: .home) {
                NavigationStack(path: keptPath(for: .home)) { HomeView().readingDestinations() }
            } label: {
                TabLabel("Home", systemImage: "house")
            }
            Tab(value: .read) {
                NavigationStack(path: kept($readPath, in: .read)) { ReadView(starredOnly: $shelfStarredOnly, query: $shelfQuery).settingsToolbar().readingDestinations() }
            } label: {
                TabLabel("Library", systemImage: "books.vertical")
            }
            // Sidebar only: in the compact tab bar a sixth tab would make a
            // More tab, so there Collections is pushed in the Library tab.
            Tab(value: .browse) {
                NavigationStack(path: keptPath(for: .browse)) { BrowseView(query: $collectionsQuery).settingsToolbar().readingDestinations() }
            } label: {
                TabLabel("Collections", systemImage: "square.grid.2x2")
            }
            .hidden(isCompact)
            Tab(value: .ask) {
                NavigationStack(path: kept($askPath, in: .ask)) {
                    ChatView(request: $askRequest, path: $askPath, session: askSession, draft: $askDraft).settingsToolbar().readingDestinations()
                }
            } label: {
                TabLabel("Ask", systemImage: "bubble.left.and.text.bubble.right")
            }

            // Compact width only: the tab bar's stand-in for the section below.
            Tab(value: .library) {
                LibraryView(path: $libraryPath, list: $libraryList)
            } label: {
                TabLabel("Notes", systemImage: "note.text")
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
                    SearchView(query: $searchQuery, scope: $searchScope)
                        .searchFocused($searchFieldFocused)
                        .settingsToolbar()
                        .readingDestinations()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
    #endif

    #if os(macOS)
    /// The Mac's sidebar and the section beside it: see "The Mac's sidebar"
    /// above.
    private var splitView: some View {
        NavigationSplitView {
            List {
                sidebarRow("Home", systemImage: "house", section: .home)
                sidebarRow("Library", systemImage: "books.vertical", section: .read)
                sidebarRow("Collections", systemImage: "square.grid.2x2", section: .browse)
                sidebarRow("Ask", systemImage: "bubble.left.and.text.bubble.right", section: .ask)
                sidebarRow("Search", systemImage: "magnifyingglass", section: .search)
                SwiftUI.Section("Notes") {
                    ForEach(LibraryDestination.allCases) { destination in
                        sidebarRow(destination.title, systemImage: destination.systemImage,
                                   section: .list(destination))
                    }
                }
            }
            .focusable()
            .focused($sidebarFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .up: moveSidebarSelection(by: -1)
                case .down: moveSidebarSelection(by: 1)
                default: break
                }
            }
            // Settings at the foot of the sidebar, where a Mac app without
            // accounts keeps it (Council ▸ Settings… and ⌘, open it too).
            // Pinned there rather than a row of the list, so it stays put
            // however far the list scrolls. Not a section: choosing it opens
            // the Settings window and leaves the section showing.
            //
            // In a sidebar list of its own, so its icon, type and insets are
            // the sidebar's (which follow System Settings' sidebar icon
            // size) exactly as the rows above's are: drawn outside a list,
            // the row came out smaller and 8pt left of them.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                List {
                    MacSidebarRow(title: "Settings", systemImage: "gearshape", selected: false) {
                        openWindow(id: CouncilApp.settingsWindowID)
                    }
                    .help("Settings (⌘,)")
                }
                .listStyle(.sidebar)
                .scrollDisabled(true)
                .scrollContentBackground(.hidden)
                .defaultScrollAnchor(.bottom, for: .alignment)
                .frame(height: settingsRowHeight)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
        } detail: {
            NavigationStack(path: sectionPath(visibleSelection)) {
                sectionRoot(visibleSelection)
            }
            // A stack of its own for each section, built on the section's
            // path, so going back to a section pushes what it had open.
            .id(visibleSelection)
        }
    }

    /// Room for the Settings row's list at the sidebar's foot: one row at
    /// the sidebar's row size, and the list's own margins.
    private var settingsRowHeight: CGFloat {
        switch sidebarRowSize {
        case .small: 40
        case .large: 56
        default: 48
        }
    }

    private func sidebarRow(_ title: LocalizedStringKey, systemImage: String, section: Section) -> some View {
        MacSidebarRow(title: title, systemImage: systemImage, selected: visibleSelection == section) {
            selection = section
            // As a click on a sidebar row does, so the arrow keys go on
            // from there.
            sidebarFocused = true
        }
    }

    /// The rows in the order the sidebar lists them, for the arrow keys.
    private static let sidebarOrder: [Section] =
        [.home, .read, .browse, .ask, .search] + LibraryDestination.allCases.map { .list($0) }

    private func moveSidebarSelection(by offset: Int) {
        let order = Self.sidebarOrder
        guard let index = order.firstIndex(of: visibleSelection) else { return }
        let next = index + offset
        guard order.indices.contains(next) else { return }
        selection = order[next]
    }

    @ViewBuilder private func sectionRoot(_ section: Section) -> some View {
        switch section {
        case .home:
            HomeView().readingDestinations()
        case .read:
            ReadView(starredOnly: $shelfStarredOnly, query: $shelfQuery).settingsToolbar().readingDestinations()
        case .browse:
            BrowseView(query: $collectionsQuery).settingsToolbar().readingDestinations()
        case .ask:
            ChatView(request: $askRequest, path: $askPath, session: askSession, draft: $askDraft).settingsToolbar().readingDestinations()
        case .search:
            SearchView(query: $searchQuery, scope: $searchScope)
                .searchFocused($searchFieldFocused)
                .settingsToolbar()
                .readingDestinations()
        case .list(let destination):
            destination.content.settingsToolbar().readingDestinations()
        case .library:
            // Never shown: `visibleSelection` makes it a list on the Mac.
            LibraryDestination.notes.content.settingsToolbar().readingDestinations()
        }
    }

    /// `section`'s own path. Deaf once another section is showing, so the
    /// stack being taken down as the section changes can't empty it.
    private func sectionPath(_ section: Section) -> Binding<NavigationPath> {
        Binding { currentPath(for: section) } set: { newPath in
            guard visibleSelection == section else { return }
            setPath(newPath, for: section)
        }
    }
    #endif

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
    /// Library, where it is pushed (`show(_:)`, `adoptVisibleSelection()`).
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
    /// the lists and the tab bar is the compact one, and by way of the
    /// Library when it's Collections there.
    private func show(_ section: Section) {
        if case .list(let destination) = section, isCompact {
            libraryPath = NavigationPath([destination])
            libraryList = destination
            selection = .library
        } else if section == .browse, isCompact {
            readPath = NavigationPath([ReadingRoute.collections])
            selection = .read
        } else {
            selection = section
        }
    }

    #if os(iOS)
    /// `path` for the stack in `section`'s tab: each tab's stack keeps to its
    /// own path, deaf only while its tab isn't showing. (The Mac's sidebar
    /// TabView didn't, which is one reason the Mac has its own sidebar.)
    private func kept(_ path: Binding<NavigationPath>, in section: Section) -> Binding<NavigationPath> {
        Binding { path.wrappedValue } set: { newPath in
            guard visibleSelection == section else { return }
            path.wrappedValue = newPath
        }
    }

    /// `kept(_:in:)` for a tab whose stack lives in `otherPaths`.
    private func keptPath(for section: Section) -> Binding<NavigationPath> {
        kept(Binding { otherPaths[section] ?? NavigationPath() } set: { otherPaths[section] = $0 }, in: section)
    }

    private var tabSelection: Binding<Section> {
        Binding { visibleSelection } set: { selection = $0 }
    }
    #endif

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

    /// After a resize, make the mapping real, so the reader comes back to the
    /// same list at either width: Bookmarks in the sidebar becomes Notes →
    /// Bookmarks in the tab bar, and Notes → Bookmarks becomes Bookmarks again.
    /// Collections in the sidebar becomes Library → Collections.
    private func adoptVisibleSelection() {
        let visible = visibleSelection
        switch (selection, visible) {
        case (.list(let destination), .library):
            libraryPath = NavigationPath([destination])
            libraryList = destination
        case (.library, .list):
            libraryPath = NavigationPath()
            libraryList = nil
        case (.browse, .read):
            readPath = NavigationPath([ReadingRoute.collections])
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
/// A row of the Mac's sidebar: a button that draws its own selection, a
/// rounded fill in the theme's accent with the label on it in the accent's
/// foreground. Unselected, only the icon is in the accent. In a window that
/// isn't active the fill turns the neutral grey a Mac sidebar's selection
/// turns, and the label keeps its usual colours. See "The Mac's sidebar" on
/// `RootView`.
private struct MacSidebarRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.councilPalette) private var palette
    @Environment(\.appearsActive) private var appearsActive

    private var emphasized: Bool { selected && appearsActive }

    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
                    .fontWeight(selected ? .semibold : nil)
                    .foregroundStyle(emphasized ? palette.onAccent : Color.primary)
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(emphasized ? palette.onAccent : palette.accent)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    // Out past the row's content by as much as the system's
                    // own selection is (measured against it on macOS 27),
                    // so the rows sit where the list would put them.
                    RoundedRectangle.quietInner
                        .fill(appearsActive
                              ? AnyShapeStyle(palette.accent)
                              : AnyShapeStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor)))
                        .padding(EdgeInsets(top: -3, leading: -6, bottom: -3, trailing: -6))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
