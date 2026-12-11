import CouncilCore
import Foundation
import Observation
import SwiftUI

/// The chosen theme and light/dark mode, persisted, with the resolved palettes.
///
/// Persisted in `UserDefaults` under `theme_id`, `theme_mode` and
/// `quiet_accent`, the same keys and values the Flutter app uses
/// (`ThemePreferenceKeys`), so the Phase 7 migration only has to copy them
/// across. An id this build doesn't know (including the retired "default" and
/// the palettes no longer offered) is kept as stored, since a newer build may
/// know it, and shows Quiet, as in Flutter's `resolveThemes`.
///
/// On the Mac it also holds the translucent-window setting
/// (`window_translucency_scope`, `window_transparency`, `window_blur`, the
/// Flutter app's Windows/Linux keys), since it is part of how the theme is
/// painted and `.councilTheme` already applies the store to every window.
@Observable @MainActor
final class ThemeStore {
    @ObservationIgnored private let defaults: UserDefaults

    /// A `ThemeCore.id`, or `ThemeCatalogue.quietThemeID`.
    var themeID: String {
        didSet {
            guard themeID != oldValue else { return }
            defaults.set(themeID, forKey: ThemePreferenceKeys.themeID)
            resolve()
        }
    }

    /// Quiet's accent. Kept while another theme is chosen, so going back to
    /// Quiet brings the accent back with it.
    var quietAccent: QuietAccent {
        didSet {
            guard quietAccent != oldValue else { return }
            defaults.set(quietAccent.rawValue, forKey: ThemePreferenceKeys.quietAccent)
            resolve()
        }
    }

    var mode: ThemeMode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: ThemePreferenceKeys.mode)
        }
    }

    #if os(macOS)
    // The translucent window (`WindowTranslucencyPreferences`): Mac only. The
    // window becomes a system material and the page is painted over it at
    // `pageOpacity`. iOS and iPadOS windows are always opaque.
    @ObservationIgnored private let translucency: WindowTranslucencyPreferences

    var windowTranslucency: WindowTranslucencyScope {
        didSet {
            guard windowTranslucency != oldValue else { return }
            translucency.scope = windowTranslucency
        }
    }

    /// 0–1: how much of the page lets the window show through.
    var windowTransparency: Double {
        didSet {
            guard windowTransparency != oldValue else { return }
            translucency.transparency = windowTransparency
            windowTransparency = translucency.transparency
        }
    }

    /// 0–1, shown and applied as the nearest `WindowMaterial`.
    var windowBlur: Double {
        didSet {
            guard windowBlur != oldValue else { return }
            translucency.blur = windowBlur
            windowBlur = translucency.blur
        }
    }

    /// While the Settings window is open, the main windows behind it keep
    /// their material drawn as active, so moving Transparency or Blur shows
    /// there as it happens. Not stored: set by the Settings window as it
    /// opens and closes.
    var previewsWindowBackdrop = false
    #endif

    /// The theme in effect: Quiet for an id this build doesn't know.
    private(set) var theme: ThemeCore = ThemeCatalogue.quiet(.slate)
    private var light: CouncilPalette = CouncilPalette(ThemeCatalogue.quiet(.slate).palette(.light))
    private var dark: CouncilPalette = CouncilPalette(ThemeCatalogue.quiet(.slate).palette(.dark))

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        themeID = defaults.string(forKey: ThemePreferenceKeys.themeID) ?? ThemeCatalogue.initialThemeID
        quietAccent = QuietAccent(storedName: defaults.string(forKey: ThemePreferenceKeys.quietAccent))
        mode = ThemeMode(storedName: defaults.string(forKey: ThemePreferenceKeys.mode))
        #if os(macOS)
        translucency = WindowTranslucencyPreferences(defaults: defaults)
        windowTranslucency = translucency.scope
        windowTransparency = translucency.transparency
        windowBlur = translucency.blur
        #endif
        resolve()
    }

    /// True when Quiet is in effect, including for an unknown stored id.
    var isQuiet: Bool { theme.id == ThemeCatalogue.quietThemeID }

    /// Choose Quiet in `accent`.
    func chooseQuiet(_ accent: QuietAccent) {
        quietAccent = accent
        themeID = ThemeCatalogue.quietThemeID
    }

    /// The scheme the mode forces, or nil to follow the system.
    var preferredColorScheme: ColorScheme? { mode.brightness?.colorScheme }

    /// The palette to draw with when the window is in `scheme`.
    func palette(for scheme: ColorScheme) -> CouncilPalette {
        scheme == .dark ? dark : light
    }

    /// The derived CouncilCore palette. Always set now that every theme has
    /// fixed colours; optional for the views that still handle the system look.
    func resolvedPalette(for scheme: ColorScheme) -> ResolvedPalette? {
        palette(for: scheme).resolved
    }

    /// How the window and the page over it are painted.
    var backdrop: CouncilWindowBackdrop {
        #if os(macOS)
        let translucent = windowTranslucency == .wholeApp
        return CouncilWindowBackdrop(
            isTranslucent: translucent,
            material: WindowMaterial(blur: windowBlur),
            pageOpacity: translucent ? 1 - windowTransparency : 1,
            appearsActive: previewsWindowBackdrop
        )
        #else
        return CouncilWindowBackdrop()
        #endif
    }

    private func resolve() {
        theme = ThemeCatalogue.resolved(id: themeID, accent: quietAccent)
        light = CouncilPalette(theme.palette(.light))
        dark = CouncilPalette(theme.palette(.dark))
    }
}

extension ThemeStore {
    /// A store over throwaway defaults, for previews.
    /// `translucency` takes effect on the Mac only.
    static func preview(
        themeID: String = ThemeCatalogue.initialThemeID,
        accent: QuietAccent = .slate,
        mode: ThemeMode = .system,
        translucency: WindowTranslucencyScope = .off
    ) -> ThemeStore {
        let suite = "council.preview.theme"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(themeID, forKey: ThemePreferenceKeys.themeID)
        defaults.set(accent.rawValue, forKey: ThemePreferenceKeys.quietAccent)
        defaults.set(mode.rawValue, forKey: ThemePreferenceKeys.mode)
        WindowTranslucencyPreferences(defaults: defaults).scope = translucency
        return ThemeStore(defaults: defaults)
    }
}
