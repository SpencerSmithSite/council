import Foundation
import Testing
@testable import CouncilShared

/// What makes the widgets move on by themselves: the evening switch, the
/// midnight reset, and the plan's day; and the links their taps carry.
@Suite struct WidgetTimesTests {
    let london = calendar()

    @Test func spurgeonTurnsToEveningAtHomesHourAndBackAtFive() {
        // Home's rule: the evening reading from 5 PM, the morning from 5 AM.
        #expect(!DailyDevotionals.isEvening(date(2026, 12, 17, 16, 59), calendar: london))
        #expect(DailyDevotionals.isEvening(date(2026, 12, 17, 17, 0), calendar: london))
        #expect(DailyDevotionals.isEvening(date(2026, 12, 18, 4, 59), calendar: london))
        #expect(!DailyDevotionals.isEvening(date(2026, 12, 18, 5, 0), calendar: london))
        // Before 5 AM it is still the evening before.
        #expect(DailyDevotionals.dateKey(for: date(2026, 12, 18, 2, 0), calendar: london) == "12-17")
    }

    @Test func theTimelineHasAnEntryAtEachTurnAndEachMidnight() {
        let changes = WidgetTimes.changes(after: date(2026, 12, 17, 9, 41), through: 2, calendar: london)
        #expect(changes == [
            date(2026, 12, 17, 17, 0), date(2026, 12, 18, 0, 0), date(2026, 12, 18, 5, 0),
            date(2026, 12, 18, 17, 0), date(2026, 12, 19, 0, 0),
        ])
        // Late in the evening, the next is midnight.
        #expect(WidgetTimes.changes(after: date(2026, 12, 17, 23, 30), through: 1, calendar: london)
            == [date(2026, 12, 18, 0, 0)])
    }

    @Test func theCatechismsAnswerHidesItselfAtMidnight() {
        let suite = ScratchDefaults()
        let evening = date(2026, 12, 17, 23, 59)
        WidgetFlags.setCatechismAnswerShown(true, on: evening, calendar: london, defaults: suite.defaults)
        #expect(WidgetFlags.catechismAnswerShown(on: evening, calendar: london, defaults: suite.defaults))
        #expect(WidgetFlags.catechismAnswerShown(on: date(2026, 12, 17, 6), calendar: london, defaults: suite.defaults))
        // Midnight brings the next question, and it comes hidden.
        #expect(!WidgetFlags.catechismAnswerShown(on: date(2026, 12, 18, 0, 0), calendar: london,
                                                  defaults: suite.defaults))
        WidgetFlags.setCatechismAnswerShown(false, on: evening, calendar: london, defaults: suite.defaults)
        #expect(!WidgetFlags.catechismAnswerShown(on: evening, calendar: london, defaults: suite.defaults))
    }

    @Test func readAloudsStateIsWrittenOnlyWhenItChanges() {
        let suite = ScratchDefaults()
        #expect(WidgetFlags.readAloud(defaults: suite.defaults) == .init(playing: false, title: nil))
        #expect(WidgetFlags.setReadAloud(.init(playing: true, title: "John 10"), defaults: suite.defaults))
        #expect(!WidgetFlags.setReadAloud(.init(playing: true, title: "John 10"), defaults: suite.defaults))
        #expect(WidgetFlags.readAloud(defaults: suite.defaults).title == "John 10")
    }
}

extension WidgetTimesTests {
    @Test func midnightsComeBackToMidnightAfterASkippedOne() {
        // Chile's clocks go forward at midnight on 6 September 2026, so that
        // day starts at 1 AM; the 7th still starts at midnight.
        let santiago = calendar("America/Santiago")
        let changes = WidgetTimes.changes(after: date(2026, 9, 5, 20, in: santiago), through: 3, calendar: santiago)
        let midnights = changes.filter { santiago.component(.hour, from: $0) < 2 && santiago.component(.minute, from: $0) == 0 }
        #expect(midnights.contains(date(2026, 9, 7, 0, in: santiago)))
        #expect(midnights.contains(date(2026, 9, 8, 0, in: santiago)))
    }
}

