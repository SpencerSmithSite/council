import CouncilCore
import SwiftUI

// How a theme reaches the screen.
//
// Glass rules (apple/PLAN.md, "Themes with real glass"):
//
// * Navigation bars, toolbars, the tab bar and the sidebar stay the system's
//   own Liquid Glass. Nothing here sets a toolbar background, a bar colour or
//   a UIKit appearance proxy. Glass samples whatever is beneath it, so over a
//   themed page it picks up that theme's colour by itself; painting a bar
//   opaque would throw that away.
// * A custom theme paints *content*: the page behind scroll views, the rows,
//   the separators, the tint. "Default" paints nothing at all: system
//   semantic colours, system tint, system backgrounds.
// * Reduce Transparency and Increase Contrast are left to the system. The
//   glass becomes frosted or solid by itself when asked to, and Default's
//   colours are the dynamic system ones, which follow Increase Contrast.
//   Nothing here reads those settings to second-guess them.
// * The Mac's translucent window (`ThemeStore.windowTranslucency`) makes the
//   window itself a system material (`.containerBackground(_:for: .window)`)
//   and each screen paints its page over it at
//   `CouncilWindowBackdrop.pageOpacity` (the scene root stops painting, so
//   the page isn't laid twice), so the desktop shows through, blurred by
//   macOS. Rows, cards and other surfaces stay solid; the sidebar and toolbar
//   stay glass and sample what is beneath them as ever. Reduce Transparency
//   turns the material solid by itself.

extension View {
    /// Applies the chosen theme to a whole window: the light/dark mode, the
    /// accent as tint, the palette behind scroll content, and the palette in
    /// the environment (`\.councilPalette`) along with the store itself, for
    /// `ThemePickerView`.
    ///
    /// Apply once per scene root (the main `WindowGroup`, and the Mac's
    /// `Settings` scene).
    func councilTheme(_ store: ThemeStore) -> some View {
        modifier(CouncilThemeModifier(store: store))
    }

    /// The themed page behind one screen's content. Use on the root view of a
    /// screen inside a `NavigationStack` (or a split view column): navigation
    /// containers draw their own background over anything set outside them,
    /// so the page colour has to be handed to each container from inside it.
    ///
    /// For Default it hands over the system's own page colour:
    /// `systemGroupedBackground` when `grouped` (cards or inset sections on a
    /// plain scroll view, which `List` and `Form` get by themselves), the plain
    /// system background otherwise.
    func councilScreenBackground(grouped: Bool = false) -> some View {
        modifier(ScreenBackground(grouped: grouped))
    }

    /// A list or form that sits straight on its sheet's own Liquid Glass: no
    /// page is painted, which would hide the glass, and the rows keep their
    /// solid surface. For a sheet that opens at part height over what it is
    /// about; use on the root view inside its `NavigationStack`, in place of
    /// `councilScreenBackground`.
    ///
    /// The themed page is painted as in any sheet where the system makes the
    /// sheet solid by itself, in a plain colour that light rows disappear
    /// into. There is no glass to hide then:
    ///
    /// * on iOS at full height, so say when it is there (`isFullHeight`);
    /// * on the Mac always. AppKit backs a sheet with its own `.sheet`
    ///   material, which on macOS 27.3 is one flat colour over any window,
    ///   and `presentationBackground` only paints over it (checked on screen,
    ///   2026-12-22). The buttons in its bars can still be glass.
    func councilGlassPage(isFullHeight: Bool = false) -> some View {
        modifier(GlassPage(isFullHeight: isFullHeight))
    }

    /// A themed list or form row: the palette's surface behind it and its
    /// separator between rows. Does nothing for Default.
    func councilListRow() -> some View {
        modifier(ListRowStyle())
    }

    /// What a sheet's content must be given again that a window gets from
    /// `councilTheme` at its root: the theme's light or dark mode and
    /// Settings ▸ Font Size (`councilTextScale`). A presentation takes its
    /// colour scheme from its own content, not from the window that presents
    /// it, so a forced Dark theme over a light system put the theme's pale
    /// text on the system's light sheet (Begin a Reading Plan, Search and Ask
    /// Within, 2026-12-20). Apply to the sheet's root; its page and rows
    /// still come from `councilScreenBackground` inside its stack and
    /// `quietListRow()`.
    func councilSheet() -> some View {
        modifier(SheetTheme())
    }
}

