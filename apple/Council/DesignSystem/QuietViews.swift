import SwiftUI
import CouncilCore

// The few pieces the Quiet design's screens share, so Library, Ask, Notes and
// Search read as one book with Home. The native counterparts of
// lib/src/theme/quiet_widgets.dart. Lists and toolbars stay the system's
// (their Liquid Glass comes from it); these are only what sits on the page.
//
// ## Tokens
//
// Every screen takes its type sizes, corner radii and spacing from here, so
// the app reads as one design rather than a set of screens each measured on
// its own (the Mac had six corner radii, three sizes of row title and rows
// drawn square, 2026-12-10).
//
// * Corners are continuous (the Mac's and iPhone's own squircle), in three
//   sizes that nest: `inner` for a highlight or chip inside something,
//   `card` for anything resting on the page (a row, a card, a question's
//   bubble, a notice), and `panel` for a floating glass field. A shape
//   inside another is inset by the difference, so the curves stay parallel.
//   Round things that are controls (a toolbar button, a chip) are capsules
//   or circles, as the system draws them.
// * Spacing is a 4pt grid (`QuietSpace`).
// * Type is a short scale: the display serif for a page's title and a
//   section's, Literata for a thing to be read (a work, a note, a
//   conversation), and the system face for everything that is interface.
//   The Mac's text styles run smaller than the iPhone's (its body is 13pt),
//   so the Mac steps are set to sit together the way the iPhone's do.

/// The spacing scale: a 4pt grid.
enum QuietSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    /// Between a page's sections, as on Home.
    static let section: CGFloat = 48
}

/// Corner radii, always drawn continuous. See "Tokens" above.
enum QuietRadius {
    /// Inside a card or a sidebar: a selection, a hover, a swatch, a code
    /// block. `card` less the 4pt it is inset by.
    static let inner: CGFloat = 8
    /// Anything resting on the page: a row, a card, a notice, a bubble. The
    /// same as the system's grouped form sections on macOS 26, so Settings
    /// and Collections agree with the rest.
    static let card: CGFloat = 12
    /// A floating glass field (Ask's composer): a capsule while it is one
    /// line tall, a rounded panel as it grows.
    static let panel: CGFloat = 22
}

extension Shape where Self == RoundedRectangle {
    /// `QuietRadius.card`, continuous.
    static var quietCard: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuietRadius.card, style: .continuous)
    }

    /// `QuietRadius.inner`, continuous.
    static var quietInner: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuietRadius.inner, style: .continuous)
    }

    /// `QuietRadius.panel`, continuous.
    static var quietPanel: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuietRadius.panel, style: .continuous)
    }
}

extension Font {
    /// How much bigger or smaller than the platform's own sizes the app's
    /// text is set: Settings ▸ Font Size (`ReaderStyle.fontSize`).
    ///
    /// On the Mac, which has no Dynamic Type, every font below multiplies by
    /// it; reading it inside a view's body (as `.font(.quietMeta)` does)
    /// makes that view redraw when the size changes. On iOS and iPadOS it is
    /// always 1: there the size moves Dynamic Type itself a few steps
    /// (`councilTextScale`), so text keeps following the system's setting.
    static var councilScale: CGFloat {
        #if os(macOS)
        CGFloat(ReaderStyle.app?.fontSize ?? ReaderPreferences.defaultFontSize)
        #else
        1
        #endif
    }

    /// The system face in a text style, at the app's text size. Use it in
    /// place of `.body`, `.caption` and the rest, which on the Mac never
    /// change size.
    static func councilStyle(_ style: Font.TextStyle, design: Font.Design? = nil) -> Font {
        #if os(macOS)
        let scale = councilScale
        if scale != 1 {
            return .system(size: macPointSize(style) * scale,
                           weight: style == .headline ? .bold : nil,
                           design: design)
        }
        #endif
        return .system(style, design: design)
    }

