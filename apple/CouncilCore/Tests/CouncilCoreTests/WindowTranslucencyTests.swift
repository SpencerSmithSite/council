// Covers Themes/WindowTranslucency.swift: the Mac's translucent-window
// setting, its keys (shared with the Flutter app's Windows/Linux setting),
// defaults, clamping, and blur to material.

import Foundation
import Testing
@testable import CouncilCore

@Suite struct WindowTranslucencyTests {
    let suite = ScratchDefaults()
    var preferences: WindowTranslucencyPreferences { WindowTranslucencyPreferences(defaults: suite.defaults) }

    @Test func keysMatchTheFlutterApp() {
        // lib/src/services/settings_service.dart
        #expect(WindowTranslucencyPreferences.Key.scope == "window_translucency_scope")
        #expect(WindowTranslucencyPreferences.Key.transparency == "window_transparency")
        #expect(WindowTranslucencyPreferences.Key.blur == "window_blur")
        #expect(WindowTranslucencyScope.off.rawValue == "off")
        #expect(WindowTranslucencyScope.wholeApp.rawValue == "wholeApp")
    }

    @Test func defaultsWhenNothingIsStored() {
        #expect(preferences.scope == .off)
        #expect(preferences.transparency == 0.3)
        #expect(preferences.blur == 2.0 / 3.0)
        #expect(preferences.material == .thick)
    }

    @Test func valuesAreReadBack() {
        preferences.scope = .wholeApp
        preferences.transparency = 0.4
        preferences.blur = 0.5
        let fresh = WindowTranslucencyPreferences(defaults: suite.defaults)
        #expect(fresh.scope == .wholeApp)
        #expect(fresh.transparency == 0.4)
        #expect(fresh.blur == 0.5)
        #expect(fresh.material == .regular)
        #expect(suite.defaults.string(forKey: "window_translucency_scope") == "wholeApp")
        #expect(suite.defaults.double(forKey: "window_transparency") == 0.4)
    }

    /// Flutter's `sidebar` has no Mac counterpart (the sidebar is already
    /// glass), and an unknown or mistyped value must not turn it on.
    @Test func otherScopesReadAsOff() {
        for value: Any in ["sidebar", "WholeApp", "", 1, true] {
            suite.defaults.set(value, forKey: "window_translucency_scope")
            #expect(preferences.scope == .off, "\(value)")
        }
        #expect(WindowTranslucencyScope(storedName: nil) == .off)
    }

    @Test func doublesAreClampedOnWrite() {
        preferences.transparency = 1.7
        #expect(suite.defaults.double(forKey: "window_transparency") == 1)
        preferences.transparency = -0.2
        #expect(suite.defaults.double(forKey: "window_transparency") == 0)
        preferences.blur = .infinity
        #expect(preferences.blur == 2.0 / 3.0)
        preferences.transparency = .nan
        #expect(preferences.transparency == 0.3)
    }

    @Test func doublesAreClampedOnRead() {
        suite.defaults.set(3.0, forKey: "window_transparency")
        suite.defaults.set(-1.0, forKey: "window_blur")
        #expect(preferences.transparency == 1)
        #expect(preferences.blur == 0)
    }

    @Test func mistypedDoublesReadAsTheDefault() {
        suite.defaults.set("0.5", forKey: "window_transparency")
        suite.defaults.set(Double.nan, forKey: "window_blur")
        #expect(preferences.transparency == 0.3)
        #expect(preferences.blur == 2.0 / 3.0)
    }

    @Test func wholeNumbersAreReadAsDoubles() {
        // A value Flutter or `defaults write` stored as an integer.
        suite.defaults.set(1, forKey: "window_transparency")
        suite.defaults.set(0, forKey: "window_blur")
        #expect(preferences.transparency == 1)
        #expect(preferences.blur == 0)
    }

    @Test func blurMapsToTheNearestOfFiveMaterials() {
        let cases: [(Double, WindowMaterial)] = [
            (0, .ultraThin), (0.12, .ultraThin),
            (0.13, .thin), (0.25, .thin), (0.37, .thin),
            (0.38, .regular), (0.5, .regular), (0.62, .regular),
            (2.0 / 3.0, .thick), (0.75, .thick), (0.87, .thick),
            (0.88, .ultraThick), (1, .ultraThick),
            (-5, .ultraThin), (5, .ultraThick),
        ]
        for (blur, material) in cases {
            #expect(WindowMaterial(blur: blur) == material, "\(blur)")
        }
        #expect(WindowMaterial(blur: .nan) == .thick)
    }

    @Test func eachMaterialSitsOnItsOwnStop() {
        #expect(WindowMaterial.allCases.map(\.blur) == [0, 0.25, 0.5, 0.75, 1])
        for material in WindowMaterial.allCases {
            #expect(WindowMaterial(blur: material.blur) == material)
        }
        #expect(WindowMaterial.allCases.map(\.label) == ["Ultra thin", "Thin", "Regular", "Thick", "Ultra thick"])
    }
}
