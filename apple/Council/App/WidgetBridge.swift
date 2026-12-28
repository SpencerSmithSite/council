import CouncilCore
import Foundation
import os
import WidgetKit

/// Keeps the widgets in step with the app: writes what only the app can
/// work out into the shared preferences (`WidgetMirror`), asks WidgetKit to
/// draw the widgets again when it changes, and hears the widgets' own
/// writes (a day marked read in place) so Home shows them at once.
///
/// The plans and the reading log already live in the shared preferences
/// (`AppGroup.defaults`), so a change to them needs only the redraw.
@MainActor
final class WidgetBridge {
    private unowned let model: AppModel
    private var pending: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?
    private var readAloudWatch: Task<Void, Never>?
    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Widgets")

    init(model: AppModel) {
        self.model = model
        // Settings the widgets follow (the accent, the catechism and the
        // devotional chosen) are plain preferences: any write to them is a
        // reason to look again. Coalesced by `refresh`.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // The widget wrote the shared preferences (a day marked read).
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let bridge = Unmanaged<WidgetBridge>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in bridge.sharedDataChanged() }
            },
            AppGroup.changedNotification as CFString, nil, .deliverImmediately)
    }

    /// Writes the mirror again and redraws the widgets if anything they show
    /// changed; `redraw` redraws regardless (the plans or the log moved,
    /// which the widgets read for themselves). Coalesced: a burst of
    /// changes writes once, half a second after the last.
    func refresh(redraw: Bool = false) {
        pendingRedraw = pendingRedraw || redraw
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            await self?.write()
        }
    }

    private var pendingRedraw = false

    private func write() async {
        let redraw = pendingRedraw
        pendingRedraw = false
        let mirror = await makeMirror()
        // A newer change came while this was read: its reads were cut short,
        // so what it holds is not to be kept. The next write has it all.
        guard !Task.isCancelled else {
            pendingRedraw = pendingRedraw || redraw
            return
        }
        let changed = mirror.save()
        if changed || redraw {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// What the mirror holds now.
    private func makeMirror() async -> WidgetMirror {
        let defaults = UserDefaults.standard
        var mirror = WidgetMirror(accent: defaults.string(forKey: ThemePreferenceKeys.quietAccent),
                                  catechismChoice: defaults.string(forKey: DailyCatechisms.key),
                                  devotionalChoice: defaults.string(forKey: DailyDevotionals.key))
        // Keep what was there while the library is still opening, rather
        // than blanking the widgets for a launch's first second.
        guard let library = model.library else {
            let previous = WidgetMirror.load()
            mirror.sectionTitles = previous.sectionTitles
            mirror.sectionIDs = previous.sectionIDs
            mirror.continueReading = previous.continueReading
            mirror.installedSources = previous.installedSources
            mirror.missingSources = previous.missingSources
            return mirror
        }
        let plans = model.readingPlans.plans()
        var missing: Set<Int> = []
        for sourceID in Set(plans.map(\.sourceID)) {
            guard let sections = try? await library.sections(ofSource: sourceID) else { continue }
            guard !sections.isEmpty else {
                missing.insert(sourceID)
                continue
            }
            mirror.sectionTitles[sourceID] = sections.map { $0.title ?? "" }
            mirror.sectionIDs[sourceID] = sections.map(\.id)
        }
        mirror.missingSources = missing
        let planned = Set(plans.filter { !$0.isFinished }.map(\.sourceID))
        let recent = await RecentReadingStore.held(model.recentReading.entries()) { id in
            (try? await library.source(id: id)) != nil
        }
        // As Home's Continue reading: not a work a plan is reading through.
        if let last = recent.first(where: { !planned.contains($0.sourceID) }) ?? recent.first,
           let sections = try? await library.sections(ofSource: last.sourceID), !sections.isEmpty {
            var author = last.author
            if author == nil { author = try? await library.source(id: last.sourceID)?.author }
            mirror.continueReading = .init(sourceID: last.sourceID, title: last.title, author: author,
                                           section: last.section, index: min(last.index, sections.count - 1),
                                           count: sections.count)
        }
        // The works a widget may open, to send a tap to the reader only
        // where there is something there.
        var candidates = Set<Int>()
        if let question = DailyCatechisms.bundled?.question(for: .now, choice: mirror.catechismChoice) {
            candidates.insert(question.sourceID)
        }
        if let devotionals = DailyDevotionals.bundled { candidates.formUnion(devotionals.sourceIDs) }
        if let quotes = DailyQuotes.bundled() { candidates.formUnion(quotes.sourceIDs) }
        for id in candidates where (try? await library.source(id: id)) != nil {
            mirror.installedSources.insert(id)
        }
        return mirror
    }

    /// The widget changed the plans or the log: Home and the reader reload
    /// them, and the reminders move on.
    private func sharedDataChanged() {
        model.sharedPlansChanged()
    }

    /// Mirrors read-aloud's state for the Control Center control, and redraws
    /// the control when it changes.
    func watchReadAloud() {
        readAloudWatch?.cancel()
        readAloudWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let player = model.readAloud
                let state = WidgetFlags.ReadAloud(
                    playing: player.isPlaying,
                    title: player.isActive ? (player.sectionTitle.isEmpty ? player.workTitle : player.sectionTitle) : nil)
                if WidgetFlags.setReadAloud(state) {
                    #if os(iOS)
                    ControlCenter.shared.reloadControls(ofKind: WidgetKinds.readAloudControl)
                    #endif
                }
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = player.status
                        _ = player.sectionTitle
                        _ = player.sourceID
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }
}
