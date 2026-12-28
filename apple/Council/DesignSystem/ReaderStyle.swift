import CouncilCore
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// How the reader likes passages set: size, face, line spacing, margins and
/// justification, persisted through `ReaderPreferences`.
///
/// One per process, created by `CouncilApp` and put in the environment beside
/// `ThemeStore`, so the reading controls change every window's text at once
/// and the change shows live behind the sheet. Each property writes straight
/// through to `UserDefaults`; nothing is cached anywhere else, so a relaunch
/// reads back exactly what was last set.
///
/// The theme is not here: it is the app's theme (`ThemeStore`), which the
/// reading controls write too, as Books' theme buttons do.
@Observable @MainActor
final class ReaderStyle {
    @ObservationIgnored private let preferences: ReaderPreferences

    /// Multiplier on the Dynamic Type body size (`font_size`, 0.8–1.5), so the
    /// reader still follows the system text size and only nudges it.
    /// Callers keep it inside `ReaderPreferences.fontSizeRange` (`shrink` and
    /// `grow` do); `ReaderPreferences` clamps what it stores regardless.
    var fontSize: Double {
        didSet { if fontSize != oldValue { preferences.fontSize = fontSize } }
    }

    var font: ReaderFont {
        didSet { if font != oldValue { preferences.font = font } }
    }

    /// Multiple of the face's natural line height.
    var lineSpacing: Double {
        didSet { if lineSpacing != oldValue { preferences.lineSpacing = lineSpacing } }
    }

    var margins: ReaderMargins {
        didSet { if margins != oldValue { preferences.margins = margins } }
    }

    var justified: Bool {
        didSet { if justified != oldValue { preferences.justified = justified } }
    }

    init(defaults: UserDefaults = .standard) {
        let preferences = ReaderPreferences(defaults: defaults)
        self.preferences = preferences
        fontSize = preferences.fontSize
        font = preferences.font
        lineSpacing = preferences.lineSpacing
        margins = preferences.margins
        justified = preferences.justified
    }

    /// The size steps the "A" buttons move through: Books-sized steps, kept
    /// inside `ReaderPreferences.fontSizeRange`.
    static let fontSizeStep = 0.1

    var canShrink: Bool { fontSize > ReaderPreferences.fontSizeRange.lowerBound + 0.001 }
    var canGrow: Bool { fontSize < ReaderPreferences.fontSizeRange.upperBound - 0.001 }

    func shrink() { fontSize = Self.sized(fontSize - Self.fontSizeStep) }
    func grow() { fontSize = Self.sized(fontSize + Self.fontSizeStep) }

    /// Rounded to the step, so repeated taps land on 1.0 again rather than on
    /// 0.9999999, and kept in range.
    private static func sized(_ value: Double) -> Double {
        let range = ReaderPreferences.fontSizeRange
        return min(max((value * 10).rounded() / 10, range.lowerBound), range.upperBound)
    }

    /// Everything the passage text view needs to set type, as a value it can
    /// compare against what it last drew.
    var typography: ReaderTypography {
        ReaderTypography(font: font, scale: fontSize, lineSpacing: lineSpacing, justified: justified)
    }

    /// The reading column's side padding.
    var horizontalMargin: CGFloat {
        switch margins {
        case .narrow: 12
        case .standard: 24
        case .wide: 48
        }
    }
}

extension ReaderStyle {
    /// The process's style, the one `CouncilApp` makes, so the app's font
    /// tokens (`Font.councilScale`) can follow its size. Nil in previews and
    /// tests, where the tokens keep the platform's own sizes.
    static var app: ReaderStyle?
}

extension View {
    /// Sets the whole window's text at the size chosen in Settings ▸ Font
    /// Size, as the Flutter app's `textScaler` does, not only the reader's.
    ///
    /// On iOS and iPadOS the size moves Dynamic Type from the system's
    /// setting, one step for each tenth (`DynamicTypeSize.scaled`), so every
    /// text style and layout that follows Dynamic Type follows it. The reader
    /// sizes its text itself from the system's own step
    /// (`councilSystemDynamicTypeSize`) times the multiplier, so it isn't
    /// scaled twice. On the Mac, which has no Dynamic Type, the font tokens
    /// multiply their sizes (`Font.councilScale`) and text with no font of
    /// its own gets a body face at the new size.
    ///
    /// Applied at each window's root and again inside each sheet, popover
    /// and cover: on iOS a presentation takes Dynamic Type from the system
    /// again rather than from the view it was presented from. Applied twice
    /// in one hierarchy it is harmless, as it always starts from the
    /// system's step.
    func councilTextScale() -> some View {
        modifier(CouncilTextScaleModifier())
    }
}

