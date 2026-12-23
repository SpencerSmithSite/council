import CouncilCore
import Foundation
import Observation
import os

/// The app's side of CouncilCore's `Inference/`: which backend answers
/// questions, whether it can right now, and whether using it sends anything
/// off the device. The native counterpart of Flutter's `InferenceProvider`
/// (lib/src/services/inference/inference_provider.dart), minus the
/// preference storage, which `InferenceSettings` already owns.
///
/// One per process, owned by `AppModel` (`model.inference`), because the
/// backend choice is a property of the install, not of a window: two Mac
/// windows asking questions use the same model, and the AI backend screen
/// (`AIBackendView`) changes it for all of them at once.
///
/// What it holds, and why each piece lives here:
///
/// - `settings`, the reader's choice and its configuration, in `UserDefaults`
///   under Flutter's keys. Read fresh each time the backend is rebuilt, so an
///   edit always takes effect.
/// - `secrets`, the Keychain, where cloud API keys live.
/// - `localModels`, the one `LocalModelStore` for the downloaded MLX models.
///   One store per root is the store's own rule (it refuses a second
///   download of a model by tracking them), so the backend built here and
///   the backend screen's download and delete buttons must share it.
/// - `downloads`, the running MLX downloads (`LocalModelDownloads`), here so
///   a download outlives the AI backend screen that started it.
/// - `platformAvailability`, what Apple Intelligence reports. Asked again by
///   `refreshStatus`, since the reader can switch it on in Settings and come
///   back.
/// - `backend`, the resolved current backend, and `status`, its last
///   `checkStatus()`.
///
/// The backend is rebuilt by `reload()`, which runs on its own whenever one
/// of the inference keys changes in `UserDefaults`; the Keychain sends no
/// such notice, so whatever changes a cloud key calls `reload()` itself.
///
/// Main-actor because the UI observes it. Nothing slow runs there: the
/// status checks are the backends' own async work (network for Ollama and the
/// cloud, file and memory checks for MLX), which CouncilCore runs off the
/// caller's actor.
@Observable @MainActor
final class InferenceModel {
    let settings: InferenceSettings
    let secrets: any SecretStore
    /// The downloaded models' store, shared with the AI backend screen.
    let localModels: LocalModelStore
    /// The downloads of `localModels`' models, owned here so they keep going
    /// when the reader leaves the AI backend screen.
    let downloads: LocalModelDownloads

    /// What Apple Intelligence last reported.
    private(set) var platformAvailability: PlatformLlmAvailability
    /// The backend questions go to.
    private(set) var backend: any InferenceBackend = RetrievalOnlyBackend()
    /// The last availability check of `backend`, or nil while the first is
    /// running (and briefly after each `reload`).
    private(set) var status: BackendStatus?

    /// Whether asking a question sends it, and the passages retrieved for it,
    /// to someone else's computer. Drives the privacy line under the
    /// composer: the app is chosen for being offline-first, so a cloud
    /// backend must say so where the question is typed (Flutter's
    /// `sendsDataOffDevice`).
    var sendsDataOffDevice: Bool { !backend.isPrivate }

    /// Bumped by every rebuild, so a status check that finishes after the
    /// backend changed doesn't overwrite the new backend's status.
    private var revision = 0
    private var started = false
    /// The inference keys' values when the backend was last built, so the
    /// defaults notification (which fires for every key the app writes, the
    /// reading position on each scroll included) only rebuilds when one of
    /// ours changed.
    private var fingerprint: [String?] = []
    private var defaultsObserver: (any NSObjectProtocol)?

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Inference")

    init(settings: InferenceSettings = InferenceSettings(),
         secrets: any SecretStore = KeychainSecretStore()) {
        self.settings = settings
        self.secrets = secrets
        // `defaultRoot` only fails when Application Support can't be
        // resolved, in which case the corpus has failed too and nothing is
        // asked; the temporary directory just keeps the type non-optional.
        let root = (try? LocalModelStore.defaultRoot())
            ?? FileManager.default.temporaryDirectory.appending(path: "MLXModels", directoryHint: .isDirectory)
        localModels = LocalModelStore(root: root)
        downloads = LocalModelDownloads(store: localModels)
        platformAvailability = FoundationModelsBackend.systemAvailability()
        // A finished download (or a delete) changes whether the chosen model
        // is installed, which is what the downloaded-model backend's status
        // reports; the Ask tab must hear it even with the screen gone.
        downloads.onDiskChange = { [weak self] in
            Task { await self?.refreshStatus() }
        }
    }

