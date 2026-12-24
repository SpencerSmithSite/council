import CouncilCore
import Foundation
import Network
import os
import Synchronization

/// Replaces the reader's downloaded model with its successor in the
/// background, when the published list names one (`LocalModelUpgrade`).
/// Flutter's `LocalModelUpgrade.run`
/// (lib/src/services/inference/local_model_upgrade.dart).
///
/// The order keeps the reader answered throughout: the old model stays chosen
/// and on disk while the new one downloads, the new one is loaded and asked
/// one short question, and only then is it chosen and the old one deleted.
/// Anything that fails leaves things as they were. A successor that can't
/// answer isn't tried again; one whose download was only cut off is.
///
/// A successor is whatever names the reader's model in its `replaces`, so a
/// reader who chose the small model gets the next small model, not a jump to
/// a bigger download.
extension InferenceModel {
    private static let upgradeLogger = Logger(subsystem: "site.spencersmith.council", category: "Inference")

    func upgradeLocalModelIfNeeded(defaults: UserDefaults = .standard) async {
        // Unset means the choice already follows the published list's
        // recommendation, so there is nothing to move on.
        guard let currentID = settings.localModelID,
              let next = LocalModelUpgrade.successor(of: currentID, in: LocalModel.catalogue + LocalModelCatalogue.superseded,
                                                         retired: LocalModelCatalogue.retired)
        else { return }
        // Off means the model never changes by itself: neither one that is
        // downloaded nor one that has only been chosen.
        func enabled() -> Bool { defaults.object(forKey: LocalModelUpgrade.enabledKey) as? Bool ?? true }
        guard enabled() else { return }
        let current = LocalModel.byID(currentID)

        // Nothing downloaded: nothing to lose, so the choice moves on and the
        // reader downloads the newer model when they ask for one.
        let currentDisk = await downloads.state(of: [current])[current.id]
        // Looking takes a moment, and the reader may have chosen in it.
        guard settings.localModelID == currentID, enabled() else { return }
        guard current.id == currentID, currentDisk?.downloaded == true else {
            settings.setLocalModel(next.id)
            return
        }

        // Only for a reader using the downloaded model, on a device that can
        // hold the successor, off mobile data.
        guard settings.storedBackend == .local,
              !(defaults.stringArray(forKey: LocalModelUpgrade.failedKey) ?? []).contains(next.id),
              next.fits(deviceMemoryMB: LocalDeviceMemory.totalMB())
        else { return }
        guard await Self.onUnmeteredNetwork() else { return }
        let nextDisk = await downloads.state(of: [next])[next.id]
        let alreadyThere = nextDisk?.downloaded == true
        guard alreadyThere || nextDisk?.diskCheck.fits == true else { return }

        func remember() {
            defaults.set((defaults.stringArray(forKey: LocalModelUpgrade.failedKey) ?? []) + [next.id],
                         forKey: LocalModelUpgrade.failedKey)
        }
        // Only what this upgrade fetched is its own to delete again. A reader
        // may have downloaded the newer model themselves, or be doing so now.
        let ours = !alreadyThere && !downloads.isRunning(next)
        // Unless they have chosen it for themselves in the meantime.
        func removeOurs() async {
            guard ours, settings.localModelID != next.id else { return }
            try? await downloads.delete(next)
        }
        if !alreadyThere, await !downloads.downloadAndWait(next) {
            Self.upgradeLogger.error("Upgrade: \(next.id, privacy: .public) did not download")
            // No reason recorded means the reader stopped it. Anything else,
            // a lost connection most often, is tried again next time.
            if downloads.failures[next.id] == nil { remember() }
            return
        }
        // The download can take an hour. A reader who has picked another
        // model by then, or turned this off, keeps what they have.
        guard settings.localModelID == currentID, enabled() else { return await removeOurs() }
        guard await Self.answers(next, store: localModels) else {
            Self.upgradeLogger.error("Upgrade: \(next.id, privacy: .public) failed its first question")
            remember()
            return await removeOurs()
        }
        guard settings.localModelID == currentID, enabled() else { return }

        settings.setLocalModel(next.id)
        try? await downloads.delete(current)
        defaults.set(current.name, forKey: LocalModelUpgrade.upgradedFromKey)
        defaults.set(next.name, forKey: LocalModelUpgrade.upgradedToKey)
    }

    /// Loads `model` and asks it something trivial. A model that downloads
    /// cleanly and then can't answer is the failure this exists for.
    @concurrent
    private nonisolated static func answers(_ model: LocalModel, store: LocalModelStore) async -> Bool {
        let backend = LocalModelBackend(model: model, store: store)
        do {
            var reply = ""
            for try await chunk in backend.generate(prompt: "Reply with the single word: ready.", system: nil) {
                reply += chunk
                if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            }
            return !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } catch {
            return false
        }
    }

    /// Always on a Mac; on iPhone and iPad only when the connection isn't
    /// mobile data or a hotspot (`isExpensive`) or Low Data Mode
    /// (`isConstrained`).
    @concurrent
    private nonisolated static func onUnmeteredNetwork() async -> Bool {
        #if os(macOS)
        return true
        #else
        let monitor = NWPathMonitor()
        let resumed = Resumed()
        let path = await withCheckedContinuation { (continuation: CheckedContinuation<NWPath, Never>) in
            monitor.pathUpdateHandler = { path in
                guard resumed.claim() else { return }
                continuation.resume(returning: path)
            }
            monitor.start(queue: DispatchQueue(label: "council.local-model-upgrade.network"))
        }
        monitor.cancel()
        return path.status == .satisfied && !path.isExpensive && !path.isConstrained
        #endif
    }
}

/// True the first time only, so a continuation is resumed once however many
/// times the path monitor reports.
private nonisolated final class Resumed: Sendable {
    private let done = Mutex(false)
    func claim() -> Bool {
        done.withLock { done in
            defer { done = true }
            return !done
        }
    }
}