private struct SheetTheme: ViewModifier {
    @Environment(ThemeStore.self) private var store: ThemeStore?

    func body(content: Content) -> some View {
        content
            .councilTextScale()
            .preferredColorScheme(store?.preferredColorScheme)
    }
}

extension Font {
    /// The Quiet design's display face, Instrument Serif (bundled, from
    /// assets/fonts, as in the Flutter app's `kDisplayFontFamily`), for a
    /// screen's own large heading in its content. Regular weight only: the
    /// face has no bold, and its character is in the thin strokes. Scales with
    /// Dynamic Type relative to `style` (on the Mac, with Settings ▸ Font
    /// Size: `councilScale`). Navigation bar titles stay the
    /// system's (see the glass rules above).
    static func councilDisplay(size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom("InstrumentSerif-Regular", size: size * councilScale, relativeTo: style)
    }
}

private struct CouncilThemeModifier: ViewModifier {
    let store: ThemeStore
    @Environment(\.colorScheme) private var systemScheme

    func body(content: Content) -> some View {
        // The forced scheme if there is one: the environment only catches up
        // with `.preferredColorScheme` after the window has switched.
        let scheme = store.preferredColorScheme ?? systemScheme
        let palette = store.palette(for: scheme)
        let backdrop = store.backdrop

        // No `if` on the theme anywhere in here: switching between Default
        // and a custom theme (or the window's translucency on and off) must
        // not change the view's structure, or every screen below would lose
        // its state (and the theme picker would pop itself) on each tap.
        content
            .environment(\.councilPalette, palette)
            .environment(\.councilWindowBackdrop, backdrop)
            .environment(store)
            .tint(palette.customTint)
            .scrollContentBackground(backdrop.paintsPage(palette) ? .hidden : .automatic)
            .background {
                // Translucent, the page is left to each screen
                // (`councilScreenBackground`): painted here as well, the two
                // part-transparent layers would add up under every screen.
                (palette.isSystem || backdrop.isTranslucent ? Color.clear : palette.background)
                    .ignoresSafeArea()
            }
            #if os(macOS)
            .containerBackground(backdrop.windowStyle, for: .window)
            #endif
            .preferredColorScheme(store.preferredColorScheme)
    }
}

/// How a window and the page over it are painted: opaque everywhere but the
/// Mac, where the window can be a system material showing the desktop
/// through, blurred, with the page painted over it partly transparent.
struct CouncilWindowBackdrop: Equatable {
    /// The window is a material rather than the opaque window background.
    var isTranslucent = false
    /// Which material, when translucent.
    var material = WindowMaterial.thick
    /// The page's paint over the window: 1 opaque (as when not translucent),
    /// 0 none, leaving the bare material.
    var pageOpacity = 1.0
    /// Draw the material as in a key window even when the window isn't one.
    /// A Mac window's material goes flat and nearly opaque while another
    /// window is in front, which is always the case while the Settings
    /// window is: so the main window showed no change as Transparency and
    /// Blur moved (2026-12-10). On only while Settings is open
    /// (`ThemeStore.previewsWindowBackdrop`); otherwise an inactive window
    /// looks inactive, as every Mac window does.
    var appearsActive = false

    /// Whether Council paints the page rather than leaving it to the system's
    /// scroll views. A custom theme always paints its own; Default paints the
    /// system page colour only when the window is translucent, because a
    /// `List` or `Form` would otherwise draw its opaque background over the
    /// material.
    func paintsPage(_ palette: CouncilPalette) -> Bool {
        !palette.isSystem || isTranslucent
    }

    #if os(macOS)
    /// The window's own background: the system window background, or the
    /// material. A style rather than an `if`, so turning it on and off keeps
    /// every window's view identity.
    var windowStyle: AnyShapeStyle {
        guard isTranslucent else { return AnyShapeStyle(.windowBackground) }
        let style: Material = switch material {
        case .ultraThin: .ultraThinMaterial
        case .thin: .thinMaterial
        case .regular: .regularMaterial
        case .thick: .thickMaterial
        case .ultraThick: .ultraThickMaterial
        }
        return AnyShapeStyle(style.materialActiveAppearance(appearsActive ? .active : .automatic))
    }
    #endif
}

extension EnvironmentValues {
    @Entry var councilWindowBackdrop = CouncilWindowBackdrop()
}

