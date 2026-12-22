import Foundation
import Testing
@testable import CouncilShared

/// The streak and the season: what the reading tracker says about the log.
@Suite struct ReadingStatsTests {
    /// Thursday 17 December 2026.
    let today = day(2026, 12, 17)

    private func stats(_ offsets: [Int], today: Int? = nil) -> ReadingStats {
        let today = today ?? self.today
        return ReadingStats(log: ReadingLog(days: Set(offsets.map { today - $0 })), today: today)
    }

    @Test func calendarDaysKnowTheirWeekdays() {
        #expect(CalendarDay.weekday(of: day(2000, 1, 1)) == 6)  // Saturday
        #expect(CalendarDay.weekday(of: today) == 4)  // Thursday
        #expect(CalendarDay.weekday(of: day(2026, 12, 13)) == 0)  // Sunday
        #expect(CalendarDay.string(today) == "2026-12-17")
        #expect(CalendarDay.parse("2026-12-17") == today)
        #expect(CalendarDay.parse("2026-13-01") == nil)
        #expect(CalendarDay.parse("yesterday") == nil)
    }

    @Test func aDayTheMonthDoesntHaveIsNoDay() {
        #expect(CalendarDay.parse("2026-02-29") == nil)
        #expect(CalendarDay.parse("2026-04-31") == nil)
        #expect(CalendarDay.parse("2028-02-29") == day(2028, 2, 29))  // a leap year
        // A log with one in it counts only the real days, not 1 March.
        let log = ReadingLogStore.decode(#"["2026-02-28","2026-02-29"]"#)
        #expect(log.days == [day(2026, 2, 28)])
    }

    @Test func aDayIsTheReadersCalendarDayWhateverTheHour() {
        let london = calendar()
        #expect(CalendarDay.number(of: date(2026, 12, 17, 0, 0), calendar: london) == today)
        #expect(CalendarDay.number(of: date(2026, 12, 17, 23, 59), calendar: london) == today)
        // The clocks going forward (29 March 2026) doesn't move the count.
        #expect(CalendarDay.number(of: date(2026, 3, 30, 0, 30), calendar: london)
            == CalendarDay.number(of: date(2026, 3, 29, 0, 30), calendar: london) + 1)
        // The same instant is another day in Los Angeles.
        let instant = date(2026, 12, 17, 3, 0)
        #expect(CalendarDay.number(of: instant, calendar: calendar("America/Los_Angeles")) == today - 1)
    }

    @Test func theRunCountsBackFromTodayOrYesterday() {
        // Read today and the eleven days before.
        #expect(stats(Array(0..<12)).currentRun == 12)
        // Not yet today: the run to yesterday still stands.
        #expect(stats(Array(1...12)).currentRun == 12)
        // Missed yesterday: the run is over until today is read.
        #expect(stats(Array(2...12)).currentRun == 0)
        #expect(stats([0] + Array(2...12)).currentRun == 1)
        #expect(stats([]).currentRun == 0)
    }

    @Test func theLongestRunIsFoundAnywhereInTheLog() {
        let s = stats(Array(1...3) + Array(10...30) + [40])
        #expect(s.longestRun == 21)
        #expect(stats([]).longestRun == 0)
        // Days after today (a clock set back) don't count.
        #expect(stats([-3, -2, -1, 5]).longestRun == 1)
    }

    @Test func theWeekRunsSundayToSaturdayAroundToday() {
        // Thursday: Sunday to Wednesday read, today not yet, Friday and
        // Saturday to come.
        #expect(stats([1, 2, 3, 4]).week == [.read, .read, .read, .read, .today, .future, .future])
        #expect(stats([0, 1, 3, 4]).week == [.read, .read, .missed, .read, .read, .future, .future])
        #expect(stats([0, 1, 3, 4]).readThisWeek == 4)
        // On a Sunday the week is all to come but today.
        let sunday = day(2026, 12, 20)
        #expect(stats([1], today: sunday).week == [.today, .future, .future, .future, .future, .future, .future])
        // A week across the year's turn.
        let newYear = day(2027, 1, 1)
        #expect(stats([1, 2], today: newYear).week == [.missed, .missed, .missed, .read, .read, .today, .future])
    }

