// Read-aloud's voices and its two settings. The Flutter app keeps the same
// keys (lib/src/speech/read_aloud_settings.dart), so a reader's choice of
// speed carries across; a voice id only carries where the same voice exists.

import Foundation

/// A voice a reader can choose in Settings ▸ Read Aloud.
public struct SpeechVoice: Sendable, Hashable, Identifiable {
    /// Where the voice comes from, which is how Settings groups them.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        /// A model that runs on the device (Supertonic).
        case onDevice
        /// One of the operating system's own voices.
        case system
        /// A provider's voice, reached with the reader's own API key.
        case cloud
    }

    /// Unique across engines: the engine's prefix, then its own id
    /// (`system:com.apple.voice.premium.en-US.Zoe`).
    public let id: String
    public let name: String
    /// A short description under the name: quality and accent.
    public let detail: String
    public let kind: Kind
    /// BCP 47, as `en-US`.
    public let language: String

    public init(id: String, name: String, detail: String, kind: Kind, language: String) {
        self.id = id
        self.name = name
        self.detail = detail
        self.kind = kind
        self.language = language
    }
}

/// The reader's read-aloud choices, in `UserDefaults`.
public enum ReadAloudSettings {
    public enum Key {
        /// The chosen `SpeechVoice.id`; absent until the reader picks one.
        public static let voice = "read_aloud_voice"
        /// Speed, a `Double`: 1 is the voice's natural pace.
        public static let rate = "read_aloud_rate"
    }

    /// The speeds offered, as audiobook players offer them.
    public static let rates: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]
    public static let defaultRate = 1.0

    /// What a voice says when a reader tries it in Settings.
    public static let sample = "Blessed is the man that walketh not in the counsel of the ungodly, but his delight is in the law of the Lord."

    public static func voiceID(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: Key.voice)
    }

    public static func setVoiceID(_ id: String?, in defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: Key.voice)
    }

    /// The saved speed, or 1 when there is none or it isn't one offered.
    public static func rate(in defaults: UserDefaults = .standard) -> Double {
        let saved = defaults.double(forKey: Key.rate)
        return rates.contains(saved) ? saved : defaultRate
    }

    public static func setRate(_ rate: Double, in defaults: UserDefaults = .standard) {
        defaults.set(rate, forKey: Key.rate)
    }

    /// "1×", "1.25×": how a speed is shown.
    public static func label(_ rate: Double) -> String {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return (formatter.string(from: NSNumber(value: rate)) ?? "\(rate)") + "×"
    }
}

/// Something that can say a line of text in one of its voices.
///
/// Main-actor bound: the player drives one engine at a time from the main
/// actor, and the system synthesiser wants its calls there. An engine that
/// synthesises its own audio does that work off the main actor inside
/// `speak`.
@MainActor
public protocol SpeechEngine: AnyObject, Sendable {
    /// The voices this engine offers now, best first.
    func voices() async -> [SpeechVoice]
    /// Whether `voice` is one of this engine's (by its id's prefix).
    func owns(_ voice: SpeechVoice) -> Bool
    /// Says `text` in `voice` at `rate` (1 is natural pace) and returns once
    /// it has been said. Cancelling the calling task stops the voice at once
    /// and throws `CancellationError`.
    func speak(_ text: String, voice: SpeechVoice, rate: Double) async throws
    /// `text` will be asked for next: an engine that makes its own audio can
    /// start on it now, so there's no gap between sentences.
    func prepare(_ text: String, voice: SpeechVoice, rate: Double)
}

public extension SpeechEngine {
    func prepare(_ text: String, voice: SpeechVoice, rate: Double) {}
}
