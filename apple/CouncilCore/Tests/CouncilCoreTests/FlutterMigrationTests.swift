// Covers Migration/FlutterMigration.swift: a Flutter install's preferences,
// cloud keys, library and models carried over to the native app.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

@Suite final class FlutterMigrationTests {
    let root: URL
    /// This app's Application Support directory.
    let support: URL
    /// The Flutter app's, as on the Mac: somewhere else.
    let flutterSupport: URL
    let models: URL
    let scratch = ScratchDefaults()
    var defaults: UserDefaults { scratch.defaults }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "council-migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        support = root.appending(path: "native", directoryHint: .isDirectory)
        flutterSupport = root.appending(path: "flutter", directoryHint: .isDirectory)
        models = root.appending(path: "Documents", directoryHint: .isDirectory)
        for directory in [support, flutterSupport, models] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// An install laid out as on iPhone: the library in place, the preferences
    /// in this app's defaults.
    private func phone(flutterSecrets: any SecretStore = InMemorySecretStore(),
                       secrets: any SecretStore = InMemorySecretStore()) -> FlutterMigration {
        FlutterMigration(
            install: FlutterInstall(supportDirectory: support, preferencesFile: nil,
                                    modelDirectories: [models], secrets: flutterSecrets),
            supportDirectory: support, defaults: defaults, secrets: secrets)
    }

    /// An install laid out as on the Mac: everything in the container.
    private func mac(preferences: URL? = nil, flutterSecrets: any SecretStore = InMemorySecretStore(),
                     secrets: any SecretStore = InMemorySecretStore()) -> FlutterMigration {
        FlutterMigration(
            install: FlutterInstall(supportDirectory: flutterSupport,
                                    preferencesFile: preferences ?? root.appending(path: "flutter.plist"),
                                    modelDirectories: [models], secrets: flutterSecrets),
            supportDirectory: support, defaults: defaults, secrets: secrets)
    }

    private func setFlutter(_ values: [String: Any]) {
        for (key, value) in values { defaults.set(value, forKey: FlutterPreferences.defaultsKey(key)) }
    }

    private func writePlist(_ values: [String: Any]) throws -> URL {
        let file = root.appending(path: "flutter.plist")
        let prefixed = Dictionary(uniqueKeysWithValues: values.map { (FlutterPreferences.defaultsKey($0.key), $0.value) })
        try PropertyListSerialization.data(fromPropertyList: prefixed, format: .binary, options: 0).write(to: file)
        return file
    }

    // MARK: - Preferences

    @Test func carriesTheFlutterKeysUnprefixed() {
        setFlutter([
            "theme_id": "gruvbox", "theme_mode": "dark", "font_size": 1.2, "show_citations": false,
            "has_onboarded": true, "bookmarks": "[]", "shelf_pinned_sources": ["3", "7"],
            "reading_position_42": 5, "inference_backend": "ollama", "ollama_host": "http://mac.local:11434",
            "local_model": "qwen3-1.7b",
        ])
        let outcome = phone().migrateSettings()
        #expect(outcome == FlutterMigration.Outcome())
        #expect(defaults.string(forKey: "theme_id") == "gruvbox")
        #expect(defaults.string(forKey: "theme_mode") == "dark")
        #expect(defaults.double(forKey: "font_size") == 1.2)
        #expect(defaults.object(forKey: "show_citations") as? Bool == false)
        #expect(defaults.bool(forKey: "has_onboarded"))
        #expect(defaults.stringArray(forKey: "shelf_pinned_sources") == ["3", "7"])
        #expect(ReadingPositionStore(defaults: defaults).position(forSource: 42) == 5)
        #expect(InferenceSettings(defaults: defaults).storedBackend == .ollama)
        #expect(defaults.string(forKey: "ollama_host") == "http://mac.local:11434")
        #expect(defaults.string(forKey: "local_model") == "qwen3-1.7b")
        #expect(phone().completedSteps == [.preferences, .keychain])
    }

    @Test func leavesKeysThisAppDoesNotRead() {
        setFlutter(["recently_viewed": "[1,2]", "dark_mode": true, "something_else": 1])
        _ = phone().migrateSettings()
        #expect(defaults.object(forKey: "recently_viewed") == nil)
        #expect(defaults.object(forKey: "dark_mode") == nil)
        #expect(defaults.object(forKey: "something_else") == nil)
    }

