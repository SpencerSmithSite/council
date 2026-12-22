import CoreText
import CouncilShared
import SwiftUI
import WidgetKit

/// The Quiet theme's colours for the widgets, in light and dark, with the
/// accent the reader chose in Settings. The same values as the app's Quiet
/// theme (`QuietCatalogue.g.swift`; `WidgetAccentTests` holds them equal).
public enum WidgetAccent: String, CaseIterable, Sendable {
    case slate, sage, plum, teal, gold, graphite

    /// The accent named by the app's `quiet_accent`, slate when unknown.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .slate
    }

    /// Light and dark, as 0xRRGGBB.
    public var hex: (light: UInt32, dark: UInt32) {
        switch self {
        case .slate: (0x3D5A80, 0xA9C2E6)
        case .sage: (0x4C6B56, 0xA9C9B3)
        case .plum: (0x6A4C7B, 0xCDB6DB)
        case .teal: (0x2F6670, 0x9CCAD1)
        case .gold: (0x7E6420, 0xE0C47E)
        case .graphite: (0x3F444B, 0xCBD0D8)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// The colours one widget is drawn in: Quiet's page, ink and accent in full
/// colour, or the system's own shades where the system repaints the widget
/// (tinted and clear Home Screens, the Lock Screen, StandBy, the Mac's
/// desktop behind windows). There the page colour and the verse's glow drop
/// away, and the accent's parts take the tint through `widgetAccentable()`.
public struct WidgetPalette: Sendable {
    /// Quiet's own colours, on its own page.
    public let quiet: Bool
    public let page: Color
    public let text: Color
    public let secondary: Color
    public let separator: Color
    /// An empty progress bar, a square not read in the season grid.
    public let track: Color
    /// The ring of a day still to come.
    public let emptyDot: Color
    public let accent: Color
    /// The fill behind a small button ("Show answer").
    public let control: Color
    public let dark: Bool

    public init(accent: WidgetAccent, colorScheme: ColorScheme, renderingMode: WidgetRenderingMode = .fullColor,
                showsBackground: Bool = true) {
        dark = colorScheme == .dark
        quiet = renderingMode == .fullColor && showsBackground
        if quiet {
            page = Color(hex: dark ? 0x101419 : 0xF7F6F3)
            text = Color(hex: dark ? 0xE6EAF0 : 0x1A1D22)
            secondary = Color(hex: dark ? 0x97A1AE : 0x646A73)
            separator = Color(hex: dark ? 0x252B33 : 0xE1E3E6)
            track = Color(hex: dark ? 0x1F252D : 0xE7E6E1)
            emptyDot = Color(hex: dark ? 0x3A424C : 0xC9CDD2)
            self.accent = Color(hex: dark ? accent.hex.dark : accent.hex.light)
            control = Color(hex: dark ? 0x1F252D : 0xEFEEEA)
        } else {
            // The system's shades: full strength for what carries the
            // accent and for the text, a step back for the rest, so the
            // streak and the dots still stand out in one colour.
            page = .clear
            text = .primary
            secondary = .secondary
            separator = .primary.opacity(0.25)
            track = .primary.opacity(0.22)
            emptyDot = .primary.opacity(0.45)
            self.accent = renderingMode == .fullColor ? Color(hex: dark ? accent.hex.dark : accent.hex.light) : .primary
            control = .primary.opacity(0.18)
        }
    }

    /// For previews and the snapshot tests.
    public static func preview(_ accent: WidgetAccent = .slate, dark: Bool) -> WidgetPalette {
        WidgetPalette(accent: accent, colorScheme: dark ? .dark : .light)
    }
}

/// The palette for the view's own environment.
public struct WidgetPaletteReader<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    let accent: WidgetAccent
    let content: (WidgetPalette) -> Content

    public init(accent: WidgetAccent, @ViewBuilder content: @escaping (WidgetPalette) -> Content) {
        self.accent = accent
        self.content = content
    }

    public var body: some View {
        content(WidgetPalette(accent: accent, colorScheme: colorScheme, renderingMode: renderingMode,
                              showsBackground: showsBackground))
    }
}

// MARK: - Type

/// Quiet's faces, bundled with the extension: Instrument Serif for the
/// numbers and the verses, Literata for reading text, the system face for
/// labels.
public enum WidgetFonts {
    /// The faces' file names, in the bundle's resources.
    public static let files = [
        "InstrumentSerif-Regular", "InstrumentSerif-Italic", "Literata-Regular", "Literata-Italic",
        "Literata-Medium",
    ]

    /// Registers the faces with this process, once: Info.plist's UIAppFonts
    /// covers an iOS extension, but not every host of a Mac widget.
    public static func register(from bundle: Bundle = .main) {
        let urls = files.compactMap { bundle.url(forResource: $0, withExtension: "ttf") }
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    public static func display(_ size: CGFloat) -> Font { .custom("InstrumentSerif-Regular", fixedSize: size) }
    public static func displayItalic(_ size: CGFloat) -> Font { .custom("InstrumentSerif-Italic", fixedSize: size) }
    public static func reading(_ size: CGFloat) -> Font { .custom("Literata-Regular", fixedSize: size) }
    public static func readingMedium(_ size: CGFloat) -> Font { .custom("Literata-Medium", fixedSize: size) }
}

/// "STREAK": uppercase, 11pt, medium, 1.4 letter spacing, in the secondary
/// colour unless told otherwise.
public struct WidgetLabel: View {
    let text: String
    let colour: Color

    public init(_ text: String, colour: Color) {
        self.text = text
        self.colour = colour
    }

    public var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .medium))
            .tracking(1.4)
            .foregroundStyle(colour)
            .lineLimit(1)
    }
}

