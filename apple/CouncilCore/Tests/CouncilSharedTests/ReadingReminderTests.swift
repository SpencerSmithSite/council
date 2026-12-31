import Foundation
import Testing
@testable import CouncilShared

/// The daily reading-plan reminder: which days get one, what it says and
/// what a tap opens. test/reading_reminders_test.dart checks the same cases.
@Suite struct ReadingReminderTests {
    let suite = ScratchDefaults()

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// What each reminder showing says.
    private func words(_ centre: FakeReminderCentre) -> [String: String] { centre.showing.mapValues(\.body) }

    /// 13 Dec 2026, at `hour`:`minute` UTC.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 13) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private let genesis = Self.work(1000, (1...50).map { "Genesis \($0)" } + (1...40).map { "Exodus \($0)" })
    private let psalms = Self.work(5000, (1...150).map { "Psalms \($0)" })

    private static func work(_ firstID: Int, _ titles: [String]) -> [SectionHeader] {
        titles.enumerated().map { SectionHeader(id: firstID + $0.offset, title: $0.element, unitNumber: nil) }
    }

    private func bible(done: Int = 1, lastDone: Date? = nil) -> ReadingPlan {
        ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                    first: 0, count: 90, days: 30, done: done, started: .distantPast, lastDone: lastDone)
    }

    private func psalter() -> ReadingPlan {
        ReadingPlan(id: "2", name: "The Psalms in a month", sourceID: 971, title: "Psalms",
                    first: 0, count: 150, days: 30, done: 0, started: .distantPast)
    }

    @Test func oneReminderADayAtTheReadersTimeNamingTheNextPortion() throws {
        let reminders = ReadingReminderSchedule.reminders(
            plans: [bible()], sections: [970: genesis], minutes: 7 * 60 + 30, now: at(6), calendar: calendar)
        #expect(reminders.count == ReadingReminderSchedule.daysAhead)
        let first = try #require(reminders.first)
        #expect(first.fireDate.day == 13)
        #expect(first.fireDate.hour == 7)
        #expect(first.fireDate.minute == 30)
        #expect(first.title == "The Bible in a year")
        #expect(first.body == "Today: Genesis 4–6")
        #expect(first.opening?.sourceID == 970)
        #expect(first.opening?.section == 3)
        #expect(first.opening?.unitID == 1003)
        #expect(first.identifier == "reading-reminder-2026-12-13")
        // Self-paced: until it is marked read, every later day names it too.
        #expect(reminders.allSatisfy { $0.body == "Today: Genesis 4–6" })
        #expect(reminders.last?.fireDate.day == 19)
    }

    @Test func noReminderForATimeAlreadyPastOrADayAlreadyRead() {
        let late = ReadingReminderSchedule.reminders(
            plans: [bible()], sections: [970: genesis], minutes: 7 * 60, now: at(8), calendar: calendar)
        #expect(late.first?.fireDate.day == 14)
        #expect(late.count == ReadingReminderSchedule.daysAhead - 1)

        let read = ReadingReminderSchedule.reminders(
            plans: [bible(done: 2, lastDone: at(6))], sections: [970: genesis], minutes: 20 * 60,
            now: at(6, 30), calendar: calendar)
        #expect(read.first?.fireDate.day == 14)
        #expect(read.first?.body == "Today: Genesis 7–9")
    }

    @Test func goingByTheDateNamesEachDatesOwnDayAndSkipsADayReadAhead() throws {
        // Day one was 10 Dec, so 13 Dec is day 4 (index 3) and 14 Dec day 5,
        // already read ahead.
        let plan = ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                               first: 0, count: 90, days: 30, readDays: [0, 4], started: .distantPast,
                               dayOne: at(0, day: 10))
        let reminders = ReadingReminderSchedule.reminders(
            plans: [plan], sections: [970: genesis], minutes: 7 * 60, now: at(6), calendar: calendar)
        #expect(reminders.first?.fireDate.day == 13)
        #expect(reminders.first?.body == "Today: Genesis 10–12")
        #expect(reminders.first?.opening?.section == 9)
        #expect(reminders.dropFirst().first?.fireDate.day == 15)
        #expect(reminders.dropFirst().first?.body == "Today: Genesis 16–18")
    }

    @Test func aCalendarPlanNamesEachOfTheDaysReadings() throws {
        let schedule = try ReadingSchedule(data: Data(#"""
        {"id":"test","name":"A test calendar","detail":"Two readings a day",
         "days":[["Genesis 1","Exodus 2"],["Genesis 2-3","Exodus 3:1-10"]]}
        """#.utf8))
        let plan = ReadingPlan(id: "1", name: "A test calendar", sourceID: 970, title: "The Holy Bible",
                               first: 0, count: 0, days: 2, readDays: [], started: .distantPast, schedule: "test")
        let reminders = ReadingReminderSchedule.reminders(
            plans: [plan], sections: [970: genesis], minutes: 7 * 60, schedules: ["test": schedule],
            now: at(6), calendar: calendar)
        let first = try #require(reminders.first)
        #expect(first.title == "A test calendar")
        #expect(first.body == "Today: Genesis 1 and Exodus 2")
        #expect(first.opening?.section == 0)
        #expect(first.opening?.unitID == 1000)
        // Without its calendar there is nothing to name.
        #expect(ReadingReminderSchedule.reminders(
            plans: [plan], sections: [970: genesis], minutes: 7 * 60, now: at(6), calendar: calendar).isEmpty)
    }

    @Test func severalPlansDueShareOneReminderThatOpensHome() throws {
        let reminders = ReadingReminderSchedule.reminders(
            plans: [bible(), psalter()], sections: [970: genesis, 971: psalms], minutes: 7 * 60,
            now: at(6), calendar: calendar)
        let first = try #require(reminders.first)
        #expect(first.title == "Today’s reading")
        #expect(first.body == "Genesis 4–6 and Psalms 1–5")
        #expect(first.opening == nil)
    }

    @Test func finishedPlansAndWorksNotInstalledAreLeftOut() {
        let finished = ReadingPlan(id: "3", name: "Done", sourceID: 970, title: "The Holy Bible",
                                   first: 0, count: 90, days: 30, done: 30, started: .distantPast)
        #expect(ReadingReminderSchedule.reminders(plans: [finished], sections: [970: genesis], minutes: 420,
                                                  now: at(6), calendar: calendar).isEmpty)
        let reminders = ReadingReminderSchedule.reminders(
            plans: [bible(), psalter()], sections: [971: psalms], minutes: 420, now: at(6), calendar: calendar)
        #expect(reminders.first?.title == "The Psalms in a month")
        #expect(reminders.first?.body == "Today: Psalms 1–5")
    }

    private func outlook(_ plans: [ReadingPlan], sections: [Int: [SectionHeader]]? = nil,
                         now: Date? = nil) -> String? {
        let sections = sections ?? [970: genesis]
        let now = now ?? at(6)
        let reminders = ReadingReminderSchedule.reminders(plans: plans, sections: sections, minutes: 420,
                                                          now: now, calendar: calendar)
        return ReadingReminderOutlook(reminders: reminders, plans: plans, installed: Set(sections.keys),
                                      calendar: calendar)
            .line(now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
    }

    @Test func onWithNothingToRemindOfItSaysSo() {
        let none = "Reminds you of the day’s reading in a reading plan. Begin a plan on Home first."
        #expect(outlook([]) == none)
        #expect(outlook([bible(done: 30)]) == none)
        #expect(outlook([bible()], sections: [:])
            == "Install your reading plan’s work again to be reminded of it.")
    }

    @Test func offItSaysItIsForAReadingPlanBegunOrNot() {
        func off(_ plans: [ReadingPlan]) -> String? { ReadingReminderOutlook.whenOff(plans: plans).line() }
        let none = "Reminds you of the day’s reading in a reading plan. Begin a plan on Home first."
        #expect(off([]) == none)
        #expect(off([bible(done: 30)]) == none)
        #expect(off([bible(done: 30), psalter()]) == "Reminds you of the day’s reading in your reading plan.")
    }

    @Test func itSaysWhenTheNextComesUnlessThatIsToday() {
        #expect(outlook([bible()]) == nil)
        // The time has gone by today, or today's reading is done.
        #expect(outlook([bible()], now: at(8)) == "The next reminder comes tomorrow.")
        #expect(outlook([bible(done: 2, lastDone: at(5))]) == "The next reminder comes tomorrow.")
        // By the date, with today and tomorrow read ahead: 15 Dec, a Tuesday.
        func ahead(_ read: Set<Int>) -> ReadingPlan {
            ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                        first: 0, count: 90, days: 30, readDays: read, started: .distantPast, dayOne: at(0))
        }
        #expect(outlook([ahead([0, 1])]) == "The next reminder comes on Tuesday.")
        #expect(outlook([ahead(Set(0..<7))])
            == "You’ve read ahead. The reminder comes back when a day is unread.")
    }

    @Test func todaysReadingIsUnreadUntilItIsMarkedWhateverTheHour() {
        #expect(ReadingReminderSchedule.isUnread([bible()], on: at(23), calendar: calendar))
        #expect(!ReadingReminderSchedule.isUnread([bible(done: 2, lastDone: at(9))], on: at(23), calendar: calendar))
        #expect(!ReadingReminderSchedule.isUnread([], on: at(6), calendar: calendar))
    }

    /// The reminders for `bible()` at `now`, put in `centre`.
    private func put(_ plan: ReadingPlan, now: Date, in centre: FakeReminderCentre) async {
        let reminders = ReadingReminderSchedule.reminders(plans: [plan], sections: [970: genesis], minutes: 420,
                                                          now: now, calendar: calendar)
        let calendar = calendar
        let genesis = genesis
        await ReadingReminderScheduler.put(reminders, stillShown: {
            ReadingReminderSchedule.stillShown($0, plans: [plan], sections: [970: genesis], now: now,
                                               calendar: calendar)
        }, in: centre)
    }

    /// Opening Council after the time, the day still unread, used to take
    /// away the reminder just shown.
    @Test func aReminderShownStaysUntilTheDayIsRead() async {
        let centre = FakeReminderCentre(delivered: ["reading-reminder-2026-12-13", "something-else"])
        await put(bible(), now: at(8), in: centre)
        #expect(centre.delivered == ["reading-reminder-2026-12-13", "something-else"])
        await put(bible(done: 2, lastDone: at(9)), now: at(9), in: centre)
        #expect(centre.delivered == ["something-else"])
    }

    /// By the date, days 1 to 3 being 11 to 13 December: a day caught up on
    /// takes its own reminder away, though today's is still to do.
    @Test func aDayCaughtUpOnTakesItsOwnReminderAway() async {
        let shown = (11...13).map { "reading-reminder-2026-12-\($0)" }
        func plan(read: Set<Int>) -> ReadingPlan {
            ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                        first: 0, count: 90, days: 30, readDays: read, started: .distantPast, dayOne: at(0, day: 11))
        }
        let centre = FakeReminderCentre(delivered: Set(shown))
        await put(plan(read: []), now: at(8), in: centre)
        #expect(centre.delivered == Set(shown))
        await put(plan(read: [1]), now: at(8), in: centre)
        #expect(centre.delivered == [shown[0], shown[2]])
        await put(plan(read: [1, 2]), now: at(8), in: centre)
        #expect(centre.delivered.isEmpty)

        // At the reader's own pace an earlier one names the same reading.
        let paced = FakeReminderCentre(delivered: Set(shown))
        await put(bible(), now: at(8), in: paced)
        #expect(paced.delivered == Set(shown))
    }

    /// Taking away is finished after the call returns, so a reminder put
    /// back under the same identifier must not be among those taken away.
    @Test func aDayStillWantedIsReplacedNotTakenAway() async {
        let centre = FakeReminderCentre(pending: ["reading-reminder-2026-12-12", "reading-reminder-2026-12-13",
                                                  "something-else"])
        await put(bible(), now: at(6), in: centre)
        #expect(centre.removed == ["reading-reminder-2026-12-12"])
        #expect(centre.pending == Set((13...19).map { "reading-reminder-2026-12-\($0)" } + ["something-else"]))
        await ReadingReminderScheduler.put([], stillShown: { _ in nil }, in: centre)
        #expect(centre.pending == ["something-else"])
    }

    /// What waits on each day of December, in `centre`.
    private func bodies(_ centre: FakeReminderCentre) -> [Int: String] {
        Dictionary(uniqueKeysWithValues: centre.waiting.values.compactMap { $0 }.map { ($0.fireDate.day!, $0.body) })
    }

    /// The week's reminders as the app set them at 6:00 for `time`, and one
    /// that isn't the plans', then `after` as a widget's mark left the plans.
    private func marked(_ before: [ReadingPlan], _ after: [ReadingPlan], sections: [Int: [SectionHeader]]? = nil,
                        delivered: Set<String> = [], showing: [ShownReminder] = [],
                        older: Bool = false) async -> FakeReminderCentre {
        let works = [970: genesis, 971: psalms]
        let centre = FakeReminderCentre(pending: ["something-else"], delivered: delivered)
        for shown in showing { centre.showing[shown.identifier] = shown }
        centre.older = older
        for reminder in ReadingReminderSchedule.reminders(plans: before, sections: works, minutes: 21 * 60 + 15,
                                                          now: at(6), calendar: calendar) {
            await centre.add(reminder)
        }
        await ReadingReminderScheduler.correct(plans: after, sections: sections ?? works,
                                               now: at(9), calendar: calendar, in: centre)
        #expect(centre.pending.contains("something-else"))
        return centre
    }

    /// Marking a day on a widget with Council closed used to leave that day's
    /// reminder, and the week's after it naming the portion just read.
    @Test func aDayMarkedOnAWidgetTakesItsReminderAwayAndRewordsTheRest() async throws {
        let centre = await marked([bible()], [bible(done: 2, lastDone: at(9))],
                                  delivered: ["reading-reminder-2026-12-12", "something-else"])
        #expect(bodies(centre) == Dictionary(uniqueKeysWithValues: (14...19).map { ($0, "Today: Genesis 7–9") }))
        let next = try #require(centre.waiting["reading-reminder-2026-12-14"] ?? nil)
        // The time is the one the app set, which the widget can't look up.
        #expect(next.fireDate.hour == 21)
        #expect(next.fireDate.minute == 15)
        #expect(next.opening?.section == 6)
        #expect(next.opening?.unitID == 1006)
        #expect(centre.delivered == ["something-else"])
    }

    private let genesisPart = ReadingReminder.Part(planID: "1", day: 1, section: 3, unitID: 1003, name: "Genesis 4–6")
    private let psalmsPart = ReadingReminder.Part(planID: "2", day: 0, section: 0, unitID: 5000, name: "Psalms 1–5")
    private let today = "reading-reminder-2026-12-13"

    /// `bible()` with its second day marked at 9:00.
    private func bibleRead() -> ReadingPlan {
        ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible", first: 0, count: 90,
                    days: 30, readDays: [0, 1], started: .distantPast, lastDone: at(9), lastDay: 1)
    }

    @Test func withAnotherPlanStillDueTheDaysReminderNamesOnlyThat() async {
        let centre = await marked([bible(), psalter()], [bibleRead(), psalter()])
        #expect(bodies(centre)[13] == "Today: Psalms 1–5")
        #expect(bodies(centre)[14] == "Genesis 7–9 and Psalms 1–5")
    }

    /// One already showing for both plans went on naming the reading done.
    @Test func aReminderShowingForTwoPlansDropsTheOneJustRead() async throws {
        let shown = ShownReminder(identifier: today, body: "Genesis 4–6 and Psalms 1–5",
                                  named: .init(parts: [genesisPart, psalmsPart]))
        let centre = await marked([], [bibleRead(), psalter()], showing: [shown])
        #expect(words(centre) == [today: "Today: Psalms 1–5"])
        let left = try #require(centre.reworded.first)
        #expect(left.title == "The Psalms in a month")
        #expect(left.opening?.unitID == 5000)
        #expect(left.parts == [psalmsPart])
        // Nothing of its own read, it isn't put up again.
        let same = await marked([], [bible(), psalter()], showing: [shown])
        #expect(same.reworded.isEmpty)
        #expect(words(same) == [today: shown.body])
        // Set by the version before, which didn't say: its words tell.
        let older = ShownReminder(identifier: today, body: shown.body, named: nil)
        let old = await marked([], [bibleRead(), psalter()], showing: [older])
        #expect(words(old) == [today: "Today: Psalms 1–5"])
    }

    /// The reader has moved the reminder from the morning to 21:15: putting
    /// the morning's up again would take the evening's away.
    @Test func aReminderShowingNeverReplacesOneWaitingForTheSameDay() async {
        let shown = ShownReminder(identifier: today, body: "Genesis 4–6 and Psalms 1–5",
                                  named: .init(parts: [genesisPart, psalmsPart]))
        let centre = await marked([bible(), psalter()], [bibleRead(), psalter()], showing: [shown])
        #expect(centre.delivered.isEmpty)
        #expect(bodies(centre)[13] == "Today: Psalms 1–5")
        // Nor when Council itself sets the days again.
        let app = FakeReminderCentre()
        app.showing[today] = shown
        let plans = [bibleRead(), psalter()]
        let works = [970: genesis, 971: psalms]
        let now = at(9)
        let calendar = calendar
        await ReadingReminderScheduler.put(
            ReadingReminderSchedule.reminders(plans: plans, sections: works, minutes: 21 * 60 + 15, now: now,
                                              calendar: calendar),
            stillShown: {
                ReadingReminderSchedule.stillShown($0, plans: plans, sections: works, now: now, calendar: calendar)
            }, in: app)
        #expect(app.delivered.isEmpty)
        #expect(bodies(app)[13] == "Today: Psalms 1–5")
        #expect(app.pending.count == 7)
    }

    @Test func byTheDateAMarkTakesAwayOnlyItsOwnDay() async {
        func plan(read: Set<Int>) -> ReadingPlan {
            ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                        first: 0, count: 90, days: 30, readDays: read, started: .distantPast, dayOne: at(0))
        }
        let centre = await marked([plan(read: [])], [plan(read: [0])])
        #expect(bodies(centre).count == 6)
        #expect(bodies(centre)[13] == nil)
        #expect(bodies(centre)[14] == "Today: Genesis 4–6")
    }

    @Test func theLastDayMarkedLeavesNoReminder() async {
        let centre = await marked([bible(done: 29)], [bible(done: 30, lastDone: at(9))])
        #expect(centre.pending == ["something-else"])
    }

    /// Before the app has told the widgets of a work, or with the reminder
    /// off, a mark must not lose a reminder still due or make one.
    @Test func aMarkNeitherLosesWhatItCannotNameNorAddsAny() async {
        // The portion just read is no longer what the days ahead are for.
        let unnamed = await marked([bible()], [bible(done: 2, lastDone: at(9))], sections: [:])
        #expect(bodies(unnamed) == Dictionary(uniqueKeysWithValues: (14...19).map { ($0, "Today: day 3 of 30") }))
        let off = await marked([], [bible()])
        #expect(off.pending == ["something-else"])
    }

    /// One of two works the widget hasn't been told of: it keeps the name the
    /// app gave it, and what was read goes.
    @Test func aPlanTheWidgetCannotNameYetIsNotDroppedFromAReminder() async {
        let marks = ([bible(), psalter()], [bible(done: 2, lastDone: at(9)), psalter()])
        let untold = await marked(marks.0, marks.1, sections: [970: genesis])
        #expect(bodies(untold)[13] == "Today: Psalms 1–5")
        let today = untold.waiting["reading-reminder-2026-12-13"] ?? nil
        #expect(today?.opening?.unitID == 5000)
        #expect(bodies(untold)[14] == "Genesis 7–9 and Psalms 1–5")
        // That plan's own day marked, still without its sections.
        let read = ReadingPlan(id: "2", name: "The Psalms in a month", sourceID: 971, title: "Psalms", first: 0,
                               count: 150, days: 30, done: 1, started: .distantPast, lastDone: at(9))
        let both = await marked([bible(), psalter()], [bible(), read], sections: [970: genesis])
        #expect(bodies(both)[13] == "Today: Genesis 4–6")
        #expect(bodies(both)[14] == "Genesis 4–6 and day 2 of The Psalms in a month")
    }

    /// The app sets no reminder of a plan whose work isn't installed, so a
    /// reminder that doesn't name it isn't given it.
    @Test func aPlanTheAppLeftOutStaysOut() async {
        let centre = await marked([bible()], [bible(done: 2, lastDone: at(9)), psalter()])
        #expect(bodies(centre) == Dictionary(uniqueKeysWithValues: (14...19).map { ($0, "Today: Genesis 7–9") }))
    }

    /// The app sets the reminders first and writes down what each work holds
    /// after, so a work just installed may not be known to the widgets yet.
    @Test func aPlanWhoseWorkHasJustBeenInstalledKeepsItsReminder() async {
        let centre = await marked([psalter()], [bible(done: 2, lastDone: at(9)), psalter()],
                                  sections: [970: genesis])
        #expect(bodies(centre) == Dictionary(uniqueKeysWithValues: (13...19).map { ($0, "Today: Psalms 1–5") }))
    }

    /// Whatever else is due: the other plan's work isn't installed, or the
    /// reader has begun it since.
    @Test func aReminderShownGoesWithThePlansItNamed() async {
        let after = [bibleRead(), psalter()]
        let one = ShownReminder(identifier: today, body: "Today: Genesis 4–6", named: .init(parts: [genesisPart]))
        #expect(await marked([], after, showing: [one]).delivered.isEmpty)
        // From the version before, which didn't say.
        let old = ShownReminder(identifier: today, body: one.body, named: nil)
        #expect(await marked([], after, sections: [970: genesis], showing: [old]).delivered.isEmpty)
    }

    /// Set by the version before for two plans, which it didn't say, beside a
    /// third whose work isn't installed.
    @Test func anOlderReminderForTwoPlansDropsWhatWasRead() async {
        let third = ReadingPlan(id: "3", name: "Later", sourceID: 5, title: "Later", first: 0, count: 10, days: 5,
                                started: .distantPast)
        let centre = await marked([bible(), psalter(), third], [bibleRead(), psalter(), third], older: true)
        #expect(bodies(centre)[13] == "Today: Psalms 1–5")
        #expect(bodies(centre)[14] == "Genesis 7–9 and Psalms 1–5")
    }

    /// The widgets may only not have been told of its work yet, so it used to
    /// be dropped though still due.
    @Test func anOlderReminderKeepsAPlanWhoseWorkTheWidgetsDoNotKnow() async {
        let centre = await marked([bible(), psalter()], [bibleRead(), psalter()], sections: [970: genesis],
                                  older: true)
        #expect(bodies(centre)[13] == "Today: day 1 of 30")
        #expect(bodies(centre)[14] == "Genesis 7–9 and day 1 of The Psalms in a month")
    }

    /// A guess at what it named isn't taken for what it did: it is told for
    /// certain once the app has said what is in the works.
    @Test func anOlderReminderLosesAPlanItNeverNamedOnceTheWorksAreKnown() async {
        let third = ReadingPlan(id: "3", name: "Later", sourceID: 5, title: "Later", first: 0, count: 10, days: 5,
                                started: .distantPast)
        let after = [bibleRead(), psalter(), third]
        let yesterday = "reading-reminder-2026-12-12"
        let shown = ShownReminder(identifier: yesterday, body: "Genesis 4–6 and Psalms 1–5", named: nil)
        let untold: [[Int: [SectionHeader]]] = [[:], [970: genesis]]
        for told in untold {
            let centre = await marked([bible(), psalter()], after, sections: told, showing: [shown], older: true)
            // Either of the two it doesn't know may have been in it.
            let guess = "day 1 of The Psalms in a month and day 1 of Later"
            #expect(bodies(centre)[13] == guess)
            #expect(words(centre) == [yesterday: guess])
            centre.older = false
            await ReadingReminderScheduler.correct(plans: after, sections: [970: genesis, 971: psalms], now: at(9),
                                                   calendar: calendar, in: centre)
            #expect(bodies(centre)[13] == "Today: Psalms 1–5")
            #expect(bodies(centre)[14] == "Genesis 7–9 and Psalms 1–5")
            #expect(words(centre) == [yesterday: "Today: Psalms 1–5"])
            #expect(centre.reworded.last?.names.words == nil)
        }
    }

    /// The app finds the day's first reading itself, so a tap isn't lost on
    /// Home.
    @Test func aDayTheWidgetCanOnlyNumberStillSaysWhichDayToOpen() async throws {
        let centre = await marked([bible()], [bibleRead()], sections: [:])
        let next = try #require(centre.waiting["reading-reminder-2026-12-14"] ?? nil)
        #expect(next.body == "Today: day 3 of 30")
        let opening = try #require(ReadingReminderScheduler.opening(from: ReadingReminderScheduler.userInfo(of: next)))
        #expect(opening == next.opening)
        #expect(opening.planID == "1")
        #expect(opening.sourceID == 970)
        #expect(opening.day == 2)
        #expect(opening.unitID == nil)
        // An older version's, which had only the portion.
        let old = ReadingReminderScheduler.opening(from: [
            ReadingReminderScheduler.planKey: "1", ReadingReminderScheduler.sourceKey: 970,
            ReadingReminderScheduler.titleKey: "The Holy Bible", ReadingReminderScheduler.sectionKey: 3,
            ReadingReminderScheduler.unitKey: 1003,
        ])
        #expect(old?.unitID == 1003)
        #expect(old?.day == nil)
    }

    /// "Genesis 1" is in "Genesis 12", and isn't what it names.
    @Test func anOlderReminderIsNotTakenToNameAChapterThatBeginsLikeItsOwn() async {
        func chapter(_ id: String, first: Int, done: Int = 0) -> ReadingPlan {
            ReadingPlan(id: id, name: "Plan \(id)", sourceID: 970, title: "The Holy Bible", first: first, count: 10,
                        days: 10, readDays: Set(0..<done), started: .distantPast, lastDone: done > 0 ? at(9) : nil,
                        lastDay: done > 0 ? done - 1 : nil)
        }
        let shown = ShownReminder(identifier: today, body: "Genesis 2 and Genesis 12", named: nil)
        let after = [chapter("1", first: 0, done: 2), chapter("2", first: 0), chapter("3", first: 11)]
        #expect(words(await marked([], after, showing: [shown])) == [today: "Today: Genesis 12"])
    }

    @Test func aReminderSaysWhichPlansItNames() throws {
        let works = [970: genesis, 971: psalms]
        let one = try #require(ReadingReminderSchedule.reminders(
            plans: [bible()], sections: works, minutes: 420, now: at(6), calendar: calendar).first)
        let info = ReadingReminderScheduler.userInfo(of: one)
        #expect(ReadingReminderScheduler.names(from: info) == one.names)
        #expect(one.parts.map(\.planID) == [bible().id])
        #expect(ReadingReminderScheduler.opening(from: info) == one.opening)
        let several = try #require(ReadingReminderSchedule.reminders(
            plans: [bible(), psalter()], sections: works, minutes: 420, now: at(6), calendar: calendar).first)
        let both = ReadingReminderScheduler.userInfo(of: several)
        #expect(ReadingReminderScheduler.names(from: both) == several.names)
        #expect(several.parts.map(\.name) == ["Genesis 4–6", "Psalms 1–5"])
        #expect(ReadingReminderScheduler.opening(from: both) == nil)
        // As set before they said: one plan's portion does, several plans' didn't.
        let old = try #require(ReadingReminderScheduler.names(from: [ReadingReminderScheduler.planKey: "1"])).parts
        #expect(old.map(\.planID) == ["1"])
        #expect(ReadingReminderScheduler.names(from: [:]) == nil)
    }

    @Test func theWidgetsMirrorNamesAWorksSections() {
        let mirror = WidgetMirror(sectionTitles: [5: ["Of God", ""], 6: ["Alone"]], sectionIDs: [5: [50, 51]])
        #expect(mirror.sections == [5: [SectionHeader(id: 50, title: "Of God", unitNumber: nil),
                                        SectionHeader(id: 51, title: nil, unitNumber: nil)]])
    }

    @Test func portionsWithoutNumbersSayHowManyMore() {
        #expect(ReadingReminderSchedule.portionName(PortionTitle(titles: ["A", "B", "C"], portion: 0..<3))
            == "A and 2 more sections")
        #expect(ReadingReminderSchedule.portionName(PortionTitle(titles: ["A", "B"], portion: 0..<2))
            == "A and the next section")
        #expect(ReadingReminderSchedule.list(["A", "B", "C"]) == "A, B and C")
    }

    @Test func theTimeIsReadAsFlutterWritesIt() {
        #expect(!ReadingReminderSettings.isEnabled(suite.defaults))
        #expect(ReadingReminderSettings.minutes(suite.defaults) == 420)
        suite.defaults.set(true, forKey: "reading_reminder")
        suite.defaults.set(21 * 60 + 15, forKey: "reading_reminder_minutes")
        #expect(ReadingReminderSettings.isEnabled(suite.defaults))
        #expect(ReadingReminderSettings.minutes(suite.defaults) == 1275)
    }
}

/// A notification centre that only keeps lists.
private final class FakeReminderCentre: ReminderCentre, @unchecked Sendable {
    /// What waits, by identifier; nil for one put there by hand.
    var waiting: [String: ReadingReminder?]
    var pending: Set<String> { Set(waiting.keys) }
    /// What shows: the words, and the plans named where it says.
    var showing: [String: ShownReminder]
    var delivered: Set<String> { Set(showing.keys) }
    var removed: Set<String> = []
    /// Those showing that were put up again.
    var reworded: [ReadingReminder] = []
    /// Those waiting are from a version that didn't say which plans they name.
    var older = false

    init(pending: Set<String> = [], delivered: Set<String> = []) {
        waiting = Dictionary(uniqueKeysWithValues: pending.map { ($0, ReadingReminder?.none) })
        showing = Dictionary(uniqueKeysWithValues: delivered.map {
            ($0, ShownReminder(identifier: $0, body: "", named: nil))
        })
    }

    func pendingRequests() async -> [(reminder: ShownReminder, fireDate: DateComponents?)] {
        waiting.map { identifier, set in
            (ShownReminder(identifier: identifier, body: set?.body ?? "", named: older ? nil : set?.names), set?.fireDate)
        }
    }
    func deliveredReminders() async -> [ShownReminder] { Array(showing.values) }
    func removePending(_ identifiers: [String]) {
        removed.formUnion(identifiers)
        for identifier in identifiers { waiting.removeValue(forKey: identifier) }
    }
    func removeDelivered(_ identifiers: [String]) {
        for identifier in identifiers { showing.removeValue(forKey: identifier) }
    }
    func add(_ reminder: ReadingReminder) async { waiting[reminder.identifier] = .some(reminder) }
    /// As the system does: one waiting with the identifier is replaced too.
    func reword(_ reminder: ReadingReminder) async {
        waiting.removeValue(forKey: reminder.identifier)
        showing[reminder.identifier] = ShownReminder(identifier: reminder.identifier, body: reminder.body,
                                                     named: reminder.names)
        reworded.append(reminder)
    }
}
