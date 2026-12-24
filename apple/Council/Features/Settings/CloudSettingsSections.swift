import CouncilCore
import SwiftUI

/// The cloud backend's settings: provider, model, the reader's API key, and
/// the warning that this is the one option that sends questions off the
/// device. Flutter's `_CloudSettings` (lib/src/screens/ai_backend_screen.dart).
///
/// The key is a `SecureField` saved to the Keychain on submit (or Save Key),
/// never to `UserDefaults`; `InferenceModel.setCloudKey` rebuilds the backend
/// afterwards, since the Keychain sends no change notice. The field is
/// cleared once saved, as Flutter clears it, so the key isn't left sitting in
/// the view.
///
/// A custom (OpenAI-compatible) service asks for more, in the order it is
/// needed: its address, then the key, then the model, which can be typed or,
/// once a connection test has listed the service's models, chosen from them
/// (as Ollama's section does). Its key is optional.
struct CloudSettingsSections: View {
    @Environment(AppModel.self) private var app
    @Environment(\.councilPalette) private var palette

    /// The stored provider and model, from the current backend.
    let provider: CloudProvider
    let model: String
    /// The custom service's stored address; empty for the named providers.
    let baseURL: String

    @State private var keyDraft = ""
    /// The server the key being typed was typed for: the one the address on
    /// screen named, or nil for a key typed before its address.
    @State private var keyDraftOrigin: String?
    /// What the reader asked to have tested: the address, and the key being
    /// typed, as they stood when they asked. A test takes these and not the
    /// fields, which may say something else by the time it starts. One the
    /// screen runs by itself uses only what is saved.
    @State private var asked: (address: String, key: String)?
    /// Moves on with each key saved for the custom service, which is then
    /// tested with it.
    @State private var keySaves = 0
    @State private var addressDraft: String
    @State private var addressError: String?
    /// What happened to the key when the address changed.
    @State private var addressNote: String?
    /// Whether the address has changed since the last test that got an answer,
    /// so the stored model may belong to another service.
    @State private var addressMoved = false
    @State private var modelDraft: String
    /// Models the custom service listed on the last successful test, or nil
    /// before one has succeeded.
    @State private var models: [String]?
    @State private var testing = false
    @State private var result: (ok: Bool, message: String)?
    /// Bumped by each test, so a slow one that finishes after a newer one
    /// started doesn't overwrite it.
    @State private var testGeneration = 0
    /// Whether a key is saved for `provider`; nil until the Keychain has
    /// answered.
    @State private var hasKey: Bool?
    @State private var confirmingRemove = false
    @State private var failure: String?
    /// The warnings dismissed (`PrivacyNotices`), this section's among them.
    @AppStorage(PrivacyNotices.storageKey) private var dismissedNotices = ""
    @FocusState private var keyFocused: Bool

    init(provider: CloudProvider, model: String, baseURL: String = "") {
        self.provider = provider
        self.model = model
        self.baseURL = baseURL
        _addressDraft = State(initialValue: baseURL)
        _modelDraft = State(initialValue: model)
    }

