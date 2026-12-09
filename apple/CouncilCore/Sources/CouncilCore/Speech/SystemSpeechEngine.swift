// The operating system's own voices, through AVSpeechSynthesizer.

import AVFoundation
import Foundation

/// Apple's voices: the Premium and Enhanced ones a reader can download in
/// Settings ▸ Accessibility ▸ Spoken Content, the compact ones every device
/// has, and the reader's own Personal Voice once they allow it.
///
/// Siri's voices aren't offered to apps (only VoiceOver and Apple's own apps
/// get them), so they don't appear here. Everything `speechVoices()` returns
/// does, so a voice Apple opens to apps later turns up by itself.
@MainActor
public final class SystemSpeechEngine: NSObject, SpeechEngine {
    nonisolated static let prefix = "system:"

    private let synthesizer = AVSpeechSynthesizer()
    /// The utterance being said and who is waiting for it to end.
    private var pending: (utterance: AVSpeechUtterance, done: CheckedContinuation<Void, any Error>)?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func voices() async -> [SpeechVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter(Self.isOffered)
            .sorted(by: Self.isBetter)
            .map(Self.voice)
    }

    public func owns(_ voice: SpeechVoice) -> Bool {
        voice.id.hasPrefix(Self.prefix)
    }

    public func speak(_ text: String, voice: SpeechVoice, rate: Double) async throws {
        try Task.checkCancellation()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: String(voice.id.dropFirst(Self.prefix.count)))
        utterance.rate = Self.utteranceRate(rate)
        // A breath between sentences, as a reader takes; the player adds
        // nothing of its own.
        utterance.postUtteranceDelay = 0.08
        let id = ObjectIdentifier(utterance)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                // A previous line still waiting (its task cancelled but the
                // synthesiser not yet told): end it first.
                if let old = pending {
                    pending = nil
                    old.done.resume(throwing: CancellationError())
                    synthesizer.stopSpeaking(at: .immediate)
                }
                pending = (utterance, done)
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    /// Stops the utterance `id` if it is still the one being said; a later
    /// line that has taken its place is left alone.
    private func cancel(_ id: ObjectIdentifier) {
        guard let current = pending, ObjectIdentifier(current.utterance) == id else { return }
        pending = nil
        synthesizer.stopSpeaking(at: .immediate)
        current.done.resume(throwing: CancellationError())
    }

    private func finished(_ id: ObjectIdentifier) {
        guard let current = pending, ObjectIdentifier(current.utterance) == id else { return }
        pending = nil
        current.done.resume()
    }

    // MARK: - Personal Voice

    /// Whether the reader has let Council use their Personal Voice.
    nonisolated public static var personalVoiceAuthorized: Bool {
        AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized
    }

    /// Whether asking would show the system's prompt; once denied, only
    /// Settings can change it.
    nonisolated public static var canRequestPersonalVoice: Bool {
        AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .notDetermined
    }

    /// Asks to use the reader's Personal Voice. True if allowed. Not on the
    /// main actor: the system answers on a queue of its own.
    nonisolated public static func requestPersonalVoice() async -> Bool {
        await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                done.resume(returning: status == .authorized)
            }
        }
    }

    // MARK: - Choosing and describing voices

    /// English voices, and the reader's Personal Voice in any language. The
    /// novelty voices (Bubbles, Zarvox) and the old Eloquence ones are left
    /// out: nobody reads Scripture with them.
    nonisolated static func isOffered(_ voice: AVSpeechSynthesisVoice) -> Bool {
        if voice.voiceTraits.contains(.isPersonalVoice) { return true }
        if voice.voiceTraits.contains(.isNoveltyVoice) { return false }
        if voice.identifier.contains(".eloquence.") || voice.identifier.contains(".speech.synthesis.") {
            return false
        }
        return voice.language.hasPrefix("en")
    }

    /// Personal Voice first, then Premium, Enhanced and compact, and by
    /// name within each.
    nonisolated static func isBetter(_ a: AVSpeechSynthesisVoice, _ b: AVSpeechSynthesisVoice) -> Bool {
        let personalA = a.voiceTraits.contains(.isPersonalVoice)
        let personalB = b.voiceTraits.contains(.isPersonalVoice)
        if personalA != personalB { return personalA }
        if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
        if a.name != b.name { return a.name < b.name }
        return a.language < b.language
    }

    nonisolated static func voice(_ voice: AVSpeechSynthesisVoice) -> SpeechVoice {
        let quality: String
        if voice.voiceTraits.contains(.isPersonalVoice) {
            quality = String(localized: "Personal Voice")
        } else {
            switch voice.quality {
            case .premium: quality = String(localized: "Premium")
            case .enhanced: quality = String(localized: "Enhanced")
            default: quality = String(localized: "Compact")
            }
        }
        let accent = Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language
        return SpeechVoice(id: prefix + voice.identifier, name: voice.name, detail: "\(quality) · \(accent)",
                           kind: .system, language: voice.language)
    }

    /// AVSpeechUtterance's rate runs 0–1 with 0.5 the voice's natural pace,
    /// and isn't linear: 0.6 already sounds hurried. A speed of 2 maps to
    /// about 0.7, and 0.75 to 0.45.
    nonisolated static func utteranceRate(_ rate: Double) -> Float {
        let natural = Double(AVSpeechUtteranceDefaultSpeechRate)
        let mapped = rate >= 1 ? natural + (rate - 1) * 0.2 : natural - (1 - rate) * 0.2
        return Float(min(max(mapped, Double(AVSpeechUtteranceMinimumSpeechRate)),
                         Double(AVSpeechUtteranceMaximumSpeechRate)))
    }
}

extension SystemSpeechEngine: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                              didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                              didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.cancel(id) }
    }
}