    @Test func neverOverwritesWhatThisAppSet() {
        setFlutter(["has_onboarded": false, "theme_id": "nord"])
        defaults.set(true, forKey: "has_onboarded")
        _ = phone().migrateSettings()
        #expect(defaults.bool(forKey: "has_onboarded"))
        #expect(defaults.string(forKey: "theme_id") == "nord")
    }

    /// Once recorded, a setting the reader then resets stays reset.
    @Test func runsOnce() {
        setFlutter(["theme_id": "nord"])
        _ = phone().migrateSettings()
        defaults.removeObject(forKey: "theme_id")
        _ = phone().migrateSettings()
        #expect(defaults.object(forKey: "theme_id") == nil)
    }

    @Test func noFlutterInstallFinishesAtOnce() {
        #expect(phone().migrateSettings() == FlutterMigration.Outcome())
        #expect(phone().completedSteps == [.preferences, .keychain])
    }

    @Test(arguments: [
        (["theme_choice": "catppuccinMocha"], "dark", "catppuccin"),
        (["theme_choice": "light"], "light", nil),
        (["theme_choice": "sepia"], "system", nil),
        (["dark_mode": true], "dark", nil),
        (["dark_mode": false], "light", nil),
        // The string keys win over the legacy ones, as in Dart.
        (["theme_mode": "light", "theme_choice": "catppuccinMocha"], "light", "catppuccin"),
    ] as [([String: any Sendable], String?, String?)])
    func legacyThemeKeys(_ stored: [String: any Sendable], mode: String?, themeID: String?) {
        setFlutter(stored)
        _ = phone().migrateSettings()
        #expect(defaults.string(forKey: ThemePreferenceKeys.mode) == mode)
        #expect(defaults.string(forKey: ThemePreferenceKeys.themeID) == themeID)
    }

    @Test func readsTheMacContainersPreferencesFile() throws {
        let file = try writePlist(["theme_id": "dracula", "auto_check_updates": false])
        _ = mac(preferences: file).migrateSettings()
        #expect(defaults.string(forKey: "theme_id") == "dracula")
        #expect(defaults.object(forKey: "auto_check_updates") as? Bool == false)
    }

    @Test func anUnreadablePreferencesFileIsReportedAndRetried() throws {
        let file = try writePlist(["theme_id": "dracula"])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let outcome = mac(preferences: file).migrateSettings()
        #expect(outcome.library == .unreadable)
        #expect(mac(preferences: file).completedSteps.isEmpty)
        #expect(defaults.object(forKey: "theme_id") == nil)
    }

    @Test func leavesTheContainerAloneOnceSettingsAreDone() throws {
        let file = try writePlist(["theme_id": "dracula"])
        let migration = mac(preferences: file)
        _ = migration.migrateSettings()
        #expect(migration.completedSteps.isSuperset(of: [.preferences, .keychain]))
        // A later launch mustn't read the container again, which would log
        // an error each launch for a build that can't.
        var later = mac(preferences: file)
        var reads = 0
        later.onPreferencesRead = { reads += 1 }
        #expect(later.migrateSettings() == FlutterMigration.Outcome())
        #expect(reads == 0)
    }

    // MARK: - Keys

    @Test func carriesEveryProvidersKey() {
        setFlutter(["inference_backend": "cloud", "cloud_provider": "openai"])
        let flutter = InMemorySecretStore(["api_key_anthropic": "sk-ant", "api_key_openai": "sk-oai",
                                           "api_key_gemini": "old-gemini"])
        let secrets = InMemorySecretStore(["gemini": "mine"])
        let outcome = phone(flutterSecrets: flutter, secrets: secrets).migrateSettings()
        #expect(outcome.keyToReenter == nil)
        #expect(secrets.apiKey(for: .anthropic) == "sk-ant")
        #expect(secrets.apiKey(for: .openai) == "sk-oai")
        #expect(secrets.apiKey(for: .gemini) == "mine")
        #expect(secrets.apiKey(for: .xai) == "")
    }

