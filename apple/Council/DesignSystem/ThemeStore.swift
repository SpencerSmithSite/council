import CouncilCore
import Foundation
import Observation
import SwiftUI

/// The chosen theme and light/dark mode, persisted, with the resolved palettes.
///
/// Persisted in `UserDefaults` under `theme_id` and `theme_mode`, the same keys
/// and values the Flutter app uses (`ThemePreferenceKeys`), so the Phase 7
/// migration only has to copy `flutter.theme_id` / `flutter.theme_mode` across.
/// An id this build doesn't know is kept as stored (a newer build may know it)
/// and shows the Default look, as in Flutter's `resolveThemes`.
///
/// On the Mac it also holds the translucent-window setting
/// (`window_translucency_scope`, `window_transparency`, `window_blur`, the
/// Flutter app's Windows/Linux keys), since it is part of how the theme is
/// painted and `.councilTheme` already applies the store to every window.
@Observable @MainActor
final class ThemeStore {
    @ObservationIgnored private let defaults: UserDefaults

    /// A `ThemeCore.id`, or `ThemeCatalogue.defaultThemeID`.
    var themeID: String {
        didSet {
            guard themeID != oldValue else { return }
            defaults.set(themeID, forKey: ThemePreferenceKeys.themeID)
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
    #endif

    /// The named theme in effect, or nil for Default (including unknown ids).
    private(set) var theme: ThemeCore?
    private var light: CouncilPalette = .system(.light)
    private var dark: CouncilPalette = .system(.dark)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        themeID = defaults.string(forKey: ThemePreferenceKeys.themeID) ?? ThemeCatalogue.defaultThemeID
        mode = ThemeMode(storedName: defaults.string(forKey: ThemePreferenceKeys.mode))
        #if os(macOS)
        translucency = WindowTranslucencyPreferences(defaults: defaults)
        windowTranslucency = translucency.scope
        windowTransparency = translucency.transparency
        windowBlur = translucency.blur
        #endif
        resolve()
    }

    /// True when the platform look is in effect.
    var isDefault: Bool { theme == nil }

    /// The scheme the mode forces, or nil to follow the system.
    var preferredColorScheme: ColorScheme? { mode.brightness?.colorScheme }

    /// The palette to draw with when the window is in `scheme`.
    func palette(for scheme: ColorScheme) -> CouncilPalette {
        scheme == .dark ? dark : light
    }

    /// The derived CouncilCore palette, or nil for Default.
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
            pageOpacity: translucent ? 1 - windowTransparency : 1
        )
        #else
        return CouncilWindowBackdrop()
        #endif
    }

    private func resolve() {
        theme = ThemeCatalogue.theme(id: themeID)
        if let theme {
            light = CouncilPalette(theme.palette(.light))
            dark = CouncilPalette(theme.palette(.dark))
        } else {
            light = .system(.light)
            dark = .system(.dark)
        }
    }
}

extension ThemeStore {
    /// A store over throwaway defaults, for previews.
    /// `translucency` takes effect on the Mac only.
    static func preview(
        themeID: String = ThemeCatalogue.defaultThemeID,
        mode: ThemeMode = .system,
        translucency: WindowTranslucencyScope = .off
    ) -> ThemeStore {
        let suite = "council.preview.theme"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(themeID, forKey: ThemePreferenceKeys.themeID)
        defaults.set(mode.rawValue, forKey: ThemePreferenceKeys.mode)
        WindowTranslucencyPreferences(defaults: defaults).scope = translucency
        return ThemeStore(defaults: defaults)
    }
}
