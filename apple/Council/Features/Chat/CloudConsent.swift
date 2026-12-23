import CouncilCore
import SwiftUI

/// Asking the reader, once per service, before a question is sent to an AI
/// run by someone else.
///
/// App Review Guideline 5.1.2(i) (November 2025): an app must say plainly
/// which third-party AI personal data goes to, and get the person's
/// permission, before it is sent. The amber line under the choice in AI
/// Backend says where questions go, but it can be dismissed and asks
/// nothing, so the first question to each service waits for a yes
/// (`ChatSession.pendingConsent`, shown by `ChatView`).
///
/// Only the cloud backend asks. Apple Intelligence, a downloaded model and
/// Ollama are the device's or the reader's own; a Custom service on this
/// machine or the reader's own network (`BackendChoice.Privacy.server`) is
/// too. A Custom service anywhere else asks, named by its host.
///
/// The answers are kept by `SharingConsent`. Reset All
/// Settings leaves them, as it leaves the AI configuration they belong to;
/// choosing another backend is how a reader stops sending.
enum CloudConsent {
    /// One service to ask about.
    struct Request: Equatable {
        /// What the reader knows it as: "Claude", or a custom host.
        let service: String
        /// Who receives the data: "Anthropic", or the custom host again.
        let company: String
        /// Remembers the answer for this service only.
        let key: String
    }

    /// The service `backend` sends questions to, when it needs asking about.
    static func request(for backend: any InferenceBackend) -> Request? {
        guard let cloud = backend as? CloudBackend else { return nil }
        switch cloud.provider {
        case .custom:
            guard case .offDevice = BackendChoice.Privacy.server(address: cloud.baseURL) else { return nil }
            let host = cloud.host.isEmpty ? String(localized: "the service you set up") : cloud.host
            return Request(service: host, company: host, key: "server:\(cloud.host.lowercased())")
        case let provider:
            return Request(service: provider.label, company: company(provider), key: "cloud:\(provider.rawValue)")
        }
    }

    /// The company behind each built-in provider, which is who the data goes
    /// to and whose privacy policy applies.
    static func company(_ provider: CloudProvider) -> String {
        switch provider {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .gemini: "Google"
        case .xai: "xAI"
        case .custom: provider.label
        }
    }

    static func isAllowed(_ request: Request, in defaults: UserDefaults = .standard) -> Bool {
        SharingConsent.isAllowed(request.key, in: defaults)
    }

    static func allow(_ request: Request, in defaults: UserDefaults = .standard) {
        SharingConsent.allow(request.key, in: defaults)
    }
}

extension View {
    /// Asks before a cloud voice is sent its first line: in Settings for a
    /// voice being chosen or tried there, and over the main window for a
    /// reading, wherever it was started from.
    func asksBeforeCloudVoice(_ player: ReadAloudPlayer, inSettings: Bool) -> some View {
        modifier(CloudVoiceConsent(player: player, inSettings: inSettings))
    }
}

private struct CloudVoiceConsent: ViewModifier {
    let player: ReadAloudPlayer
    let inSettings: Bool

    private var request: ReadAloudPlayer.ConsentRequest? {
        guard let request = player.consentNeeded, request.inSettings == inSettings else { return nil }
        return request
    }

    /// Ends when the request does. Closing by itself says nothing: only the
    /// buttons answer, since an answer to a request already answered (by the
    /// closing, or in another window) counts for nothing.
    private var shown: Binding<Bool> {
        Binding { request != nil } set: { _ in }
    }

    func body(content: Content) -> some View {
        content.alert(
            request.map { Text("Send what you listen to to \($0.provider.label)?") } ?? Text(verbatim: ""),
            isPresented: shown, presenting: request
        ) { request in
            Button("Allow") { player.allow(request) }
            Button("Don't Allow", role: .cancel) { player.refuse(request) }
        } message: { request in
            Text(Self.message(request.provider))
        }
    }

    private static func message(_ provider: CloudVoiceProvider) -> String {
        let who = provider.label == provider.company
            ? provider.company
            : String(localized: "\(provider.company), the maker of \(provider.label)")
        return String(localized: """
            The text being read aloud will be sent to \(who), on your API key, so it can be spoken. \
            \(provider.company)'s privacy policy covers what it receives. Council collects nothing itself.

            You can choose another voice in Settings, under Read Aloud.
            """)
    }
}
