import CouncilCore
import Foundation
import Observation
import os
import UserNotifications
#if os(macOS)
import AppKit
#endif

/// Owns CouncilCore for the life of the app: the installed corpus, retrieval,
/// the pack service, the user database's stores and the AI backend
/// (`inference`). One per process, created by `CouncilApp` and handed
/// to every scene through the environment.
///
/// Main-actor because the UI observes it; none of the work it starts runs
/// there. The corpus install is a multi-megabyte gunzip on first launch, the
/// model load is ~23 MB of ONNX, and searches go through `Retrieval`'s own
/// reader connections.
@Observable @MainActor
final class AppModel {
    enum State: Equatable {
        /// Installing or opening the corpus. Only the first launch (or one
        /// after a corpus version bump) takes long enough to notice.
        case preparing
        case ready
        /// The corpus couldn't be installed or opened. Nothing works without
        /// it, so the UI says why instead of showing empty lists.
        case failed(String)
    }

    /// Semantic search loads after the corpus is ready and search works
    /// lexically meanwhile; if it never loads, search stays lexical.
    enum SemanticState: Equatable {
        case loading
        case available
        case unavailable
    }

    private(set) var state: State = .preparing
    private(set) var semantic: SemanticState = .loading

    /// Nil until `state` is `.ready`.
    private(set) var retrieval: Retrieval?
    /// Nil until `state` is `.ready`. Phase 6's pack screen uses it.
    private(set) var packs: PackService?
    /// The content library's UI state (installed, available, the install in
    /// flight), over `packs` once the corpus is open.
    let packLibrary = PackLibrary()
    /// Nil until `state` is `.ready`. The reading screens' corpus queries.
    private(set) var library: Library?

    /// What the library says about each verse, for the verse sheet: opened
    /// the first time one is (`study(_:bible:)`).
    @ObservationIgnored private var scriptureIndex: Task<ScriptureIndex, any Error>?

    /// Highlights and notes, in `council_user.db`. Nil until it has opened,
    /// and nil for good if it can't: the corpus still reads without it, so a
    /// broken user database costs marking up, not reading.
    private(set) var annotations: AnnotationStore?
    /// Bumped after every highlight or note write, wherever it came from, so
    /// every screen showing one reloads with `.task(id:)` on it and two
    /// screens on the same passage can't drift apart.
    private(set) var annotationsRevision = 0
    /// The reader's own database wouldn't open. The library still works, but
    /// nothing can be marked, noted or kept until it does: `UserDataNotice`
    /// says so, and `retryUserData` tries again.
    private(set) var userDataUnavailable = false
    /// Cleared by the reader's "Not Now", so it is said once a launch.
    var announcesUserDataProblem = true
    @ObservationIgnored private var retryingUserData = false

    /// Passage bookmarks, in preferences as the Flutter app keeps them. Change
    /// them through `toggleBookmark` so `bookmarksRevision` moves.
    let bookmarks = BookmarkStore()
    private(set) var bookmarksRevision = 0
    let shelf = ShelfStore()
    let readingPositions = ReadingPositionStore()
    /// The works read lately, for Home. Write through `noteReading` so
    /// `recentReadingRevision` moves.
    let recentReading = RecentReadingStore()
    private(set) var recentReadingRevision = 0
    let recentSearches = RecentSearches()
    /// The reading plans, for Home and the reader. Change them through
    /// `changePlans` so `readingPlansRevision` moves. Kept in the App Group's
    /// preferences, so the widgets read them and can mark a day read in
    /// place (`WidgetBridge`).
    let readingPlans = ReadingPlanStore(defaults: AppGroup.defaults)
    private(set) var readingPlansRevision = 0
    /// A tapped reading-plan reminder, for a window to carry out: `RootView`
    /// shows Home and, when the reminder named one plan's portion, opens it
    /// there. The first window to see it clears it.
    var reminderTap: ReminderTap?
    /// What the reminder is for, or when the next comes, for the line under
    /// its switch; nil until it is worked out.
    private(set) var reminderOutlook: ReadingReminderOutlook?
    @ObservationIgnored private var reminderRun = 0
    /// Hears the reminders' taps (`ReadingReminderDelegate`). Held for the
    /// life of the app: the notification centre keeps only a weak reference.
    @ObservationIgnored private var reminderDelegate: ReadingReminderDelegate?
    /// The days read, for the widgets' streak and season (`ReadingLog`).
    let readingLog = ReadingLogStore()
    /// The widgets' side of the app: see `WidgetBridge`.
    @ObservationIgnored private(set) var widgets: WidgetBridge!
    /// Set by a widget's "Tap for the answer": Home shows today's catechism
    /// answer, then clears it.
    var revealCatechismAnswer = false
    /// Counts the read-aloud control's presses (`readAloudFromControl`).
    @ObservationIgnored private var controlRequest = 0

