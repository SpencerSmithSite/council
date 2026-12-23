// apple/PLAN.md, Phase 7: what the native app takes over from a Flutter
// install it replaces. Same bundle id, so the data is already on the device;
// this finds it and makes it this app's.

import Foundation
import os

/// Where a Flutter install of Council kept what the native app carries over.
///
/// On iPhone and iPad the native app is installed over the Flutter one into
/// the same app container, so the library is already where this app looks,
/// and the preferences are the `flutter.`-prefixed keys of this app's own
/// `UserDefaults`. On the Mac the Flutter app was sandboxed
/// (macos/Runner/Release.entitlements) and this one is not, so everything of
/// Flutter's is inside `~/Library/Containers/<bundle id>/Data`, where the
/// sandbox redirected its home directory.
public struct FlutterInstall: Sendable {
    /// Flutter's `getApplicationSupportDirectory()`: the corpus, `packs/` and
    /// `council_user.db`.
    public var supportDirectory: URL
    /// The preferences file, when Flutter's preferences aren't in this app's
    /// own `UserDefaults` (the Mac's container). Nil reads the `flutter.` keys
    /// from the defaults the migration writes to.
    public var preferencesFile: URL?
    /// Where flutter_gemma kept downloaded models.
    public var modelDirectories: [URL]
    /// `flutter_secure_storage`'s items: its default service, in the
    /// data-protection keychain on both platforms (see `KeychainSecretStore`).
    public var secrets: any SecretStore

    public init(supportDirectory: URL, preferencesFile: URL?, modelDirectories: [URL], secrets: any SecretStore) {
        self.supportDirectory = supportDirectory
        self.preferencesFile = preferencesFile
        self.modelDirectories = modelDirectories
        self.secrets = secrets
    }

    /// The install this device would have, given this app's own
    /// Application Support directory (`AppModel.supportDirectory`).
    ///
    /// Paths follow path_provider_foundation 2.6.0 (Application Support as is
    /// on iOS, plus the bundle id on macOS) and flutter_gemma 1.4.2's
    /// `_getDocumentsDirectory` (Documents on iOS; `flutter_gemma/` in
    /// Application Support on macOS, with Documents as its legacy location).
    public static func current(supportDirectory: URL,
                               bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "site.spencersmith.council")
        -> FlutterInstall {
        let secrets = KeychainSecretStore(service: KeychainSecretStore.flutterService, usesDataProtectionKeychain: true)
        #if os(macOS)
        let container = URL.homeDirectory.appending(path: "Library/Containers/\(bundleIdentifier)/Data",
                                                    directoryHint: .isDirectory)
        let support = container.appending(path: "Library/Application Support/\(bundleIdentifier)",
                                          directoryHint: .isDirectory)
        return FlutterInstall(
            supportDirectory: support,
            preferencesFile: container.appending(path: "Library/Preferences/\(bundleIdentifier).plist"),
            modelDirectories: [support.appending(path: "flutter_gemma", directoryHint: .isDirectory),
                               container.appending(path: "Documents", directoryHint: .isDirectory)],
            secrets: secrets)
        #else
        return FlutterInstall(supportDirectory: supportDirectory, preferencesFile: nil,
                              modelDirectories: [URL.documentsDirectory], secrets: secrets)
        #endif
    }
}

/// Carries a Flutter install's preferences, cloud keys, library and old model
/// files over to this app, once.
///
/// In two halves, because they have to run at different moments:
///
/// - `migrateSettings()`, synchronous and quick: the preferences and the cloud
///   keys. Run it before anything reads `UserDefaults` (the theme, the reading
///   style and the onboarding gate all read it as the app starts), so the
///   first frame is already in the reader's theme.
/// - `migrateFiles()`: the Mac's copy of the library out of the container,
///   and deleting flutter_gemma's models. Run it off the main actor, before
///   the onboarding gate's library check and before anything opens the corpus
///   or the user database.
///
/// Each step is recorded in `completedStepsKey` when it is finished and is
/// never run again, so a reader who changes or resets a setting afterwards
/// never has it brought back. A step that couldn't finish (a locked iPhone's
/// Keychain, a container macOS wouldn't open) stays unrecorded and is tried at
/// the next launch.
///
/// Flutter's own copies are left as they are: its `flutter.` keys, its
/// Keychain items and, on the Mac, its container. They cost almost nothing,
/// and nothing reads them once their step is recorded.
public struct FlutterMigration {
    public enum Step: String, CaseIterable, Sendable {
        case preferences, keychain, files, models
    }

