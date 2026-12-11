import SwiftUI

@main
struct CouncilApp: App {
    /// One for the process, shared by every window and the Settings scene, so
    /// the corpus is installed and opened once.
    @State private var model: AppModel

    /// The reader's theme, likewise one per process so every window and the
    /// Mac's Settings window change together.
    @State private var themeStore: ThemeStore

    /// The reader's typography (size, face, spacing, margins), one per
    /// process for the same reason.
    @State private var readerStyle: ReaderStyle

    #if os(iOS)
    /// Only for the iPad menu bar: see `CouncilAppDelegate`.
    @UIApplicationDelegateAdaptor(CouncilAppDelegate.self) private var appDelegate
    #endif

    init() {
        // A Flutter install's preferences and cloud keys first: all three of
        // these read `UserDefaults` as they're made, and the first frame
        // should already be in the reader's theme.
        let migrated = AppModel.migrateFlutterSettings()
        let model = AppModel()
        model.migration = migrated
        _model = State(initialValue: model)
        _themeStore = State(initialValue: ThemeStore())
        #if os(macOS)
        QuietListMenuHighlight.suppress()
        #endif
        let readerStyle = ReaderStyle()
        ReaderStyle.app = readerStyle
        _readerStyle = State(initialValue: readerStyle)
    }

    /// The app's windows: each the whole app, opened on nothing in particular
    /// (File ▸ New Window) or on a work or passage ("Open in New Window").
    static let mainWindowID = "main"

    #if os(macOS)
    /// The Mac's Settings window, opened from Council ▸ Settings… (⌘,).
    static let settingsWindowID = "settings"
    #endif

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID, for: WindowRoute.self) { $route in
            RootView(opening: route)
                .councilTheme(themeStore)
                .councilTextScale()
                .environment(readerStyle)
                .environment(model)
                .task { await model.start() }
        }
        .commands { CouncilCommands(readerStyle: readerStyle) }

        #if os(macOS)
        // On the Mac, settings live where Mac apps keep them: the app menu and
        // Cmd-, (`CouncilCommands`) — not in the window's navigation.
        //
        // A plain window rather than a `Settings` scene: the Settings window
        // keeps the preference-pane toolbar whatever style it's given
        // (`.windowToolbarStyle(.unified)` and an inline title both tried on
        // macOS 27), and that toolbar centres its items, so a screen pushed
        // from Settings had its Back button in the middle of the window,
        // under the title (FB21374186). This window's toolbar is the main
        // windows' own: Back at the leading edge, Liquid Glass.
        Window("Settings", id: Self.settingsWindowID) {
            NavigationStack {
                SettingsView()
            }
            // The main windows keep their translucent backdrop drawn as
            // active while this one is open, so Transparency and Blur show
            // behind it as they move (`CouncilWindowBackdrop.appearsActive`).
            .onAppear { themeStore.previewsWindowBackdrop = true }
            .onDisappear { themeStore.previewsWindowBackdrop = false }
            // Fixed, as the Settings window was: no resizing, minimising or
            // full screen. Resizable, a window tiler on the Mac it was
            // checked on tiled it beside the main window and halved that.
            .windowFullScreenBehavior(.disabled)
            .windowMinimizeBehavior(.disabled)
            .windowResizeBehavior(.disabled)
            .councilTheme(themeStore)
            .councilTextScale()
            .environment(readerStyle)
            .environment(model)
        }
        .defaultSize(width: 760, height: 680)
        .restorationBehavior(.disabled)
        // A window that belongs to the app's others, as Settings was.
        .windowManagerRole(.associated)
        // Out of the Window menu's list, as the Settings window was.
        .commandsRemoved()
        #endif
    }
}
