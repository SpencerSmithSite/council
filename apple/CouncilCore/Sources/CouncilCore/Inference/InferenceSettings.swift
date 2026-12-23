// Port of the preference half of lib/src/services/inference/inference_provider.dart:
// its keys, defaults and setters, the opening-backend rule (`_openingBackend`,
// test/inference_default_backend_test.dart) and the `backend` getter that
// turns the settings into a backend.

import Foundation

/// The reader's choice of AI backend and its configuration.
///
/// Ordinary preferences in `UserDefaults`, under the Flutter app's own key
/// names and encodings, unprefixed (Phase 7 copies `flutter.<key>` across;
/// see `FlutterPreferences`). Cloud API keys are not here: they are the
/// reader's own credentials and live in the Keychain (`SecretStore`).
///
/// | Key | Type | Default | Notes |
/// |---|---|---|---|
/// | `inference_backend` | `String` | see `openingBackend` | An `InferenceBackendID` raw value; an unknown one reads as `none` |
/// | `ollama_host` | `String` | `http://localhost:11434` | Trimmed when set |
/// | `ollama_model` | `String` | empty | Trimmed when set; blank on purpose (`OllamaBackend.defaultModel`) |
/// | `cloud_provider` | `String` | `anthropic` | A `CloudProvider` raw value; an unknown one reads as `anthropic` |
/// | `cloud_model` | `String` | the provider's `defaultModel` | Reset to the new provider's default when the provider changes |
/// | `cloud_custom_url` | `String` | empty | The custom provider's address, trimmed |
/// | `cloud_custom_model` | `String` | empty | The custom provider's model, trimmed; kept apart from `cloud_model` so switching providers doesn't lose it |
/// | `local_model` | `String` | none stored | The downloaded model's id; unset means "whatever the catalogue recommends for this device" |
/// | `has_onboarded` | `Bool` | false | Read only, by `openingBackend`; the onboarding flow owns it |
///
/// Each property reads `UserDefaults` directly (no cached copy, so two
/// instances never disagree); an `@Observable` model in the app wraps it for
/// SwiftUI, as `ReaderPreferences` is wrapped.
///
/// `Sendable` although `UserDefaults` isn't marked so: `UserDefaults` is
/// documented as thread-safe, and this holds nothing else.
public struct InferenceSettings: Sendable {
    public enum Key {
        public static let backend = "inference_backend"
        public static let ollamaHost = "ollama_host"
        public static let ollamaModel = "ollama_model"
        public static let cloudProvider = "cloud_provider"
        public static let cloudModel = "cloud_model"
        public static let customBaseURL = "cloud_custom_url"
        public static let customModel = "cloud_custom_model"
        public static let localModel = "local_model"
        /// Owned by onboarding (Flutter's `SettingsService`); read here, as
        /// the Dart reads it directly rather than ordering one load after the
        /// other.
        public static let hasOnboarded = "has_onboarded"
    }

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Backend

    /// The stored choice, or nil if the reader has never had one. An id this
    /// build doesn't know (written by a later one, say) reads as `.none`, as
    /// the Dart `backend` getter falls back to search-only.
    public var storedBackend: InferenceBackendID? {
        guard let raw = defaults.object(forKey: Key.backend) as? String else { return nil }
        return InferenceBackendID(rawValue: raw) ?? InferenceBackendID.none
    }

    public func setBackend(_ id: InferenceBackendID) {
        defaults.set(id.rawValue, forKey: Key.backend)
    }