    /// What a run found that the reader should be told about.
    public struct Outcome: Equatable, Sendable {
        public enum LibraryProblem: Equatable, Sendable {
            /// The Flutter app's container is there but macOS wouldn't let
            /// this app read it.
            case unreadable
            /// Reading worked and copying didn't.
            case copyFailed(String)
            /// The reader has written in this app, and the Flutter library
            /// holds notes, highlights or chats that aren't in it. Both stay
            /// where they are; `skip(.files)` is the reader's answer that this
            /// app's are the ones to go on with.
            case separateNotes
        }

        public var library: LibraryProblem?
        /// The provider whose key the Flutter app was using and that couldn't
        /// be read, so the reader has to enter it again.
        public var keyToReenter: CloudProvider?
        /// Bytes of flutter_gemma models deleted. MLX can't read them.
        public var removedModelBytes: Int64 = 0

        public init(library: LibraryProblem? = nil, keyToReenter: CloudProvider? = nil, removedModelBytes: Int64 = 0) {
            self.library = library
            self.keyToReenter = keyToReenter
            self.removedModelBytes = removedModelBytes
        }

        public mutating func merge(_ other: Outcome) {
            library = other.library ?? library
            keyToReenter = other.keyToReenter ?? keyToReenter
            removedModelBytes += other.removedModelBytes
        }
    }

    /// The steps finished, as an array of `Step` raw values.
    public static let completedStepsKey = "flutter_migration_done"
    /// Set while the library copy is part done, so a copy cut short is redone
    /// rather than mistaken for this app's own library.
    static let copyInProgressKey = "flutter_migration_copying"

    /// The preferences carried over: every key the Flutter app wrote that this
    /// app reads, under the same name and encoding. Left out on purpose:
    /// `recently_viewed` (Flutter deletes it itself) and the legacy theme keys
    /// `dark_mode` and `theme_choice`, which `legacyTheme` turns into
    /// `theme_mode` and `theme_id` as Dart's `SettingsService` reads them.
    public static let carriedKeys: Set<String> = [
        ThemePreferenceKeys.mode,
        ThemePreferenceKeys.themeID,
        ThemePreferenceKeys.quietAccent,
        RecentReadingStore.key,
        ReaderPreferences.Key.fontSize,
        AppSettings.showCitationsKey,
        AppSettings.autoCheckUpdatesKey,
        InferenceSettings.Key.hasOnboarded,
        BookmarkStore.key,
        ShelfStore.pinnedKey,
        ShelfStore.starredKey,
        ShelfStore.collapsedKey,
        ShelfStore.arrangedKey,
        InferenceSettings.Key.backend,
        InferenceSettings.Key.ollamaHost,
        InferenceSettings.Key.ollamaModel,
        InferenceSettings.Key.cloudProvider,
        InferenceSettings.Key.cloudModel,
        InferenceSettings.Key.customBaseURL,
        InferenceSettings.Key.customModel,
        InferenceSettings.Key.localModel,
    ]
    /// Per-work reading positions, `reading_position_<source id>`.
    public static let carriedKeyPrefix = "reading_position_"

    /// The library's files and folders in Application Support, both apps'
    /// names. The two databases take their SQLite sidecars with them.
    ///
    /// The user database is last. Once it is in place everything else is, so
    /// a copy cut short never leaves the reader's notes there to be mistaken
    /// for ones written since.
    static let libraryItems = [CorpusConstants.databaseFileName, CorpusConstants.stampFileName,
                               PackService.workspaceDirectoryName, UserDatabase.fileName]
    /// Where the copy is made, before any of this app's files are touched.
    static let stagingDirectoryName = "flutter-library-copy"
    /// Where a user database that can't be read is moved, rather than deleted.
    static let unreadableDirectoryPrefix = "unreadable-notes-"
    static let sqliteSidecars = ["-wal", "-shm", "-journal"]