    /// Resolves the opening backend and starts watching the settings.
    ///
    /// As Flutter's `load`: the platform model's availability first, then the
    /// stored choice, or for a reader who has never chosen, the opening one
    /// (`InferenceSettings.resolveBackend`, which writes it back), then a
    /// status check. Only the first call does anything.
    func start() {
        guard !started else { return }
        started = true
        // Before anything asks which models are here. Renames only.
        localModels.finishInterruptedInstalls()
        platformAvailability = FoundationModelsBackend.systemAvailability()
        _ = settings.resolveBackend(platformModelReady: platformAvailability.isAvailable,
                                    localModelSupported: LocalModelEnvironment.current.unsupportedReason == nil)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsMayHaveChanged() }
        }
        reload()
        Task {
            // A key from before servers were kept with keys, which isn't used
            // until one is. Once, and in turn with any change to it.
            let bound = try? await inTurn { [settings, secrets] in
                try await Self.bindCustomKey(settings: settings, secrets: secrets)
            }
            if bound == true { reload() }
        }
    }

    /// Rebuilds the backend from the settings as they are now, and checks it.
    ///
    /// Call after changing anything `UserDefaults` doesn't announce (a cloud
    /// key in the Keychain). Changes to the inference keys themselves call it
    /// on their own.
    func reload() {
        fingerprint = currentFingerprint()
        let id = settings.storedBackend ?? .none
        backend = settings.backend(for: id, secrets: secrets, makeLocal: { [localModels] modelID in
            // An unset choice follows the hardware: the catalogue's
            // recommendation for this device, as Flutter computes it on every
            // launch without storing it.
            LocalModelBackend(model: modelID.map { LocalModel.byID($0) } ?? LocalModel.recommendedHere(),
                              store: localModels)
        })
        revision += 1
        status = nil
        Task { await refreshStatus() }
    }

    /// Asks the current backend whether it can answer now, and Apple
    /// Intelligence what state it is in. Called on start, after every rebuild,
    /// and whenever the Ask tab appears.
    ///
    /// When Ollama turns out to be reachable, its model is loaded ahead of the
    /// first question (`warmUp`), as Flutter's `refreshStatus` does: a cold
    /// load of a large model is what otherwise times out the first answer.
    func refreshStatus() async {
        platformAvailability = FoundationModelsBackend.systemAvailability()
        let checked = backend
        let revision = revision
        let result = await checked.checkStatus()
        guard revision == self.revision else { return }
        status = result
        if !result.available {
            Self.logger.info("\(checked.displayName, privacy: .public) unavailable: \(result.detail ?? "", privacy: .public)")
        }
        if result.available, let ollama = checked as? OllamaBackend {
            // Detached from the screen: the warm-up outlives whichever view
            // asked for the status, and its result is deliberately ignored.
            Task.detached { await ollama.warmUp() }
        }
    }

    // MARK: - Cloud keys

    // The Keychain half of Flutter's `setCloudKey`/`hasCloudKey`
    // (inference_provider.dart). Here rather than in the screen because a key
    // change must rebuild the backend, and the Keychain, unlike
    // `UserDefaults`, sends no notice of it.

    /// Whether a key is saved for `provider`.
    func hasCloudKey(for provider: CloudProvider) async -> Bool {
        await Self.readKey(provider, settings: settings, secrets: secrets).isEmpty == false
    }

    /// Saves `key` for `provider` (trimmed; empty removes the saved key) and
    /// rebuilds the backend so the next question uses it.
    func setCloudKey(_ key: String, for provider: CloudProvider) async throws {
        try await inTurn { [secrets] in try await Self.writeKey(key, provider, to: secrets) }
        reload()
    }

    /// Saves the custom service's address, removing the key saved for the old
    /// one when it is on another server. True when it was.
    func setCustomBaseURL(_ url: String) async throws -> Bool {
        let removed = try await inTurn { [settings, secrets] in
            try await Self.moveCustomService(to: url, settings: settings, secrets: secrets)
        }
        reload()
        return removed
    }

    /// Saves the custom service's address and the key entered for it, with
    /// nothing able to come between the two. Rebuilds the backend even if it
    /// fails, since the old address's key may have gone by then.
    func setCustomService(_ url: String, key: String) async throws {
        defer { reload() }
        try await inTurn { [settings, secrets] in
            try await Self.setCustomService(url, key: key, settings: settings, secrets: secrets)
        }
    }

    /// The last change to a key or to the address one belongs to.
    @ObservationIgnored private var keyChange: Task<Void, Never>?

    /// Runs `change` once the ones before it are done, so removing the old
    /// address's key can't take a new one saved while it was looking.
    private func inTurn<T: Sendable>(_ change: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = keyChange
        let mine = Task {
            await previous?.value
            return try await change()
        }
        keyChange = Task { _ = await mine.result }
        return try await mine.value
    }

    // `@concurrent`: Keychain calls are synchronous and touch the security
    // daemon, so they stay off the main actor, which approachable
    // concurrency would otherwise run them on.

    @concurrent
    private nonisolated static func readKey(_ provider: CloudProvider, settings: InferenceSettings,
                                            secrets: any SecretStore) async -> String {
        settings.cloudKey(for: provider, secrets: secrets)
    }

    @concurrent
    private nonisolated static func bindCustomKey(settings: InferenceSettings,
                                                  secrets: any SecretStore) async throws -> Bool {
        try settings.bindCustomKey(secrets: secrets)
    }

    @concurrent
    private nonisolated static func writeKey(_ key: String, _ provider: CloudProvider,
                                             to secrets: any SecretStore) async throws {
        try secrets.setAPIKey(key, for: provider)
    }

    @concurrent
    private nonisolated static func moveCustomService(to url: String, settings: InferenceSettings,
                                                      secrets: any SecretStore) async throws -> Bool {
        try settings.moveCustomService(to: url, secrets: secrets)
    }

    @concurrent
    private nonisolated static func setCustomService(_ url: String, key: String, settings: InferenceSettings,
                                                     secrets: any SecretStore) async throws {
        try settings.setCustomService(url, key: key, secrets: secrets)
    }

    // MARK: - Watching the settings

    private func settingsMayHaveChanged() {
        if currentFingerprint() != fingerprint { reload() }
    }

    private func currentFingerprint() -> [String?] {
        [settings.storedBackend?.rawValue, settings.ollamaHost, settings.ollamaModel,
         settings.cloudProvider.id, settings.cloudModel, settings.customBaseURL, settings.localModelID]
    }
}
