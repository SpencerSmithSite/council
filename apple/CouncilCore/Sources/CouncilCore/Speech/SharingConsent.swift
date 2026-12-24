import Foundation

/// The services the reader has said something may be sent to, as lines of one
/// string. Shared by the question asked before an answer is written by
/// someone else's AI (`CloudConsent` in the app) and the one asked before a
/// cloud voice reads aloud (`ReadAloudPlayer.consentNeeded`). Flutter's is
/// `cloudConsentKey`.
public enum SharingConsent {
    public static let storageKey = "ai_sharing_allowed"

    public static func isAllowed(_ key: String, in defaults: UserDefaults = .standard) -> Bool {
        (defaults.string(forKey: storageKey) ?? "").split(separator: "\n").contains { $0 == key }
    }

    public static func allow(_ key: String, in defaults: UserDefaults = .standard) {
        guard !isAllowed(key, in: defaults) else { return }
        let stored = defaults.string(forKey: storageKey) ?? ""
        defaults.set(stored.isEmpty ? key : stored + "\n" + key, forKey: storageKey)
    }
}
