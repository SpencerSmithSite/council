import Foundation
import os
#if canImport(UserNotifications)
import UserNotifications
#endif

/// The daily reading-plan reminder: whether it is on and when it comes.
///
/// Stored as the Flutter app stores it (lib/src/services/reading_reminders.dart):
/// `reading_reminder` (a bool, off until the reader turns it on) and
/// `reading_reminder_minutes` (minutes after midnight, 7:00 unless changed).
public enum ReadingReminderSettings {
    public static let enabledKey = "reading_reminder"
    public static let minutesKey = "reading_reminder_minutes"
    /// 7:00 in the morning.
    public static let defaultMinutes = 7 * 60

    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    /// Minutes after midnight, kept within the day.
    public static func minutes(_ defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: minutesKey) != nil else { return defaultMinutes }
        return min(max(defaults.integer(forKey: minutesKey), 0), 24 * 60 - 1)
    }
}

/// One day's reminder: when it comes, what it says, which plans it is of, and
/// what a tap opens.
public struct ReadingReminder: Sendable, Hashable {
    /// What a tap opens: the one plan's portion, at its first section.
    public struct Opening: Sendable, Hashable {
        public let planID: String
        public let sourceID: Int
        /// The work's title, for the reader.
        public let title: String
        /// The portion's first section, as an index in the work's running
        /// order, and that section's content unit, for the reader to open at.
        /// Nil in a reminder a widget reworded without knowing the work: the
        /// app then finds `day`'s reading in the library.
        public let section: Int?
        public let unitID: Int?
        /// The plan's day; nil in a reminder an older version set.
        public let day: Int?

        public init(planID: String, sourceID: Int, title: String, section: Int?, unitID: Int?, day: Int? = nil) {
            self.planID = planID
            self.sourceID = sourceID
            self.title = title
            self.section = section
            self.unitID = unitID
            self.day = day
        }
    }

    /// One plan in it: which of the plan's days is due, where that starts in
    /// the work, and what it is called. All but the day are nil where only the
    /// app can tell, which is never so in a reminder the app sets.
    struct Part: Sendable, Hashable {
        /// The day in a reminder that doesn't say which.
        static let anyDay = -1

        let planID: String
        let day: Int
        var section: Int?
        var unitID: Int?
        var name: String?
    }

    /// The plans it names. One the version before this set didn't say, and has
    /// only its `words` until they can be told from those; till then `parts`
    /// are every plan it may have named, and that guess is never taken for
    /// what it did name.
    struct Names: Sendable, Hashable {
        var parts: [Part] = []
        var words: String?
    }

    /// The calendar day and time it comes, in the reader's calendar.
    public let fireDate: DateComponents
    public let title: String
    public let body: String
    /// The portion to open, or nil when several plans are due that day:
    /// then a tap opens Home, which lists them all.
    public let opening: Opening?
    /// The plans it names. One due that day whose work isn't installed isn't
    /// among them.
    let names: Names
    var parts: [Part] { names.parts }

    /// Unique per day, so the day's reminder can be replaced or withdrawn.
    public var identifier: String {
        String(format: "%@%04d-%02d-%02d", ReadingReminderSchedule.identifierPrefix,
               fireDate.year ?? 0, fireDate.month ?? 0, fireDate.day ?? 0)
    }
}

/// A reminder in Notification Centre: its identifier and words, and the plans
/// it names where it says.
public struct ShownReminder: Sendable, Hashable {
    let identifier: String
    let body: String
    let named: ReadingReminder.Names?
}

extension ReadingPlan {
    /// The day a reminder on `date` names, or nil when there is none to
    /// name: the plan is finished, or that day is already read. Gone by the
    /// date, it is `date`'s own day (`day(on:)`), so a day read ahead isn't
    /// reminded of. Self-paced, it is the first day not yet read, unless a
    /// day was already marked read on `date`; a missed day's reading waits
    /// for the next reminder. Flutter's `ReadingPlan.reminderDay`.
    public func reminderDay(on date: Date, calendar: Calendar = .current) -> Int? {
        guard let day = day(on: date, calendar: calendar), !isRead(day) else { return nil }
        if !byDate && read(on: date, calendar: calendar) { return nil }
        return day
    }
}