    #if os(macOS)
    /// The Mac's own size for each text style (the Human Interface
    /// Guidelines' macOS type table), the base `councilStyle` scales.
    private static func macPointSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 26
        case .title: 22
        case .title2: 17
        case .title3: 15
        case .headline, .body: 13
        case .callout: 12
        case .subheadline: 11
        case .footnote, .caption, .caption2: 10
        default: 13
        }
    }
    #endif

    /// A screen's own title at the top of its page, in the display serif,
    /// as Home's greeting is (a little smaller, being a name not a greeting).
    static var quietPageTitle: Font {
        .councilDisplay(size: 40, relativeTo: .largeTitle)
    }

    /// A section of a page that is a thing in itself (a tradition on the
    /// shelf, a work in Search's results), in the display serif.
    static var quietSectionTitle: Font {
        .councilDisplay(size: 24, relativeTo: .title3)
    }

    /// The name of a thing in a row: a work, a conversation, a collection,
    /// a search result. Literata, so they read as books rather than settings.
    static var quietRowTitle: Font {
        #if os(macOS)
        .custom("Literata-Medium", size: 16 * councilScale, relativeTo: .body)
        #else
        .custom("Literata-Medium", size: 17, relativeTo: .body)
        #endif
    }

    /// The line under a row's title, a description, a page's subtitle.
    static var quietSecondary: Font {
        #if os(macOS)
        .councilStyle(.callout)
        #else
        .subheadline
        #endif
    }

    /// The smallest line: when, how many, where.
    static var quietMeta: Font {
        #if os(macOS)
        .councilStyle(.subheadline)
        #else
        .footnote
        #endif
    }

    /// Reading text outside the reader (an answer, a note, a highlight):
    /// Literata at `size`, scaling with Dynamic Type.
    static func councilReading(size: CGFloat = 17, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Literata-Regular", size: size * councilScale, relativeTo: style)
    }

    /// Italic reading text, for a quotation.
    static func councilReadingItalic(size: CGFloat = 15, relativeTo style: Font.TextStyle = .subheadline) -> Font {
        .custom("Literata-Italic", size: size * councilScale, relativeTo: style)
    }
}

extension View {
    /// A `Link` drawn in Council's accent, icon and words alike. On the Mac a
    /// link otherwise takes the system's link blue for its words and the
    /// accent colour from System Settings for its icon, whatever the theme's
    /// tint, so it is the one thing on the page in someone else's colour.
    func councilLink() -> some View {
        modifier(CouncilLinkModifier())
    }
}

private struct CouncilLinkModifier: ViewModifier {
    @Environment(\.councilPalette) private var palette

    func body(content: Content) -> some View {
        content
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)
            #if os(macOS)
            .pointerStyle(.link)
            #endif
    }
}

/// A section's name: small, grey, spaced capitals, as on Home.
struct QuietLabel: View {
    @Environment(\.councilPalette) private var palette
    let title: Text

    init(_ title: LocalizedStringKey) {
        self.title = Text(title)
    }

    init(verbatim title: String) {
        self.title = Text(verbatim: title)
    }

    var body: some View {
        title
            .textCase(.uppercase)
            .font(.councilStyle(.caption).weight(.medium))
            .tracking(1.6)
            .foregroundStyle(palette.secondaryLabel)
            .accessibilityAddTraits(.isHeader)
    }
}

/// What a screen says when it has nothing to show: a line in the display
/// serif, a sentence beneath, and at most one way forward. In place of
/// `ContentUnavailableView` for the ordinary empty states (not errors), whose
/// large symbol and bold title are louder than anything else in Quiet.
struct QuietEmptyState<Actions: View>: View {
    @Environment(\.councilPalette) private var palette
    let title: Text
    let message: Text?
    let actions: Actions

    init(_ title: LocalizedStringKey, message: Text? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = Text(title)
        self.message = message
        self.actions = actions()
    }

