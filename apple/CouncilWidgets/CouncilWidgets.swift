import AppIntents
import CouncilShared
import CouncilWidgetUI
import SwiftUI
import WidgetKit

@main
struct CouncilWidgetsBundle: WidgetBundle {
    init() {
        WidgetFonts.register()
    }

    var body: some Widget {
        TrackerWidget()
        TodayWidget()
        DevotionalWidget()
        ContinueReadingWidget()
        ChurchYearWidget()
        CatechismWidget()
        VerseWidget()
        QuoteWidget()
        #if os(iOS)
        ReadAloudControl()
        #endif
    }
}

// MARK: - Providers

/// For the widgets that follow a plan, chosen when editing the widget.
struct PlanProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CouncilEntry { .sample() }

    func snapshot(for configuration: SelectPlanIntent, in context: Context) async -> CouncilEntry {
        context.isPreview && WidgetData.isEmpty ? .sample() : WidgetData.entry(at: .now, planID: configuration.plan?.id)
    }

    func timeline(for configuration: SelectPlanIntent, in context: Context) async -> Timeline<CouncilEntry> {
        WidgetData.timeline(from: .now, planID: configuration.plan?.id)
    }
}

/// For the rest.
struct DailyProvider: TimelineProvider {
    func placeholder(in context: Context) -> CouncilEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (CouncilEntry) -> Void) {
        completion(context.isPreview && WidgetData.isEmpty ? .sample() : WidgetData.entry(at: .now, planID: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CouncilEntry>) -> Void) {
        completion(WidgetData.timeline(from: .now, planID: nil))
    }
}

// MARK: - Shared dressing

/// Draws `content` in the entry's palette on Quiet's page, which the system
/// takes away where it repaints the widget.
struct QuietWidget<Content: View>: View {
    let entry: CouncilEntry
    let content: (WidgetPalette) -> Content

    init(_ entry: CouncilEntry, @ViewBuilder content: @escaping (WidgetPalette) -> Content) {
        self.entry = entry
        self.content = content
    }

    var body: some View {
        WidgetPaletteReader(accent: entry.accent) { palette in
            content(palette)
                .containerBackground(for: .widget) { WidgetPage(palette: palette) }
        }
    }
}

/// A Lock Screen face: the system draws it, so no page of Council's own.
struct AccessoryWidget<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content.containerBackground(for: .widget) { Color.clear }
    }
}

extension WidgetConfiguration {
    /// `families` on iOS; on the Mac only the Home Screen ones, as the Mac
    /// has no Lock Screen.
    func families(_ families: [WidgetFamily]) -> some WidgetConfiguration {
        #if os(iOS)
        supportedFamilies(families)
        #else
        supportedFamilies(families.filter { [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge].contains($0) })
        #endif
    }
}

#if os(iOS)
private let lockScreenInline: [WidgetFamily] = [.accessoryInline]
private let lockScreenCircular: [WidgetFamily] = [.accessoryCircular]
private let lockScreenRectangular: [WidgetFamily] = [.accessoryRectangular]
#else
private let lockScreenInline: [WidgetFamily] = []
private let lockScreenCircular: [WidgetFamily] = []
private let lockScreenRectangular: [WidgetFamily] = []
#endif

// MARK: - Reading tracker

struct TrackerWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.tracker, intent: SelectPlanIntent.self,
                               provider: PlanProvider()) { entry in
            TrackerEntryView(entry: entry)
        }
        .configurationDisplayName("Reading Tracker")
        .description("Your run of days read, your plan, and the season at a glance.")
        .families([.systemSmall, .systemMedium, .systemLarge] + lockScreenCircular + lockScreenInline)
    }
}

struct TrackerEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            AccessoryWidget { StreakRingView(stats: entry.stats) }
                .widgetURL(WidgetLink.home.url)
        case .accessoryInline:
            StreakInlineView(stats: entry.stats)
                .widgetURL(WidgetLink.home.url)
        #endif
        case .systemMedium:
            QuietWidget(entry) { PlanTrackerView(plan: entry.plan, stats: entry.stats, palette: $0) }
                .widgetURL(entry.plan.map { WidgetLink.plan(id: $0.plan.id) }?.url ?? WidgetLink.home.url)
        case .systemLarge, .systemExtraLarge:
            QuietWidget(entry) { SeasonView(stats: entry.stats, plan: entry.plan, palette: $0) }
                .widgetURL(entry.plan.map { WidgetLink.planDays(id: $0.plan.id) }?.url ?? WidgetLink.home.url)
        default:
            QuietWidget(entry) { StreakView(stats: entry.stats, palette: $0) }
                .widgetURL(WidgetLink.home.url)
        }
    }
}

// MARK: - Today's reading

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.today, intent: SelectPlanIntent.self,
                               provider: PlanProvider()) { entry in
            TodayEntryView(entry: entry)
        }
        .configurationDisplayName("Today’s Reading")
        .description("The day’s portions from your plan, and marking them read.")
        .families([.systemSmall, .systemMedium] + lockScreenRectangular + lockScreenCircular)
    }
}

