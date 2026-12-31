import Foundation
import Testing
@testable import CouncilCore

/// Reading plans: how a work is spread over days, what a day's portion is
/// called, the paces offered, and the store (shared with Flutter under
/// `reading_plans`). test/reading_plans_test.dart checks the same cases.
@Suite struct ReadingPlanTests {
    let suite = ScratchDefaults()

    private func plan(first: Int = 0, count: Int = 1189, days: Int = 365, done: Int = 0) -> ReadingPlan {
        ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                    first: first, count: count, days: days, done: done,
                    started: Date(timeIntervalSince1970: 1_765_497_600))
    }

    @Test func theBibleInAYearIsThreeOrFourChaptersADayAllOfThemOnce() {
        let p = plan()
        var next = 0
        for day in 0..<p.days {
            let portion = p.portion(day)
            #expect(portion.lowerBound == next)
            #expect((3...4).contains(portion.count))
            next = portion.upperBound
        }
        #expect(next == 1189)
        #expect(p.portion(0) == 0..<3)
        #expect(p.portion(1) == 3..<6)
        #expect(p.portion(364) == 1185..<1189)
    }

    @Test func aPlanOverPartOfAWorkStartsAtItsFirstSection() {
        let p = plan(first: 929, count: 260, days: 90)
        #expect(p.portion(0) == 929..<931)
        #expect(p.portion(89).upperBound == 1189)
    }

    @Test func theCurrentPortionFollowsTheDaysMarkedReadThenEnds() {
        #expect(plan(done: 2).current == 6..<9)
        #expect(plan(done: 365).current == nil)
        #expect(plan(done: 365).isFinished)
        #expect(abs(plan(done: 73).fraction - 0.2) < 1e-9)
    }

    @Test func portionsAreNamedByTheirNumbersWhereTheTitlesHaveThem() {
        let titles: [String?] = ["Genesis 1", "Genesis 2", "Genesis 3", "Exodus 1", "Exodus 2"]
        #expect(PortionTitle(titles: titles, portion: 0..<3).title == "Genesis 1–3")
        #expect(PortionTitle(titles: titles, portion: 2..<5).title == "Genesis 3 – Exodus 2")
        #expect(PortionTitle(titles: titles, portion: 3..<4).title == "Exodus 1")
        #expect(PortionTitle(titles: titles, portion: 3..<4).more == 0)
    }

    @Test func portionsWithoutNumbersAreTheFirstTitleAndHowManyMore() {
        let titles: [String?] = ["Chapter I. Of the Holy Scripture", "Chapter II. Of God", nil]
        let p = PortionTitle(titles: titles, portion: 0..<3)
        #expect(p.title == "Chapter I. Of the Holy Scripture")
        #expect(p.more == 2)
        #expect(PortionTitle(titles: titles, portion: 2..<3).title == "Section 3")
    }

    @Test func presetsFindTheirStretchByTitleAndNeedEnoughSections() {
        let titles: [String?] = (1...150).map { "Psalms \($0)" } + (1...31).map { "Proverbs \($0)" }
            + (1...28).map { "Matthew \($0)" }
        let psalms = ReadingPlanPreset.bible[2].range(in: titles)
        #expect(psalms?.first == 0)
        #expect(psalms?.count == 150)
        // 28 chapters can't fill 90 days.
        #expect(ReadingPlanPreset.bible[1].range(in: titles) == nil)
        #expect(ReadingPlanPreset.bible[0].range(in: []) == nil)
    }

    @Test func pacesGiveEveryDaySomethingTheLongestPlanFirst() {
        let paces = ReadingPace.options(for: 33, unit: "chapter")
        #expect(paces.map(\.days) == [33, 30, 17, 11, 7])
        #expect(paces[0].label == "One chapter a day")
        #expect(paces[0].detail == "33 days")
        #expect(paces[1].label == "In a month")
        #expect(paces[1].detail == "1 or 2 chapters a day")
        #expect(paces[2].label == "1 or 2 chapters a day")
        #expect(ReadingPace.options(for: 1).map(\.days) == [1])
        #expect(ReadingPace.describe(1189, 365) == "3 or 4 chapters a day")
        #expect(ReadingPace.describe(150, 30) == "5 chapters a day")
    }

    @Test func theStoreAddsMarksTakesBackRestartsAndStops() throws {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan())
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let at = Date(timeIntervalSince1970: 1_765_524_600) // 12 Dec 2025, 07:30 UTC
        store.markRead("1", at: at)
        store.markRead("1", at: at)
        var p = try #require(store.plans().first)
        #expect(p.done == 2)
        #expect(p.read(on: at.addingTimeInterval(15 * 3600), calendar: calendar))
        #expect(!p.read(on: at.addingTimeInterval(17 * 3600), calendar: calendar))

        store.markUnread("1")
        p = try #require(store.plans().first)
        #expect(p.done == 1)
        #expect(!p.read(on: at, calendar: calendar))

        store.restart("1")
        #expect(store.plans().first?.done == 0)

        store.remove("1")
        #expect(store.plans().isEmpty)
    }

    @Test func markingAFinishedPlanLeavesItFinished() {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan(count: 2, days: 2, done: 2))
        store.markRead("1")
        #expect(store.plans().first?.done == 2)
    }

    @Test func readsWhatFlutterWritesSkippingWhatItCannot() {
        // lib/src/services/reading_plans.dart: a JSON array in a string.
        suite.defaults.set(
            #"[{"id":"1","name":"The Bible in a year","sourceId":970,"title":"The Holy Bible","first":0,"count":1189,"days":365,"done":1,"started":1765497600000,"lastDone":1765526400000},{"id":2},{"id":"3","name":"x","sourceId":1,"title":"x","first":0,"count":10,"days":2000,"done":0,"started":0},"junk"]"#,
            forKey: "reading_plans")
        let plans = ReadingPlanStore(defaults: suite.defaults).plans()
        #expect(plans.map(\.id) == ["1"])
        #expect(plans.first?.done == 1)
        #expect(plans.first?.lastDone == Date(timeIntervalSince1970: 1_765_526_400))
        #expect(ReadingPlanStore.decode("not json").isEmpty)
    }

    @Test func writesWhatFlutterReads() throws {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan())
        store.markRead("1", at: Date(timeIntervalSince1970: 1_765_526_400))
        let text = try #require(suite.defaults.string(forKey: ReadingPlanStore.key))
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        let entry = try #require(raw.first)
        #expect(entry["sourceId"] as? Int == 970)
        #expect(entry["first"] as? Int == 0)
        #expect(entry["count"] as? Int == 1189)
        #expect(entry["days"] as? Int == 365)
        #expect(entry["done"] as? Int == 1)
        #expect(entry["started"] as? Int == 1_765_497_600_000)
        #expect(entry["lastDone"] as? Int == 1_765_526_400_000)
        #expect(entry["read"] as? [Int] == [0])
        #expect(entry["lastDay"] as? Int == 0)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func anyDayCanBeTickedOrUntickedInAnyOrder() throws {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan())
        let at = day(2026, 12, 12, hour: 7)
        store.setRead("1", day: 4, true, at: at)
        store.setRead("1", day: 0, true, at: at)
        var p = try #require(store.plans().first)
        #expect(p.readDays == [0, 4])
        #expect(p.done == 2)
        #expect(p.nextUnread == 1)
        #expect(p.current == 3..<6)
        // Self-paced, Home shows the first day not yet read.
        #expect(p.day(on: day(2027, 3, 1), calendar: utc) == 1)

        // Marking with no day marks the first unread one.
        store.markRead("1", at: at)
        p = try #require(store.plans().first)
        #expect(p.readDays == [0, 1, 4])
        #expect(p.lastDay == 1)

        // Unticking the day marked last means today is no longer read.
        store.setRead("1", day: 1, false, at: at)
        p = try #require(store.plans().first)
        #expect(p.readDays == [0, 4])
        #expect(!p.read(on: at, calendar: utc))

        // Taking back with nothing marked last takes back the latest day.
        store.markUnread("1")
        #expect(store.plans().first?.readDays == [0])
    }

    @Test func anOlderPlanReadsItsCountAsTheFirstDays() {
        suite.defaults.set(
            #"[{"id":"1","name":"x","sourceId":1,"title":"x","first":0,"count":10,"days":5,"done":3,"started":0}]"#,
            forKey: "reading_plans")
        let p = ReadingPlanStore(defaults: suite.defaults).plans().first
        #expect(p?.readDays == [0, 1, 2])
        #expect(p?.byDate == false)
    }

    @Test func olderAppsSeeTheDaysReadWithoutAGapAsTheCount() throws {
        var p = plan(count: 10, days: 10)
        p.readDays = [0, 1, 5]
        #expect(p.json["done"] as? Int == 2)
        #expect(p.json["read"] as? [Int] == [0, 1, 5])
        #expect(ReadingPlan(json: p.json)?.readDays == [0, 1, 5])
    }

    @Test func byTheDateTodayIsTheDatesDayAndMissedDaysAreBehind() throws {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan())
        store.setRead("1", day: 0, true, at: day(2026, 12, 1))
        store.setRead("1", day: 1, true, at: day(2026, 12, 2))
        // Going by the date makes the first unread day today's: nothing behind.
        store.goByDate("1", true, at: day(2026, 12, 3, hour: 9), calendar: utc)
        var p = try #require(store.plans().first)
        #expect(p.byDate)
        #expect(p.dayOne == day(2026, 12, 1))
        #expect(p.day(on: day(2026, 12, 3, hour: 20), calendar: utc) == 2)
        #expect(p.behind(on: day(2026, 12, 3), calendar: utc) == 0)

        // Three days on, without reading: day 6, three behind.
        #expect(p.day(on: day(2026, 12, 6), calendar: utc) == 5)
        #expect(p.behind(on: day(2026, 12, 6), calendar: utc) == 3)
        #expect(p.date(of: 5, calendar: utc) == day(2026, 12, 6))

        // Reading a missed day brings it down; today's own day doesn't count.
        store.setRead("1", day: 3, true, at: day(2026, 12, 6))
        store.setRead("1", day: 5, true, at: day(2026, 12, 6))
        p = try #require(store.plans().first)
        #expect(p.behind(on: day(2026, 12, 6), calendar: utc) == 2)
        #expect(p.isRead(try #require(p.day(on: day(2026, 12, 6), calendar: utc))))

        // Before day one it shows the first day; past the last, the first
        // unread one.
        #expect(p.day(on: day(2026, 11, 1), calendar: utc) == 0)
        #expect(p.day(on: day(2028, 1, 1), calendar: utc) == 2)
        #expect(p.behind(on: day(2028, 1, 1), calendar: utc) == 365 - 4)

        // Back to the reader's own pace.
        store.goByDate("1", false)
        p = try #require(store.plans().first)
        #expect(!p.byDate)
        #expect(p.behind(on: day(2026, 12, 6), calendar: utc) == 0)
        #expect(p.day(on: day(2026, 12, 6), calendar: utc) == 2)
    }

    @Test func startingOverByTheDateBeginsToday() throws {
        let store = ReadingPlanStore(defaults: suite.defaults)
        store.add(plan())
        store.goByDate("1", true, at: day(2026, 1, 1), calendar: utc)
        store.restart("1", at: day(2026, 12, 6, hour: 15), calendar: utc)
        let p = try #require(store.plans().first)
        #expect(p.dayOne == day(2026, 12, 6))
        #expect(p.readDays.isEmpty)
    }

    private let calendarTitles: [String?] = (1...3).map { "Genesis \($0)" } + (1...2).map { "Luke \($0)" } + ["Psalms 1"]

    private var testCalendar: ReadingSchedule {
        get throws {
            try ReadingSchedule(data: Data(#"""
            {"id":"test","name":"A test calendar","detail":"Two readings a day",
             "days":[["Genesis 1","Luke 1:1-38"],["Genesis 2-3","Psalms 1"]]}
            """#.utf8))
        }
    }

    @Test func readingsAreChaptersOrVersesOfOneFoundByTitle() throws {
        #expect(ScheduledReading("Genesis 9-10")?.label == "Genesis 9–10")
        #expect(ScheduledReading("Luke 1:39-80")?.label == "Luke 1:39–80")
        #expect(ScheduledReading("1 Corinthians 2")?.label == "1 Corinthians 2")
        #expect(ScheduledReading("Exodus 11:1-12:21")?.label == "Exodus 11:1–12:21")
        #expect(ScheduledReading("Isaiah 9:8-10:4")?.sections(in: (1...12).map { "Isaiah \($0)" }) == 8..<10)
        #expect(ScheduledReading("Genesis 1-2:3") == nil)
        #expect(ScheduledReading("Luke 1:38-1") == nil)
        #expect(ScheduledReading("Genesis") == nil)
        #expect(ScheduledReading("Genesis 3-2") == nil)
        #expect(ScheduledReading("Genesis 2-3")?.sections(in: calendarTitles) == 1..<3)
        #expect(ScheduledReading("Genesis 3-4")?.sections(in: calendarTitles) == nil)
        #expect(try testCalendar.fits(calendarTitles))
        #expect(try !testCalendar.fits(Array(calendarTitles.prefix(3))))
    }

    @Test func aCalendarPlanReadsItsDayFromTheCalendar() throws {
        let calendar = try testCalendar
        let p = ReadingPlan(id: "1", name: "A test calendar", sourceID: 970, title: "The Holy Bible",
                            first: 0, count: 0, days: 2, readDays: [], schedule: "test")
        #expect(p.readings(0, titles: calendarTitles, schedule: calendar) == [
            PlanReading(sections: 0..<1, label: "Genesis 1"),
            PlanReading(sections: 3..<4, label: "Luke 1:1–38"),
        ])
        #expect(p.readings(1, titles: calendarTitles, schedule: calendar).first
                == PlanReading(sections: 1..<3, label: "Genesis 2–3"))
        // Without its calendar there is nothing to show.
        #expect(p.readings(0, titles: calendarTitles, schedule: nil).isEmpty)

        // Stored with a count of 0, which an older app skips.
        #expect(p.json["schedule"] as? String == "test")
        #expect(p.json["count"] as? Int == 0)
        #expect(ReadingPlan(json: p.json)?.schedule == "test")
        var stretch = p.json
        stretch["schedule"] = nil
        #expect(ReadingPlan(json: stretch) == nil)
    }

    @Test func aStretchPlanHasOneReadingItsPortion() {
        #expect(plan().readings(1, titles: [], schedule: nil) == [PlanReading(sections: 3..<6, label: nil)])
    }

    @Test func mcheynesCalendarIsAllInTheKJVAYearOfFourADay() throws {
        let calendar = try ReadingSchedule(data: Data(contentsOf: Repo.root
            .appending(path: "assets/reading_mcheyne.json")))
        let kjv = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Repo.root
            .appending(path: "tools/data/kjv_units.json"))) as? [[String: Any]])
        let units = try #require(kjv.first?["units"] as? [[String: Any]])
        let titles = units.map { $0["title"] as? String }
        #expect(calendar.id == "mcheyne")
        #expect(calendar.days.count == 365)
        #expect(calendar.fits(titles))
        #expect(calendar.days.first?.map(\.label) == ["Genesis 1", "Matthew 1", "Ezra 1", "Acts 1"])
        #expect(calendar.days.last?.map(\.label) == ["2 Chronicles 36", "Revelation 22", "Malachi 4", "John 21"])
        #expect(calendar.days[58].first?.label == "Exodus 11:1–12:21")
    }
}