    /// A custom service's key goes only to the server it was entered for.
    @Test(arguments: [
        ("https://a.example:443\nsk", false, true),
        ("https://b.example:443\nsk", false, false),
        ("http://a.example:80\nsk", false, false),
        // Saved alone, by a version that kept no server with it.
        ("sk", false, true),
        ("sk", true, false),
        // The mark is about a key saved alone.
        ("https://a.example:443\nsk", true, true),
    ])
    func aCustomKeyStaysWithItsServer(stored: String, unplaced: Bool, carried: Bool) {
        setFlutter(["inference_backend": "cloud", "cloud_provider": "custom",
                    "cloud_custom_url": "https://a.example/v1", "cloud_custom_key_unplaced": unplaced])
        let secrets = InMemorySecretStore()
        let migration = phone(flutterSecrets: InMemorySecretStore(["api_key_custom": stored]), secrets: secrets)
        let outcome = migration.migrateSettings()
        #expect(secrets.customKey(at: "https://a.example/v1") == (carried ? "sk" : ""))
        #expect(secrets.customKey(at: "https://b.example") == "")
        // The reader was using it, so is asked for it.
        #expect(outcome.keyToReenter == (carried ? nil : .custom))
        #expect(migration.completedSteps.contains(.keychain))
    }

    /// The Mac: the data-protection keychain refuses this app, so the key the
    /// reader was using has to be entered again.
    @Test func anUnreadableKeyInUseIsReported() throws {
        let file = try writePlist(["inference_backend": "cloud", "cloud_provider": "gemini"])
        let outcome = mac(preferences: file, flutterSecrets: RefusingSecretStore()).migrateSettings()
        #expect(outcome.keyToReenter == .gemini)
        #expect(mac(preferences: file).completedSteps.contains(.keychain))
    }

    @Test func anUnreadableKeyNotInUseIsNotReported() throws {
        let file = try writePlist(["inference_backend": "platform", "cloud_provider": "gemini"])
        let outcome = mac(preferences: file, flutterSecrets: RefusingSecretStore()).migrateSettings()
        #expect(outcome.keyToReenter == nil)
    }

    @Test func aKeyThisAppAlreadyHasIsNotAskedFor() throws {
        let file = try writePlist(["inference_backend": "cloud", "cloud_provider": "anthropic"])
        let outcome = mac(preferences: file, flutterSecrets: RefusingSecretStore(),
                          secrets: InMemorySecretStore(["anthropic": "sk"])).migrateSettings()
        #expect(outcome.keyToReenter == nil)
    }

    // MARK: - Library

    private func addNote(in directory: URL) async throws {
        let database = try UserDatabase.open(at: directory.appending(path: UserDatabase.fileName))
        try await AnnotationStore(database: database).createNote(
            contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil, body: "Grace",
            sourceTitle: nil, unitTitle: nil, reference: nil)
    }

    private func write(_ text: String, _ name: String, in directory: URL) throws {
        try Data(text.utf8).write(to: directory.appending(path: name))
    }