    init(verbatim title: String, message: Text? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = Text(verbatim: title)
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: QuietSpace.s) {
            title
                .font(.councilDisplay(size: 30, relativeTo: .title))
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
            if let message {
                message
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
                    .lineSpacing(2)
            }
            actions
                .padding(.top, QuietSpace.s)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(QuietSpace.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension QuietEmptyState where Actions == EmptyView {
    init(_ title: LocalizedStringKey, message: Text? = nil) {
        self.init(title, message: message) { EmptyView() }
    }
}

/// The widest the content of a screen runs, as in Flutter's `kQuietMeasure`:
/// past it a list grows margins, so rows and quotations stay a readable
/// length and a count stays near the name it counts.
let quietMeasureWidth: CGFloat = 760

extension View {
    /// Holds the scrolling content inside this view (a `List` or
    /// `ScrollView`) to `quietMeasureWidth` in a wide window, by giving it side
    /// margins. The scroll view itself still fills the window, so it scrolls
    /// from anywhere and its scroller stays at the edge.
    func quietMeasure() -> some View {
        modifier(QuietMeasureMargins())
    }
}

extension EnvironmentValues {
    /// On the Mac, the side margin `quietMeasure()` wants inside a list:
    /// each row, header and card insets itself by it (`quietListRow()`,
    /// `quietListHeader()`, `QuietPageHeader.listRow()`). Zero elsewhere.
    @Entry var quietMeasureMargin: CGFloat = 0
    /// On the Mac, how much of the list's width its own scroller takes at
    /// the trailing edge: a legacy scroller ("Show scroll bars: Always", or
    /// a mouse) narrows the rows when the list scrolls, and the cards give
    /// that back from their trailing margin, so a long list's cards end
    /// where a short one's do. Zero for overlay scrollers.
    @Entry var quietScrollerInset: CGFloat = 0
}

private struct QuietMeasureMargins: ViewModifier {
    @State private var width: CGFloat = 0
    #if os(macOS)
    /// Whether the list is long enough to scroll, and so has a scroller.
    @State private var scrolls = false

    /// The width a scroller takes from the rows: none for the overlay
    /// scrollers a trackpad gets.
    private static var legacyScrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
    }
    #endif

    func body(content: Content) -> some View {
        let margin = max(0, ((width - quietMeasureWidth) / 2).rounded(.down))
        #if os(macOS)
        // Handed to the rows rather than set as safe-area padding: a Mac
        // list's scroller sits at the edge of its safe area, so with the
        // margin there it stood inside the column, beside the cards, rather
        // than at the window's edge (2026-12-10). The list stays the full
        // width and its rows, headers and cards inset themselves.
        content
            .environment(\.quietMeasureMargin, margin)
            .environment(\.quietScrollerInset, scrolls ? Self.legacyScrollerWidth : 0)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height + 0.5
            } action: { _, overflows in
                scrolls = overflows
            }
        #else
        content
            // Safe-area padding, not contentMargins: on iOS a contentMargins
            // of zero replaces the list's own inset, so a narrow screen's rows
            // ran to its edges. Safe-area padding adds to the list's inset and
            // is nothing at all when the margin is zero (seen 2026-12-09).
            .safeAreaPadding(.horizontal, margin)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #endif
    }
}

// MARK: - Page header

/// A screen's title at the top of its page, in the display serif, with a
/// line beneath and room at the trailing edge for the page's own control
/// (Notes' Notes/Highlights switch). The Mac only: there the window's
/// toolbar keeps its glass controls and gives up the title
/// (`quietNavigationTitle`), so every section opens as Home does, with its
/// name set on the page rather than in system type in the bar. On iPhone and
/// iPad the system's large title already does this, so the header is
/// nothing there.
struct QuietPageHeader<Accessory: View>: View {
    @Environment(\.councilPalette) private var palette
    let title: Text
    let subtitle: Text?
    let accessory: Accessory

    init(_ title: LocalizedStringKey, subtitle: Text? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = Text(title)
        self.subtitle = subtitle
        self.accessory = accessory()
    }

