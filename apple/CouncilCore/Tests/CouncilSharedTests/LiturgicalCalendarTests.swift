import Foundation
import Testing
@testable import CouncilShared

/// The church year: Easter by both computuses, Advent's first Sunday, and
/// what the widget says on the days that matter.
@Suite struct LiturgicalCalendarTests {
    @Test(arguments: [
        (2019, 4, 21), (2024, 3, 31), (2025, 4, 20), (2026, 4, 5), (2027, 3, 28), (2028, 4, 16),
        (2038, 4, 25), (1818, 3, 22), (2285, 3, 22), (1943, 4, 25),
    ])
    func westernEaster(year: Int, month: Int, day dayOfMonth: Int) {
        #expect(LiturgicalCalendar.easterDay(year) == day(year, month, dayOfMonth))
    }

    @Test(arguments: [
        (2024, 5, 5), (2025, 4, 20), (2026, 4, 12), (2027, 5, 2), (2028, 4, 16), (2038, 4, 25),
    ])
    func orthodoxPascha(year: Int, month: Int, day dayOfMonth: Int) {
        #expect(LiturgicalCalendar.orthodoxEasterDay(year) == day(year, month, dayOfMonth))
    }

    @Test(arguments: [
        (2022, 11, 27), (2023, 12, 3), (2024, 12, 1), (2025, 11, 30), (2026, 11, 29), (2027, 11, 28),
    ])
    func adventSunday(year: Int, month: Int, day dayOfMonth: Int) {
        #expect(LiturgicalCalendar.adventSunday(year) == day(year, month, dayOfMonth))
    }

    @Test func theDesignsThursdayInAdvent() {
        let thursday = LiturgicalCalendar.day(day(2026, 12, 17))
        #expect(thursday.season == .advent)
        #expect(thursday.countdown == "8 days to Christmas")
        #expect(thursday.dayLine == "Thursday, third week")
        #expect(thursday.inline == "Advent · 8 days")
        #expect(thursday.candlesLit == 3)
        #expect(LiturgicalCalendar.day(day(2026, 11, 29)).name == "Advent Sunday")
        #expect(LiturgicalCalendar.day(day(2026, 11, 29)).candlesLit == 1)
        #expect(LiturgicalCalendar.day(day(2026, 12, 24)).countdown == "1 day to Christmas")
        #expect(LiturgicalCalendar.day(day(2026, 12, 24)).candlesLit == 4)
        #expect(LiturgicalCalendar.day(day(2026, 11, 28)).season == .ordinary)
    }

    @Test func christmastideRunsAcrossTheNewYearToEpiphany() {
        let christmas = LiturgicalCalendar.day(day(2026, 12, 25))
        #expect(christmas.season == .christmas)
        #expect(christmas.dayLine == "Christmas Day")
        #expect(christmas.countdown == "12 days to Epiphany")
        #expect(christmas.candlesLit == nil)
        let newYear = LiturgicalCalendar.day(day(2027, 1, 1))
        #expect(newYear.season == .christmas)
        #expect(newYear.week == 2)
        #expect(newYear.countdown == "5 days to Epiphany")
        let epiphany = LiturgicalCalendar.day(day(2027, 1, 6))
        #expect(epiphany.season == .epiphany)
        #expect(epiphany.dayLine == "The Epiphany")
        // Ash Wednesday 2027 is 10 February (Easter 28 March).
        #expect(epiphany.countdown == "35 days to Ash Wednesday")
    }

    @Test func lentHolyWeekAndEasterFollowEaster() {
        // 2026: Ash Wednesday 18 February, Palm Sunday 29 March, Easter 5 April.
        #expect(LiturgicalCalendar.day(day(2026, 2, 17)).season == .epiphany)
        let ash = LiturgicalCalendar.day(day(2026, 2, 18))
        #expect(ash.season == .lent)
        #expect(ash.dayLine == "Ash Wednesday")
        #expect(ash.countdown == "46 days to Easter")
        #expect(LiturgicalCalendar.day(day(2026, 2, 20)).dayLine == "Friday after Ash Wednesday")
        #expect(LiturgicalCalendar.day(day(2026, 2, 22)).dayLine == "Sunday, first week")
        #expect(LiturgicalCalendar.day(day(2026, 3, 28)).dayLine == "Saturday, fifth week")
        #expect(LiturgicalCalendar.day(day(2026, 3, 29)).dayLine == "Palm Sunday")
        #expect(LiturgicalCalendar.day(day(2026, 3, 31)).dayLine == "Tuesday, Holy Week")
        #expect(LiturgicalCalendar.day(day(2026, 4, 3)).dayLine == "Good Friday")
        #expect(LiturgicalCalendar.day(day(2026, 4, 3)).countdown == "2 days to Easter")
        let easter = LiturgicalCalendar.day(day(2026, 4, 5))
        #expect(easter.season == .easter)
        #expect(easter.dayLine == "Easter Day")
        #expect(easter.countdown == "49 days to Pentecost")
        #expect(LiturgicalCalendar.day(day(2026, 5, 14)).dayLine == "Ascension Day")
    }

    @Test func afterPentecostCountsToAdvent() {
        // Pentecost 2026 is 24 May; Advent Sunday 29 November.
        let pentecost = LiturgicalCalendar.day(day(2026, 5, 24))
        #expect(pentecost.season == .pentecost)
        #expect(pentecost.countdown == "Pentecost")
        #expect(pentecost.inline == "Pentecost")
        #expect(LiturgicalCalendar.day(day(2026, 5, 31)).dayLine == "Trinity Sunday")
        let summer = LiturgicalCalendar.day(day(2026, 7, 16))
        #expect(summer.season == .ordinary)
        #expect(summer.countdown == "136 days to Advent")
        #expect(summer.dayLine == "Thursday, eighth week")
    }

    @Test func everyDayOfTwoCenturiesHasASeasonAndACountdown() {
        // The seasons meet without a gap: every day falls in one, its feast
        // ahead of it, its week within the season's length.
        for today in day(1950, 1, 1)...day(2150, 12, 31) {
            let d = LiturgicalCalendar.day(today)
            #expect(d.daysToFeast >= 0)
            #expect((0...30).contains(d.week))
            if d.season == .advent { #expect((1...4).contains(d.candlesLit ?? 0)) }
        }
    }
}
