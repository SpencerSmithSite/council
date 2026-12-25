// TEMPORARY (issue 330): runs the app's own reminder code against the real
// notification centre of an iPhone simulator and prints what it holds.
import SwiftUI
import UserNotifications

struct SectionHeader: Sendable, Hashable { let id: Int; let title: String?; let unitNumber: Int? }

final class Hear: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async
        -> UNNotificationPresentationOptions {
        print("PROBE willPresent \(n.request.identifier) at \(Date.now)"); return [.banner, .list, .sound]
    }
}

@MainActor enum Run {
    static let hear = Hear()
    static let center = UNUserNotificationCenter.current()
    static func pending(_ l: String) async {
        let p = await center.pendingNotificationRequests()
        let next = p.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.min()
        print("PROBE \(l): pending \(p.count) \(p.map(\.identifier).sorted()) next \(next.map { "\($0)" } ?? "none")")
    }
    static func delivered(_ l: String) async {
        print("PROBE \(l): delivered \(await center.deliveredNotifications().map(\.request.identifier))")
    }
    static func go() async {
        setvbuf(stdout, nil, _IONBF, 0)
        center.delegate = hear
        let ok = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
        print("PROBE authorised \(ok ?? false), scheduler says \(await ReadingReminderScheduler.requestAuthorization())")
        UserDefaults.standard.set(true, forKey: ReadingReminderSettings.enabledKey)
        let work = (1...90).map { SectionHeader(id: 1000 + $0, title: "Genesis \($0)", unitNumber: nil) }
        let plan = ReadingPlan(id: "1", name: "The Bible in a year", sourceID: 970, title: "The Holy Bible",
                               first: 0, count: 90, days: 30)
        func due(_ m: Int, _ plans: [ReadingPlan]) -> [ReadingReminder] {
            ReadingReminderSchedule.reminders(plans: plans, sections: [970: work], minutes: m)
        }
        let t = Date.now.addingTimeInterval(100)
        let c = Calendar.current.dateComponents([.hour, .minute], from: t)
        let m = c.hour! * 60 + c.minute!
        print("PROBE now \(Date.now), reminder set for \(c.hour!):\(c.minute!)")
        await ReadingReminderScheduler.replace(with: due(m, []), unreadToday: false)
        await pending("no plan")
        await ReadingReminderScheduler.replace(with: due(m, [plan]), unreadToday: ReadingReminderSchedule.isUnread([plan]))
        await pending("one plan, first time")
        var least = 7, leastSettled = 7
        for _ in 0..<40 {
            await ReadingReminderScheduler.replace(with: due(m, [plan]), unreadToday: ReadingReminderSchedule.isUnread([plan]))
            least = min(least, await center.pendingNotificationRequests().count)
        }
        for _ in 0..<10 {
            await ReadingReminderScheduler.replace(with: due(m, [plan]), unreadToday: ReadingReminderSchedule.isUnread([plan]))
            try? await Task.sleep(for: .milliseconds(700))
            leastSettled = min(leastSettled, await center.pendingNotificationRequests().count)
        }
        print("PROBE replaced 50 times: fewest pending \(least), settled \(leastSettled)")
        await pending("after replacing")
        let left = Calendar.current.date(bySettingHour: c.hour!, minute: c.minute!, second: 0, of: .now)!.timeIntervalSinceNow
        try? await Task.sleep(for: .seconds(max(left, 0) + 8))
        await delivered("after the time")
        await ReadingReminderScheduler.replace(with: due(m, [plan]), unreadToday: ReadingReminderSchedule.isUnread([plan]))
        try? await Task.sleep(for: .seconds(2))
        await delivered("Council in front again, nothing read")
        print("PROBE done")
        exit(0)
    }
}

@main struct ProbeApp: App {
    var body: some Scene { WindowGroup { Text("Probe").task { await Run.go() } } }
}