    var body: some View {
        #if os(macOS)
        HStack(alignment: .lastTextBaseline, spacing: QuietSpace.l) {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                title
                    .font(.quietPageTitle)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    subtitle
                        .font(.quietSecondary)
                        .foregroundStyle(palette.secondaryLabel)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.top, QuietSpace.s)
        .padding(.bottom, QuietSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        EmptyView()
        #endif
    }
}

extension QuietPageHeader where Accessory == EmptyView {
    init(_ title: LocalizedStringKey, subtitle: Text? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

extension QuietPageHeader {
    /// The header as the first row of a `List`, scrolling with it: no
    /// background, no separator, and its edges on the cards' edges.
    @ViewBuilder
    func listRow() -> some View {
        #if os(macOS)
        QuietHeaderRow(header: self)
        #else
        EmptyView()
        #endif
    }
}

#if os(macOS)
private struct QuietHeaderRow<Accessory: View>: View {
    let header: QuietPageHeader<Accessory>
    @Environment(\.quietMeasureMargin) private var margin
    @Environment(\.quietScrollerInset) private var scrollerInset

    var body: some View {
        header
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: margin, bottom: 0,
                                      trailing: max(0, margin - scrollerInset)))
    }
}
#endif

extension View {
    /// The screen's title: the navigation title everywhere (the window's
    /// name, the iPhone's large title), and on the Mac taken out of the
    /// toolbar, because the page sets it in its own header
    /// (`QuietPageHeader`). Only on a section's own screen: a pushed screen
    /// (a work, a passage) keeps its title in the bar beside Back.
    ///
    /// With the title gone a Mac toolbar put a page's search field at its
    /// leading edge (Notes, Search, Collections) unless something else held
    /// the trailing end (Library's star), so a flexible space goes first and
    /// the field stays at the trailing edge on every page.
    ///
    /// A page with its own buttons to keep beside that field passes
    /// `trailingSpace: false` and puts the flexible space first in its own
    /// toolbar, ahead of the buttons: items from separate `.toolbar`
    /// modifiers aren't laid out in a dependable order, and Library's landed
    /// ahead of this space, at the leading edge (2026-12-12).
    func quietNavigationTitle(_ title: LocalizedStringKey, trailingSpace: Bool = true) -> some View {
        #if os(macOS)
        navigationTitle(title)
            .toolbar(removing: .title)
            .toolbar {
                if trailingSpace {
                    ToolbarSpacer(.flexible, placement: .automatic)
                }
            }
        #else
        navigationTitle(title)
        #endif
    }