/// The reminders to schedule: one a day at the reader's time, for the days
/// ahead (`daysAhead`), each naming the portion due then.
///
/// Scheduled as single notifications rather than one that repeats, because a
/// repeating notification can't change what it says from day to day. The app
/// schedules the days ahead again whenever it opens and whenever a plan
/// changes, so the text follows the reader; someone who doesn't open the app
/// for a week stops being reminded, which is kinder than nagging.
public enum ReadingReminderSchedule {
    public static let daysAhead = 7
    public static let identifierPrefix = "reading-reminder-"

    /// - Parameters:
    ///   - sections: each plan's work's sections, by source id. A plan whose
    ///     work isn't installed has none, and isn't reminded of.
    ///   - minutes: the time of day, in minutes after midnight.
    ///   - schedules: the reading calendars by id ("mcheyne"), for plans that
    ///     follow one; such a plan is left out when its calendar isn't given.
    public static func reminders(plans: [ReadingPlan], sections: [Int: [SectionHeader]], minutes: Int,
                                 schedules: [String: ReadingSchedule] = [:],
                                 now: Date = .now, calendar: Calendar = .current) -> [ReadingReminder] {
        let today = calendar.startOfDay(for: now)
        var out: [ReadingReminder] = []
        for offset in 0..<daysAhead {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                  fire > now
            else { continue }
            if let due = reminder(at: fire, plans: plans, sections: sections, schedules: schedules,
                                  calendar: calendar) {
                out.append(due)
            }
        }
        return out
    }

    /// The reminder the app sets for `fire`, or nil when no plan it can name
    /// has a reading due that day.
    static func reminder(at fire: Date, plans: [ReadingPlan], sections: [Int: [SectionHeader]],
                         schedules: [String: ReadingSchedule], calendar: Calendar) -> ReadingReminder? {
        var due: [(plan: ReadingPlan, part: ReadingReminder.Part)] = []
        for plan in plans {
            guard let day = plan.reminderDay(on: fire, calendar: calendar),
                  let part = portion(dayOf: plan, day, sections: sections, schedules: schedules)
            else { continue }
            due.append((plan, part))
        }
        return reminder(at: fire, due: due, calendar: calendar)
    }

    /// What is left of the reminder the app set for `fire`, once a day has
    /// been marked; nil when nothing is. Only the plans it `named` count:
    /// another may be due whose work isn't installed, which the app doesn't
    /// remind of.
    ///
    /// The app writes down what is in each work a moment after it sets the
    /// reminders, so `sections` may not have one of them yet. Its reading then
    /// keeps the name the app gave it, and if the reader has since moved on to
    /// another day, that day goes by its number: the reminder neither loses a
    /// plan nor names what has been read.
    static func reminderLeft(at fire: Date, plans: [ReadingPlan], named: ReadingReminder.Names,
                             sections: [Int: [SectionHeader]], schedules: [String: ReadingSchedule],
                             now: Date, calendar: Calendar) -> ReadingReminder? {
        let names = told(named, on: fire, plans: plans, sections: sections, schedules: schedules, now: now,
                         calendar: calendar)
        return left(at: fire, plans: plans, names: names, sections: sections, schedules: schedules,
                    calendar: calendar) { plan, _ in plan.reminderDay(on: fire, calendar: calendar) }
    }

    private static func left(at fire: Date, plans: [ReadingPlan], names: ReadingReminder.Names,
                             sections: [Int: [SectionHeader]], schedules: [String: ReadingSchedule],
                             calendar: Calendar,
                             dueDay: (ReadingPlan, ReadingReminder.Part) -> Int?) -> ReadingReminder? {
        var due: [(plan: ReadingPlan, part: ReadingReminder.Part)] = []
        for plan in plans {
            guard let given = names.parts.first(where: { $0.planID == plan.id }), let day = dueDay(plan, given)
            else { continue }
            let known = portion(dayOf: plan, day, sections: sections, schedules: schedules)
            due.append((plan, known ?? (given.day == day ? given : ReadingReminder.Part(planID: plan.id, day: day))))
        }
        return reminder(at: fire, due: due, words: names.words, calendar: calendar)
    }