    /// The backend to use: the stored choice, or, for a reader who has never
    /// chosen, the opening one (written back).
    ///
    /// `platformModelReady` is whether Apple Intelligence can answer right now
    /// (`FoundationModelsBackend().availability.isAvailable`), and
    /// `localModelSupported` whether this device can run a downloaded model at
    /// all (the MLX catalogue's own check). Passed in so the rule can be tested
    /// without either.
    ///
    /// Search-only used to be the opening choice, which meant onboarding
    /// opened on the app's least capable setting and every reader who wanted
    /// an answer had to go and find the option that gives one. The two private
    /// backends are better openings and cost nothing to preselect: the
    /// device's own model when it can answer right now (installed, no account,
    /// no key, nothing leaving the device), and otherwise the local download,
    /// the same bargain one step further away. Neither downloads anything by
    /// being selected. Failing both, search-only stands.
    ///
    /// Ready rather than merely offered: the picker shows an Apple
    /// Intelligence row that is only switched off, since the row says where
    /// the switch is, but starting a reader on a backend that can't answer yet
    /// is worse than starting them on the download.
    ///
    /// Written back, because a default the reader was shown and left alone is
    /// a choice and has to survive the launch after onboarding, and a default
    /// that re-derived itself each launch would move under them as
    /// availability changed.
    ///
    /// Only for a reader who hasn't been through onboarding. An install with
    /// no stored backend but onboarding behind it has already been offered
    /// this choice and left it at search-only; switching a model on now
    /// wouldn't be a default, it would be changing their mind for them. That
    /// case returns `.none` without writing it, as in Dart.
    public func resolveBackend(platformModelReady: Bool, localModelSupported: Bool) -> InferenceBackendID {
        if let stored = storedBackend { return stored }
        if defaults.bool(forKey: Key.hasOnboarded) { return .none }
        let id: InferenceBackendID = platformModelReady ? .platform : localModelSupported ? .local : .none
        setBackend(id)
        return id
    }

    // MARK: - Ollama

    public var ollamaHost: String {
        (defaults.object(forKey: Key.ollamaHost) as? String) ?? OllamaBackend.defaultHost
    }

    public var ollamaModel: String {
        (defaults.object(forKey: Key.ollamaModel) as? String) ?? OllamaBackend.defaultModel
    }

    /// Sets either or both, trimmed. Both keys are written, as Dart's
    /// `setOllama` writes both.
    public func setOllama(host: String? = nil, model: String? = nil) {
        let newHost = host.map(DartText.trimmed) ?? ollamaHost
        let newModel = model.map(DartText.trimmed) ?? ollamaModel
        defaults.set(newHost, forKey: Key.ollamaHost)
        defaults.set(newModel, forKey: Key.ollamaModel)
    }

    // MARK: - Cloud

    public var cloudProvider: CloudProvider {
        CloudProvider(id: (defaults.object(forKey: Key.cloudProvider) as? String) ?? CloudProvider.anthropic.id)
    }

    /// The model for the current provider: for a custom service, its own
    /// (`customModel`).
    public var cloudModel: String {
        if cloudProvider == .custom { return customModel }
        return (defaults.object(forKey: Key.cloudModel) as? String) ?? cloudProvider.defaultModel
    }

    /// Switches provider and resets the model to the new provider's default:
    /// a Claude model name means nothing to Gemini. A custom service keeps
    /// its own address and model, so switching away and back loses nothing.
    public func setCloudProvider(_ provider: CloudProvider) {
        defaults.set(provider.id, forKey: Key.cloudProvider)
        defaults.set(provider == .custom ? customModel : provider.defaultModel, forKey: Key.cloudModel)
    }

    public func setCloudModel(_ model: String) {
        if cloudProvider == .custom { defaults.set(DartText.trimmed(model), forKey: Key.customModel) }
        defaults.set(model, forKey: Key.cloudModel)
    }

    /// The address of the reader's OpenAI-compatible service, as typed.
    public var customBaseURL: String {
        (defaults.object(forKey: Key.customBaseURL) as? String) ?? ""
    }

    public var customModel: String {
        (defaults.object(forKey: Key.customModel) as? String) ?? ""
    }

    /// Where the stored cloud choice sends questions (`CloudBackend.destination`),
    /// for the privacy line when the cloud backend isn't the current one.
    public var cloudDestination: String {
        CloudBackend(provider: cloudProvider, model: cloudModel, apiKey: "",
                     baseURL: cloudProvider == .custom ? customBaseURL : "").destination
    }

    public func setCustomBaseURL(_ url: String) {
        defaults.set(DartText.trimmed(url), forKey: Key.customBaseURL)
    }