@Suite struct WidgetMirrorTests {
    @Test func theMirrorRoundTripsAndSaysWhenItChanged() {
        let suite = ScratchDefaults()
        var mirror = WidgetMirror(accent: "sage", catechismChoice: "heidelberg",
                                  sectionTitles: [1: ["Genesis 1", ""]], sectionIDs: [1: [10, 11]],
                                  continueReading: .init(sourceID: 4, title: "The Pilgrim’s Progress",
                                                         author: "John Bunyan", section: "First part",
                                                         index: 19, count: 50),
                                  installedSources: [7])
        #expect(mirror.save(to: suite.defaults))
        #expect(!mirror.save(to: suite.defaults))
        let read = WidgetMirror.load(from: suite.defaults)
        #expect(read == mirror)
        #expect(read.titles(of: 1) == ["Genesis 1", nil])
        #expect(read.continueReading?.percent == "38%")
        mirror.accent = "plum"
        #expect(mirror.save(to: suite.defaults))
    }

    @Test func adoptingCopiesOnlyWhatTheSharedSideLacks() {
        let own = ScratchDefaults()
        let shared = ScratchDefaults()
        own.defaults.set("[1]", forKey: "reading_plans")
        own.defaults.set("mine", forKey: "other")
        shared.defaults.set("theirs", forKey: "other")
        AppGroup.adopt(["reading_plans", "other", "absent"], from: own.defaults, into: shared.defaults)
        #expect(shared.defaults.string(forKey: "reading_plans") == "[1]")
        #expect(shared.defaults.string(forKey: "other") == "theirs")
        #expect(shared.defaults.object(forKey: "absent") == nil)
        // The app's own copy stays, for an older build.
        #expect(own.defaults.string(forKey: "reading_plans") == "[1]")
    }
}

@Suite struct WidgetLinkTests {
    @Test(arguments: [
        WidgetLink.home, .plan(id: "1765"), .planDays(id: "1765"),
        .reader(sourceID: 12, title: "The Pilgrim’s Progress & more", unitID: 40),
        .reader(sourceID: 12, title: "Confessions", unitID: nil), .catechismAnswer, .devotional,
    ])
    func linksRoundTrip(link: WidgetLink) {
        #expect(link.url.scheme == "council")
        #expect(WidgetLink(url: link.url) == link)
    }

    @Test func otherLinksAreNotTheWidgets() {
        #expect(WidgetLink(url: URL(string: "https://spencersmith.site/council")!) == nil)
        #expect(WidgetLink(url: URL(string: "council://open/elsewhere")!) == nil)
        #expect(WidgetLink(url: URL(string: "council://open/reader?title=x")!) == nil)
    }
}

/// A plan as the Today and tracker widgets show it.
@Suite struct PlanDayTests {
    let london = calendar()
    let titles: [String?] = (1...10).map { "Genesis \($0)" }

    private func plan(read: Set<Int>, lastDone: Date? = nil, lastDay: Int? = nil, dayOne: Date? = nil) -> ReadingPlan {
        ReadingPlan(id: "p", name: "Genesis", sourceID: 1, title: "The Holy Bible", first: 0, count: 10, days: 5,
                    readDays: read, lastDone: lastDone, lastDay: lastDay, dayOne: dayOne)
    }

    @Test func aSelfPacedPlanShowsTheFirstUnreadDay() {
        let day = PlanDay(plan: plan(read: [0, 1]), titles: titles, unitIDs: Array(100..<110), schedule: nil,
                          on: date(2026, 12, 17, 9), calendar: london)
        #expect(day.day == 2)
        #expect(day.dayLabel == "Day 3 of 5")
        #expect(day.daysToGo == 2)
        #expect(!day.doneToday)
        #expect(day.dayToMark == 2)
        #expect(day.readings.map(\.label) == ["Genesis 5–6"])
        #expect(day.readings.first?.shortLabel == "Gen 5–6")
        #expect(day.readings.first?.unitID == 104)
        #expect(day.next == "Genesis 7–8")
    }

