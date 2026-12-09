import CouncilCore
import SwiftUI

/// The menu bar, on the Mac and on an iPad with a keyboard. Each command acts
/// on the key window: through its `WindowRouter` (published by `RootView` as
/// the window's focused value) for where to go, and through `PassageBookmark`
/// (published by the reading screens while they're on screen) for the passage
/// being read. With no such window in front (the Settings window, or none
/// open), they're disabled, except New Conversation, which opens a window.
///
/// Shortcuts follow the Mac's own apps:
/// - File: New Conversation ⌘N, as Mail and Messages make a new message,
///   with New Window moving to ⌥⌘N as Mail's viewer window does.
/// - Edit: Search the Library ⌘F, the Search tab with its field focused (on
///   the iPad in place of the system's Edit ▸ Find, which also took ⌘F).
/// - View: the sections ⌘1…⌘7 in sidebar order, then the reading text size
///   as Books and Safari have it (⌘+, ⌘−, ⌘0).
/// - Bookmarks: Add Bookmark ⌘D and Show Bookmarks ⌥⌘B, as in Safari.
struct CouncilCommands: Commands {
    /// One per process, so the text size commands change every window.
    let readerStyle: ReaderStyle

    @FocusedValue(WindowRouter.self) private var router
    @FocusedValue(\.passageBookmark) private var bookmark
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") {
                if let router {
                    router.newConversation()
                } else {
                    // A new window's Ask tab is already a new conversation.
                    openWindow(id: CouncilApp.mainWindowID)
                }
            }
            .keyboardShortcut("n")
            Button("New Window") {
                openWindow(id: CouncilApp.mainWindowID)
            }
            .keyboardShortcut("n", modifiers: [.option, .command])
        }

        #if os(macOS)
        // In place of the `Settings` scene's item: see `CouncilApp`.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: CouncilApp.settingsWindowID)
            }
            .keyboardShortcut(",")
        }

        CommandGroup(before: .textEditing) {
            searchTheLibrary
            Divider()
        }
        #else
        // After Cut, Copy and Paste on iPadOS: placed before .textEditing,
        // as on the Mac, the item wasn't in the menu UIKit built and ⌘F
        // never reached it (checked 2026-12-08 on an iPadOS 27.2 simulator,
        // with the system's Find taken out too). `CouncilAppDelegate` takes
        // out the system's Find, so the menu lists one ⌘F.
        CommandGroup(after: .pasteboard) {
            Divider()
            searchTheLibrary
        }
        #endif

        CommandGroup(before: .toolbar) {
            ForEach(Self.sections, id: \.shortcut) { item in
                Button(item.title) { router?.show(item.section) }
                    .keyboardShortcut(item.shortcut)
            }
            .disabled(router == nil)
            Divider()
            // The reader's text size, so only while a passage is on screen
            // to see it change; Settings' Font Size is the same setting.
            Button("Make Text Bigger") { readerStyle.grow() }
                .keyboardShortcut("+")
                .disabled(bookmark == nil || !readerStyle.canGrow)
            Button("Make Text Smaller") { readerStyle.shrink() }
                .keyboardShortcut("-")
                .disabled(bookmark == nil || !readerStyle.canShrink)
            Button("Make Text Normal Size") { readerStyle.fontSize = ReaderPreferences.defaultFontSize }
                .keyboardShortcut("0")
                .disabled(bookmark == nil || readerStyle.fontSize == ReaderPreferences.defaultFontSize)
            Divider()
        }

        // Customize Toolbar…, and Show/Hide Sidebar, in the View menu.
        ToolbarCommands()
        SidebarCommands()

        CommandMenu("Bookmarks") {
            Button(bookmark?.isBookmarked == true ? "Remove Bookmark" : "Add Bookmark") {
                bookmark?.toggle()
            }
            .keyboardShortcut("d")
            .disabled(bookmark == nil)
            Divider()
            Button("Show Bookmarks") { router?.show(.list(.bookmarks)) }
                .keyboardShortcut("b", modifiers: [.option, .command])
                .disabled(router == nil)
        }
    }

    private var searchTheLibrary: some View {
        Button("Search the Library") { router?.focusSearch() }
            .keyboardShortcut("f")
            .disabled(router == nil)
    }

    private struct SectionItem {
        let title: LocalizedStringKey
        let section: RootView.Section
        let shortcut: KeyEquivalent
    }

    /// The sidebar's order. Search isn't numbered: it has ⌘F.
    private static let sections: [SectionItem] = [
        SectionItem(title: "Home", section: .home, shortcut: "1"),
        SectionItem(title: "Library", section: .read, shortcut: "2"),
        SectionItem(title: "Collections", section: .browse, shortcut: "3"),
        SectionItem(title: "Ask", section: .ask, shortcut: "4"),
        SectionItem(title: "Notes", section: .list(.notes), shortcut: "5"),
        SectionItem(title: "Bookmarks", section: .list(.bookmarks), shortcut: "6"),
        SectionItem(title: "Chat History", section: .list(.history), shortcut: "7"),
    ]
}

/// The bookmark on what the key window is reading, for Bookmarks ▸ Add
/// Bookmark: the reader's section at the top, or the passage on its own.
/// Its presence also tells the text size commands a passage is on screen.
struct PassageBookmark {
    let isBookmarked: Bool
    let toggle: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var passageBookmark: PassageBookmark?
}

extension View {
    /// Publishes `bookmark` to the menu bar while this screen is on screen,
    /// not merely alive: a reader under a pushed passage, or in a tab that
    /// isn't selected, is still in the hierarchy and mustn't answer ⌘D.
    func passageBookmarkCommand(_ bookmark: PassageBookmark?) -> some View {
        modifier(PassageBookmarkCommand(bookmark: bookmark))
    }
}

private struct PassageBookmarkCommand: ViewModifier {
    let bookmark: PassageBookmark?
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            .focusedSceneValue(\.passageBookmark, onScreen ? bookmark : nil)
            #if os(macOS)
            .background {
                if onScreen { TextSizeKeyAliases() }
            }
            #endif
    }
}

#if os(macOS)
/// ⌘= and ⇧⌘= for View ▸ Make Text Bigger, as Safari and Books take both.
/// The menu item's ⌘+ answers neither on its own (checked 2026-12-08: only
/// choosing the item worked), and a menu item can't carry a second shortcut,
/// so these are invisible buttons in the window, which sees a key equivalent
/// before the menu bar does. Only while a passage is on screen, as the menu
/// item is.
private struct TextSizeKeyAliases: View {
    @Environment(ReaderStyle.self) private var style

    var body: some View {
        ZStack {
            Button("Make Text Bigger") { style.grow() }
                .keyboardShortcut("=", modifiers: .command)
            Button("Make Text Bigger") { style.grow() }
                .keyboardShortcut("=", modifiers: [.command, .shift])
        }
        .disabled(!style.canGrow)
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