private struct ScreenBackground: ViewModifier {
    let grouped: Bool
    @Environment(\.councilPalette) private var palette
    @Environment(\.councilWindowBackdrop) private var backdrop

    func body(content: Content) -> some View {
        // A style either way rather than an `if`, so switching theme keeps
        // the screen's identity (and its scroll position).
        // The scroll background is hidden here as well as at the scene root
        // (`CouncilThemeModifier`): a sheet doesn't inherit it, so a `Form`
        // in the iPhone Settings sheet otherwise painted the system grouped
        // grey over the themed page.
        #if os(macOS)
        // No `.navigation` container placement on the Mac; the page goes
        // behind the content instead, under the toolbar's glass too.
        // With the window translucent the page is painted partly transparent
        // over the material, and `List`/`Form` backgrounds are hidden for
        // Default too, since they would paint opaque. Translucent, the frame makes the page fill the column even where
        // the content doesn't (an empty state), since the scene root no
        // longer paints around it. Opaque, it is a frame with no limits,
        // which changes nothing, so the layout stays exactly as it was.
        let fill: CGFloat? = backdrop.isTranslucent ? .infinity : nil
        content
            // The soft edge under the toolbar, as on iPhone: the Mac's
            // automatic one is the hard edge, a near-opaque band with a ruled
            // line beneath the toolbar, which cut Home's glow off in a
            // straight line under the window's top (2026-12-10). Soft lets
            // the page run up under the toolbar's glass and fade there.
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollContentBackground(backdrop.paintsPage(palette) ? .hidden : .automatic)
            .frame(maxWidth: fill, maxHeight: fill)
            .background(AnyShapeStyle(style.opacity(backdrop.pageOpacity)), ignoresSafeAreaEdges: .all)
        #else
        content
            .scrollContentBackground(palette.isSystem ? .automatic : .hidden)
            .containerBackground(style, for: .navigation)
        #endif
    }

    private var style: AnyShapeStyle {
        if !palette.isSystem || grouped { return AnyShapeStyle(palette.background) }
        return AnyShapeStyle(.background)
    }
}

private struct GlassPage: ViewModifier {
    let isFullHeight: Bool
    @Environment(\.councilPalette) private var palette

    func body(content: Content) -> some View {
        #if os(macOS)
        content.modifier(ScreenBackground(grouped: false))
        #else
        // A style either way, so the list keeps its place as the sheet grows.
        content
            .scrollContentBackground(.hidden)
            .containerBackground(isFullHeight ? page : AnyShapeStyle(.clear), for: .navigation)
        #endif
    }

    private var page: AnyShapeStyle { AnyShapeStyle(palette.background) }
}

private struct ListRowStyle: ViewModifier {
    @Environment(\.councilPalette) private var palette

    func body(content: Content) -> some View {
        content
            .listRowBackground(palette.isSystem ? nil : palette.surface)
            .listRowSeparatorTint(palette.isSystem ? nil : palette.separator)
    }
}

// MARK: - Previews

/// A typical screen: a grouped list under a glass navigation bar and toolbar,
/// for checking a palette against real system chrome.
private struct ThemedSampleScreen: View {
    @Environment(\.councilPalette) private var palette

    var body: some View {
        NavigationStack {
            List {
                Section("Library") {
                    ForEach(["Augustine, Confessions", "Calvin, Institutes", "Aquinas, Summa"], id: \.self) { title in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).foregroundStyle(palette.text)
                            Text("Last read yesterday")
                                .font(.councilStyle(.footnote))
                                .foregroundStyle(palette.secondaryLabel)
                        }
                        .councilListRow()
                    }
                }
                Section {
                    Label("The AI backend is offline", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(palette.onErrorContainer)
                        .listRowBackground(palette.errorContainer)
                    Button("Open settings") {}
                        .councilListRow()
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add", systemImage: "plus") {}
                }
            }
            .councilScreenBackground()
        }
    }
}

#Preview("Default") {
    ThemedSampleScreen().councilTheme(.preview())
}

#Preview("Gruvbox, light") {
    ThemedSampleScreen().councilTheme(.preview(themeID: "gruvbox", mode: .light))
}

#Preview("Tokyo Night, dark") {
    ThemedSampleScreen().councilTheme(.preview(themeID: "tokyonight", mode: .dark))
}