    /// Every model file the Flutter app ever offered (lib/src/services/
    /// inference/local_model_backend.dart and its history): the LiteRT-LM
    /// builds of the four Qwen 3 models, and the MediaPipe `.task` files of
    /// the models before them. Named rather than matched by extension, so
    /// nothing else in Documents is touched.
    public static let flutterModelFiles: Set<String> = [
        "qwen3_0_6b_mixed_int4.litertlm",
        "Qwen3_1.7B.litertlm",
        "qwen3_4b_instruct_2507_mixed_int4.litertlm",
        "qwen3_8b_mixed_int4.litertlm",
        "gemma3-1b-it-q4.task",
        "gemma3-270m-it-q8.task",
        "Qwen2.5-0.5B-Instruct_multi-prefill-seq_q8_ekv1280.task",
    ]

    public let install: FlutterInstall
    /// This app's Application Support directory.
    public let supportDirectory: URL
    public let defaults: UserDefaults
    /// This app's cloud keys.
    public let secrets: any SecretStore

    /// Called each time the Flutter preferences are read; tests count reads.
    var onPreferencesRead: () -> Void = {}

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Migration")

    public init(install: FlutterInstall, supportDirectory: URL, defaults: UserDefaults = .standard,
                secrets: any SecretStore = KeychainSecretStore()) {
        self.install = install
        self.supportDirectory = supportDirectory
        self.defaults = defaults
        self.secrets = secrets
    }

    public var completedSteps: Set<Step> {
        Set((defaults.stringArray(forKey: Self.completedStepsKey) ?? []).compactMap(Step.init(rawValue:)))
    }

    /// Records `step` as finished without running it: the reader's "Start
    /// Fresh" when the old library can't be read.
    public func skip(_ step: Step) {
        complete(step)
    }

    private func complete(_ step: Step) {
        let done = completedSteps.union([step]).map(\.rawValue).sorted()
        defaults.set(done, forKey: Self.completedStepsKey)
    }

    // MARK: - Settings

    /// The preferences, then the cloud keys. Quick and synchronous: see the
    /// type's documentation for when to call it.
    public func migrateSettings() -> Outcome {
        var outcome = Outcome()
        let done = completedSteps
        // Both steps finished: don't touch the container again, which logs
        // an error each launch for a build that can't read it.
        if done.contains(.preferences) && done.contains(.keychain) { return outcome }
        // Read once: the key step needs the backend and provider the reader
        // had in Flutter, whatever this app's defaults hold by then.
        let flutter = flutterPreferences()
        if !done.contains(.preferences) {
            switch flutter {
            case .found(let preferences):
                carry(preferences)
                complete(.preferences)
            case .absent:
                complete(.preferences)
            case .unreadable:
                outcome.library = .unreadable
            }
        }
        if !done.contains(.keychain) {
            switch flutter {
            case .found(let preferences):
                if let key = migrateKeys(usingProvider: preferences) { outcome.keyToReenter = key }
            case .absent:
                complete(.keychain)
            case .unreadable:
                // Which key was in use is in the preferences we couldn't
                // read; try again with them next launch.
                break
            }
        }
        return outcome
    }

    enum PreferenceRead {
        /// Keys without the `flutter.` prefix.
        case found([String: Any])
        case absent
        case unreadable
    }