    /// `names`, told from the words of the version before's reminder for `date`
    /// where they are all there is. Any reading in those that `sections` can't
    /// account for may be any plan's, and then every plan counts for now,
    /// rather than one still due be lost.
    private static func told(_ names: ReadingReminder.Names, on date: Date, plans: [ReadingPlan],
                             sections: [Int: [SectionHeader]], schedules: [String: ReadingSchedule],
                             now: Date, calendar: Calendar) -> ReadingReminder.Names {
        guard let said = names.words else { return names }
        let today = "Today: "
        let words = said.hasPrefix(today) ? String(said.dropFirst(today.count)) : said
        // At the reader's own pace, the day it was for is the next one, or the
        // one just read; or, where its words couldn't be told from before, one
        // read since.
        for since in [false, true] {
            let found = plans.compactMap { plan -> ReadingReminder.Part? in
                var days: [Int] = []
                if !plan.byDate, plan.read(on: now, calendar: calendar), let last = plan.lastDay { days.append(last) }
                if let next = plan.day(on: date, calendar: calendar) { days.append(next) }
                if !plan.byDate, since { days += plan.readDays.sorted(by: >).prefix(daysAhead) }
                for day in days {
                    if let part = portion(dayOf: plan, day, sections: sections, schedules: schedules),
                       let name = part.name, Self.names(words, name) { return part }
                }
                return nil
            }
            if !found.isEmpty, list(found.compactMap(\.name)) == words { return .init(parts: found) }
        }
        return .init(parts: plans.map { ReadingReminder.Part(planID: $0.id, day: ReadingReminder.Part.anyDay) },
                     words: said)
    }

    /// Whether `name` is one of those `list` joined into `words`: "Genesis 1"
    /// isn't in "Genesis 12".
    private static func names(_ words: String, _ name: String) -> Bool {
        let pattern = "(^|, | and )" + NSRegularExpression.escapedPattern(for: name) + "($|, | and )"
        return words.range(of: pattern, options: .regularExpression) != nil
    }

    /// Day `day` of `plan` as a reminder names it, or nil without its work's
    /// sections or its calendar.
    private static func portion(dayOf plan: ReadingPlan, _ day: Int, sections: [Int: [SectionHeader]],
                             schedules: [String: ReadingSchedule]) -> ReadingReminder.Part? {
        guard let work = sections[plan.sourceID] else { return nil }
        let titles = work.map(\.title)
        let readings = plan.readings(day, titles: titles, schedule: plan.schedule.flatMap { schedules[$0] })
        guard let first = readings.first, readings.allSatisfy({ $0.sections.upperBound <= work.count })
        else { return nil }
        // A calendar's day is a few readings, named one by one
        // ("Genesis 1, Matthew 1, Ezra 1 and Acts 1"); a stretch's is
        // one portion.
        let name = plan.schedule != nil
            ? list(readings.map { $0.label ?? "" })
            : portionName(PortionTitle(titles: titles, portion: first.sections))
        let start = first.sections.lowerBound
        return ReadingReminder.Part(planID: plan.id, day: day, section: start, unitID: work[start].id, name: name)
    }

