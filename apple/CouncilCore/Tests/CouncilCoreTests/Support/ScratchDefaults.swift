import CoreFoundation
import Foundation

/// A throwaway `UserDefaults` suite, removed along with its file when the
/// test lets go of it.
///
/// `removePersistentDomain(forName:)` alone empties the suite but leaves its
/// plist in Library/Preferences, so every run of the tests used to add about
/// a hundred empty plists to the developer's preferences folder. Here the
/// domain is emptied, flushed, and then its file is deleted; once the flush
/// has landed, nothing is pending to write it back. Every suite the tests
/// make comes from here, named `CouncilCoreTests-<UUID>`, so a leak is easy
/// to spot.
final class ScratchDefaults {
    let name = "CouncilCoreTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init(_ values: [String: Any] = [:]) {
        defaults = UserDefaults(suiteName: name)!
        for (key, value) in values { defaults.set(value, forKey: key) }
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
        CFPreferencesAppSynchronize(name as CFString)
        try? FileManager.default.removeItem(at: Self.file(name))
    }

    /// Where a suite's plist is kept: Library/Preferences in the home
    /// directory for `swift test`, the app's container in a simulator.
    static func file(_ name: String) -> URL {
        URL.libraryDirectory.appending(path: "Preferences/\(name).plist", directoryHint: .notDirectory)
    }
}