private struct CouncilTextScaleModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var currentSize
    /// Set by a `councilTextScale` further up, inherited into presentations.
    @Environment(\.councilSystemDynamicTypeSize) private var inheritedSystemSize

    private var fontSize: Double {
        ReaderStyle.app?.fontSize ?? ReaderPreferences.defaultFontSize
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        let systemSize = inheritedSystemSize ?? currentSize
        content
            .environment(\.councilSystemDynamicTypeSize, systemSize)
            .dynamicTypeSize(systemSize.scaled(by: fontSize))
        #else
        // Nil at the normal size, so nothing changes from the system's own.
        content
            .font(fontSize == ReaderPreferences.defaultFontSize ? nil : Font.councilStyle(.body))
        #endif
    }
}

extension EnvironmentValues {
    /// The Dynamic Type size the system set, before `councilTextScale`
    /// moved it: what the reader sizes its text from. Nil outside any
    /// `councilTextScale` (previews).
    @Entry var councilSystemDynamicTypeSize: DynamicTypeSize? = nil
}

extension DynamicTypeSize {
    /// One Dynamic Type step for each tenth of `factor` away from 1, up or
    /// down from this step, kept inside the steps there are: 1.2 is two steps
    /// larger. By steps rather than by nearest size, so every stop on the
    /// slider looks different: the steps above xxxLarge are far apart (23 to
    /// 28 points for body), and rounding to the nearest left 1.3, 1.4 and 1.5
    /// all at xxxLarge.
    func scaled(by factor: Double) -> DynamicTypeSize {
        let steps = Int(((factor - 1) * 10).rounded())
        let all = Array(Self.allCases)
        guard steps != 0, let index = all.firstIndex(of: self) else { return self }
        return all[min(max(index + steps, 0), all.count - 1)]
    }
}

extension ReaderStyle {
    /// A style over throwaway defaults, for previews.
    static func preview() -> ReaderStyle {
        let suite = "council.preview.reader"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return ReaderStyle(defaults: defaults)
    }
}

/// The reading typography as a plain value: the face, the size multiplier, the
/// line spacing and the alignment.
struct ReaderTypography: Equatable {
    var font: ReaderFont = ReaderPreferences.defaultFont
    var scale: Double = ReaderPreferences.defaultFontSize
    var lineSpacing: Double = ReaderPreferences.defaultLineSpacing
    var justified: Bool = ReaderPreferences.defaultJustified

    #if os(iOS)
    typealias PlatformFont = UIFont
    #else
    typealias PlatformFont = NSFont
    #endif

    /// The body size before the reader's multiplier.
    ///
    /// On iOS and iPadOS that is the Dynamic Type body size for `sizeCategory`,
    /// so the reader follows the system setting. The Mac has no Dynamic Type
    /// and its 13-point body is UI text, too small to read a chapter in; 16
    /// points is the reading size the Flutter app set there (Material's
    /// `bodyLarge`) and close to Books' default.
    static func baseSize(_ dynamicType: DynamicTypeSize) -> CGFloat {
        #if os(iOS)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicType))
        return UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        #else
        return 16
        #endif
    }

    /// The face at `size`, in `weight`. Named faces that fail to load (none
    /// should: each ships with iOS and macOS 26 or in the app) fall back to
    /// the system face rather than to nothing.
    static func platformFont(_ font: ReaderFont, size: CGFloat, bold: Bool = false) -> PlatformFont {
        let weight: PlatformFont.Weight = bold ? .bold : .regular
        let system = PlatformFont.systemFont(ofSize: size, weight: weight)
        switch font {
        case .system:
            return system
        case .newYork:
            // New York is the system's serif design, not a font with a name an
            // app can ask for.
            #if os(iOS)
            guard let descriptor = system.fontDescriptor.withDesign(.serif) else { return system }
            return UIFont(descriptor: descriptor, size: size)
            #else
            guard let descriptor = system.fontDescriptor.withDesign(.serif) else { return system }
            return NSFont(descriptor: descriptor, size: size) ?? system
            #endif
        default:
            let name = bold ? font.boldPostScriptName : font.postScriptName
            return PlatformFont(name: name, size: size) ?? system
        }
    }