/// A link to a place in the app, in a widget's face. `ImageRenderer` can't
/// draw a `Link` (it paints a placeholder), so the snapshots draw its label
/// alone: see `widgetLinksDrawPlain`.
struct WidgetTap<Label: View>: View {
    @Environment(\.widgetLinksDrawPlain) private var plain
    let link: WidgetLink
    let label: Label

    init(_ link: WidgetLink, @ViewBuilder label: () -> Label) {
        self.link = link
        self.label = label()
    }

    var body: some View {
        if plain {
            label
        } else {
            Link(destination: link.url) { label }
        }
    }
}

extension EnvironmentValues {
    /// Draws links as their labels, for the snapshot tests' `ImageRenderer`.
    @Entry var widgetLinksDrawPlain = false
}

/// The widget's standard inset.
public let widgetPadding: CGFloat = 16

// MARK: - Pieces

/// A dot a day, Sunday first, with the day's initial above.
struct WeekDots: View {
    let dots: [ReadingStats.Dot]
    let palette: WidgetPalette
    var diameter: CGFloat = 12
    var spacing: CGFloat = 8
    var initials = true

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(dots.enumerated()), id: \.offset) { index, dot in
                VStack(spacing: 5) {
                    if initials {
                        Text(Self.initials[index])
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.secondary)
                    }
                    WeekDot(dot: dot, palette: palette, diameter: diameter)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.describe(dots))
    }

    static let initials = ["S", "M", "T", "W", "T", "F", "S"]

    static func describe(_ dots: [ReadingStats.Dot]) -> String {
        let read = dots.count(where: { $0 == .read })
        return read == 1 ? "Read on 1 day this week" : "Read on \(read) days this week"
    }
}

struct WeekDot: View {
    let dot: ReadingStats.Dot
    let palette: WidgetPalette
    let diameter: CGFloat

    var body: some View {
        switch dot {
        case .read:
            Circle().fill(palette.accent)
                .frame(width: diameter, height: diameter)
                .widgetAccentable()
        case .today:
            Circle().strokeBorder(palette.accent, lineWidth: 1.25)
                .frame(width: diameter, height: diameter)
                .widgetAccentable()
        case .missed, .future:
            Circle().strokeBorder(palette.emptyDot, lineWidth: 1)
                .frame(width: diameter, height: diameter)
        }
    }
}

/// A thin bar of progress on its track.
struct ProgressBar: View {
    let fraction: Double
    let palette: WidgetPalette
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.track)
                Capsule().fill(palette.accent)
                    // Nothing read shows an empty track, not a dot of progress.
                    .frame(width: fraction > 0 ? max(height, proxy.size.width * min(1, fraction)) : 0)
                    .widgetAccentable()
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The accent's short rule before a reference.
struct ReferenceRule: View {
    let palette: WidgetPalette

    var body: some View {
        Rectangle().fill(palette.accent)
            .frame(width: 18, height: 1)
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

/// A reference after its rule: "— Ecclesiastes 3:1".
struct Reference: View {
    let text: String
    let palette: WidgetPalette
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 8) {
            ReferenceRule(palette: palette)
            Text(text)
                .font(.system(size: size))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .widgetAccentable()
        }
    }
}

/// The accent's opening quotation mark, hung in the margin before a verse.
struct QuotationMark: View {
    let palette: WidgetPalette
    var size: CGFloat = 26

    var body: some View {
        Text("\u{201C}")
            .font(WidgetFonts.displayItalic(size))
            .foregroundStyle(palette.accent)
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

/// Home's faint glow of the accent behind the verse, in full colour only.
struct VerseGlow: View {
    let palette: WidgetPalette

    var body: some View {
        if palette.quiet {
            GeometryReader { proxy in
                let diameter = max(proxy.size.width, proxy.size.height) * 1.5
                RadialGradient(colors: [palette.accent.opacity(palette.dark ? 0.22 : 0.16),
                                        palette.accent.opacity(palette.dark ? 0.08 : 0.06),
                                        palette.accent.opacity(0)],
                               center: .center, startRadius: 0, endRadius: diameter / 2)
                    .frame(width: diameter, height: diameter)
                    .position(x: proxy.size.width * 0.15, y: proxy.size.height * 0.1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The page under every widget: Quiet's own colour, which the system
/// removes where it draws the widget itself.
public struct WidgetPage: View {
    let palette: WidgetPalette

    public init(palette: WidgetPalette) {
        self.palette = palette
    }

    public var body: some View {
        palette.page
    }
}