    /// `words` are the version before's, still to be told from.
    private static func reminder(at fire: Date, due: [(plan: ReadingPlan, part: ReadingReminder.Part)],
                                 words: String? = nil, calendar: Calendar) -> ReadingReminder? {
        guard let (plan, part) = due.first else { return nil }
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let names = ReadingReminder.Names(parts: due.map(\.part), words: words)
        guard due.count == 1 else {
            let named = due.map { $0.part.name ?? "day \($0.part.day + 1) of \($0.plan.name)" }
            return ReadingReminder(fireDate: components, title: "Today’s reading", body: list(named),
                                   opening: nil, names: names)
        }
        let opening = ReadingReminder.Opening(planID: plan.id, sourceID: plan.sourceID, title: plan.title,
                                              section: part.section, unitID: part.unitID, day: part.day)
        let name = part.name ?? "day \(part.day + 1) of \(plan.days)"
        return ReadingReminder(fireDate: components, title: plan.name, body: "Today: \(name)",
                               opening: opening, names: names)
    }

    /// Whether any plan's reading for `now`'s day is still to do, so a
    /// reminder already shown for it should stay.
    public static func isUnread(_ plans: [ReadingPlan], on now: Date = .now, calendar: Calendar = .current) -> Bool {
        plans.contains { $0.reminderDay(on: now, calendar: calendar) != nil }
    }

    /// What is left of a reminder already showing, or nil when it should go.
    /// Each plan it named stays in it until the day it named is read. Going by
    /// the date, an earlier day can have been caught up on while today's waits,
    /// and that day's reminder goes; at the reader's own pace, an earlier one
    /// still names the reading that is next. Another plan still to be read is
    /// no reason to keep it.
    public static func stillShown(_ reminder: ShownReminder, plans: [ReadingPlan], sections: [Int: [SectionHeader]],
                                  schedules: [String: ReadingSchedule] = [:], now: Date = .now,
                                  calendar: Calendar = .current) -> ReadingReminder? {
        let date = reminder.identifier.dropFirst(identifierPrefix.count).split(separator: "-").compactMap { Int($0) }
        guard date.count == 3,
              let shown = calendar.date(from: DateComponents(year: date[0], month: date[1], day: date[2]))
        else { return nil }
        let names = told(reminder.named ?? .init(words: reminder.body), on: shown, plans: plans, sections: sections,
                         schedules: schedules, now: now, calendar: calendar)
        let its = plans.filter { plan in names.parts.contains { $0.planID == plan.id } }
        guard isUnread(its, on: now, calendar: calendar) else { return nil }
        return left(at: shown, plans: its, names: names, sections: sections, schedules: schedules,
                    calendar: calendar) { plan, part in
            let day = plan.reminderDay(on: plan.byDate ? shown : now, calendar: calendar)
            return part.day == ReadingReminder.Part.anyDay || part.day == day ? day : nil
        }
    }

    /// "Genesis 4–6", or "Chapter I. Of the Holy Scripture and 2 more".
    static func portionName(_ title: PortionTitle) -> String {
        switch title.more {
        case 0: title.title
        case 1: "\(title.title) and the next section"
        default: "\(title.title) and \(title.more) more sections"
        }
    }

    /// "Genesis 4–6 and Psalms 12"; "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

/// What the reminder is for, or whether and when the next one comes, for the
/// line under the switch. The switch sits in Settings beside the catechism
/// and the devotional, so without the line it reads as a reminder of those
/// too; and on with nothing to say it looks broken.
public enum ReadingReminderOutlook: Sendable, Hashable {
    /// Off, with a plan to remind of.
    case off
    /// On or off, no plan has a day left to read, so no reminder will come.
    case noPlan
    /// The plans' works aren't installed, so their days can't be named.
    case workMissing
    /// Every day ahead has been read already.
    case nothingDue
    case next(Date)

    /// - Parameters:
    ///   - reminders: what `ReadingReminderSchedule.reminders` gave.
    ///   - installed: the source ids of the plans' works that are installed.
    public init(reminders: [ReadingReminder], plans: [ReadingPlan], installed: Set<Int>,
                calendar: Calendar = .current) {
        if let next = reminders.first.flatMap({ calendar.date(from: $0.fireDate) }) {
            self = .next(next)
        } else {
            let going = plans.filter { !$0.isFinished }
            if going.isEmpty {
                self = .noPlan
            } else {
                self = going.contains { installed.contains($0.sourceID) } ? .nothingDue : .workMissing
            }
        }
    }

