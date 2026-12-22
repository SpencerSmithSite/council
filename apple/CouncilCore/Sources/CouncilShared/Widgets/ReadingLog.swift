import Foundation

/// A calendar day, as a number: whole days from 1 January 2000, counted
/// between the day's year, month and day in the reader's calendar (the rule
/// `DailyCatechisms.dayNumber` uses), so a clock change or a flight across
/// time zones never moves a day that was already logged.
public enum CalendarDay {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static let epoch = utc.date(from: DateComponents(year: 2000, month: 1, day: 1))!

    /// The Gregorian calendar in `calendar`'s time zone. Days are always
    /// counted by the Gregorian date where the reader is, so a reader whose
    /// system calendar is, say, Buddhist or Japanese logs the same days.
    package static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.locale = calendar.locale
        gregorian.firstWeekday = calendar.firstWeekday
        return gregorian
    }

    /// The day `date` falls on where the reader is (`calendar`'s time zone).
    public static func number(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return number(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public static func number(year: Int, month: Int, day: Int) -> Int {
        let date = utc.date(from: DateComponents(year: year, month: month, day: day)) ?? epoch
        return utc.dateComponents([.day], from: epoch, to: date).day ?? 0
    }

    /// The year, month and day of day `number`.
    public static func components(of number: Int) -> (year: Int, month: Int, day: Int) {
        let date = utc.date(byAdding: .day, value: number, to: epoch) ?? epoch
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    /// The start of day `number` in `calendar`.
    public static func start(of number: Int, calendar: Calendar = .current) -> Date {
        let (year, month, day) = components(of: number)
        let calendar = gregorian(calendar)
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? epoch
        return calendar.startOfDay(for: date)
    }

    /// 0 for Sunday through 6 for Saturday: the day of the week of day
    /// `number`. 1 January 2000 was a Saturday.
    public static func weekday(of number: Int) -> Int {
        ((number + 6) % 7 + 7) % 7
    }

    /// "2026-12-21", how the log stores a day.
    public static func string(_ number: Int) -> String {
        let (year, month, day) = components(of: number)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func parse(_ text: String) -> Int? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let day = number(year: parts[0], month: parts[1], day: parts[2])
        // A day the month doesn't have (2026-02-29) would roll over into
        // the next month's and count a day that wasn't read.
        let back = components(of: day)
        guard back.year == parts[0], back.month == parts[1], back.day == parts[2] else { return nil }
        return day
    }
}

/// The days the reader read: one entry per calendar day, written when a
/// plan's day is marked read or a chapter is read to its end. What the
/// streak and the season grid are made of, since the plans themselves only
/// keep which of their days are read, not when.
///
/// Its own preference, apart from the plans, the notes and the highlights:
/// it names days, never passages, and nothing else reads it.
public struct ReadingLog: Sendable, Hashable {
    /// The days read, as `CalendarDay` numbers.
    public private(set) var days: Set<Int>

    public init(days: Set<Int> = []) {
        self.days = days
    }

    public func contains(_ day: Int) -> Bool { days.contains(day) }

    public mutating func insert(_ day: Int) { days.insert(day) }
}

/// The log, stored under `reading_log` in the shared preferences as a JSON
/// array of "yyyy-MM-dd" strings in a string, the shape the plans use, so
/// the Flutter apps can keep the same log when they gain widgets.
public struct ReadingLogStore: Sendable {
    public static let key = "reading_log"

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = AppGroup.defaults) {
        self.defaults = defaults
    }

    public func log() -> ReadingLog {
        Self.decode(defaults.string(forKey: Self.key))
    }

    /// Logs `date`'s day as read. Returns whether it was new.
    @discardableResult
    public func record(_ date: Date = .now, calendar: Calendar = .current) -> Bool {
        let day = CalendarDay.number(of: date, calendar: calendar)
        return AppGroup.withLock(defaults) {
            var log = log()
            guard !log.contains(day) else { return false }
            log.insert(day)
            save(log)
            return true
        }
    }

    func save(_ log: ReadingLog) {
        let strings = log.days.sorted().map(CalendarDay.string)
        guard let data = try? JSONSerialization.data(withJSONObject: strings),
              let text = String(data: data, encoding: .utf8)
        else { return }
        defaults.set(text, forKey: Self.key)
    }

    package static func decode(_ stored: String?) -> ReadingLog {
        guard let data = stored?.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return ReadingLog() }
        return ReadingLog(days: Set(raw.compactMap { ($0 as? String).flatMap(CalendarDay.parse) }))
    }
}
