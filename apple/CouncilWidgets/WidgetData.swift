import CouncilShared
import CouncilWidgetUI
import Foundation
import WidgetKit

/// Everything the widgets show at one moment, worked out for that moment:
/// the next midnight's entry already has tomorrow's verse, question and
/// plan day, and the catechism's answer hidden again.
struct CouncilEntry: TimelineEntry {
    let date: Date
    let accent: WidgetAccent
    let stats: ReadingStats
    /// The plan the widget follows, on this day.
    let plan: PlanDay?
    let mirror: WidgetMirror
    let verse: DailyVerse?
    let question: CatechismQuestion?
    let answerShown: Bool
    let devotional: DevotionalReading?
    let quote: DailyQuote?
    let churchDay: LiturgicalCalendar.Day

    /// The design's Thursday, for the gallery and previews.
    static func sample(evening: Bool = false, answered: Bool = false, accent: WidgetAccent = .slate) -> CouncilEntry {
        CouncilEntry(date: evening ? WidgetSamples.evening : WidgetSamples.morning, accent: accent,
                     stats: WidgetSamples.stats, plan: WidgetSamples.planDay(doneToday: evening),
                     mirror: WidgetMirror(continueReading: WidgetSamples.continueReading,
                                          installedSources: [WidgetSamples.question.sourceID]),
                     verse: WidgetSamples.verse, question: WidgetSamples.question, answerShown: answered,
                     devotional: evening ? WidgetSamples.eveningReading : WidgetSamples.morningReading,
                     quote: WidgetSamples.quote, churchDay: WidgetSamples.churchDay)
    }
}

/// Reads what the widgets need: the plans and the log from the shared
/// preferences, the app's mirror, and the daily lists bundled with the
/// extension (the very files the app reads), so the verse, the question
/// and Spurgeon move on each day whether or not the app has been opened.
enum WidgetData {
    private static func bundled(_ name: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    static let verses: DailyVerses? = bundled("daily_verses").flatMap { try? DailyVerses(data: $0) }
    static let catechisms: DailyCatechisms? = bundled("daily_catechism").flatMap { try? DailyCatechisms(data: $0) }
    static let devotionals: DailyDevotionals? = bundled("daily_devotional").flatMap { try? DailyDevotionals(data: $0) }
    static let quotes: DailyQuotes? = DailyQuotes.bundled()

    static func plans() -> [ReadingPlan] {
        ReadingPlanStore(defaults: AppGroup.defaults).plans()
    }

    /// The plan a widget follows: the one chosen when editing it, else the
    /// first not yet finished, else the first.
    static func plan(id: String?, in plans: [ReadingPlan]) -> ReadingPlan? {
        if let id, let chosen = plans.first(where: { $0.id == id }) { return chosen }
        return plans.first { !$0.isFinished } ?? plans.first
    }

    /// The entry for `date`, following plan `planID`.
    static func entry(at date: Date, planID: String?, calendar: Calendar = .current) -> CouncilEntry {
        let mirror = WidgetMirror.load()
        let log = ReadingLogStore().log()
        let planDay = plan(id: planID, in: plans()).map { plan in
            PlanDay(plan: plan, titles: mirror.titles(of: plan.sourceID), unitIDs: mirror.sectionIDs[plan.sourceID],
                    schedule: plan.schedule.flatMap { ReadingSchedule.bundled($0) }, on: date, calendar: calendar)
        }
        // A widget the reader put up shows Spurgeon even with Home's
        // devotional turned off.
        let devotionalChoice = mirror.devotionalChoice == DailyDevotionals.off ? nil : mirror.devotionalChoice
        return CouncilEntry(
            date: date, accent: WidgetAccent(stored: mirror.accent),
            stats: ReadingStats(log: log, on: date, calendar: calendar), plan: planDay, mirror: mirror,
            verse: verses?.verse(for: date, calendar: calendar),
            question: catechisms?.question(for: date, choice: mirror.catechismChoice, calendar: calendar),
            answerShown: WidgetFlags.catechismAnswerShown(on: date, calendar: calendar),
            devotional: devotionals?.reading(for: date, choice: devotionalChoice, calendar: calendar),
            quote: quotes?.quote(for: date, calendar: calendar),
            churchDay: LiturgicalCalendar.day(for: date, calendar: calendar))
    }

    /// Entries from `now` through the next two days: one now, one at each
    /// midnight (the day's verse, question, plan day and church day, and the
    /// answer hidden again) and one at each of Spurgeon's turns between
    /// morning and evening. Asked again after the last.
    static func timeline(from now: Date, planID: String?, calendar: Calendar = .current) -> Timeline<CouncilEntry> {
        let dates = WidgetTimes.changes(after: now, through: 2, calendar: calendar)
        let entries = ([now] + dates).map { entry(at: $0, planID: planID, calendar: calendar) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    /// Whether there is anything of the reader's to show yet; the gallery
    /// shows the design's sample until there is.
    static var isEmpty: Bool {
        plans().isEmpty && ReadingLogStore().log().days.isEmpty && WidgetMirror.load().continueReading == nil
    }
}
