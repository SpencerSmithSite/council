import CouncilCore
import Foundation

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
/// The answers are lines of one string under `ai_sharing_allowed`. Reset All
/// Settings leaves them, as it leaves the AI configuration they belong to;
/// choosing another backend is how a reader stops sending.
enum CloudConsent {
    static let storageKey = "ai_sharing_allowed"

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
        (defaults.string(forKey: storageKey) ?? "").split(separator: "\n").contains { $0 == request.key }
    }

    static func allow(_ request: Request, in defaults: UserDefaults = .standard) {
        guard !isAllowed(request, in: defaults) else { return }
        let stored = defaults.string(forKey: storageKey) ?? ""
        defaults.set(stored.isEmpty ? request.key : stored + "\n" + request.key, forKey: storageKey)
    }
}