    /// On the Mac, `header` over this view: for a state with nothing to
    /// scroll (an empty list, a load in progress), so the page keeps its
    /// title while its list isn't there to carry it. Nothing elsewhere.
    func quietPageHeader<Accessory: View>(_ header: QuietPageHeader<Accessory>) -> some View {
        #if os(macOS)
        QuietHeaderStack(header: header) { self }
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct QuietHeaderStack<Accessory: View, Content: View>: View {
    let header: QuietPageHeader<Accessory>
    @ViewBuilder let content: Content
    @Environment(\.quietMeasureMargin) private var margin

    var body: some View {
        VStack(spacing: 0) {
            header
                // Where a Mac list puts its first row, so the title doesn't
                // move when a list empties to this (measured, 2026-12-10).
                .padding(.horizontal, QuietSpace.l + margin)
                .padding(.top, 10)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
#endif

// MARK: - Rows and cards

extension View {
    /// A row of a `List` of things (works, notes, conversations, results):
    /// on the Mac a card of its own, rounded with `QuietRadius.card`, a
    /// little apart from the next and lit a shade on hover, in place of the
    /// square full-width fill a Mac list otherwise draws behind a row. On
    /// iPhone and iPad the inset-grouped list already rounds its sections,
    /// so this is `councilListRow()` there.
    ///
    /// Not for a `Form`: a grouped form draws its sections as cards already.
    func quietListRow() -> some View {
        #if os(macOS)
        modifier(QuietCardRow())
        #else
        councilListRow()
        #endif
    }

    /// A section header in a list of `quietListRow()` cards: on the Mac,
    /// held to the measure with the cards. Nothing elsewhere.
    func quietListHeader() -> some View {
        #if os(macOS)
        modifier(QuietListHeaderMargin())
        #else
        self
        #endif
    }

    /// Something resting on the page outside a list (a notice, a panel):
    /// padded, on the surface colour, with `QuietRadius.card` corners and a
    /// hairline edge.
    func quietCard(padding: CGFloat = QuietSpace.l) -> some View {
        modifier(QuietCardBackground(padding: padding))
    }
}

#if os(macOS)
/// A Mac list lays its section headers across the whole list, under the
/// scroller, but its rows only beside it. The cards make that up by giving
/// the scroller's width back from their trailing margin, which works until
/// the margin is narrower than the scroller: then the cards end at the
/// scroller and a header ran on past them (11pt in a narrow window,
/// measured 2026-12-10). So a header's trailing padding is never less than
/// the scroller's width, and it ends where the cards do at every width.
private struct QuietListHeaderMargin: ViewModifier {
    @Environment(\.quietMeasureMargin) private var margin
    @Environment(\.quietScrollerInset) private var scrollerInset

    func body(content: Content) -> some View {
        content
            .padding(.leading, margin)
            .padding(.trailing, max(margin, scrollerInset))
    }
}

/// The card is drawn in the row's own content, not its `listRowBackground`:
/// a Mac list sets a row's background and its content (and its section
/// headers) by different insets, which differ again between list styles, so
/// a card in the background never quite stood on the page title's edge
/// (8 to 17pt off, measured 2026-12-10). In the content, card and title are
/// placed by the same row insets, so they share both edges in every list.
private struct QuietCardRow: ViewModifier {
    @Environment(\.councilPalette) private var palette
    @Environment(\.quietMeasureMargin) private var margin
    @Environment(\.quietScrollerInset) private var scrollerInset
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, QuietSpace.l)
            .padding(.vertical, QuietSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle.quietCard
                    .fill(fill)
                    .overlay {
                        RoundedRectangle.quietCard
                            .fill(palette.text.opacity(hovering ? 0.045 : 0))
                    }
                    .animation(.easeOut(duration: 0.12), value: hovering)
            }
            .contentShape(.quietCard)
            .onHover { hovering = $0 }
            // Half the gap above, half below: cards 6pt apart.
            .listRowInsets(EdgeInsets(top: 3, leading: margin, bottom: 3,
                                      trailing: max(0, margin - scrollerInset)))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// The theme's surface; Default's is the system's own faint fill.
    private var fill: Color {
        palette.isSystem ? Color(nsColor: .quaternarySystemFill) : palette.surface
    }
}
#endif

#if os(macOS)
/// Right-clicking a row of a Mac `List` rings the whole table row in the
/// system accent colour while its menu is open. A `quietListRow()` card is
/// drawn inside the row, inset by the measure's margins, so the ring ran from
/// the sidebar to the window's edge around the card rather than round it, in
/// the system's colour rather than Council's (seen on Notes, 2026-12-10). The
/// card's hover shade already marks the row the menu belongs to, so the ring
/// is turned off for the app's tables.
///
/// AppKit offers no setting for it: `NSTableView` draws it in
/// `drawContextMenuHighlightForRow:`, which tables override to change it
/// (it has been the way to since Mac OS X 10.5). SwiftUI's lists are tables
/// of their own making, so the method is given an empty body on
/// `NSTableView` itself, once, at launch. If a future macOS drops the
/// method, nothing is changed and the ring simply comes back.
@MainActor
enum QuietListMenuHighlight {
    private static var installed = false

    static func suppress() {
        guard !installed else { return }
        installed = true
        let selector = NSSelectorFromString("drawContextMenuHighlightForRow:")
        guard let method = class_getInstanceMethod(NSTableView.self, selector) else { return }
        let nothing: @convention(block) (NSTableView, Int) -> Void = { _, _ in }
        method_setImplementation(method, imp_implementationWithBlock(nothing))
    }
}
#endif

private struct QuietCardBackground: ViewModifier {
    @Environment(\.councilPalette) private var palette
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(palette.surface, in: .quietCard)
            .overlay { RoundedRectangle.quietCard.strokeBorder(palette.separator, lineWidth: 0.5) }
    }
}

/// A suggestion to tap (Ask's opening questions, Search's starting words):
/// a capsule on the surface colour with a hairline edge.
struct QuietChipButtonStyle: ButtonStyle {
    @Environment(\.councilPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.quietSecondary)
            .foregroundStyle(palette.text)
            .padding(.horizontal, QuietSpace.l)
            .padding(.vertical, QuietSpace.s + QuietSpace.xxs)
            .background(palette.surface, in: .capsule)
            .overlay {
                Capsule().fill(palette.text.opacity(configuration.isPressed ? 0.08 : 0))
            }
            .overlay { Capsule().strokeBorder(palette.separator, lineWidth: 0.5) }
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.5)
    }
}

extension ButtonStyle where Self == QuietChipButtonStyle {
    static var quietChip: QuietChipButtonStyle { QuietChipButtonStyle() }
}

/// How large a quoted passage's opening mark is set: `card` for a passage
/// read in place (the top of a note), `banner` for one kept in view as a
/// reminder (the passage pinned above Ask).
enum QuietQuotationMarkSize {
    case card, banner
}

extension View {
    /// The touch of flair on a quoted passage: a large opening quotation
    /// mark in Instrument Serif, in the accent, set into the card's
    /// top-leading corner, with the passage stepped in beside it. Apply it to
    /// the card's content, inside the card's padding. It took the place of an
    /// accent rule down the leading edge (asked 2026-12-10, chosen
    /// 2026-12-11), as Flutter's `QuietQuoted` did.
    func quietQuotationMark(_ size: QuietQuotationMarkSize = .card) -> some View {
        modifier(QuietQuotationMark(size: size))
    }
}

private struct QuietQuotationMark: ViewModifier {
    let size: QuietQuotationMarkSize