    @Test func markedTodayItKeepsTheDayAndNamesTomorrows() {
        let morning = date(2026, 12, 17, 7)
        let day = PlanDay(plan: plan(read: [0, 1, 2], lastDone: morning, lastDay: 2), titles: titles,
                          unitIDs: nil, schedule: nil, on: date(2026, 12, 17, 21), calendar: london)
        #expect(day.doneToday)
        #expect(day.day == 2)
        #expect(day.dayToMark == nil)
        #expect(day.next == "Genesis 7–8")
        // The next morning, the next day is today's.
        let tomorrow = PlanDay(plan: plan(read: [0, 1, 2], lastDone: morning, lastDay: 2), titles: titles,
                               unitIDs: nil, schedule: nil, on: date(2026, 12, 18, 7), calendar: london)
        #expect(!tomorrow.doneToday)
        #expect(tomorrow.day == 3)
    }

    @Test func byTheDateItShowsTheDatesDay() {
        let dayOne = date(2026, 12, 15, 0)
        let day = PlanDay(plan: plan(read: [0], dayOne: dayOne), titles: titles, unitIDs: nil, schedule: nil,
                          on: date(2026, 12, 17, 9), calendar: london)
        #expect(day.day == 2)
        #expect(!day.doneToday)
        let done = PlanDay(plan: plan(read: [0, 2], dayOne: dayOne), titles: titles, unitIDs: nil, schedule: nil,
                           on: date(2026, 12, 17, 9), calendar: london)
        #expect(done.doneToday)
        #expect(done.day == 2)
        #expect(done.next == "Genesis 7–8")
    }

    @Test func aFinishedPlanHasNoDay() {
        let day = PlanDay(plan: plan(read: Set(0..<5)), titles: titles, unitIDs: nil, schedule: nil,
                          on: date(2026, 12, 17), calendar: london)
        #expect(day.isFinished)
        #expect(day.readings.isEmpty)
        #expect(day.dayToMark == nil)
    }

    @Test func markingTheLastDayFinishesThePlanAtOnce() {
        // As Home does: no "Day 5 of 5, done for today" until tomorrow.
        let day = PlanDay(plan: plan(read: Set(0..<5), lastDone: date(2026, 12, 17, 7), lastDay: 4), titles: titles,
                          unitIDs: nil, schedule: nil, on: date(2026, 12, 17, 21), calendar: london)
        #expect(day.doneToday)
        #expect(day.isFinished)
        #expect(day.readings.isEmpty)
        #expect(day.next == nil)
    }

    @Test func withoutTheWorksTitlesThereIsNothingToName() {
        let day = PlanDay(plan: plan(read: []), titles: nil, unitIDs: nil, schedule: nil,
                          on: date(2026, 12, 17), calendar: london)
        #expect(day.day == 0)
        #expect(day.readings.isEmpty)
    }

    @Test func bookNamesShortenOnlyBeforeAChapter() {
        #expect(BibleBookAbbreviation.shorten("2 Chronicles 19–20") == "2 Chr 19–20")
        #expect(BibleBookAbbreviation.shorten("1 John 3") == "1 John 3")
        #expect(BibleBookAbbreviation.shorten("John 7") == "John 7")
        #expect(BibleBookAbbreviation.shorten("Song of Solomon 2") == "Song 2")
        #expect(BibleBookAbbreviation.shorten("Chapter I. Of the Holy Scripture") == "Chapter I. Of the Holy Scripture")
    }
}

/// What the Today widget's "Mark today read" may change.
@Suite struct WidgetMarkTests {
    let scratch = ScratchDefaults()

    private func plan() -> ReadingPlan {
        ReadingPlan(id: "p", name: "Genesis", sourceID: 1, title: "The Holy Bible", first: 0, count: 10, days: 5,
                    readDays: [0, 1], lastDone: date(2026, 12, 16), lastDay: 1)
    }

    @Test func aMarkDrawnBeforeARestartMarksNothing() throws {
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(plan())
        let drawn = try #require(store.plans().first).revision
        store.restart("p", at: date(2026, 12, 17))
        #expect(!store.markRead("p", day: 2, revision: drawn))
        #expect(try #require(store.plans().first).readDays.isEmpty)
    }

    @Test func aMarkStillCurrentMarksTheDay() throws {
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(plan())
        let drawn = try #require(store.plans().first).revision
        #expect(store.markRead("p", day: 2, revision: drawn))
        #expect(try #require(store.plans().first).readDays == [0, 1, 2])
    }

