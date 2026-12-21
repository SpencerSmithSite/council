import CouncilShared
import Foundation

/// What the widgets show in the gallery and in previews before the app has
/// told them anything, and what the snapshot tests draw: Thursday 17
/// December 2026, a reader on day 351 of M'Cheyne with twelve days read in
/// a row, as in the design.
public enum WidgetSamples {
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()

    /// 9:41 in the morning, Thursday 17 December 2026.
    public static let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9, minute: 41))!
    /// The same day at 8 PM.
    public static let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 20))!

    public static var today: Int { CalendarDay.number(of: morning, calendar: calendar) }

    /// Twelve days read up to yesterday, 21 as the longest run, and most days
    /// of the four months before.
    public static let log: ReadingLog = {
        let today = CalendarDay.number(of: morning, calendar: calendar)
        var days = Set((today - 122)..<today)
        // Days missed: one ends the run before this one, and a scattering
        // across the season, leaving 99 of 123 read and none longer than 21.
        let missed = [13, 14, 19, 22, 23, 24, 26, 29, 33, 37, 38, 44, 46, 47, 48, 50, 53, 75, 79, 80, 84, 95, 101]
        for gap in missed { days.remove(today - gap) }
        return ReadingLog(days: days)
    }()

    public static var stats: ReadingStats { ReadingStats(log: log, today: today) }

    /// A calendar plan on day 351 of 365, as M'Cheyne's: four readings a day.
    public static let schedule = ReadingSchedule(
        id: "sample", name: "M\u{2019}Cheyne", detail: "",
        days: (0..<365).map { day in
            day < 351
                ? [ScheduledReading(book: "2 Chronicles", chapters: 19...20), ScheduledReading(book: "Revelation", chapters: 8...8),
                   ScheduledReading(book: "Zechariah", chapters: 4...4), ScheduledReading(book: "John", chapters: 7...7)]
                : [ScheduledReading(book: "2 Chronicles", chapters: 21...21), ScheduledReading(book: "Revelation", chapters: 9...9)]
        })

    public static let titles: [String?] = ["2 Chronicles 19", "2 Chronicles 20", "2 Chronicles 21", "Zechariah 4",
                                           "John 7", "Revelation 8", "Revelation 9"]

    public static func plan(doneToday: Bool = false) -> ReadingPlan {
        ReadingPlan(id: "sample", name: "M\u{2019}Cheyne", sourceID: 1, title: "The Holy Bible", first: 0, count: 0,
                    days: 365, readDays: Set(0..<(doneToday ? 351 : 350)), started: morning,
                    lastDone: doneToday ? morning : nil, lastDay: doneToday ? 350 : nil, schedule: "sample")
    }

    public static func planDay(doneToday: Bool = false) -> PlanDay {
        PlanDay(plan: plan(doneToday: doneToday), titles: titles, unitIDs: Array(100..<107), schedule: schedule,
                on: doneToday ? evening : morning, calendar: calendar)
    }

    public static let question = CatechismQuestion(
        label: "Q. 4", question: "What is God?",
        answer: "God is a Spirit, infinite, eternal, and unchangeable, in his being, wisdom, power, holiness, justice, goodness, and truth.",
        sourceID: 2, unitID: 200, catechismTitle: "Westminster Shorter Catechism")

    public static let verse = DailyVerse(
        reference: "Ecclesiastes 3:1",
        text: "To every thing there is a season, and a time to every purpose under the heaven:",
        sourceID: 1, unitID: 300)

    public static let morningReading = DevotionalReading(
        book: .morningEvening, evening: false, title: nil, text: "I remember thee.", reference: "Jeremiah 2:2",
        excerpt: "Let us note that Christ delights to think upon his Church, and to look upon her beauty.",
        sourceID: 3, unitID: 400, sourceTitle: "Morning and Evening", find: nil)

    public static let eveningReading = DevotionalReading(
        book: .morningEvening, evening: true, title: nil,
        text: "I am the door: by me if any man enter in, he shall be saved, and shall go in and out, and find pasture.",
        reference: "John 10:9", excerpt: "Jesus has declared himself to be the door.",
        sourceID: 3, unitID: 401, sourceTitle: "Morning and Evening", find: nil)

    public static let continueReading = WidgetMirror.ContinueReading(
        sourceID: 4, title: "The Pilgrim\u{2019}s Progress", author: "John Bunyan", section: "First part",
        index: 19, count: 50)

    public static let quote = DailyQuote(
        text: "Thou madest us for Thyself, and our heart is restless, until it repose in Thee.",
        author: "Augustine", citation: "Confessions I.1", tradition: "Early Church",
        sourceID: 5, unitID: 500, sourceTitle: "The Confessions")

    public static var churchDay: LiturgicalCalendar.Day { LiturgicalCalendar.day(today) }
}