    /// The body face at the reader's size for `dynamicType`.
    func bodyFont(_ dynamicType: DynamicTypeSize) -> PlatformFont {
        Self.platformFont(font, size: Self.baseSize(dynamicType) * scale)
    }

    /// The body face's average character width in English prose, spaces
    /// included, for judging how tall text will be before it's here.
    func averageAdvance(_ dynamicType: DynamicTypeSize) -> CGFloat {
        let sample = "And God said, Let there be light: and there was light. And God saw the light, that it was good"
        let width = (sample as NSString).size(withAttributes: [.font: bodyFont(dynamicType)]).width
        return width / CGFloat(sample.utf16.count)
    }

    /// A line of the body face at the reader's line spacing.
    func lineHeight(_ dynamicType: DynamicTypeSize) -> CGFloat {
        let font = bodyFont(dynamicType)
        return (font.ascender + abs(font.descender) + font.leading) * lineSpacing
    }

    /// The face for a section title: the Quiet design's display serif,
    /// Instrument Serif, set large, as a chapter opens in a printed book and
    /// as Flutter's reader sets it (`headlineLarge`). The same whatever the
    /// reading face, so the page keeps one voice for its headings; it still
    /// follows the reader's size, so it stays in proportion to the text.
    func titleFont(_ dynamicType: DynamicTypeSize) -> Font {
        .custom("InstrumentSerif-Regular", fixedSize: Self.baseSize(dynamicType) * scale * 2.2)
    }

    /// The type a chapter of the Bible is set in (`ChapterPage`).
    func chapterType(_ dynamicType: DynamicTypeSize, text: PlatformColor, accent: PlatformColor) -> ChapterType {
        let body = bodyFont(dynamicType)
        return ChapterType(body: body,
                           number: Self.platformFont(font, size: body.pointSize * ChapterType.numberScale, bold: true),
                           text: text, accent: accent, lineSpacing: lineSpacing, justified: justified)
    }

    /// The display serif as a platform font, to measure a numeral with.
    static func displayFont(_ size: CGFloat) -> PlatformFont {
        PlatformFont(name: "InstrumentSerif-Regular", size: size) ?? .systemFont(ofSize: size)
    }
}

extension ReaderFont {
    /// Shown in the reading controls, each name set in its own face.
    var label: String {
        switch self {
        case .literata: "Literata"
        case .system: "System"
        case .newYork: "New York"
        case .iowanOldStyle: "Iowan Old Style"
        case .palatino: "Palatino"
        case .georgia: "Georgia"
        case .charter: "Charter"
        }
    }

    /// The regular face's PostScript name, the same on iOS and macOS. Unused
    /// for System and New York, which are system designs. Literata is bundled
    /// (assets/fonts, registered by Info.plist).
    var postScriptName: String {
        switch self {
        case .literata: "Literata-Regular"
        case .system, .newYork: ""
        case .iowanOldStyle: "IowanOldStyle-Roman"
        case .palatino: "Palatino-Roman"
        case .georgia: "Georgia"
        case .charter: "Charter-Roman"
        }
    }

    /// Literata ships no bold: its semibold is the heaviest face bundled.
    var boldPostScriptName: String {
        switch self {
        case .literata: "Literata-SemiBold"
        case .system, .newYork: ""
        case .iowanOldStyle: "IowanOldStyle-Bold"
        case .palatino: "Palatino-Bold"
        case .georgia: "Georgia-Bold"
        case .charter: "Charter-Bold"
        }
    }

    /// The face as a SwiftUI font at the body size, for the picker's labels.
    var previewFont: Font {
        switch self {
        case .system: .body
        case .newYork: .system(.body, design: .serif)
        default: .custom(postScriptName, size: 17, relativeTo: .body)
        }
    }
}

extension ReaderMargins {
    var label: String {
        switch self {
        case .narrow: "Narrow"
        case .standard: "Standard"
        case .wide: "Wide"
        }
    }
}
