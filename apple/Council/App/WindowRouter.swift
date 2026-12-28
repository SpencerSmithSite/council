import CouncilCore
import Observation
import SwiftUI

/// What one window has been asked to show: by its own screens (the reader's
/// Ask, Chat History's row, the shelf's "Search Passages for …") and by the
/// menu bar (`CouncilCommands`).
///
/// One per window, made by `RootView`, which hands it to its screens through
/// the environment and to the menu bar as the window's focused value, and
/// carries out each request and clears it. Per window because a request
/// belongs to the window it was made in: these used to live on `AppModel`,
/// shared by every window, and with two Mac windows open an Ask made in one
/// was taken by whichever window's `RootView` saw it first.
@Observable @MainActor
final class WindowRouter {
    /// A section to switch to (View ▸ Ask, Read, …).
    var pendingSection: RootView.Section?

    /// A search to run in the Search tab (the shelf's "Search Passages
    /// for …"). `RootView` hands it to `SearchView` as its query.
    var pendingSearch: String?

    /// An author or work to search within (the shelf's "Search Within…").
    var pendingSearchScope: LibraryScope?

    /// A search with its words already typed, kept to an author or work (an
    /// author's page). The Search tab, with its results.
    var pendingScopedSearch: ScopedSearch?

    /// Somewhere for the Library's own stack to go: an author's page, from a
    /// shelf row's menu, which has no link of its own to follow.
    var pendingLibraryRoute: ReadingRoute?

    /// Something for the Ask tab: ask about a passage (the reader's Ask),
    /// continue a conversation (Chat History), or start afresh (File ▸ New
    /// Conversation). `RootView` switches to the Ask tab and hands it on to
    /// `ChatView`, as `pendingSearch` is handed to the Search tab.
    var pendingAsk: AskRequest?

    /// Bumped to put the cursor in the Search tab's field (Edit ▸ Search
    /// the Library).
    private(set) var searchFieldRequest = 0

    func show(_ section: RootView.Section) {
        pendingSection = section
    }

    func requestSearch(_ query: String) {
        pendingSearch = query
    }

    func search(within scope: LibraryScope) {
        pendingSearchScope = scope
    }

    func search(_ text: String, within scope: LibraryScope) {
        pendingScopedSearch = ScopedSearch(text: text, scope: scope)
    }

    func openInLibrary(_ route: ReadingRoute) {
        pendingLibraryRoute = route
    }

    /// The shelf's "Ask Within…": the Ask tab, its answers kept inside
    /// `scope`.
    func ask(within scope: LibraryScope) {
        pendingAsk = AskRequest(.within(scope))
    }

    func focusSearch() {
        searchFieldRequest += 1
    }

    /// The reader's Ask: a new thread about `passage`, in the Ask tab.
    func ask(about passage: PinnedPassage) {
        pendingAsk = AskRequest(.passage(passage))
    }

    /// Chat History's row: that thread, continued in the Ask tab. The history
    /// list never opens a second copy of a conversation itself, which is
    /// Flutter's rule too: two live views appending to one thread lose
    /// messages.
    func continueConversation(_ id: Int) {
        pendingAsk = AskRequest(.conversation(id))
    }

    /// File ▸ New Conversation: the Ask tab, on a new thread.
    func newConversation() {
        pendingAsk = AskRequest(.newConversation)
    }
}

extension View {
    /// For a sheet a reader can open works and authors in: what they ask for
    /// there (a passage's Ask, a search from an author's page) is the
    /// window's to carry out, but behind the sheet, so the sheet closes first.
    ///
    /// Goes on the sheet's own stack. A sheet over another passes the request
    /// to that one, which closes in turn.
    func closesForWindowRequests() -> some View {
        modifier(ClosesForWindowRequests())
    }
}

private struct ClosesForWindowRequests: ViewModifier {
    /// The window's, or that of the sheet this one is over.
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.dismiss) private var dismiss
    @State private var requests = WindowRouter()

    func body(content: Content) -> some View {
        content
            .environment(requests)
            .onChange(of: requests.pendingAsk) { _, request in
                guard let request else { return }
                requests.pendingAsk = nil
                dismiss()
                router?.pendingAsk = request
            }
            .onChange(of: requests.pendingScopedSearch) { _, search in
                guard let search else { return }
                requests.pendingScopedSearch = nil
                dismiss()
                router?.pendingScopedSearch = search
            }
    }
}

/// Words to look for, and the author or work to look in
/// (`WindowRouter.pendingScopedSearch`).
struct ScopedSearch: Equatable {
    let text: String
    let scope: LibraryScope
}

/// A request for the Ask tab from another screen (`WindowRouter.pendingAsk`).
///
/// Each carries an id of its own, so asking about the same passage twice in a
/// row is two requests rather than one the second time `onChange` can't see.
struct AskRequest: Equatable, Identifiable {
    enum Kind: Equatable {
        /// Start a new thread with this passage pinned.
        case passage(PinnedPassage)
        /// Show this stored conversation and continue it.
        case conversation(Int)
        /// Leave the thread on screen for a new, empty one.
        case newConversation
        /// Keep answers inside this author or work from now on.
        case within(LibraryScope)
    }

    let id = UUID()
    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }
}

/// What a new window opens on, besides the app itself: a work or a passage
/// pushed onto its Read tab (a shelf row's or a citation's "Open in New
/// Window"). A window's value is saved with it, so it has to be `Codable`,
/// which is why this isn't `ReadingRoute` (whose search marks aren't).
enum WindowRoute: Codable, Hashable {
    case source(id: Int, title: String)
    case passage(id: Int)

    var readingRoute: ReadingRoute {
        switch self {
        case .source(let id, let title): .source(id: id, title: title)
        case .passage(let id): .passage(id: id)
        }
    }
}

/// "Open in New Window" for a context menu, where the platform has windows to
/// open: the Mac, and the iPad. Nothing on iPhone.
struct OpenInNewWindowButton: View {
    let route: WindowRoute

    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        if supportsMultipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                openWindow(id: CouncilApp.mainWindowID, value: route)
            }
        }
    }
}

extension View {
    /// A context menu of just "Open in New Window", where there are windows
    /// to open, and no menu at all where there aren't.
    func openInNewWindowMenu(_ route: WindowRoute) -> some View {
        modifier(OpenInNewWindowMenu(route: route))
    }
}

private struct OpenInNewWindowMenu: ViewModifier {
    let route: WindowRoute
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    func body(content: Content) -> some View {
        if supportsMultipleWindows {
            content.contextMenu { OpenInNewWindowButton(route: route) }
        } else {
            content
        }
    }
}
