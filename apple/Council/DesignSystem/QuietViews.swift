import SwiftUI

// The few pieces the Quiet design's screens share, so Library, Ask, Notes and
// Search read as one book with Home. The native counterparts of
// lib/src/theme/quiet_widgets.dart. Lists and toolbars stay the system's
// (their Liquid Glass comes from it); these are only what sits on the page.

extension Font {
    /// A work's title in a row: Literata, a little above body size, so works
    /// read as books rather than settings.
    static var councilWorkTitle: Font {
        .custom("Literata-Medium", size: 17, relativeTo: .body)
    }

    /// Reading text outside the reader (an answer, a note, a highlight):
    /// Literata at `size`, scaling with Dynamic Type.
    static func councilReading(size: CGFloat = 17, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Literata-Regular", size: size, relativeTo: style)
    }

    /// Italic reading text, for a quotation.
    static func councilReadingItalic(size: CGFloat = 15, relativeTo style: Font.TextStyle = .subheadline) -> Font {
        .custom("Literata-Italic", size: size, relativeTo: style)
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
            .font(.caption.weight(.medium))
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
        VStack(spacing: 10) {
            title
                .font(.councilDisplay(size: 30, relativeTo: .title))
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
            if let message {
                message
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryLabel)
                    .lineSpacing(2)
            }
            actions
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(32)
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

private struct QuietMeasureMargins: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        let margin = max(0, ((width - quietMeasureWidth) / 2).rounded(.down))
        content
            // Safe-area padding, not contentMargins: a macOS List (an
            // NSTableView) ignores contentMargins, and on iOS a contentMargins
            // of zero replaces the list's own inset, so a narrow screen's rows
            // ran to its edges. Safe-area padding adds to the list's inset and
            // is nothing at all when the margin is zero (seen 2026-12-09).
            .safeAreaPadding(.horizontal, margin)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
