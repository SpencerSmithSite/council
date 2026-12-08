// The Mac's translucent window: the setting the Flutter app has on Windows and
// Linux (lib/src/services/settings_service.dart, `window_translucency_scope`,
// `window_transparency`, `window_blur`), with the same keys and meanings.
//
// Only the Mac app offers it. On the Mac the blur is the system's: SwiftUI's
// five materials, from ultra thin to ultra thick, so a blur value is shown and
// applied as the nearest of those five stops.

import Foundation

/// How much of the window is translucent.
///
/// Flutter also has `sidebar` (a translucent sidebar over a solid page). The
/// Mac has no such option, because its sidebar is already the system's Liquid
/// Glass, so `sidebar`, like any name this build doesn't know, reads as `off`.
public enum WindowTranslucencyScope: String, Sendable, CaseIterable, Identifiable {
    case off
    case wholeApp

    public var id: String { rawValue }

    /// A stored name back to a scope; anything unrecognised (or missing) is
    /// `.off`.
    public init(storedName: String?) {
        self = storedName.flatMap(WindowTranslucencyScope.init(rawValue:)) ?? .off
    }
}

/// The five system materials a window can be made of, thinnest first. Apple
/// gives no blur radius for them, so these are the only blurs there are.
public enum WindowMaterial: Int, Sendable, CaseIterable, Identifiable {
    case ultraThin, thin, regular, thick, ultraThick

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .ultraThin: "Ultra thin"
        case .thin: "Thin"
        case .regular: "Regular"
        case .thick: "Thick"
        case .ultraThick: "Ultra thick"
        }
    }

    /// Where this material sits on the 0–1 blur scale: evenly spaced, ultra
    /// thin at 0 and ultra thick at 1.
    public var blur: Double {
        Double(rawValue) / Double(Self.allCases.count - 1)
    }

    /// The stop nearest a blur value (clamped to 0–1 first; not a number
    /// reads as the default blur).
    public init(blur: Double) {
        let value = blur.isFinite ? min(max(blur, 0), 1) : WindowTranslucencyPreferences.defaultBlur
        let last = Double(Self.allCases.count - 1)
        self = WindowMaterial(rawValue: Int((value * last).rounded())) ?? .regular
    }
}

/// The translucent-window settings, backed directly by `UserDefaults`.
///
/// | Key | Type | Default | Notes |
/// |---|---|---|---|
/// | `window_translucency_scope` | `String` | `off` | `off` or `wholeApp`; anything else reads as `off` |
/// | `window_transparency` | `Double` | 0.3 | How much of the page lets the window show through, 0–1 |
/// | `window_blur` | `Double` | 2/3 | 0 (least) to 1 (most); the Mac uses the nearest `WindowMaterial` |
///
/// Doubles are clamped on read and write, and a missing, mistyped or
/// non-finite value reads as the default, as `ReaderPreferences` does.
///
/// `Sendable` although `UserDefaults` isn't marked so: `UserDefaults` is
/// documented as thread-safe, and this holds nothing else.
public struct WindowTranslucencyPreferences: Sendable {
    public enum Key {
        public static let scope = "window_translucency_scope"
        public static let transparency = "window_transparency"
        public static let blur = "window_blur"
    }

    public static let defaultScope = WindowTranslucencyScope.off
    public static let defaultTransparency = 0.3
    public static let defaultBlur = 2.0 / 3.0
    public static let range: ClosedRange<Double> = 0...1

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var scope: WindowTranslucencyScope {
        get { WindowTranslucencyScope(storedName: defaults.object(forKey: Key.scope) as? String) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.scope) }
    }

    /// 0 is a solid page over the material, 1 is the bare material.
    public var transparency: Double {
        get { double(Key.transparency, default: Self.defaultTransparency) }
        nonmutating set { setDouble(newValue, Key.transparency, default: Self.defaultTransparency) }
    }

    public var blur: Double {
        get { double(Key.blur, default: Self.defaultBlur) }
        nonmutating set { setDouble(newValue, Key.blur, default: Self.defaultBlur) }
    }

    /// The material the stored blur stands for.
    public var material: WindowMaterial { WindowMaterial(blur: blur) }

    private func double(_ key: String, default fallback: Double) -> Double {
        guard let stored = defaults.object(forKey: key) as? Double, stored.isFinite else { return fallback }
        return Self.clamp(stored)
    }

    private func setDouble(_ value: Double, _ key: String, default fallback: Double) {
        defaults.set(Self.clamp(value.isFinite ? value : fallback), forKey: key)
    }

    static func clamp(_ value: Double) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
