import Foundation

/// The App Group the app and its widget extension share: the reading plans,
/// the reading log, and what the widgets show that only the app can work out
/// (`WidgetMirror`).
///
/// iOS names it `group.site.spencersmith.council`; macOS prefixes the team
/// id instead (`Y2Q5JVG8X5.site.spencersmith.council`), the form a Developer
/// ID app can use without a provisioning profile naming it. Each bundle says
/// which in its Info.plist under `CouncilAppGroup` (project.yml sets it per
/// SDK), so this code never spells either.
public enum AppGroup {
    /// The Info.plist key holding the group's identifier.
    public static let infoKey = "CouncilAppGroup"

    /// The group's identifier, or nil where the bundle names none (the
    /// package's tests, a build without the entitlement).
    public static let identifier: String? = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String,
              !name.isEmpty, !name.hasPrefix("$(")
        else { return nil }
        return name
    }()

    /// Whether this process can reach the group's container: the bundle
    /// names a group and is signed with it.
    public static var isAvailable: Bool {
        guard let identifier else { return false }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil
    }

    /// The shared preferences, or the app's own where there is no group, so
    /// an unsigned build still keeps its plans (only the widgets go without).
    public nonisolated(unsafe) static let defaults: UserDefaults = {
        guard isAvailable, let identifier, let shared = UserDefaults(suiteName: identifier) else {
            return .standard
        }
        return shared
    }()

    /// Copies `keys` from the app's own preferences into the shared ones
    /// where the shared ones lack them: the reading plans that the app kept
    /// to itself before the widgets came, carried over once. The app's copy
    /// is left alone, so an older build installed over this one still finds
    /// the plans it knew.
    public static func adopt(_ keys: [String], from own: UserDefaults = .standard,
                             into shared: UserDefaults = defaults) {
        guard own !== shared else { return }
        for key in keys where shared.object(forKey: key) == nil {
            if let value = own.object(forKey: key) { shared.set(value, forKey: key) }
        }
    }

    /// Runs `body` holding a lock the app and the widget extension share
    /// (an advisory `flock` on a file in the group's container), so a read,
    /// change and write of the shared preferences by one process never
    /// interleaves with another's. `defaults` is brought up to date with
    /// what the other process wrote before `body` reads, and what `body`
    /// wrote is handed on before the lock goes, since preferences are
    /// otherwise passed between processes in their own time. Without a group
    /// it locks a file in the process's own temporary folder, which still
    /// orders its own threads. Calls must not nest.
    ///
    /// Should the lock itself fail (the file can't be opened, or `flock`
    /// errs), `body` runs anyway: refusing would throw away the reader's
    /// mark for a race that needs two writers in the same instant.
    public static func withLock<T>(_ defaults: UserDefaults? = nil, _ body: () throws -> T) rethrows -> T {
        let descriptor = open(lockPath, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        defer { if descriptor >= 0 { close(descriptor) } }
        var locked = false
        if descriptor >= 0 {
            var result: Int32
            repeat { result = flock(descriptor, LOCK_EX) } while result != 0 && errno == EINTR
            locked = result == 0
        }
        defer { if locked { flock(descriptor, LOCK_UN) } }
        defaults?.synchronize()
        defer { defaults?.synchronize() }
        return try body()
    }

    private static let lockPath: String = {
        let folder = identifier.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        } ?? FileManager.default.temporaryDirectory
        return folder.appendingPathComponent("shared-preferences.lock").path
    }()

    /// The name of the Darwin notification either side posts after writing
    /// the shared preferences, so the other reads them again: the widget
    /// marking a day read while the app is open on the Mac's desktop.
    public static let changedNotification = "site.spencersmith.council.shared-changed"

    /// Tells the other process that the shared preferences changed.
    public static func postChanged() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(changedNotification as CFString),
                                             nil, nil, true)
    }
}
