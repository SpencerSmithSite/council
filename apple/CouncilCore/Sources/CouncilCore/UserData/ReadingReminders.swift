import Foundation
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

/// One day's reminder: when it comes, what it says, and what a tap opens.
public struct ReadingReminder: Sendable, Hashable {
    /// What a tap opens: the one plan's portion, at its first section.
    public struct Opening: Sendable, Hashable {
        public let planID: String
        public let sourceID: Int
        /// The work's title, for the reader.
        public let title: String
        /// The portion's first section, as an index in the work's running order.
        public let section: Int
        /// That section's content unit, for the reader to open at.
        public let unitID: Int

        public init(planID: String, sourceID: Int, title: String, section: Int, unitID: Int) {
            self.planID = planID
            self.sourceID = sourceID
            self.title = title
            self.section = section
            self.unitID = unitID
        }
    }

    /// The calendar day and time it comes, in the reader's calendar.
    public let fireDate: DateComponents
    public let title: String
    public let body: String
    /// The portion to open, or nil when several plans are due that day:
    /// then a tap opens Home, which lists them all.
    public let opening: Opening?

    /// Unique per day, so the day's reminder can be replaced or withdrawn.
    public var identifier: String {
        String(format: "%@%04d-%02d-%02d", ReadingReminderSchedule.identifierPrefix,
               fireDate.year ?? 0, fireDate.month ?? 0, fireDate.day ?? 0)
    }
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
            var due: [(plan: ReadingPlan, section: Int, name: String, unitID: Int)] = []
            for plan in plans {
                guard let work = sections[plan.sourceID], let day = plan.reminderDay(on: fire, calendar: calendar)
                else { continue }
                let titles = work.map(\.title)
                let readings = plan.readings(day, titles: titles, schedule: plan.schedule.flatMap { schedules[$0] })
                guard let first = readings.first, readings.allSatisfy({ $0.sections.upperBound <= work.count })
                else { continue }
                // A calendar's day is a few readings, named one by one
                // ("Genesis 1, Matthew 1, Ezra 1 and Acts 1"); a stretch's is
                // one portion.
                let name = plan.schedule != nil
                    ? list(readings.map { $0.label ?? "" })
                    : portionName(PortionTitle(titles: titles, portion: first.sections))
                due.append((plan, first.sections.lowerBound, name, work[first.sections.lowerBound].id))
            }
            guard let first = due.first else { continue }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            if due.count == 1 {
                out.append(ReadingReminder(
                    fireDate: components, title: first.plan.name, body: "Today: \(first.name)",
                    opening: .init(planID: first.plan.id, sourceID: first.plan.sourceID,
                                   title: first.plan.title, section: first.section,
                                   unitID: first.unitID)))
            } else {
                out.append(ReadingReminder(fireDate: components, title: "Today’s reading",
                                           body: list(due.map(\.name)), opening: nil))
            }
        }
        return out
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
    /// When none is due today any already shown are taken away, since the
    /// day's reading they named has been done.
    ///
    /// One at a time, in the order asked: working out the days ahead takes a
    /// moment, and a set begun before the reader turned the reminder off could
    /// otherwise be put up after it was cleared away.
    @MainActor
    public static func replace(with reminders: [ReadingReminder], now: Date = .now,
                               calendar: Calendar = .current) async {
        let previous = replacing
        let task = Task { @MainActor in
            await previous?.value
            await put(ReadingReminderSettings.isEnabled() ? reminders : [], now: now, calendar: calendar)
        }
        replacing = task
        await task.value
    }

    @MainActor private static var replacing: Task<Void, Never>?

    private static func put(_ reminders: [ReadingReminder], now: Date, calendar: Calendar) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(ReadingReminderSchedule.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let todayDue = reminders.contains { reminder in
            calendar.date(from: reminder.fireDate).map { calendar.isDate($0, inSameDayAs: now) } ?? false
        }
        if !todayDue {
            let shown = await center.deliveredNotifications()
                .map(\.request.identifier).filter { $0.hasPrefix(ReadingReminderSchedule.identifierPrefix) }
            center.removeDeliveredNotifications(withIdentifiers: shown)
        }
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.threadIdentifier = "reading-plans"
            if let opening = reminder.opening {
                content.userInfo = [planKey: opening.planID, sourceKey: opening.sourceID,
                                    titleKey: opening.title, sectionKey: opening.section,
                                    unitKey: opening.unitID]
            }
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireDate, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content,
                                                        trigger: trigger))
        }
    }

    /// What a tapped reminder opens, from its `userInfo`; nil for Home.
    public static func opening(from userInfo: [AnyHashable: Any]) -> ReadingReminder.Opening? {
        guard let plan = userInfo[planKey] as? String, let source = userInfo[sourceKey] as? Int,
              let title = userInfo[titleKey] as? String, let section = userInfo[sectionKey] as? Int,
              let unit = userInfo[unitKey] as? Int
        else { return nil }
        return .init(planID: plan, sourceID: source, title: title, section: section, unitID: unit)
    }

    /// Whether a notification is one of these reminders.
    public static func isReminder(_ identifier: String) -> Bool {
        identifier.hasPrefix(ReadingReminderSchedule.identifierPrefix)
    }
}
#endif