    @Test func aPlanThatIsGoneMarksNothing() {
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(plan())
        store.remove("p")
        #expect(!store.markRead("p", day: 2))
        #expect(store.plans().isEmpty)
    }

    /// The first plan was finished, so the widget followed the second; then
    /// the first is begun again, and the button on screen is out of date.
    @Test func aButtonForAPlanTheWidgetNoLongerFollowsMarksNothing() throws {
        let london = calendar()
        let now = date(2026, 12, 17, 9)
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(ReadingPlan(id: "a", name: "Psalms", sourceID: 1, title: "The Holy Bible", first: 0, count: 5,
                              days: 5, readDays: Set(0..<5)))
        store.add(plan())
        let drawn = try #require(ReadingPlan.followed(in: store.plans(), chosen: nil))
        #expect(drawn.id == "p")
        store.restart("a", at: now)
        #expect(!store.markFollowed("p", chosen: nil, day: 2, revision: drawn.revision, at: now, calendar: london))
        #expect(store.plans().map(\.readDays) == [[], [0, 1]])
        // On a widget the plan was chosen for, the same button still holds.
        #expect(store.markFollowed("p", chosen: "p", day: 2, revision: drawn.revision, at: now, calendar: london))
        #expect(store.plans().map(\.readDays) == [[], [0, 1, 2]])
        // And a new button marks the plan now followed.
        let next = try #require(ReadingPlan.followed(in: store.plans(), chosen: nil))
        #expect(next.id == "a")
        #expect(store.markFollowed("a", chosen: nil, day: 0, revision: next.revision, at: now, calendar: london))
        #expect(store.plans().map(\.readDays) == [[0], [0, 1, 2]])
    }

    /// Its chosen plan stopped, a widget falls back to another.
    @Test func aButtonForAStoppedOrChangedPlanMarksNothing() throws {
        let london = calendar()
        let now = date(2026, 12, 17, 9)
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(plan())
        store.add(ReadingPlan(id: "q", name: "Psalms", sourceID: 1, title: "The Holy Bible", first: 0, count: 5,
                              days: 5, readDays: []))
        let drawn = try #require(ReadingPlan.followed(in: store.plans(), chosen: "p")).revision
        store.restart("p", at: now)
        #expect(!store.markFollowed("p", chosen: "p", day: 2, revision: drawn, at: now, calendar: london))
        store.remove("p")
        #expect(ReadingPlan.followed(in: store.plans(), chosen: "p")?.id == "q")
        #expect(!store.markFollowed("p", chosen: "p", day: 2, revision: drawn, at: now, calendar: london))
        #expect(store.plans().map(\.readDays) == [[]])
    }

    /// At the reader's own pace the portion next to read is the same one after
    /// midnight; by the date, yesterday's has gone by.
    @Test func aButtonFromBeforeMidnightMarksOnlyWhatIsStillNext() throws {
        let london = calendar()
        let after = date(2026, 12, 18, 0, 1)
        let store = ReadingPlanStore(defaults: scratch.defaults)
        var dated = plan()
        dated.dayOne = date(2026, 12, 15)
        store.add(dated)
        let drawn = try #require(store.plans().first)
        #expect(drawn.day(on: date(2026, 12, 17, 23, 59), calendar: london) == 2)
        #expect(!store.markFollowed("p", chosen: nil, day: 2, revision: drawn.revision, at: after, calendar: london))
        store.goByDate("p", false)
        let paced = try #require(store.plans().first)
        #expect(store.markFollowed("p", chosen: nil, day: 2, revision: paced.revision, at: after, calendar: london))
        #expect(store.plans().first?.readDays == [0, 1, 2])
        #expect(store.plans().first?.lastDone == after)
    }

    @Test func marksFromManyThreadsAreAllKept() async {
        let store = ReadingPlanStore(defaults: scratch.defaults)
        store.add(ReadingPlan(id: "p", name: "Psalms", sourceID: 1, title: "The Holy Bible", first: 0, count: 150,
                              days: 150, readDays: []))
        await withTaskGroup(of: Void.self) { group in
            for day in 0..<40 {
                group.addTask { store.markRead("p", day: day) }
            }
        }
        #expect(store.plans().first?.readDays.count == 40)
    }
}
