import Foundation

/// When what the widgets show changes by itself, with no app to tell them:
/// each midnight (the day's verse, catechism question and plan day, the
/// church year's count, and the catechism's answer hidden again) and each of
/// Spurgeon's turns from morning to evening and back
/// (`DailyDevotionals.morningHour` and `eveningHour`, Home's own rule).
public enum WidgetTimes {
    /// The moments after `now`, in order, up to the end of the `days`th
    /// midnight from now.
    public static func changes(after now: Date, through days: Int, calendar: Calendar = .current) -> [Date] {
        var midnights: [Date] = []
        var day = calendar.startOfDay(for: now)
        for _ in 0..<max(days, 1) {
            // Back to the day's start each time: where a midnight is skipped
            // by a clock change (Santiago, September) the day starts at 1 AM,
            // and the next must start at midnight again, not 1 AM.
            guard let added = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let next = calendar.startOfDay(for: added)
            midnights.append(next)
            day = next
        }
        guard let end = midnights.last else { return [] }
        var turns: [Date] = []
        var at = now
        while true {
            let next = DailyDevotionals.nextChange(after: at, calendar: calendar)
            guard next > at, next <= end else { break }
            turns.append(next)
            at = next
        }
        return Array(Set(midnights + turns)).filter { $0 > now }.sorted()
    }
}