    @Test func theSeasonIsEighteenWeeksEndingThisWeek() {
        let grid = stats([0, 1, 7]).season
        #expect(grid.columns.count == ReadingStats.seasonWeeks)
        #expect(grid.columns.allSatisfy { $0.count == 7 })
        #expect(CalendarDay.weekday(of: grid.firstDay) == 0)
        let last = grid.columns.last!
        #expect(last[4] == .today(read: true))  // Thursday
        #expect(last[3] == .read)  // Wednesday
        #expect(last[5] == .future)
        #expect(grid.columns[16][4] == .read)  // a week ago
        #expect(grid.columns[16][3] == .unread)
        // Unread today keeps its ring.
        #expect(stats([1]).season.columns.last![4] == .today(read: false))
    }

    @Test func theSeasonNamesEachMonthOverTheWeekItBegins() {
        let grid = stats([]).season
        // 16 August to 19 December 2026: September, October, November and
        // December begin in the weeks of 30 August, 27 September, 1 November
        // and 29 November.
        #expect(grid.months.map(\.month) == [9, 10, 11, 12])
        #expect(grid.months.map(\.column) == [2, 6, 11, 15])
        #expect(grid.firstDay == day(2026, 8, 16))
    }

    @Test func theSeasonCountIsOfTheDaysShownOrSinceTheFirstRead() {
        // A long-standing reader: every day of the grid up to today.
        let long = stats(Array(0..<300).filter { $0 % 5 != 0 })
        let shown = 17 * 7 + 5
        #expect(long.seasonCount.of == shown)
        #expect(long.seasonCount.read == (0..<shown).count(where: { $0 % 5 != 0 }))
        // A reader who began three days ago isn't told of the months before.
        let recent = stats([1, 2, 3]).seasonCount
        #expect(recent.read == 3 && recent.of == 4)
        let none = stats([]).seasonCount
        #expect(none.read == 0 && none.of == 1)
    }

    @Test func theSeasonsSentenceReadsWellFromTheFirstDay() {
        #expect(stats([]).seasonSentence == "Your reading starts here.")
        #expect(stats([0]).seasonSentence == "You read today.")
        #expect(stats([1]).seasonSentence == "You read on 1 of the last 2 days.")
        #expect(stats([1, 2, 3]).seasonSentence == "You read on 3 of the last 4 days.")
        // Someone back after a long while is told so plainly.
        #expect(stats([200]).seasonSentence.hasPrefix("You read on 0 of the last"))
    }

    @Test func aDayLoggedAheadOfTodayIsNotReadToday() {
        // Logged just before midnight, then flown west: the only day is
        // tomorrow, so today is not yet read.
        #expect(stats([-1]).seasonSentence == "Your reading starts here.")
    }

    @Test func daysAreGregorianWhateverTheSystemCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let noon = date(2026, 12, 17, 12, in: calendar("Asia/Bangkok"))
        #expect(CalendarDay.number(of: noon, calendar: buddhist) == today)
        #expect(CalendarDay.weekday(of: CalendarDay.number(of: noon, calendar: buddhist)) == 4)
        #expect(CalendarDay.start(of: today, calendar: buddhist)
                == date(2026, 12, 17, 0, in: calendar("Asia/Bangkok")))
    }
}

/// The log's store: one entry a day, kept as dates.
@Suite struct ReadingLogStoreTests {
    let suite = ScratchDefaults()

    @Test func aDayIsLoggedOnce() {
        let store = ReadingLogStore(defaults: suite.defaults)
        let london = calendar()
        #expect(store.record(date(2026, 12, 17, 8), calendar: london))
        #expect(!store.record(date(2026, 12, 17, 22), calendar: london))
        #expect(store.record(date(2026, 12, 18, 0, 5), calendar: london))
        #expect(store.log().days == [day(2026, 12, 17), day(2026, 12, 18)])
        #expect(suite.defaults.string(forKey: ReadingLogStore.key) == #"["2026-12-17","2026-12-18"]"#)
    }

    @Test func aDamagedLogReadsAsEmptyOrSkipsTheBadDays() {
        #expect(ReadingLogStore.decode("not json").days.isEmpty)
        #expect(ReadingLogStore.decode(#"["2026-12-17", 4, "never"]"#).days == [day(2026, 12, 17)])
    }
}
