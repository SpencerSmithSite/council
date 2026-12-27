import Foundation
import Testing
@testable import CouncilCore

/// The daily reading-plan reminder: which days get one, what it says and
/// what a tap opens. test/reading_reminders_test.dart checks the same cases.
@Suite struct ReadingReminderTests {
    let suite = ScratchDefaults()

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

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
        await ReadingReminderScheduler.put(reminders, staysShown: {
            ReadingReminderSchedule.staysShown($0, plans: [plan], now: now, calendar: calendar)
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
        await ReadingReminderScheduler.put([], staysShown: { _ in false }, in: centre)
        #expect(centre.pending == ["something-else"])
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
    var pending: Set<String>
    var delivered: Set<String>
    var removed: Set<String> = []

    init(pending: Set<String> = [], delivered: Set<String> = []) {
        self.pending = pending
        self.delivered = delivered
    }

    func pendingIdentifiers() async -> [String] { Array(pending) }
    func deliveredIdentifiers() async -> [String] { Array(delivered) }
    func removePending(_ identifiers: [String]) {
        removed.formUnion(identifiers)
        pending.subtract(identifiers)
    }
    func removeDelivered(_ identifiers: [String]) { delivered.subtract(identifiers) }
    func add(_ reminder: ReadingReminder) async { pending.insert(reminder.identifier) }
}
