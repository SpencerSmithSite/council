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
    }
}