    /// The AI backend and its status: see `InferenceModel`. Started with the
    /// app, independently of the corpus, so the Ask tab knows what it is
    /// talking to while the library is still being prepared.
    let inference = InferenceModel()

    /// Whether to show first-run setup, and the collections it set
    /// installing: see `OnboardingGate`. `RootView` presents it.
    let onboarding = OnboardingGate()
    /// Whether a newer Council is published, and getting it: see
    /// `UpdateModel`. Independent of the corpus, like `inference`.
    let updates = UpdateModel()
    /// Read-aloud: the one session, so listening carries on past the reader
    /// and the lock screen can pause it. See `ReadAloudPlayer`.
    let readAloud = ReadAloudPlayer()

    /// Conversations with the model, in `council_user.db` beside the
    /// annotations. Nil until the user database has opened, and nil for good
    /// if it can't: questions are still answered, just not kept.
    private(set) var chatHistory: ChatHistoryStore?

    /// Bumped after a pack install, removal or replacement changes what is in
    /// the corpus, so screens listing corpus content (the Read tab's shelf)
    /// reload with `.task(id:)` on it, as Flutter's Read tab reloads when
    /// `PackProvider`'s installed set changes.
    private(set) var contentRevision = 0

    /// What carrying a Flutter install across found to tell the reader
    /// (`FlutterMigration`): the settings half from `CouncilApp`'s init, the
    /// files half from `start`. `MigrationNotice` raises it.
    var migration = FlutterMigration.Outcome()
    /// The window whose `MigrationNotice` shows it, so a second Mac window
    /// doesn't raise the same alert. Nil again when that window closes, for
    /// another open window to claim.
    var migrationNoticeOwner: UUID?

    private var started = false

