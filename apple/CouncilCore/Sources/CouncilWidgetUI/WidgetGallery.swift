import CouncilShared
import SwiftUI

/// Every widget face on the design's sample day, at iPhone point sizes, in
/// a card that stands in for the system's: for previews and the snapshot
/// tests, which draw each in light and dark.
public enum WidgetGallery: String, CaseIterable, Sendable {
    case streak, plan, season
    case today, todayDone, todaySmall
    case morning, evening
    case continueReading, churchYear
    case catechismSmall, catechismSmallAnswered, catechismMedium, catechismMediumAnswered
    case verse, quote

    /// iPhone 17's widget sizes.
    public var size: CGSize {
        switch self {
        case .streak, .todaySmall, .continueReading, .churchYear, .catechismSmall, .catechismSmallAnswered, .verse:
            CGSize(width: 170, height: 170)
        case .season:
            CGSize(width: 364, height: 382)
        default:
            CGSize(width: 364, height: 170)
        }
    }

    /// The face itself, without the card.
    @ViewBuilder @MainActor
    public func content(_ palette: WidgetPalette) -> some View {
        switch self {
        case .streak:
            StreakView(stats: WidgetSamples.stats, palette: palette)
        case .plan:
            PlanTrackerView(plan: WidgetSamples.planDay(), stats: WidgetSamples.stats, palette: palette)
        case .season:
            SeasonView(stats: WidgetSamples.stats, plan: WidgetSamples.planDay(), palette: palette,
                       calendar: WidgetSamples.calendar)
        case .today:
            TodayReadingView(plan: WidgetSamples.planDay(), small: false, palette: palette) {
                MarkTodayLabel(palette: palette)
            }
        case .todayDone:
            TodayReadingView(plan: WidgetSamples.planDay(doneToday: true), small: false, palette: palette) {
                MarkTodayLabel(palette: palette)
            }
        case .todaySmall:
            TodayReadingView(plan: WidgetSamples.planDay(), small: true, palette: palette) { EmptyView() }
        case .morning:
            DevotionalView(reading: WidgetSamples.morningReading, palette: palette)
        case .evening:
            DevotionalView(reading: WidgetSamples.eveningReading, palette: palette)
        case .continueReading:
            ContinueReadingView(reading: WidgetSamples.continueReading, palette: palette)
        case .churchYear:
            ChurchYearView(day: WidgetSamples.churchDay, palette: palette)
        case .catechismSmall, .catechismSmallAnswered, .catechismMedium, .catechismMediumAnswered:
            let shown = self == .catechismSmallAnswered || self == .catechismMediumAnswered
            CatechismView(question: WidgetSamples.question, shown: shown,
                          small: self == .catechismSmall || self == .catechismSmallAnswered,
                          opens: true, palette: palette) {
                CatechismToggleLabel(shown: shown, palette: palette)
            }
        case .verse:
            VerseView(verse: WidgetSamples.verse, palette: palette)
        case .quote:
            QuoteView(quote: WidgetSamples.quote, palette: palette)
        }
    }

    /// The face on its page, padded and rounded as the system would.
    @MainActor
    public func card(dark: Bool, accent: WidgetAccent = .slate, drawsLinksPlain: Bool = false) -> some View {
        let palette = WidgetPalette.preview(accent, dark: dark)
        return content(palette)
            .padding(widgetPadding)
            .frame(width: size.width, height: size.height)
            .background(palette.page)
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.widgetLinksDrawPlain, drawsLinksPlain)
    }

    /// Every face, light above dark.
    @MainActor
    public static func sheet(accent: WidgetAccent = .slate, drawsLinksPlain: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach([false, true], id: \.self) { dark in
                FlowRows(items: Self.allCases) { item in
                    item.card(dark: dark, accent: accent, drawsLinksPlain: drawsLinksPlain)
                }
                .padding(24)
                .background(dark ? Color.black : Color(white: 0.85))
            }
        }
    }
}

/// Lays the cards out in rows of a fixed width.
private struct FlowRows<Content: View>: View {
    let items: [WidgetGallery]
    let content: (WidgetGallery) -> Content

    var body: some View {
        let rows = Self.rows(items, width: 1200)
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(row, id: \.self) { content($0) }
                }
            }
        }
    }

    static func rows(_ items: [WidgetGallery], width: CGFloat) -> [[WidgetGallery]] {
        var rows: [[WidgetGallery]] = [[]]
        var used: CGFloat = 0
        for item in items {
            if used + item.size.width > width, !(rows.last?.isEmpty ?? true) {
                rows.append([])
                used = 0
            }
            rows[rows.count - 1].append(item)
            used += item.size.width + 20
        }
        return rows
    }
}

#Preview("Widgets, light and dark") {
    ScrollView([.vertical, .horizontal]) {
        WidgetGallery.sheet()
    }
}

#Preview("Widgets in sage") {
    ScrollView([.vertical, .horizontal]) {
        WidgetGallery.sheet(accent: .sage)
    }
}