    /// The outlook while the reminder is off.
    public static func whenOff(plans: [ReadingPlan]) -> Self {
        plans.contains { !$0.isFinished } ? .off : .noPlan
    }

    /// What to say under the switch, or nil when there is nothing to add to
    /// the time shown there: the reminder comes today. Flutter's
    /// `ReadingReminderOutlook.line`, word for word.
    public func line(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        switch self {
        case .off: return "Reminds you of the day’s reading in your reading plan."
        case .noPlan: return "Reminds you of the day’s reading in a reading plan. Begin a plan on Home first."
        case .workMissing: return "Install your reading plan’s work again to be reminded of it."
        case .nothingDue: return "You’ve read ahead. The reminder comes back when a day is unread."
        case .next(let date):
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                               to: calendar.startOfDay(for: date)).day ?? 0
            if days <= 0 { return nil }
            if days == 1 { return "The next reminder comes tomorrow." }
            var weekday = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            weekday = weekday.weekday(.wide)
            return "The next reminder comes on \(date.formatted(weekday))."
        }
    }
}

/// Where reminders wait and show: the system's notification centre, or a
/// test's stand-in.
protocol ReminderCentre: Sendable {
    /// The notifications waiting, each with the day and time it comes where
    /// it has them.
    func pendingRequests() async -> [(reminder: ShownReminder, fireDate: DateComponents?)]
    /// Those showing.
    func deliveredReminders() async -> [ShownReminder]
    func removePending(_ identifiers: [String])
    func removeDelivered(_ identifiers: [String])
    func add(_ reminder: ReadingReminder) async
    /// Puts `reminder` over the one showing with its identifier, quietly. It
    /// would also replace one waiting with that identifier.
    func reword(_ reminder: ReadingReminder) async
}

#if canImport(UserNotifications)
/// Puts the reminders in Notification Centre, replacing those it put there
/// before.
public enum ReadingReminderScheduler {
    /// Keys in a reminder's `userInfo`, for the tap.
    public static let planKey = "planId"
    public static let sourceKey = "sourceId"
    public static let titleKey = "title"
    public static let sectionKey = "section"
    public static let unitKey = "unitId"
    /// And the plans it names, for `correct`: each with its id and these.
    static let plansKey = "plans"
    static let dayKey = "day"
    static let nameKey = "name"
    /// An older version's words, where which plans it named is still a guess.
    static let wordsKey = "words"

    /// Asks to show notifications, the first time; true when allowed.
    public static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    /// Whether the reader has turned Council's notifications off in Settings.
    public static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    /// Replaces the pending reminders with `reminders` (none clears them).
    /// One already shown is left as `stillShown` says
    /// (`ReadingReminderSchedule.stillShown`): as it is, naming fewer plans, or
    /// taken away.
    ///
    /// One at a time, in the order asked: working out the days ahead takes a
    /// moment, and a set begun before the reader turned the reminder off could
    /// otherwise be put up after it was cleared away.
    @MainActor
    public static func replace(with reminders: [ReadingReminder],
                               stillShown: @escaping @Sendable (ShownReminder) -> ReadingReminder?) async {
        let previous = replacing
        let task = Task { @MainActor in
            await previous?.value
            let enabled = ReadingReminderSettings.isEnabled()
            await put(enabled ? reminders : [], stillShown: { enabled ? stillShown($0) : nil },
                      in: SystemReminderCentre())
        }
        replacing = task
        await task.value
    }

    @MainActor private static var replacing: Task<Void, Never>?

    /// A day's reminder is put over the one already waiting for that day
    /// (the same identifier replaces it) rather than taken away first:
    /// taking away happens in the background, after the call returns, and is
    /// kept to the days no longer wanted so that it can't meet a new one.
    static func put(_ reminders: [ReadingReminder], stillShown: @Sendable (ShownReminder) -> ReadingReminder?,
                    in centre: some ReminderCentre) async {
        let wanted = Set(reminders.map(\.identifier))
        let stale = await centre.pendingRequests().map(\.reminder.identifier)
            .filter { isReminder($0) && !wanted.contains($0) }
        if !stale.isEmpty { centre.removePending(stale) }
        await tidy(waiting: wanted, stillShown: stillShown, in: centre)
        for reminder in reminders { await centre.add(reminder) }
    }