    /// Saves the custom service's address. True when that removed the key
    /// saved in `secrets` for the old one (Flutter's `setCustomBaseUrl`).
    ///
    /// A key belongs to the service it was entered for, so moving to a
    /// different server (`CloudProvider.customOrigin`) removes it. A different
    /// path on the same server keeps it. A key saved alone, before its server
    /// was kept with it, is taken to be for the address saved now, and goes too
    /// if there is none. The key goes first: if it can't be removed this
    /// throws, and the address stays as it was.
    ///
    /// Touches the Keychain: not on the main actor.
    public func moveCustomService(to url: String, secrets: any SecretStore) throws -> Bool {
        try bindCustomKey(secrets: secrets)
        var removed = false
        if let stored = try secrets.secret(for: CloudProvider.custom.id), !stored.isEmpty,
           CustomKey(stored: stored)?.origin != CloudProvider.customOrigin(url) {
            try secrets.setSecret(nil, for: CloudProvider.custom.id)
            removed = true
        }
        setCustomBaseURL(url)
        return removed
    }

    /// Puts the server's name to a key that an earlier version saved alone:
    /// the server saved now, the only one it can have been for. Until that is
    /// done the key isn't used. True when there was one to do.
    ///
    /// Touches the Keychain: not on the main actor.
    @discardableResult
    public func bindCustomKey(secrets: any SecretStore) throws -> Bool {
        guard CloudProvider.customOrigin(customBaseURL) != nil,
              let stored = try secrets.secret(for: CloudProvider.custom.id), !stored.isEmpty,
              CustomKey(stored: stored) == nil else { return false }
        try secrets.setCustomKey(stored, at: customBaseURL)
        return true
    }

    /// The key to send to the current provider: for a custom service, only one
    /// entered for the server at its address.
    public func cloudKey(for provider: CloudProvider, secrets: any SecretStore) -> String {
        provider == .custom ? secrets.customKey(at: customBaseURL) : secrets.apiKey(for: provider)
    }

    /// Saves the custom service's address and the `key` entered for it (Flutter's
    /// `setCustomService`). The key is stored with the server it is for, so a
    /// failure partway leaves an address with no key, never one with another's.
    ///
    /// Touches the Keychain: not on the main actor.
    public func setCustomService(_ url: String, key: String, secrets: any SecretStore) throws {
        _ = try moveCustomService(to: url, secrets: secrets)
        try secrets.setCustomKey(key, at: url)
    }

    // MARK: - Local model

    /// The chosen downloaded model's id, or nil when the reader hasn't chosen.
    ///
    /// Unset means "recommend one": Flutter computes the recommendation from
    /// what the device can hold on every launch and doesn't store it, so an
    /// explicit pick (including a smaller model than the device could manage)
    /// is kept while an unmade choice follows the hardware. The MLX catalogue
    /// owns that recommendation.
    public var localModelID: String? {
        defaults.object(forKey: Key.localModel) as? String
    }

    public func setLocalModel(_ id: String) {
        defaults.set(id, forKey: Key.localModel)
    }

    // MARK: - Building the backend

    /// The backend `id` stands for, configured from these settings: Dart's
    /// `InferenceProvider.backend`, constructed fresh so configuration edits
    /// always take effect.
    ///
    /// `local` is built by `makeLocal`, given `localModelID`, because the MLX
    /// backend lives with its model catalogue. The cloud key is read from
    /// `secrets` now; a key that can't be read counts as no key (the backend
    /// then reports itself unavailable and says to add one).
    public func backend(for id: InferenceBackendID, secrets: any SecretStore,
                        transport: any HTTPTransport = URLSessionTransport(),
                        makeLocal: (_ modelID: String?) -> any InferenceBackend) -> any InferenceBackend {
        switch id {
        case .none:
            return RetrievalOnlyBackend()
        case .platform:
            return FoundationModelsBackend()
        case .local:
            return makeLocal(localModelID)
        case .ollama:
            return OllamaBackend(host: ollamaHost, model: ollamaModel, transport: transport)
        case .cloud:
            let provider = cloudProvider
            // Read once: the key is the one for this address and no other.
            let address = provider == .custom ? customBaseURL : ""
            return CloudBackend(provider: provider, model: cloudModel,
                                apiKey: provider == .custom ? secrets.customKey(at: address) : secrets.apiKey(for: provider),
                                baseURL: address, transport: transport)
        }
    }
}
