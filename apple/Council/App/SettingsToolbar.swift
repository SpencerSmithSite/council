import SwiftUI

extension View {
    /// The Flutter app keeps Settings out of the primary navigation and puts a
    /// gear top-right; on iPhone and iPad this is that gear, opening a sheet.
    /// The Mac uses its Settings scene instead (see `CouncilApp`).
    func settingsToolbar() -> some View {
        modifier(SettingsToolbar())
    }

    /// The Settings sheet on its own, for a screen that offers Settings from
    /// its content rather than its toolbar (Home). Nothing on the Mac.
    func settingsSheet(isPresented: Binding<Bool>) -> some View {
        modifier(SettingsSheet(isPresented: isPresented))
    }
}

private struct SettingsToolbar: ViewModifier {
    @State private var showingSettings = false

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") {
                        showingSettings = true
                    }
                }
            }
            .settingsSheet(isPresented: $showingSettings)
        #else
        content
        #endif
    }
}

private struct SettingsSheet: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(ThemeStore.self) private var themeStore: ThemeStore?

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    SettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done", systemImage: "checkmark", role: .confirm) {
                                    isPresented = false
                                }
                            }
                        }
                }
                // Dynamic Type likewise: on iOS a sheet starts again from
                // the system's, so Settings ▸ Font Size is applied again.
                .councilTextScale()
                // A presentation takes its colour scheme from its own content,
                // not the window's, so a forced light or dark theme is applied
                // again here. Without it, switching between Light and Dark in
                // the sheet left its text in the old scheme's colours, unreadable
                // on the new background (seen 2026-12-09).
                .preferredColorScheme(themeStore?.preferredColorScheme)
            }
        #else
        content
        #endif
    }
}