    init() {
        // The plans moved into the App Group's preferences when the widgets
        // came: bring over a reader's plans from before, once.
        AppGroup.adopt([ReadingPlanStore.key])
        // Now rather than in `start`: a reminder tapped while Council wasn't
        // running is handed over as the app launches, before any window's
        // `.task`, and only a delegate already set hears it.
        let delegate = ReadingReminderDelegate { [weak self] opening in
            self?.reminderTap = ReminderTap(opening: opening)
        }
        reminderDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
        widgets = WidgetBridge(model: self)
        widgets.watchReadAloud()
        ReadAloudRemote.handler = { [weak self] play in
            await self?.readAloudFromControl(play)
        }
    }

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "App")

    /// Install and open the corpus, then load semantic search behind it.
    ///
    /// Safe to call from every window's `.task`: only the first call does
    /// anything, so a second Mac window doesn't install the corpus again.
    func start() async {
        guard !started else { return }
        started = true
        // The Mac's copy of a Flutter library out of its container, which
        // must land before anything below reads or opens it.
        migration.merge(await Self.migrateFlutterFiles())
        // Then, while nothing has opened the user database or the corpus
        // (its library check reads both), and before the opening AI backend
        // is resolved, which reads the `has_onboarded` it may write. Not for
        // a reader whose earlier library couldn't be brought over: they have
        // been through setup, and `startFresh` decides once they've chosen.
        // One with notes in both has a library here to go on with.
        if migration.library == nil || migration.library == .separateNotes {
            await onboarding.decide(supportDirectory: try? Self.supportDirectory())
        }
        // The published model list kept at the last launch, before anything
        // asks which models exist; then a check for a newer one, kept for the
        // next launch (LocalModelCatalogue).
        if let support = try? Self.supportDirectory() {
            LocalModelCatalogue.loadCached(from: support)
            Task.detached(priority: .utility) { await LocalModelCatalogue.refresh(into: support) }
        }
        inference.start()
        // After start, so the stored backend has been resolved. Not awaited:
        // a download can take minutes and must never hold up the library.
        Task { await inference.upgradeLocalModelIfNeeded() }

        let corpus: Corpus
        let directory: URL
        do {
            let archive = try Self.bundledResource(CorpusConstants.bundledArchiveName)
            directory = try Self.supportDirectory()
            let map = try Self.bundledResource("unit_id_migrations.json")
            let migrations = try UnitIdMigrations(data: Data(contentsOf: map), idSpace: CorpusConstants.idSpace)
            try await openUserData(in: directory, migrations: migrations)
            corpus = try await Self.openCorpus(in: directory, archive: archive,
                                               migrationIdSpace: migrations.corpusIdSpace)
        } catch {
            Self.logger.error("Corpus unavailable: \(String(describing: error), privacy: .public)")
            state = .failed(error.localizedDescription)
            return
        }

        let retrieval = Retrieval(database: corpus.database)
        self.retrieval = retrieval
        // Packs change what's installed; retrieval caches the sources table
        // and the vector index, so both must hear about it.
        let packs = PackService(corpus: corpus, onContentChanged: { [weak self] in
            await retrieval.contentDidChange()
            await self?.contentDidChange()
        })
        self.packs = packs
        // The catalogue is fetched at launch, as Flutter does, so that works
        // withdrawn from the library leave the device without the reader
        // opening Collections. Not awaited: a slow network never holds up
        // launch, and offline it only records an error Collections clears.
        Task {
            await packLibrary.attach(packs)
            await packLibrary.refresh()
        }
        library = Library(database: corpus.database)
        state = .ready
        widgets.refresh(redraw: true)
        // The reminders name the days ahead, so each launch moves them on.
        Task { await scheduleReadingReminders() }

        // Unstructured, so closing the window whose `.task` called `start`
        // doesn't cancel a load the rest of the app is waiting on.
        Task { await loadSemanticSearch(corpus: corpus, into: retrieval) }
    }

    /// The library, once it is open: for a widget's tap or the read-aloud
    /// control that launched the app, which arrive before `start` is done.
    /// Starts the app if no window has. Nil when the library couldn't open.
    func openedLibrary() async -> Library? {
        await start()
        while library == nil {
            if case .failed = state { return nil }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return nil }
        }
        return library
    }

    /// The verses related to `verse`, in the words of the Bible `bible`, and
    /// the works in the library that comment on it or cite it: the verse
    /// sheet. Empty before the library has opened. `numbers` is how that Bible
    /// counts its verses.
    func study(_ verse: VerseKey, numbers: VerseNumbers,
               bible: Int) async throws -> (related: [RelatedVerse], works: [WorkMentions]) {
        guard let library else { return ([], []) }
        let opening = scriptureIndex ?? Task { try await Self.openScriptureIndex() }
        scriptureIndex = opening
        do {
            let index = try await opening.value
            return (try await index.related(to: verse, numbers: numbers, in: library.database, bible: bible),
                    try await index.lookUp(verse, numbers: numbers, in: library.database))
        } catch {
            // Let the next look-up try again rather than remember the failure.
            if scriptureIndex == opening { scriptureIndex = nil }
            throw error
        }
    }

    private func loadSemanticSearch(corpus: Corpus, into retrieval: Retrieval) async {
        guard let model = try? Self.bundledResource("model_quantized.onnx"),
              let vocabulary = try? Self.bundledResource("vocab.txt") else {
            // The build refuses to run without the model (project.yml's
            // "Check embedding model" phase), so this is a broken bundle.
            Self.logger.error("Embedding model or vocabulary missing from the bundle; search is lexical-only")
            semantic = .unavailable
            return
        }
        if let engine = await Self.loadSemantic(model: model, vocabulary: vocabulary, corpus: corpus) {
            await retrieval.setSemantic(engine)
            semantic = .available
        } else {
            semantic = .unavailable
        }
    }

    /// Records that `title` (by `author`) was open at section `index` (`section`), for
    /// Home's Continue reading and Recently.
    func noteReading(sourceID: Int, title: String, author: String?, section: String?, index: Int) {
        recentReading.note(RecentReading(sourceID: sourceID, title: title, author: author,
                                         section: section, index: index))
        recentReadingRevision += 1
        widgets.refresh()
    }

    /// Changes the reading plans and tells the screens showing them. A day
    /// newly marked read logs today as a day read.
    func changePlans(_ change: (ReadingPlanStore) -> Void) {
        let before = Dictionary(readingPlans.plans().map { ($0.id, $0.readDays) }, uniquingKeysWith: { a, _ in a })
        change(readingPlans)
        let marked = readingPlans.plans().contains { plan in
            !plan.readDays.subtracting(before[plan.id] ?? []).isEmpty
        }
        if marked { readingLog.record() }
        readingPlansRevision += 1
        widgets.refresh(redraw: true)
        Task { await scheduleReadingReminders() }
    }

    /// A chapter (a section of any work) read to its end in the reader: the
    /// day counts as a day read.
    func noteChapterRead() {
        if readingLog.record() { widgets.refresh(redraw: true) }
    }

    /// A widget changed the shared plans (a day marked read in place): the
    /// screens showing them reload, and the reminders move on.
    func sharedPlansChanged() {
        readingPlansRevision += 1
        Task { await scheduleReadingReminders() }
    }

    /// The read-aloud control in Control Center, on the Lock Screen or the
    /// Action button: pause, carry on, or begin reading what was last open,
    /// or today's Spurgeon when nothing has been.
    func readAloudFromControl(_ play: Bool) async {
        // Each press takes over from any before it: a start still waiting for
        // the library gives way to a later pause, or to reading begun in the
        // app meanwhile.
        controlRequest += 1
        let request = controlRequest
        guard play else {
            readAloud.pause()
            return
        }
        if readAloud.isActive {
            readAloud.resume()
            return
        }
        // Launched in the background for the control: the library first.
        guard let library = await openedLibrary() else { return }
        func stillWanted() -> Bool { request == controlRequest && !readAloud.isActive }
        if let last = recentReading.entries().first,
           let sections = try? await library.sections(ofSource: last.sourceID), !sections.isEmpty {
            guard stillWanted() else { return }
            readAloud.play(sourceID: last.sourceID, title: last.title, sections: sections,
                           start: min(max(last.index, 0), sections.count - 1), library: library)
            return
        }
        let choice = UserDefaults.standard.string(forKey: DailyDevotionals.key)
        if let reading = DailyDevotionals.bundled?.reading(for: .now, choice: choice == DailyDevotionals.off ? nil : choice),
           let sections = try? await library.sections(ofSource: reading.sourceID),
           let start = sections.firstIndex(where: { $0.id == reading.unitID }) {
            guard stillWanted() else { return }
            readAloud.play(sourceID: reading.sourceID, title: reading.sourceTitle, sections: sections,
                           start: start, library: library)
        }
    }

    /// Where a reminder opens that a widget reworded without knowing the work:
    /// the first of the day's readings, or every day of the plan where that
    /// can't be found, the work not being installed. Nil if the plan is gone.
    func route(to opening: ReadingReminder.Opening) async -> ReadingRoute? {
        let library = await openedLibrary()
        guard let plan = readingPlans.plans().first(where: { $0.id == opening.planID }) else { return nil }
        let sections = (try? await library?.sections(ofSource: plan.sourceID)) ?? []
        guard let day = opening.day,
              let start = plan.readings(day, titles: sections.map(\.title), schedule: ReadingSchedule.forPlan(plan))
                  .first?.sections.lowerBound,
              sections.indices.contains(start)
        else { return .planDays(id: plan.id) }
        return .source(id: plan.sourceID, title: plan.title, unitID: sections[start].id)
    }

    /// Puts the reading-plan reminders for the days ahead in Notification
    /// Centre, as the plans and the reminder setting now stand, replacing
    /// those put there before; with the reminder off, takes them away.
    /// Called at launch, on coming back to the foreground, and whenever a
    /// plan, the setting or what is installed changes.
    func scheduleReadingReminders() async {
        // Every change asks again, so only the latest goes on: an older one,
        // slower to read the library, could put back a day just marked read.
        reminderRun += 1
        let run = reminderRun
        guard ReadingReminderSettings.isEnabled() else {
            reminderOutlook = .whenOff(plans: readingPlans.plans())
            await ReadingReminderScheduler.replace(with: [], stillShown: { _ in nil })
            return
        }
        // Before the library opens there are no portions to name; `start`
        // calls again once it has.
        guard let library else { return }
        // One finished today may still be named in a reminder showing.
        let plans = readingPlans.plans().filter { !$0.isFinished || $0.read(on: .now) }
        var sections: [Int: [SectionHeader]] = [:]
        for plan in plans where sections[plan.sourceID] == nil {
            do {
                let found = try await library.sections(ofSource: plan.sourceID)
                if !found.isEmpty { sections[plan.sourceID] = found }
            } catch {
                // The library couldn't be read just now, which isn't the
                // same as having nothing due: what waits already stays.
                Self.logger.error("Reminders left as they were: \(String(describing: error), privacy: .public)")
                return
            }
        }
        guard run == reminderRun else { return }
        var schedules: [String: ReadingSchedule] = [:]
        for plan in plans {
            if let id = plan.schedule, schedules[id] == nil, let found = ReadingSchedule.forPlan(plan) {
                schedules[id] = found
            }
        }
        let reminders = ReadingReminderSchedule.reminders(plans: plans, sections: sections,
                                                          minutes: ReadingReminderSettings.minutes(),
                                                          schedules: schedules)
        reminderOutlook = ReadingReminderOutlook(reminders: reminders, plans: plans,
                                                 installed: Set(sections.keys))
        // The rest can't be reminded of, so they keep no reminder showing.
        let installed = plans.filter { sections[$0.sourceID] != nil }
        await ReadingReminderScheduler.replace(with: reminders) { [sections, schedules] in
            ReadingReminderSchedule.stillShown($0, plans: installed, sections: sections, schedules: schedules)
        }
    }

    /// Adds or removes the bookmark on a passage and tells the screens.
    /// Returns whether it is now bookmarked.
    @discardableResult
    func toggleBookmark(contentID: Int, title: String, source: String, preview: String?) -> Bool {
        let added = bookmarks.toggle(contentId: contentID, title: title, source: source, preview: preview)
        bookmarksRevision += 1
        return added
    }

    /// Removes a passage's bookmark and tells the screens.
    func removeBookmark(contentID: Int) {
        bookmarks.remove(contentID)
        bookmarksRevision += 1
    }

    /// The reader's answer to notes in both versions: this one's are the ones
    /// to go on with, and they needn't be told again.
    func keepThisLibrary() {
        Self.flutterMigration()?.skip(.files)
        migration.library = nil
    }

    #if os(macOS)
    /// Shows the earlier version's notes in the Finder, where they stay.
    func showFlutterLibrary() {
        guard let folder = Self.flutterMigration()?.install.supportDirectory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder.appending(path: UserDatabase.fileName)])
    }
    #endif

    /// The reader's answer to an earlier library that couldn't be brought
    /// over: stop trying, and treat this as the first run it now is.
    func startFresh() async {
        if let migration = Self.flutterMigration() {
            for step in [FlutterMigration.Step.preferences, .keychain, .files] { migration.skip(step) }
        }
        migration.library = nil
        // Later than `decide` wants, but the files it reads have finished
        // being installed by now, and it only reads them.
        await onboarding.decide(supportDirectory: try? Self.supportDirectory())
    }

    private func contentDidChange() {
        contentRevision += 1
        widgets.refresh(redraw: true)
        // A plan's work may have come or gone, and its reminders with it.
        Task { await scheduleReadingReminders() }
    }

    /// Opens `council_user.db` once and hands the one `UserDatabase` to every
    /// store on it, so their writes are serialised by the same queue and each
    /// store's change stream hears the others.
    private func openUserData(in directory: URL, migrations: UnitIdMigrations) async throws {
        let database: UserDatabase
        do {
            database = try UserDatabase.open(at: directory.appending(path: UserDatabase.fileName))
        } catch {
            Self.logger.error("User database unavailable: \(String(describing: error), privacy: .public)")
            // With ids to move, the library can't open ahead of the marks on
            // it. Without, it can, and the reader is told what is missing.
            if migrations.corpusIdSpace != nil { throw error }
            userDataUnavailable = true
            return
        }
        try await migrations.apply(to: database, bookmarks: bookmarks)
        userDataUnavailable = false
        let store = AnnotationStore(database: database)
        // Words an earlier run couldn't save, before any editor can open.
        try await NoteDrafts().recover(in: store, placedBy: migrations, bookmarks: bookmarks)
        annotations = store
        chatHistory = ChatHistoryStore(database: database)
        Task { [weak self] in
            for await _ in store.changes() {
                self?.annotationsRevision += 1
            }
        }
    }

    /// Tries once more to open the reader's own database, for the notice that
    /// it couldn't be.
    func retryUserData() async {
        guard userDataUnavailable, !retryingUserData else { return }
        retryingUserData = true
        defer { retryingUserData = false }
        do {
            let map = try Self.bundledResource("unit_id_migrations.json")
            let migrations = try UnitIdMigrations(data: Data(contentsOf: map), idSpace: CorpusConstants.idSpace)
            try await openUserData(in: try Self.supportDirectory(), migrations: migrations)
        } catch {
            Self.logger.error("User database still unavailable: \(String(describing: error), privacy: .public)")
        }
        // Still not: say so again rather than close without a word.
        if userDataUnavailable { announcesUserDataProblem = true }
    }

    // MARK: - Migration

    /// The Flutter install this one replaces, or nil when Application
    /// Support can't be resolved (the corpus is failing then too).
    nonisolated static func flutterMigration() -> FlutterMigration? {
        guard let directory = try? supportDirectory() else { return nil }
        return FlutterMigration(install: .current(supportDirectory: directory), supportDirectory: directory)
    }

    /// `FlutterMigration.migrateSettings`, for `CouncilApp` to run before it
    /// creates anything that reads `UserDefaults`.
    nonisolated static func migrateFlutterSettings() -> FlutterMigration.Outcome {
        flutterMigration()?.migrateSettings() ?? FlutterMigration.Outcome()
    }

    // MARK: - Off the main actor

    // `@concurrent` because the app target uses approachable concurrency, under
    // which a plain nonisolated async function runs on its caller's actor:
    // here, the main one, which would freeze the first launch's UI.

    @concurrent
    private nonisolated static func migrateFlutterFiles() async -> FlutterMigration.Outcome {
        flutterMigration()?.migrateFiles() ?? FlutterMigration.Outcome()
    }

    @concurrent
    private nonisolated static func openCorpus(in directory: URL, archive: URL,
                                                migrationIdSpace: Int?) async throws -> Corpus {
        try Corpus.initialize(in: directory, bundledArchive: archive, migrationIdSpace: migrationIdSpace)
    }

    @concurrent
    private nonisolated static func openScriptureIndex() async throws -> ScriptureIndex {
        try ScriptureIndex.open(in: supportDirectory(),
                                bundledArchive: bundledResource(ScriptureIndex.bundledArchiveName))
    }

    @concurrent
    private nonisolated static func loadSemantic(model: URL, vocabulary: URL,
                                                 corpus: Corpus) async -> SemanticSearch? {
        await SemanticSearch.tryLoad(modelURL: model, vocabularyURL: vocabulary, database: corpus.database)
    }

    // MARK: - Locations

    private nonisolated struct MissingResource: LocalizedError {
        let name: String
        var errorDescription: String? { "The app is missing \(name). Reinstall Council." }
    }

    private nonisolated static func bundledResource(_ name: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil) else {
            throw MissingResource(name: name)
        }
        return url
    }

    /// Where the corpus, `packs/` and `council_user.db` live.
    ///
    /// The Flutter app put them in `getApplicationSupportDirectory()`, and the
    /// native app installs over it with the same bundle id (apple/PLAN.md,
    /// Phase 7), so it must use the same directory to pick them up in place.
    /// path_provider_foundation (2.6.0, lib/src/path_provider_foundation_real.dart)
    /// returns `NSApplicationSupportDirectory` as is on iOS, which in the app
    /// container is `Library/Application Support`, and appends the bundle id
    /// on macOS.
    nonisolated static func supportDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        #if os(macOS)
        // The Flutter Mac app was sandboxed, so its data is the same layout
        // inside ~/Library/Containers/site.spencersmith.council/Data, and
        // `FlutterMigration` copies it here on first launch.
        return base.appending(path: Bundle.main.bundleIdentifier ?? "site.spencersmith.council",
                              directoryHint: .isDirectory)
        #else
        return base
        #endif
    }
}