    private func read(_ name: String, in directory: URL) -> String? {
        (try? Data(contentsOf: directory.appending(path: name))).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func copiesTheMacLibraryOverAFreshOne() async throws {
        try await addNote(in: flutterSupport)
        try write("corpus", "theology.db", in: flutterSupport)
        try write("15", "theology.corpus-version", in: flutterSupport)
        try FileManager.default.createDirectory(at: flutterSupport.appending(path: "packs"),
                                                withIntermediateDirectories: true)
        try write("fragment", "packs/a.db.gz", in: flutterSupport)
        // What this app's first launch left: a fresh corpus mid-WAL.
        try write("fresh", "theology.db", in: support)
        try write("wal", "theology.db-wal", in: support)
        try write("shm", "theology.db-shm", in: support)

        let outcome = mac().migrateFiles()
        #expect(outcome.library == nil)
        #expect(ExistingInstall.hasReaderData(in: support))
        #expect(read("theology.db", in: support) == "corpus")
        #expect(read("theology.corpus-version", in: support) == "15")
        #expect(read("packs/a.db.gz", in: support) == "fragment")
        #expect(read("theology.db-wal", in: support) == nil)
        #expect(read("theology.db-shm", in: support) == nil)
        #expect(mac().completedSteps.contains(.files))
        // Flutter's copy stays.
        #expect(read("theology.db", in: flutterSupport) == "corpus")
    }

    @Test func neverCopiesOverThisAppsOwnLibrary() async throws {
        try await addNote(in: flutterSupport)
        try write("flutter", "theology.db", in: flutterSupport)
        try await addNote(in: support)
        try write("native", "theology.db", in: support)
        #expect(mac().migrateFiles().library == .separateNotes)
        #expect(read("theology.db", in: support) == "native")

        // Said again at each launch until the reader has answered.
        #expect(!mac().completedSteps.contains(.files))
        #expect(mac().migrateFiles().library == .separateNotes)
        mac().skip(.files)
        #expect(mac().migrateFiles().library == nil)
        #expect(read("theology.db", in: support) == "native")
    }

    /// The container wouldn't open at first, so the reader began again and
    /// downloaded a collection. Now it opens: the notes come, and the
    /// collection stays.
    @Test func notesComeOverBesideCollectionsDownloadedSince() async throws {
        try await addNote(in: flutterSupport)
        let corpus = try DatabaseQueue(path: support.appending(path: "theology.db").path)
        try await corpus.write { db in
            try db.execute(sql: "CREATE TABLE installed_collections (id TEXT); INSERT INTO installed_collections VALUES ('fathers')")
        }
        try corpus.close()
        #expect(mac().migrateFiles().library == nil)
        #expect(try await notes(in: support) == ["Grace"])
        #expect(ExistingInstall.hasCollections(in: support))
        #expect(mac().completedSteps.contains(.files))
    }

    /// Only the corpus there: nothing of the reader's to bring.
    @Test func skipsAFlutterLibraryWithNothingOfTheReaders() throws {
        try write("flutter", "theology.db", in: flutterSupport)
        try write("native", "theology.db", in: support)
        #expect(mac().migrateFiles().library == nil)
        #expect(read("theology.db", in: support) == "native")
    }

    /// A copy cut short is finished next time, even though what it already
    /// copied now looks like this app's own library.
    @Test func resumesACopyCutShort() async throws {
        try await addNote(in: flutterSupport)
        try write("flutter", "theology.db", in: flutterSupport)
        for name in FlutterMigration.sqliteSidecars.map({ UserDatabase.fileName + $0 }) + [UserDatabase.fileName]
        where FileManager.default.fileExists(atPath: flutterSupport.appending(path: name).path) {
            try FileManager.default.copyItem(at: flutterSupport.appending(path: name), to: support.appending(path: name))
        }
        defaults.set(true, forKey: FlutterMigration.copyInProgressKey)
        #expect(mac().migrateFiles().library == nil)
        #expect(read("theology.db", in: support) == "flutter")
        #expect(defaults.object(forKey: FlutterMigration.copyInProgressKey) == nil)
    }

    private func notes(in directory: URL) async throws -> [String] {
        let database = try UserDatabase.open(at: directory.appending(path: UserDatabase.fileName))
        return try await AnnotationStore(database: database).allNotes().map(\.body)
    }

    /// The first try failed, the reader carried on in this app, and the next
    /// launch tries again: what they wrote meanwhile is not replaced.
    @Test func aRetriedCopyKeepsWhatWasWrittenSince() async throws {
        try await addNote(in: flutterSupport)
        try write("flutter", "theology.db", in: flutterSupport)
        let database = try UserDatabase.open(at: support.appending(path: UserDatabase.fileName))
        try await AnnotationStore(database: database).createNote(
            contentUnitId: nil, charStart: nil, charEnd: nil, quote: nil, body: "Written since",
            sourceTitle: nil, unitTitle: nil, reference: nil)
        defaults.set(true, forKey: FlutterMigration.copyInProgressKey)
        // Nor are Flutter's notes, which aren't here, passed over in silence.
        #expect(mac().migrateFiles().library == .separateNotes)
        #expect(try await notes(in: support) == ["Written since"])
        #expect(read("theology.db", in: support) == "flutter")
        #expect(!mac().completedSteps.contains(.files))
        #expect(mac().migrateFiles().library == .separateNotes)
        #expect(try await notes(in: flutterSupport) == ["Grace"])
    }

    /// Everything there was copied, and then something in Flutter's was written
    /// on without being made anew. The reader hears of both.
    @Test(arguments: [
        "UPDATE notes SET body = 'Grace upon grace'",
        "UPDATE highlights SET colour = 'green'",
        "INSERT INTO conversation_messages (conversation_id, seq, is_user, text, created_at) VALUES (1, 1, 1, 'And hope?', '2026-12-02')",
        "UPDATE unplaced_bookmarks SET title = 'Another'",
    ])
    func writingGoneOnWithSinceTheCopyIsNotTakenForTheCopy(change: String) async throws {
        try await addNote(in: flutterSupport)
        func run(_ sql: String, in directory: URL) throws {
            let queue = try DatabaseQueue(path: directory.appending(path: UserDatabase.fileName).path)
            try queue.write { try $0.execute(sql: sql) }
            try queue.close()
        }
        try run("""
            INSERT INTO highlights (content_unit_id, char_start, char_end, colour, quote, created_at, updated_at)
              VALUES (1, 0, 4, 'yellow', 'Love', '2026-12-01', '2026-12-01');
            INSERT INTO conversations (id, title, created_at, updated_at) VALUES (1, 'Faith', '2026-12-01', '2026-12-01');
            INSERT INTO conversation_messages (conversation_id, seq, is_user, text, created_at)
              VALUES (1, 0, 1, 'What is faith?', '2026-12-01');
            INSERT INTO unplaced_bookmarks VALUES (9, 'One', 'A Work', NULL, '2026-12-01');
            """, in: flutterSupport)
        #expect(mac().migrateFiles().library == nil)
        // As far as the copy goes, and an update having moved a passage here.
        try run("UPDATE highlights SET content_unit_id = 70, char_start = 2, unplaced = 2", in: support)
        #expect(!ExistingInstall.hasWriting(in: flutterSupport, missingFrom: support))

        try run(change, in: flutterSupport)
        #expect(ExistingInstall.hasWriting(in: flutterSupport, missingFrom: support))
        for step in [false, true] {
            defaults.set(step, forKey: FlutterMigration.copyInProgressKey)
            #expect(mac().copyLibrary() == .separateNotes)
        }
        #expect(try await notes(in: support) == ["Grace"])
    }

    /// Flutter's database has become unreadable by the second try. Nothing of
    /// this app's is moved for it.
    @Test func aRetryChecksFluttersDatabaseAgain() throws {
        try write("not a database", UserDatabase.fileName, in: flutterSupport)
        try write("nor is this", UserDatabase.fileName, in: support)
        defaults.set(true, forKey: FlutterMigration.copyInProgressKey)
        #expect(mac().migrateFiles().library == .unreadable)
        #expect(read(UserDatabase.fileName, in: support) == "nor is this")
    }

    /// This app's own can't be read after a copy cut short: it is kept with
    /// its sidecars, together and under their own names, and replaced.
    @Test func anUnreadableDatabaseIsSetAsideWhole() async throws {
        try await addNote(in: flutterSupport)
        let name = UserDatabase.fileName
        func setAside() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: support.path)
                .filter { $0.hasPrefix(FlutterMigration.unreadableDirectoryPrefix) }
        }
        try write("half a database", name, in: support)
        defaults.set(true, forKey: FlutterMigration.copyInProgressKey)
        #expect(mac().migrateFiles().library == nil)
        #expect(try await notes(in: support) == ["Grace"])
        let folder = try #require(try setAside().first)
        #expect(read("\(folder)/\(name)", in: support) == "half a database")
        try FileManager.default.removeItem(at: support.appending(path: folder))