    /// Leaves each reminder showing as `stillShown` says. One of a day whose
    /// reminder is still `waiting`, the reader having moved it to later, goes
    /// instead of being worded again: that would replace the one waiting, which
    /// says the same.
    private static func tidy(waiting: Set<String>, stillShown: @Sendable (ShownReminder) -> ReadingReminder?,
                             in centre: some ReminderCentre) async {
        var done: [String] = []
        for shown in await centre.deliveredReminders() where isReminder(shown.identifier) {
            guard let left = stillShown(shown) else {
                done.append(shown.identifier)
                continue
            }
            if left.body == shown.body { continue }
            if waiting.contains(shown.identifier) {
                done.append(shown.identifier)
            } else {
                await centre.reword(left)
            }
        }
        if !done.isEmpty { centre.removeDelivered(done) }
    }

    /// Brings the reminders into line with a day marked read on a widget. The
    /// app does this for itself whenever it is running or comes forward
    /// (`replace`), but the widget marks a day while Council is closed, and
    /// the reader would be told that day, and at their own pace on each
    /// morning after, to read what they have read.
    ///
    /// Reads the shared plans and the works' sections as the app last wrote
    /// them (`WidgetMirror`), since the widget has no library to ask.
    @MainActor
    public static func followWidgetMark() async {
        let previous = replacing
        let task = Task { @MainActor in
            await previous?.value
            // Read here, after any mark before this one has been followed.
            let plans = ReadingPlanStore(defaults: AppGroup.defaults).plans()
            var schedules: [String: ReadingSchedule] = [:]
            for id in Set(plans.compactMap(\.schedule)) { schedules[id] = ReadingSchedule.bundled(id) }
            await correct(plans: plans, sections: WidgetMirror.load().sections, schedules: schedules,
                          in: SystemReminderCentre())
        }
        replacing = task
        await task.value
    }

    /// Puts right the reminders already waiting, and adds none: one with
    /// nothing left to read is taken away, and the others are worded again
    /// for the same day and time. The days ahead, the time and whether the
    /// reminder is on stay the app's to decide.
    ///
    /// Each is worded from the plans it named when the app set it
    /// (`ReadingReminderSchedule.reminderLeft`), and so is one already showing,
    /// which goes once they are read (`ReadingReminderSchedule.stillShown`).
    static func correct(plans: [ReadingPlan], sections: [Int: [SectionHeader]],
                        schedules: [String: ReadingSchedule] = [:], now: Date = .now,
                        calendar: Calendar = .current, in centre: some ReminderCentre) async {
        var done: [String] = []
        var reworded: [ReadingReminder] = []
        var waiting: Set<String> = []
        for (waits, fireDate) in await centre.pendingRequests() where isReminder(waits.identifier) {
            guard let fire = fireDate.flatMap({ calendar.date(from: $0) }) else { continue }
            if let reminder = ReadingReminderSchedule.reminderLeft(
                at: fire, plans: plans, named: waits.named ?? .init(words: waits.body), sections: sections,
                schedules: schedules, now: now, calendar: calendar) {
                reworded.append(reminder)
                waiting.insert(waits.identifier)
            } else {
                done.append(waits.identifier)
            }
        }
        if !done.isEmpty { centre.removePending(done) }
        await tidy(waiting: waiting, stillShown: {
            ReadingReminderSchedule.stillShown($0, plans: plans, sections: sections, schedules: schedules, now: now,
                                               calendar: calendar)
        }, in: centre)
        for reminder in reworded { await centre.add(reminder) }
    }