/// A tapped reading-plan reminder (`AppModel.reminderTap`): the portion it
/// named, or nil when it named several plans' and Home is what opens.
struct ReminderTap: Equatable, Identifiable {
    let id = UUID()
    let opening: ReadingReminder.Opening?

    /// Where the portion opens in the reader, if the reminder says where it
    /// starts (`AppModel.route(to:)` finds out otherwise).
    var route: ReadingRoute? {
        guard let opening, let unitID = opening.unitID else { return nil }
        return .source(id: opening.sourceID, title: opening.title, unitID: unitID)
    }
}

/// Hears the reading-plan reminders: a tap hands what it opens to the app,
/// and one arriving while Council is in front still shows, since the reader
/// may be elsewhere in the app.
final class ReadingReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let open: @MainActor (ReadingReminder.Opening?) -> Void

    init(open: @escaping @MainActor (ReadingReminder.Opening?) -> Void) {
        self.open = open
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard ReadingReminderScheduler.isReminder(request.identifier),
              response.actionIdentifier == UNNotificationDefaultActionIdentifier
        else { return }
        let opening = ReadingReminderScheduler.opening(from: request.content.userInfo)
        await open(opening)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        // One worded again after a day was read only takes the old one's place.
        notification.request.content.interruptionLevel == .passive ? .list : [.banner, .list, .sound]
    }
}