struct TodayEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular:
            AccessoryWidget { TodayRectangularView(plan: entry.plan) }
                .widgetURL(planURL)
        case .accessoryCircular:
            AccessoryWidget { PlanRingView(plan: entry.plan) }
                .widgetURL(planURL)
        #endif
        case .systemSmall:
            QuietWidget(entry) { palette in
                TodayReadingView(plan: entry.plan, small: true, palette: palette) { EmptyView() }
            }
            .widgetURL(firstReadingURL ?? planURL)
        default:
            QuietWidget(entry) { palette in
                TodayReadingView(plan: entry.plan, small: false, palette: palette) {
                    if let plan = entry.plan, let day = plan.dayToMark {
                        Button(intent: MarkTodayReadIntent(planID: plan.plan.id, day: day, revision: plan.plan.revision,
                                                           chosenPlanID: entry.chosenPlanID)) {
                            MarkTodayLabel(palette: palette)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .widgetURL(planURL)
        }
    }

    private var planURL: URL {
        entry.plan.map { WidgetLink.plan(id: $0.plan.id) }?.url ?? WidgetLink.home.url
    }

    private var firstReadingURL: URL? {
        guard let plan = entry.plan, let first = plan.readings.first else { return nil }
        return WidgetLink.reader(sourceID: plan.plan.sourceID, title: plan.plan.title, unitID: first.unitID).url
    }
}

// MARK: - Morning and Evening

struct DevotionalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.devotional, provider: DailyProvider()) { entry in
            DevotionalEntryView(entry: entry)
        }
        .configurationDisplayName("Morning and Evening")
        .description("Spurgeon’s text for the hour, turning to the evening’s at 5 PM.")
        .families([.systemMedium] + lockScreenRectangular)
    }
}

struct DevotionalEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular:
            AccessoryWidget { DevotionalRectangularView(reading: entry.devotional) }
                .widgetURL(WidgetLink.devotional.url)
        #endif
        default:
            QuietWidget(entry) { DevotionalView(reading: entry.devotional, palette: $0) }
                .widgetURL(WidgetLink.devotional.url)
        }
    }
}

// MARK: - Continue reading

struct ContinueReadingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.continueReading, provider: DailyProvider()) { entry in
            QuietWidget(entry) { ContinueReadingView(reading: entry.mirror.continueReading, palette: $0) }
                .widgetURL(entry.mirror.continueReading.map {
                    WidgetLink.reader(sourceID: $0.sourceID, title: $0.title, unitID: nil)
                }?.url ?? WidgetLink.home.url)
        }
        .configurationDisplayName("Continue Reading")
        .description("The work you last had open, at your place.")
        .families([.systemSmall])
    }
}

// MARK: - Church year

struct ChurchYearWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.churchYear, provider: DailyProvider()) { entry in
            ChurchYearEntryView(entry: entry)
        }
        .configurationDisplayName("Church Year")
        .description("The season, the days to its feast, and Advent’s candles.")
        .families([.systemSmall] + lockScreenInline)
    }
}

struct ChurchYearEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryInline:
            ChurchYearInlineView(day: entry.churchDay)
                .widgetURL(WidgetLink.home.url)
        #endif
        default:
            QuietWidget(entry) { ChurchYearView(day: entry.churchDay, palette: $0) }
                .widgetURL(WidgetLink.home.url)
        }
    }
}

// MARK: - Catechism

struct CatechismWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.catechism, provider: DailyProvider()) { entry in
            CatechismEntryView(entry: entry)
        }
        .configurationDisplayName("Catechism")
        .description("Today’s question from Home, its answer a tap away.")
        .families([.systemSmall, .systemMedium] + lockScreenRectangular)
    }
}

struct CatechismEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular:
            AccessoryWidget { CatechismRectangularView(question: entry.question) }
                .widgetURL(WidgetLink.catechismAnswer.url)
        #endif
        default:
            QuietWidget(entry) { palette in
                CatechismView(question: entry.question, shown: entry.answerShown, small: family == .systemSmall,
                              opens: entry.question.map { entry.mirror.installedSources.contains($0.sourceID) } ?? false,
                              palette: palette) {
                    Button(intent: ShowCatechismAnswerIntent(shown: !entry.answerShown)) {
                        CatechismToggleLabel(shown: entry.answerShown, palette: palette)
                    }
                    .buttonStyle(.plain)
                }
            }
            .widgetURL(entry.answerShown ? WidgetLink.catechismAnswer.url : WidgetLink.home.url)
        }
    }
}

// MARK: - Verse

struct VerseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.verse, provider: DailyProvider()) { entry in
            VerseEntryView(entry: entry)
        }
        .configurationDisplayName("Verse of the Day")
        .description("Home’s verse, over a faint glow of your accent.")
        .families([.systemSmall] + lockScreenRectangular)
    }
}

struct VerseEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CouncilEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular:
            AccessoryWidget { VerseRectangularView(verse: entry.verse) }
                .widgetURL(url)
        #endif
        default:
            QuietWidget(entry) { VerseView(verse: entry.verse, palette: $0) }
                .widgetURL(url)
        }
    }

    private var url: URL {
        entry.verse.map { WidgetLink.reader(sourceID: $0.sourceID, title: "The Holy Bible", unitID: $0.unitID) }?.url
            ?? WidgetLink.home.url
    }
}

// MARK: - Quote of the day

struct QuoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.quote, provider: DailyProvider()) { entry in
            QuietWidget(entry) { QuoteView(quote: entry.quote, palette: $0) }
                .widgetURL(entry.quote.flatMap { quote in
                    entry.mirror.installedSources.contains(quote.sourceID)
                        ? WidgetLink.reader(sourceID: quote.sourceID, title: quote.sourceTitle, unitID: quote.unitID)
                        : nil
                }?.url ?? WidgetLink.home.url)
        }
        .configurationDisplayName("From the Library")
        .description("A line from a work in the library, who wrote it, and their tradition.")
        .families([.systemMedium])
    }
}
