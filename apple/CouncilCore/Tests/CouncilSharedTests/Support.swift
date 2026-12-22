import CoreFoundation
import Foundation

/// A throwaway `UserDefaults` suite, removed with its file when the test
/// lets go of it (as CouncilCoreTests' `ScratchDefaults`).
final class ScratchDefaults {
    let name = "CouncilSharedTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name)!
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
        CFPreferencesAppSynchronize(name as CFString)
        try? FileManager.default.removeItem(
            at: URL.libraryDirectory.appending(path: "Preferences/\(name).plist", directoryHint: .notDirectory))
    }
}

/// A Gregorian calendar in a fixed time zone, so the tests mean the same
/// wherever they run.
func calendar(_ zone: String = "Europe/London") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0,
          in calendar: Calendar = calendar()) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

func day(_ year: Int, _ month: Int, _ day: Int) -> Int {
    CalendarDay.number(year: year, month: month, day: day)
}

@testable import CouncilShared