    private var inference: InferenceModel { app.inference }
    private var trimmedDraft: String { keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isCustom: Bool { provider == .custom }
    /// The provider's name before "API Key" and the like: nothing for a
    /// custom service, whose "Custom" would read as a kind of key.
    private var keyName: String { isCustom ? "" : provider.label + " " }

    var body: some View {
        providerSection
        keySection
        if isCustom { customModelSection }
        if leavesNetwork, !notices.dismissed(Self.warningKey) {
            warningSection
        }
    }

    // MARK: - Provider and model

    private var providerSection: some View {
        Section {
            Picker(selection: Binding(
                get: { provider },
                // Resets the model to the new provider's default: a Claude
                // model name means nothing to Gemini.
                set: { inference.settings.setCloudProvider($0) }
            )) {
                ForEach(CloudProvider.allCases) { provider in
                    Text(provider.label).tag(provider)
                }
            } label: {
                Text("Provider").foregroundStyle(palette.text)
            }
            if isCustom {
                TextField("Address", text: $addressDraft, prompt: Text("https://api.example.com/v1"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .textContentType(.URL)
                    #endif
                    .submitLabel(.go)
                    .onSubmit { saveAddress() }
                    .onChange(of: addressDraft) { addressError = nil }
                    .foregroundStyle(palette.text)
                    // Tests the stored address on arrival, and again when it
                    // changes, so the section opens on the service's models.
                    .task(id: [baseURL, String(keySaves)]) {
                        if CloudProvider.customEndpoint(baseURL) != nil { await test() }
                    }
                if let addressError {
                    Label(addressError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(palette.error)
                }
                if let addressNote {
                    Label(addressNote, systemImage: "info.circle")
                        .foregroundStyle(palette.secondaryLabel)
                }
            } else {
                Picker(selection: Binding(
                    get: { provider.models.contains(model) ? model : provider.defaultModel },
                    set: { inference.settings.setCloudModel($0) }
                )) {
                    ForEach(provider.models, id: \.self) { name in
                        Text(name).tag(name)
                    }
                } label: {
                    Text("Model").foregroundStyle(palette.text)
                }
            }
        } header: {
            Text("Provider")
        } footer: {
            if isCustom {
                Text("Any service with an OpenAI-compatible API, such as Maple AI, OpenRouter or LM Studio. Use the "
                     + "API address from its documentation, which often ends in /v1.")
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .councilListRow()
    }

    // MARK: - A custom service's model

    private var customModelSection: some View {
        Section {
            connectionRow

            if let models, !models.isEmpty {
                Picker(selection: Binding(
                    get: { models.contains(model) ? model : "" },
                    set: { chosen in
                        guard !chosen.isEmpty else { return }
                        modelDraft = chosen
                        inference.settings.setCloudModel(chosen)
                        // Drop the "Now choose one below" prompt once chosen.
                        if result?.ok == true {
                            result = (true, Self.availableMessage(models.count))
                        }
                    }
                )) {
                    // Unset until the reader picks, unless the stored model
                    // is on the list.
                    if !models.contains(model) {
                        Text("Choose a model").tag("")
                    }
                    ForEach(models, id: \.self) { name in
                        Text(name).tag(name)
                    }
                } label: {
                    Text("Model").foregroundStyle(palette.text)
                }
            } else {
                TextField("Model", text: $modelDraft, prompt: Text("The model’s name, as the service gives it"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { saveModel() }
                    .foregroundStyle(palette.text)
            }

            Button(models == nil ? "Test Connection and Load Models" : "Refresh Models",
                   systemImage: "arrow.clockwise") {
                saveModel()
                saveAddress()
            }
            .disabled(testing)
        } header: {
            Text("Model")
        } footer: {
            Text(models?.isEmpty == false
                 ? "Models this service offers."
                 : "Test the connection to choose from the service’s models, or type the name it gives.")
                .foregroundStyle(palette.secondaryLabel)
        }
        .councilListRow()
    }

    @ViewBuilder private var connectionRow: some View {
        if testing {
            Label {
                Text("Connecting…").foregroundStyle(palette.secondaryLabel)
            } icon: {
                ProgressView().controlSize(.small)
            }
        } else if let result {
            Label {
                Text(result.message)
                    .foregroundStyle(result.ok ? palette.text : palette.error)
            } icon: {
                Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(result.ok ? palette.accent : palette.error)
            }
        }
    }

    private func saveModel() {
        let trimmed = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard models?.isEmpty != false, trimmed != model else { return }
        inference.settings.setCloudModel(trimmed)
    }

    private static var badAddress: String {
        String(localized: "Enter an address starting with https:// (or http:// for this computer or your network), such as https://api.example.com/v1.")
    }

    /// Validates and saves the typed address, then tests it. Saving changes
    /// `baseURL`, whose `.task` runs the test; an unchanged address is
    /// tested here.
    private func saveAddress() {
        let trimmed = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CloudProvider.customEndpoint(trimmed) != nil else {
            addressError = Self.badAddress
            return
        }
        guard typedKeyIsFor(trimmed) else { return }
        addressError = nil
        addressDraft = trimmed
        asked = (trimmed, trimmedDraft)
        if trimmed != baseURL {
            Task { await move(to: trimmed) }
        } else {
            Task { await test() }
        }
    }

    /// Whether the key being typed, if there is one, was typed for the server
    /// at `address`. If not it is cleared, and the reader told to enter one
    /// again.
    private func typedKeyIsFor(_ address: String) -> Bool {
        guard !trimmedDraft.isEmpty, let typedFor = keyDraftOrigin,
              typedFor != CloudProvider.customOrigin(address) else { return true }
        keyDraft = ""
        keyDraftOrigin = nil
        failure = String(localized: "The key you typed was for the address before this one, so it was not used. Enter one for this address if it needs it.")
        return false
    }

    /// Saves a new address, saying so if that removed the key saved for the
    /// old one.
    private func move(to address: String) async {
        do {
            addressMoved = true
            let keyRemoved = try await inference.setCustomBaseURL(address)
            if keyRemoved { hasKey = false }
            addressNote = keyRemoved
                ? String(localized: "Your saved key was not for this address, so it was removed. Enter one for this address if it needs it.")
                : nil
        } catch {
            addressMoved = false
            asked = nil
            addressError = String(localized: "The key saved for the old address couldn’t be removed, so the address was not changed. Try again.")
        }
    }

    /// Lists the service's models with the saved key (or, when the reader
    /// asked for the test, the one they had typed, so it can be tried before
    /// it is saved), and keeps the stored model only if the service has it.
    private func test() async {
        testGeneration += 1
        let generation = testGeneration
        testing = true
        let address = baseURL
        let typed = asked?.address == address ? asked?.key ?? "" : ""
        asked = nil
        // Only the custom service's own key, and only for the address it was
        // saved with.
        let saved = (inference.backend as? CloudBackend).flatMap {
            $0.provider == .custom && $0.baseURL == address ? $0.apiKey : nil
        } ?? ""
        let key = typed.isEmpty ? saved : typed
        let outcome = await Self.probe(baseURL: address, key: key)
        guard generation == testGeneration else { return }
        testing = false
        // The answer is about one service. If the reader has gone on to
        // another, what it lists says nothing about that one's model.
        guard inference.settings.cloudProvider == .custom, inference.settings.customBaseURL == address else { return }

        switch outcome {
        case .failure(let message):
            models = nil
            result = (false, message)
        case .success(let found) where found.isEmpty:
            models = []
            result = (true, String(localized: "Connected, but the service listed no models. Type the model’s name below."))
        case .success(let found):
            let current = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen = found.contains(current) ? current : nil
            let moved = addressMoved
            addressMoved = false
            if chosen == nil, !moved, !current.isEmpty {
                // The same service as before, so the model they chose there
                // stands. Some services answer to names they don't list, and
                // this test also runs by itself when the screen opens.
                models = found
                let count = found.count == 1 ? "1 model" : "\(found.count) models"
                result = (true, String(localized: "Connected — \(count) available. “\(current)” is not one of them: choose another below if it has stopped answering."))
                return
            }
            modelDraft = chosen ?? ""
            if (chosen ?? "") != model { inference.settings.setCloudModel(chosen ?? "") }
            models = found
            let count = found.count == 1 ? "1 model" : "\(found.count) models"
            result = (true, chosen != nil
                ? Self.availableMessage(found.count)
                : String(localized: "Connected — \(count) found. Now choose one below."))
        }
    }

    private static func availableMessage(_ found: Int) -> String {
        let count = found == 1 ? "1 model" : "\(found) models"
        return String(localized: "Connected — \(count) available.")
    }

    private enum ProbeOutcome: Sendable {
        case success([String])
        case failure(String)
    }

    /// The model list, off the main actor.
    @concurrent
    private nonisolated static func probe(baseURL: String, key: String) async -> ProbeOutcome {
        let backend = CloudBackend(provider: .custom, model: "", apiKey: key, baseURL: baseURL)
        do {
            return .success(try await backend.listModels())
        } catch let error as InferenceError {
            return .failure(error.message)
        } catch {
            return .failure(String(describing: error))
        }
    }

    // MARK: - The key

    private var keySection: some View {
        Section {
            SecureField(hasKey == true ? "Replace \(keyName)Key" : "\(keyName)API Key",
                        text: $keyDraft,
                        prompt: Text(hasKey == true ? "Key saved — enter a new one to replace it" : "Paste your key"))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($keyFocused)
                .submitLabel(.done)
                .onSubmit { save() }
                .onChange(of: keyDraft) { keyDraftOrigin = isCustom ? CloudProvider.customOrigin(addressDraft) : nil }
                .foregroundStyle(palette.text)
                // On this row rather than the section: a modifier on a
                // `Section` runs once per row.
                .task(id: provider) {
                    hasKey = nil
                    hasKey = await inference.hasCloudKey(for: provider)
                }

            Button("Save Key", systemImage: "key") { save() }
                .disabled(trimmedDraft.isEmpty)

            if hasKey == true {
                Button("Remove Key…", systemImage: "trash", role: .destructive) {
                    confirmingRemove = true
                }
                .confirmationDialog("Remove your \(keyName)key?", isPresented: $confirmingRemove,
                                    titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { remove() }
                    Button("Keep", role: .cancel) {}
                } message: {
                    Text(isCustom
                         ? "It is deleted from this device’s keychain. Questions go to your provider without a key "
                             + "until you add one again."
                         : "It is deleted from this device’s keychain. Questions can’t go to \(provider.label) "
                             + "until you add a key again.")
                }
            }

            if let keyURL = provider.keyURL {
                Link(destination: keyURL) {
                    Label("Get a \(provider.label) Key", systemImage: "arrow.up.forward.square")
                }
                .councilLink()
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.circle")
                    .foregroundStyle(palette.error)
            }
        } header: {
            Text("API Key")
        } footer: {
            // Only the instruction: where the key is kept went with the
            // other explanatory footers.
            if isCustom {
                Text("Leave it empty if your service doesn’t need one.")
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .councilListRow()
    }

    private func save() {
        let key = trimmedDraft
        guard !key.isEmpty else { return }
        guard isCustom else { return write(key) }
        // The key is for the address on screen, not the one saved before, so
        // the two are saved together, and a key never without one.
        let address = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CloudProvider.customEndpoint(address) != nil else {
            addressError = Self.badAddress
            return
        }
        guard typedKeyIsFor(address) else { return }
        if address != baseURL { addressMoved = true }
        write(key, at: address)
    }

    private func remove() {
        write("")
    }

    /// Writes (or, empty, deletes) the key off the main actor, with the custom
    /// service's `address` where it is for that, then reloads the backend so
    /// the status above says whether it is usable.
    private func write(_ key: String, at address: String? = nil) {
        let provider = provider
        Task {
            do {
                if let address {
                    try await inference.setCustomService(address, key: key)
                    addressNote = nil
                    keySaves += 1
                } else {
                    try await inference.setCloudKey(key, for: provider)
                }
                failure = nil
                // Not one typed since.
                if trimmedDraft == key || key.isEmpty { keyDraft = "" }
                keyFocused = false
                hasKey = !key.isEmpty
            } catch {
                // A replacement that failed may have lost the one before it.
                hasKey = await inference.hasCloudKey(for: provider)
                failure = String(localized: "Couldn’t save to the keychain: \(String(describing: error))")
            }
        }
    }

    // MARK: - Off the device

    private var notices: PrivacyNotices {
        PrivacyNotices(stored: dismissedNotices) { dismissedNotices = $0 }
    }

    /// The `PrivacyNotices` key for this section: one for every provider, as
    /// its words are about all of them.
    private static let warningKey = "cloud:terms"

    /// Whether questions leave the reader's own network: always for the
    /// named providers; for a custom service only when its saved address is
    /// beyond this machine and their network (`BackendChoice.Privacy.server`).
    private var leavesNetwork: Bool {
        guard isCustom else { return true }
        if case .offDevice = BackendChoice.Privacy.server(address: baseURL) { return true }
        return false
    }

    /// The one option that sends a reader's questions off the device: the
    /// app's central promise reversed. A caution, in amber, not the error red
    /// (nothing is broken), read once and then dismissed; the backend's row
    /// still says the question goes to the provider. Flutter's wording.
    private var warningSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 8) {
                    Text("With a cloud key, your questions and the passages retrieved for them are sent to that "
                         + "provider. Every other option keeps them on your device.")
                    Text("What happens to them after that is governed by that provider’s privacy policy and "
                         + "data-retention terms, not by this app. Depending on your account and their current "
                         + "terms, they may retain your questions, have staff review them, or use them to train "
                         + "models. Council cannot see, control, or undo any of that — check the terms of "
                         + "whichever provider you use.")
                }
                .font(.councilStyle(.subheadline))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "icloud.and.arrow.up")
                    .foregroundStyle(palette.caution)
            }
            Button("Dismiss") { notices.dismiss(Self.warningKey) }
                .tint(palette.accent)
        } header: {
            Text("Privacy")
        }
        .councilListRow()
    }
}