    /// What a tapped reminder opens, from its `userInfo`; nil for Home.
    public static func opening(from userInfo: [AnyHashable: Any]) -> ReadingReminder.Opening? {
        guard let plan = userInfo[planKey] as? String, let source = userInfo[sourceKey] as? Int,
              let title = userInfo[titleKey] as? String
        else { return nil }
        let section = userInfo[sectionKey] as? Int, unit = userInfo[unitKey] as? Int
        let day = names(from: userInfo)?.parts.first.map(\.day).flatMap { $0 < 0 ? nil : $0 }
        guard unit != nil || day != nil else { return nil }
        return .init(planID: plan, sourceID: source, title: title, section: section, unitID: unit, day: day)
    }

    /// What a reminder carries: the plans it names, and what a tap on it opens.
    static func userInfo(of reminder: ReadingReminder) -> [String: Any] {
        var info: [String: Any] = [plansKey: reminder.parts.map { part in
            var named: [String: Any] = [planKey: part.planID, dayKey: part.day]
            named[sectionKey] = part.section
            named[unitKey] = part.unitID
            named[nameKey] = part.name
            return named
        }]
        info[wordsKey] = reminder.names.words
        if let opening = reminder.opening {
            info[planKey] = opening.planID
            info[sourceKey] = opening.sourceID
            info[titleKey] = opening.title
            info[sectionKey] = opening.section
            info[unitKey] = opening.unitID
        }
        return info
    }

    /// The plans a reminder names, from its `userInfo`; nil where it doesn't
    /// say. The version before this wrote down only a single plan's portion.
    static func names(from userInfo: [AnyHashable: Any]) -> ReadingReminder.Names? {
        guard let named = userInfo[plansKey] as? [[String: Any]] else {
            return (userInfo[planKey] as? String).map {
                .init(parts: [ReadingReminder.Part(planID: $0, day: ReadingReminder.Part.anyDay)])
            }
        }
        let parts = named.compactMap { part -> ReadingReminder.Part? in
            guard let id = part[planKey] as? String, let day = part[dayKey] as? Int else { return nil }
            return ReadingReminder.Part(planID: id, day: day, section: part[sectionKey] as? Int,
                                        unitID: part[unitKey] as? Int, name: part[nameKey] as? String)
        }
        return .init(parts: parts, words: userInfo[wordsKey] as? String)
    }

    /// Whether a notification is one of these reminders.
    public static func isReminder(_ identifier: String) -> Bool {
        identifier.hasPrefix(ReadingReminderSchedule.identifierPrefix)
    }
}

struct SystemReminderCentre: ReminderCentre {
    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Reminders")
    private var centre: UNUserNotificationCenter { .current() }

    func pendingRequests() async -> [(reminder: ShownReminder, fireDate: DateComponents?)] {
        await centre.pendingNotificationRequests().map {
            (Self.reminder($0), ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents)
        }
    }

    func deliveredReminders() async -> [ShownReminder] {
        await centre.deliveredNotifications().map { Self.reminder($0.request) }
    }

    private static func reminder(_ request: UNNotificationRequest) -> ShownReminder {
        ShownReminder(identifier: request.identifier, body: request.content.body,
                      named: ReadingReminderScheduler.names(from: request.content.userInfo))
    }

    func removePending(_ identifiers: [String]) {
        centre.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(_ identifiers: [String]) {
        centre.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func add(_ reminder: ReadingReminder) async {
        let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireDate, repeats: false)
        await add(reminder, trigger: trigger, quietly: false)
    }

    func reword(_ reminder: ReadingReminder) async {
        await add(reminder, trigger: nil, quietly: true)
    }

    private func add(_ reminder: ReadingReminder, trigger: UNNotificationTrigger?, quietly: Bool) async {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = quietly ? nil : .default
        content.interruptionLevel = quietly ? .passive : .active
        content.threadIdentifier = "reading-plans"
        content.userInfo = ReadingReminderScheduler.userInfo(of: reminder)
        do {
            try await centre.add(UNNotificationRequest(identifier: reminder.identifier, content: content,
                                                       trigger: trigger))
        } catch {
            Self.logger.error("Reminder not scheduled: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