        // By hand for the sidecars, which SQLite would tidy away on looking.
        for file in [name, name + "-wal", name + "-shm"] { try write(file, file, in: support) }
        try mac().setAsideUserDatabase()
        let whole = try #require(try setAside().first)
        for file in [name, name + "-wal", name + "-shm"] {
            #expect(read("\(whole)/\(file)", in: support) == file)
            #expect(read(file, in: support) == nil)
        }
    }

    /// One of its files can't be moved out of the way. Every one of them is
    /// still where it was.
    @Test func settingAsideThatFailsPartwayLosesNothing() throws {
        let name = UserDatabase.fileName
        let files = [name, name + "-wal", name + "-shm"]
        for file in files { try write(file, file, in: support) }
        let stuck = support.appending(path: name + "-shm")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: stuck.path)
        #expect(throws: (any Error).self) { try mac().setAsideUserDatabase() }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stuck.path)
        for file in files { #expect(read(file, in: support) == file) }
        let folders = try FileManager.default.contentsOfDirectory(atPath: support.path)
            .filter { $0.hasPrefix(FlutterMigration.unreadableDirectoryPrefix) }
        #expect(folders.isEmpty)
    }

    @Test func aDatabaseThatCantBeReadIsNotTakenForAnEmptyOne() async throws {
        try await addNote(in: flutterSupport)
        try write("not a database", UserDatabase.fileName, in: support)
        guard case .copyFailed = mac().migrateFiles().library else {
            Issue.record("the unreadable database was replaced")
            return
        }
        #expect(read(UserDatabase.fileName, in: support) == "not a database")
        #expect(!mac().completedSteps.contains(.files))
    }

    @Test func aFlutterDatabaseThatCantBeReadIsReported() throws {
        try write("not a database", UserDatabase.fileName, in: flutterSupport)
        #expect(mac().migrateFiles().library == .unreadable)
        #expect(!mac().completedSteps.contains(.files))
    }

    /// Nothing of this app's is touched until the whole copy is made.
    @Test func aCopyThatFailsChangesNothing() async throws {
        try await addNote(in: flutterSupport)
        try write("flutter", "theology.db", in: flutterSupport)
        try write("15", "theology.corpus-version", in: flutterSupport)
        try write("native", "theology.db", in: support)
        // Nothing can be written there, so the copy fails wherever this runs.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: support.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: support.path) }
        guard case .copyFailed = mac().migrateFiles().library else {
            Issue.record("the copy didn't fail")
            return
        }
        #expect(read("theology.db", in: support) == "native")
        #expect(defaults.object(forKey: FlutterMigration.copyInProgressKey) == nil)
        #expect(!FileManager.default.fileExists(
            atPath: support.appending(path: FlutterMigration.stagingDirectoryName).path))
    }

    @Test func anUnreadableContainerIsReportedAndRetried() async throws {
        try await addNote(in: flutterSupport)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: flutterSupport.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: flutterSupport.path) }
        #expect(mac().migrateFiles().library == .unreadable)
        #expect(!mac().completedSteps.contains(.files))
    }

    @Test func noContainerFinishesAtOnce() throws {
        try FileManager.default.removeItem(at: flutterSupport)
        #expect(mac().migrateFiles().library == nil)
        #expect(mac().completedSteps.contains(.files))
    }

    @Test func skippingRecordsTheStep() {
        mac().skip(.files)
        #expect(mac().completedSteps == [.files])
    }

    /// On iPhone the library is already in place: nothing to copy.
    @Test func thePhoneLibraryStaysInPlace() async throws {
        try await addNote(in: support)
        #expect(phone().migrateFiles().library == nil)
        #expect(ExistingInstall.hasReaderData(in: support))
        #expect(phone().completedSteps.contains(.files))
    }

    // MARK: - Models

    @Test func deletesOnlyFlutterGemmasModels() throws {
        try write(String(repeating: "x", count: 1000), "Qwen3_1.7B.litertlm", in: models)
        try write(String(repeating: "x", count: 24), "gemma3-1b-it-q4.task", in: models)
        try write("keep", "notes.txt", in: models)
        try write("keep", "other.litertlm", in: models)
        let outcome = phone().migrateFiles()
        #expect(outcome.removedModelBytes == 1024)
        #expect(read("Qwen3_1.7B.litertlm", in: models) == nil)
        #expect(read("gemma3-1b-it-q4.task", in: models) == nil)
        #expect(read("notes.txt", in: models) == "keep")
        #expect(read("other.litertlm", in: models) == "keep")
        #expect(phone().completedSteps.contains(.models))
        #expect(phone().migrateFiles().removedModelBytes == 0)
    }

    @Test func anUnreadableModelDirectoryIsRetried() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: models.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: models.path) }
        _ = phone().migrateFiles()
        #expect(!phone().completedSteps.contains(.models))
    }
}

/// A keychain this app isn't entitled to, as the Mac's data-protection one is.
private struct RefusingSecretStore: SecretStore {
    func secret(for account: String) throws -> String? { throw KeychainError(status: errSecMissingEntitlement) }
    func setSecret(_ value: String?, for account: String) throws { throw KeychainError(status: errSecMissingEntitlement) }
}