    func flutterPreferences() -> PreferenceRead {
        onPreferencesRead()
        let prefixed: [String: Any]
        if let file = install.preferencesFile {
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                if Self.isMissing(error) { return .absent }
                Self.logger.error("Flutter preferences unreadable: \(String(describing: error), privacy: .public)")
                return .unreadable
            }
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                Self.logger.error("Flutter preferences aren't a property list; leaving them")
                return .absent
            }
            prefixed = plist
        } else {
            prefixed = defaults.dictionaryRepresentation()
        }
        let prefix = FlutterPreferences.keyPrefix
        var preferences: [String: Any] = [:]
        for (key, value) in prefixed where key.hasPrefix(prefix) {
            preferences[String(key.dropFirst(prefix.count))] = value
        }
        return preferences.isEmpty ? .absent : .found(preferences)
    }

    /// Copies each carried key this app hasn't set itself. "Not set" rather
    /// than overwriting, because the one thing that can have written a key
    /// before this runs is this app, deliberately: the onboarding gate copies
    /// `has_onboarded` from Flutter's flag as it starts.
    func carry(_ preferences: [String: Any]) {
        for (key, value) in preferences
        where Self.carriedKeys.contains(key) || key.hasPrefix(Self.carriedKeyPrefix) {
            guard defaults.object(forKey: key) == nil else { continue }
            defaults.set(value, forKey: key)
        }
        let legacy = Self.legacyTheme(preferences)
        if defaults.object(forKey: ThemePreferenceKeys.mode) == nil, let mode = legacy.mode {
            defaults.set(mode, forKey: ThemePreferenceKeys.mode)
        }
        if defaults.object(forKey: ThemePreferenceKeys.themeID) == nil, let id = legacy.themeID {
            defaults.set(id, forKey: ThemePreferenceKeys.themeID)
        }
    }

    /// `SettingsService.getThemeMode` and `getThemeId` for an install that
    /// still has only the keys before them: `theme_choice`, whose
    /// `catppuccinMocha` was a dark theme and is now the `catppuccin` palette,
    /// and before that the `dark_mode` bool.
    static func legacyTheme(_ preferences: [String: Any]) -> (mode: String?, themeID: String?) {
        let choice = preferences["theme_choice"] as? String
        var mode = preferences[ThemePreferenceKeys.mode] as? String
        if mode == nil {
            if let choice {
                mode = switch choice {
                case "light", "dark": choice
                case "catppuccinMocha": "dark"
                default: "system"
                }
            } else if let dark = preferences["dark_mode"] as? Bool {
                mode = dark ? "dark" : "light"
            }
        }
        var themeID = preferences[ThemePreferenceKeys.themeID] as? String
        if themeID == nil, choice == "catppuccinMocha" {
            themeID = "catppuccin"
        }
        return (mode, themeID)
    }

    /// Re-saves every provider's Flutter key under this app's service, unless
    /// this app already has one for it. Returns the provider the reader was
    /// using when its key couldn't be read at all, or can't be told to be for
    /// the server at the saved address (`customKey(from:for:unplaced:)`).
    ///
    /// On the Mac the read fails outright: the Flutter app's items are in the
    /// data-protection keychain, which this unsandboxed app has no entitlement
    /// for (`errSecMissingEntitlement`). That is the case to tell the reader
    /// about, but only for the provider they had chosen: the other keys were
    /// never being used. On iOS a read fails only while the device is locked
    /// (the items are `WhenUnlocked`), and the step waits for the next launch.
    func migrateKeys(usingProvider preferences: [String: Any]) -> CloudProvider? {
        let inUse = (preferences[InferenceSettings.Key.backend] as? String) == InferenceBackendID.cloud.rawValue
            ? CloudProvider(id: (preferences[InferenceSettings.Key.cloudProvider] as? String) ?? "")
            : nil
        var unreadable: [CloudProvider] = []
        var strayed: [CloudProvider] = []
        for provider in CloudProvider.allCases {
            if let saved = try? secrets.secret(for: provider.id), !saved.isEmpty { continue }
            let key: String?
            do {
                key = try install.secrets.secret(for: KeychainSecretStore.flutterAccount(for: provider))
            } catch {
                Self.logger.error("Flutter key for \(provider.id, privacy: .public) unreadable: \(String(describing: error), privacy: .public)")
                unreadable.append(provider)
                continue
            }
            guard let key, !key.isEmpty else { continue }
            do {
                if provider == .custom {
                    // For the address it was used with. With none there is
                    // nowhere it could go.
                    let address = preferences[InferenceSettings.Key.customBaseURL] as? String ?? ""
                    guard CloudProvider.customOrigin(address) != nil else { continue }
                    let isUnplaced = preferences[Self.customKeyUnplaced] as? Bool ?? false
                    guard let own = Self.customKey(from: key, for: address, unplaced: isUnplaced) else {
                        strayed.append(provider)
                        continue
                    }
                    try secrets.setCustomKey(own, at: address)
                } else {
                    try secrets.setAPIKey(key, for: provider)
                }
            } catch {
                Self.logger.error("Couldn't save the \(provider.id, privacy: .public) key: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        if !unreadable.isEmpty, Self.retriesUnreadableKeys { return nil }
        complete(.keychain)
        return inUse.flatMap { (unreadable + strayed).contains($0) ? $0 : nil }
    }

    /// Flutter's `_customKeyUnplacedKey`: a key saved without its server may be
    /// there that no address is known for.
    static let customKeyUnplaced = "cloud_custom_key_unplaced"

    /// The key in `stored` if it is for the server at `address`, and nil when
    /// it was entered for another or that isn't known.
    ///
    /// Flutter's address is an ordinary preference and can be ahead of the key,
    /// or behind it. Saving the key for whatever address is there would send
    /// one service's key to another. A key saved alone is from before the
    /// server was kept with it, when the address was the one it was for, unless
    /// Flutter has since marked it as belonging to none.
    private static func customKey(from stored: String, for address: String, unplaced: Bool) -> String? {
        guard let bound = CustomKey(stored: stored) else { return unplaced ? nil : stored }
        return bound.origin == CloudProvider.customOrigin(address) ? bound.key : nil
    }

    /// Whether an unreadable Flutter key is worth trying again next launch:
    /// on iOS it means a locked device, on the Mac a keychain this app can
    /// never open.
    static var retriesUnreadableKeys: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    // MARK: - Files

    /// The Mac's library copy, then the old models. Touches the disk: run it
    /// off the main actor, and before anything opens the corpus or the user
    /// database (see the type's documentation).
    public func migrateFiles() -> Outcome {
        var outcome = Outcome()
        let done = completedSteps
        if !done.contains(.files) {
            if let problem = copyLibrary() {
                outcome.library = problem
            } else {
                complete(.files)
            }
        }
        if !done.contains(.models) {
            let (removed, finished) = removeFlutterModels()
            outcome.removedModelBytes = removed
            if finished { complete(.models) }
        }
        return outcome
    }

    /// Copies the Flutter app's library into this app's Application Support,
    /// replacing what this app has there, when the two are different places
    /// (the Mac). Returns what the reader has to be told, or nil when the step
    /// is finished.
    ///
    /// Copies only a Flutter library that holds the reader's own data, since
    /// one with nothing of the reader's in it is only the corpus, which this
    /// app installs itself. And never over what the reader has written in this
    /// app: that stays, and when Flutter's library holds writing that isn't
    /// here the reader is told of both, at every launch until they've
    /// answered. Two databases are not merged. A user database that is there
    /// and can't be read counts as neither empty nor full: on either side it
    /// is reported, not taken for nothing.
    ///
    /// Everything is copied beside this app's files first, and checked, and
    /// then moved into place, so a copy that fails (a full disk, say) changes
    /// nothing. The moves are quick, but an app closed during them finishes at
    /// the next launch.
    func copyLibrary() -> Outcome.LibraryProblem? {
        let source = install.supportDirectory
        guard source.standardizedFileURL != supportDirectory.standardizedFileURL else { return nil }
        let fm = FileManager.default
        let present: Set<String>
        do {
            present = Set(try fm.contentsOfDirectory(atPath: source.path))
        } catch {
            if Self.isMissing(error) { return nil }
            Self.logger.error("Flutter library unreadable: \(String(describing: error), privacy: .public)")
            return .unreadable
        }
        // At every try, not only the first: it is about to replace something.
        let theirs = ExistingInstall.ownWriting(in: source)
        if theirs == .unknown {
            Self.logger.error("Flutter's user database can't be read")
            return .unreadable
        }
        let resuming = defaults.bool(forKey: Self.copyInProgressKey)
        guard resuming || ExistingInstall.hasReaderData(in: source) else { return nil }

        let own = ExistingInstall.ownWriting(in: supportDirectory)
        let collections = ExistingInstall.hasCollections(in: supportDirectory)
        var items = Self.libraryItems
        var separate = false
        switch own {
        case .present:
            // Also how it looks when a copy cut short had got as far as
            // bringing Flutter's: then nothing of it is missing.
            separate = ExistingInstall.hasWriting(in: source, missingFrom: supportDirectory)
            items = resuming && !collections ? Self.libraryItems.filter { $0 != UserDatabase.fileName } : []
            Self.logger.notice("Keeping what has been written in this app; writing only in Flutter's: \(separate)")
        case .absent:
            // Collections downloaded here since are worth keeping; a corpus
            // half brought over is not.
            if collections && !resuming { items = theirs == .present ? [UserDatabase.fileName] : [] }
        case .unknown:
            // Only a copy cut short explains it. Otherwise it is this app's
            // own, and nothing says it can be spared.
            guard resuming else {
                Self.logger.error("This app's user database can't be read; not replacing it")
                return .copyFailed("the notes and chats already in this version couldn't be read, so nothing was replaced.")
            }
        }

        if items.isEmpty {
            defaults.removeObject(forKey: Self.copyInProgressKey)
            return separate ? .separateNotes : nil
        }

        let staging = supportDirectory.appending(path: Self.stagingDirectoryName, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        do {
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for item in items {
                for name in Self.files(of: item) where present.contains(name) {
                    // copyItem clones on APFS, so the corpus costs no space
                    // until one copy changes.
                    try fm.copyItem(at: source.appending(path: name), to: staging.appending(path: name))
                }
            }
            guard ExistingInstall.ownWriting(in: staging) != .unknown else {
                Self.logger.error("The copy of Flutter's user database can't be read")
                return .copyFailed("the copy couldn't be read, so nothing was replaced.")
            }
            defaults.set(true, forKey: Self.copyInProgressKey)
            if own == .unknown { try setAsideUserDatabase() }
            for item in items where present.contains(item) {
                // This app's own are removed even when Flutter's has none: a
                // WAL left beside a replaced database would be replayed into
                // it.
                for name in Self.files(of: item) {
                    let target = supportDirectory.appending(path: name)
                    if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                }
                // The sidecars first, so the database is never there without
                // the last of what was written to it.
                for name in Self.files(of: item).reversed() where present.contains(name) {
                    try fm.moveItem(at: staging.appending(path: name), to: supportDirectory.appending(path: name))
                }
            }
        } catch {
            Self.logger.error("Copying the Flutter library failed: \(String(describing: error), privacy: .public)")
            return .copyFailed(error.localizedDescription)
        }
        defaults.removeObject(forKey: Self.copyInProgressKey)
        return separate ? .separateNotes : nil
    }

    /// Puts this app's unreadable user database out of the way with its
    /// sidecars, into a folder of their own under the names they had, so that
    /// they can still be opened together.
    ///
    /// All of them are copied before any is removed, so there is never a moment
    /// when only some are in either place. If the copying fails, nothing here
    /// has changed; if the removing does, the folder is whole, and stays.
    func setAsideUserDatabase() throws {
        let fm = FileManager.default
        let folder = supportDirectory.appending(
            path: "\(Self.unreadableDirectoryPrefix)\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = Self.files(of: UserDatabase.fileName).filter {
            fm.fileExists(atPath: supportDirectory.appending(path: $0).path)
        }
        do {
            for name in names {
                // A clone on APFS, so this takes no room.
                try fm.copyItem(at: supportDirectory.appending(path: name), to: folder.appending(path: name))
            }
        } catch {
            // Only copies are in it, the originals being where they were.
            try? fm.removeItem(at: folder)
            throw error
        }
        do {
            for name in names { try fm.removeItem(at: supportDirectory.appending(path: name)) }
        } catch {
            Self.logger.error("Set aside in \(folder.lastPathComponent, privacy: .public), but not all of it could be removed")
            throw error
        }
    }

    /// `item`, and its sidecars if it is a database.
    private static func files(of item: String) -> [String] {
        [item] + (item.hasSuffix(".db") ? sqliteSidecars.map { item + $0 } : [])
    }

    /// Deletes flutter_gemma's models. Returns the bytes freed, and whether
    /// every model directory could be looked in (the Mac's are in the
    /// container, which may not open).
    func removeFlutterModels() -> (removed: Int64, finished: Bool) {
        let fm = FileManager.default
        var removed: Int64 = 0
        var finished = true
        for directory in install.modelDirectories {
            let names: [String]
            do {
                names = try fm.contentsOfDirectory(atPath: directory.path)
            } catch {
                if !Self.isMissing(error) { finished = false }
                continue
            }
            for name in names where Self.flutterModelFiles.contains(name) {
                let file = directory.appending(path: name)
                let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
                do {
                    try fm.removeItem(at: file)
                    removed += size
                } catch {
                    Self.logger.error("Couldn't delete \(name, privacy: .public): \(String(describing: error), privacy: .public)")
                    finished = false
                }
            }
        }
        return (removed, finished)
    }

    /// Whether `error` means the file isn't there, as opposed to being there
    /// and unreadable.
    static func isMissing(_ error: any Error) -> Bool {
        var error: NSError? = error as NSError
        while let current = error {
            switch (current.domain, current.code) {
            case (NSCocoaErrorDomain, NSFileReadNoSuchFileError), (NSCocoaErrorDomain, NSFileNoSuchFileError),
                 (NSPOSIXErrorDomain, Int(ENOENT)):
                return true
            default:
                error = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return false
    }
}