    @Environment(\.councilPalette) private var palette
    /// Follows Dynamic Type on iOS and iPadOS, so the mark keeps its size
    /// against the passage beside it.
    @ScaledMetric(relativeTo: .body) private var dynamicScale: CGFloat = 1

    /// The mark's point size. Instrument Serif's “ is small for its em (its
    /// ink is 0.228 of the size tall, measured from the bundled font), so
    /// this is the size that makes the ink about one and a half lines of the
    /// passage beside it: the body size for a card, the secondary size for
    /// a banner, over 0.228.
    private var pointSize: CGFloat {
        #if os(macOS)
        let ink: CGFloat = size == .card ? 13 * 1.5 : 12 * 1.3
        #else
        let ink: CGFloat = size == .card ? 17 * 1.5 : 15 * 1.3
        #endif
        return ink / 0.228 * dynamicScale * Font.councilScale
    }

    func body(content: Content) -> some View {
        content
            // The mark's ink is 0.26 of its size wide; the rest is the
            // space between it and the passage.
            .padding(.leading, pointSize * 0.38)
            .overlay(alignment: .topLeading) {
                // After a space: the mark's ink starts a little before its
                // own origin, and Text cut that sliver off (a flat left edge,
                // 1.7pt on an iPhone). The space (0.17 of the size) puts the
                // ink inside the text's bounds; the offset takes it back.
                Text(verbatim: " \u{201C}")
                    .font(.custom("InstrumentSerif-Regular", fixedSize: pointSize))
                    .foregroundStyle(palette.accent)
                    // The ink starts 0.2 of the size below the line's top
                    // (ascent 0.99, top of the mark 0.79): lift it so its top
                    // meets the top of the passage's first line, which sits a
                    // little below the passage's own top (0.165, measured on
                    // an iPhone at two text sizes).
                    .offset(x: -pointSize * 0.15, y: -pointSize * 0.165)
                    .fixedSize()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
