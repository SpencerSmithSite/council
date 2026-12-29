// Cloud voices, reached with the reader's own API key: Gemini and Grok with
// the keys already saved for answers in Settings ▸ AI, ElevenLabs with its
// own. The Flutter app has the same (lib/src/speech/cloud_speech_engine.dart).
//
// OpenAI's speech endpoint isn't offered: OpenAI has deprecated its
// text-to-speech models and the endpoint shuts down on 6 January 2027.

import CryptoKit
import Foundation
import Observation

/// A provider of cloud voices.
public enum CloudVoiceProvider: String, CaseIterable, Sendable, Identifiable {
    case gemini
    case xai
    case elevenlabs

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .gemini: "Gemini"
        case .xai: "Grok"
        case .elevenlabs: "ElevenLabs"
        }
    }

    /// The answers provider whose key this uses, or nil for ElevenLabs,
    /// which has its own.
    public var sharedKey: CloudProvider? {
        switch self {
        case .gemini: .gemini
        case .xai: .xai
        case .elevenlabs: nil
        }
    }

    /// The Keychain account of its own key, named as the answers providers' are
    /// (by bare id).
    public static let elevenLabsAccount = "elevenlabs"

    /// Who receives what is read aloud, and whose privacy policy applies.
    public var company: String {
        switch self {
        case .gemini: "Google"
        case .xai: "xAI"
        case .elevenlabs: "ElevenLabs"
        }
    }

    /// What the reader's yes to it is kept under (`SharingConsent`). Not the
    /// answers providers' key, since what is sent is something else.
    var consentKey: String { "voice:\(rawValue)" }

    /// The provider whose voice `id` names ("cloud:gemini:Kore"), or nil for
    /// a voice of the device's.
    static func ofVoice(_ id: SpeechVoice.ID) -> CloudVoiceProvider? {
        let parts = id.split(separator: ":")
        guard parts.count > 2, parts[0] == "cloud" else { return nil }
        return CloudVoiceProvider(rawValue: String(parts[1]))
    }

    /// The model's own pace control, where it has one: the range a reading
    /// speed is clamped to before the rest is made up in playback.
    var speedRange: ClosedRange<Double>? {
        switch self {
        case .gemini: nil
        case .xai: 0.7...1.5
        case .elevenlabs: 0.7...1.2
        }
    }
}

/// One request for one line, and what came back. Pure, so it can be tested
/// without a network.
enum CloudSpeechRequest {
    static let geminiModel = "gemini-3.8-flash-tts"
    static let elevenLabsModel = "eleven_multilingual_v2"
    static let sampleRate = 24_000

    /// Gemini's prebuilt voices with Google's one-word descriptions.
    static let geminiVoices: [(name: String, style: String, gender: String)] = [
        ("Achernar", "Soft", "female"), ("Achird", "Friendly", "male"), ("Algenib", "Gravelly", "male"),
        ("Algieba", "Smooth", "male"), ("Alnilam", "Firm", "male"), ("Aoede", "Breezy", "female"),
        ("Autonoe", "Bright", "female"), ("Callirrhoe", "Easy-going", "female"), ("Charon", "Informative", "male"),
        ("Despina", "Smooth", "female"), ("Enceladus", "Breathy", "male"), ("Erinome", "Clear", "female"),
        ("Fenrir", "Excitable", "male"), ("Gacrux", "Mature", "female"), ("Iapetus", "Clear", "male"),
        ("Kore", "Firm", "female"), ("Laomedeia", "Upbeat", "female"), ("Leda", "Youthful", "female"),
        ("Orus", "Firm", "male"), ("Puck", "Upbeat", "male"), ("Pulcherrima", "Forward", "female"),
        ("Rasalgethi", "Informative", "male"), ("Sadachbia", "Lively", "male"),
        ("Sadaltager", "Knowledgeable", "male"), ("Schedar", "Even", "male"), ("Sulafat", "Warm", "female"),
        ("Umbriel", "Easy-going", "male"), ("Vindemiatrix", "Gentle", "female"), ("Zephyr", "Bright", "female"),
        ("Zubenelgenubi", "Casual", "male"),
    ]

    /// Grok's voices, for when its list can't be fetched.
    static let xaiVoices = ["Eve", "Ara", "Rex", "Sal", "Leo", "Atlas", "Luna", "Orion", "Celeste", "Helix"]

    /// The provider's own speed for `rate`, if it has a control.
    static func providerSpeed(_ rate: Double, for provider: CloudVoiceProvider) -> Double? {
        guard let range = provider.speedRange else { return nil }
        return min(max(rate, range.lowerBound), range.upperBound)
    }

    /// What playback adds on top of `providerSpeed`.
    static func tempo(_ rate: Double, for provider: CloudVoiceProvider) -> Float {
        Float(rate / (providerSpeed(rate, for: provider) ?? 1))
    }

    static func request(_ text: String, provider: CloudVoiceProvider, voice: String, rate: Double,
                        key: String) throws -> URLRequest {
        let speed = providerSpeed(rate, for: provider)
        var request: URLRequest
        let body: [String: Any]
        switch provider {
        case .gemini:
            request = URLRequest(url: URL(string:
                "https://generativelanguage.googleapis.com/v1beta/models/\(geminiModel):generateContent")!)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = [
                "contents": [["role": "user", "parts": [["text": text]]]],
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice]],
                        "languageCode": "en-US",
                    ],
                ],
            ]
        case .xai:
            request = URLRequest(url: URL(string: "https://api.x.ai/v1/tts")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = [
                "text": text,
                "language": "en",
                "voice_id": voice,
                "speed": speed ?? 1,
                "output_format": ["codec": "wav", "sample_rate": sampleRate],
            ]
        case .elevenlabs:
            let id = voice.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? voice
            request = URLRequest(url: URL(string:
                "https://api.elevenlabs.io/v1/text-to-speech/\(id)?output_format=pcm_\(sampleRate)")!)
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            body = [
                "text": text,
                "model_id": elevenLabsModel,
                "voice_settings": ["speed": speed ?? 1],
            ]
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 60
        return request
    }

    /// The samples in a successful response.
    static func decode(_ data: Data, from provider: CloudVoiceProvider) throws -> (samples: [Float], sampleRate: Int) {
        switch provider {
        case .gemini:
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]],
                  let inline = parts.lazy.compactMap({ $0["inlineData"] as? [String: Any] }).first,
                  let base64 = inline["data"] as? String,
                  let audio = Data(base64Encoded: base64)
            else { throw CloudSpeechError.noAudio(provider) }
            if let wav = PCMAudio.wav(audio) { return try playable(wav, from: provider) }
            // Raw L16; its rate is in the MIME type ("audio/L16;codec=pcm;rate=24000").
            let mime = inline["mimeType"] as? String ?? ""
            let rate = mime.split(separator: ";").lazy
                .compactMap { $0.hasPrefix("rate=") ? Int($0.dropFirst(5)) ?? 0 : nil }.first ?? sampleRate
            return try playable((PCMAudio.samples(int16: audio), rate), from: provider)
        case .xai:
            // A WAV is what was asked for. Anything else read as sound is
            // noise.
            guard let wav = PCMAudio.wav(data) else { throw CloudSpeechError.noAudio(provider) }
            return try playable(wav, from: provider)
        case .elevenlabs:
            return (PCMAudio.samples(int16: data), sampleRate)
        }
    }

    /// `audio`, if its sample rate is one speech comes in. A rate far outside
    /// that is a damaged answer, and the silence added after each line is
    /// measured by it.
    private static func playable(_ audio: (samples: [Float], sampleRate: Int),
                                 from provider: CloudVoiceProvider) throws -> (samples: [Float], sampleRate: Int) {
        guard (8_000...96_000).contains(audio.sampleRate) else { throw CloudSpeechError.noAudio(provider) }
        return audio
    }

    /// A reader-facing reason for a refusal.
    static func failure(status: Int, body: Data, provider: CloudVoiceProvider) -> CloudSpeechError {
        var message: String?
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let error = json["error"] as? [String: Any] { message = error["message"] as? String }
            else if let error = json["error"] as? String { message = error }
            else if let detail = json["detail"] as? [String: Any] { message = detail["message"] as? String }
            else if let detail = json["detail"] as? String { message = detail }
        }
        return .refused(provider, status: status, message: message)
    }
}

public enum CloudSpeechError: LocalizedError, Equatable {
    case noKey(CloudVoiceProvider)
    case refused(CloudVoiceProvider, status: Int, message: String?)
    case noAudio(CloudVoiceProvider)
    case noAnswer(CloudVoiceProvider)

    public var errorDescription: String? {
        switch self {
        case .noKey(let provider):
            "\(provider.label) voices need an API key. Add one in Settings."
        case let .refused(provider, status, message):
            switch status {
            case 401, 403:
                "\(provider.label) didn't accept the API key. Check it in Settings."
            case 402, 429:
                "\(provider.label) refused for now: the account is out of credit or over its limit."
                    + (message.map { " (\($0))" } ?? "")
            default:
                "\(provider.label) couldn't read this (\(status))." + (message.map { " \($0)" } ?? "")
            }
        case .noAudio(let provider):
            "\(provider.label) sent no audio. Try again, or choose another voice."
        case .noAnswer(let provider):
            "\(provider.label) didn't answer in time. Check your connection and try again."
        }
    }
}

/// The cloud voices: each provider the reader has a key for.
///
/// The line after the one playing is fetched while it plays, as on the
/// device. Every line heard is kept in a cache on disk (up to
/// `cacheLimitBytes`), so a passage heard twice is paid for once.
@Observable @MainActor
public final class CloudSpeechEngine: SpeechEngine {
    nonisolated static let prefix = "cloud:"

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let cacheDirectory: URL?
    @ObservationIgnored private let player = PCMPlayer()
    @ObservationIgnored private var lines: [(key: String, task: Task<Samples, any Error>)] = []
    @ObservationIgnored private var listed: [CloudVoiceProvider: [SpeechVoice]] = [:]
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    /// Which providers have a key, as last read: Settings asks while it draws,
    /// and the Keychain isn't something to wait for there. The key itself is
    /// read afresh each time it is used.
    @ObservationIgnored private var keyed: [CloudVoiceProvider: Bool] = [:]

    /// Bumped when a key changes, so Settings re-reads `hasKey`.
    public private(set) var keysRevision = 0

    nonisolated static let cacheLimitBytes: Int64 = 300_000_000

    /// How long a provider may take over a line before it is given up, and
    /// how long over its list of voices, which reading waits for.
    nonisolated static let lineTimeout = Duration.seconds(90)
    nonisolated static let listTimeout = Duration.seconds(15)

    /// Far more than a line of speech comes to, even as JSON.
    nonisolated static let responseLimitBytes = 64 * 1024 * 1024

    struct Samples: Sendable {
        let samples: [Float]
        let sampleRate: Int
    }

    public init(secrets: any SecretStore = KeychainSecretStore(), session: URLSession = .shared,
                cacheDirectory: URL? = CloudSpeechEngine.defaultCacheDirectory()) {
        self.secrets = secrets
        self.session = session
        self.cacheDirectory = cacheDirectory
    }

    public nonisolated static func defaultCacheDirectory() -> URL? {
        try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "ReadAloud", directoryHint: .isDirectory)
    }

    // MARK: - Keys

    public func key(for provider: CloudVoiceProvider) -> String {
        Self.key(for: provider, in: secrets)
    }

    private nonisolated static func key(for provider: CloudVoiceProvider, in secrets: any SecretStore) -> String {
        if let shared = provider.sharedKey { return secrets.apiKey(for: shared) }
        return (try? secrets.secret(for: CloudVoiceProvider.elevenLabsAccount)) ?? ""
    }

    public func hasKey(_ provider: CloudVoiceProvider) -> Bool {
        _ = keysRevision
        if let known = keyed[provider] { return known }
        let known = !key(for: provider).isEmpty
        keyed[provider] = known
        return known
    }

    /// Saves the ElevenLabs key (trimmed; empty removes it).
    public func setElevenLabsKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try secrets.setSecret(trimmed.isEmpty ? nil : trimmed, for: CloudVoiceProvider.elevenLabsAccount)
        listed[.elevenlabs] = nil
        keyed[.elevenlabs] = nil
        keysRevision += 1
    }

    /// Call when a shared key changes in Settings ▸ AI.
    public func keysChanged() {
        listed = [:]
        keyed = [:]
        keysRevision += 1
    }

    // MARK: - SpeechEngine

    public func voices() async -> [SpeechVoice] {
        let revision = keysRevision
        let secrets = secrets
        let keys = await Task.detached {
            Dictionary(uniqueKeysWithValues: CloudVoiceProvider.allCases.map { ($0, Self.key(for: $0, in: secrets)) })
        }.value
        guard revision == keysRevision, !Task.isCancelled else { return [] }
        var all: [SpeechVoice] = []
        for provider in CloudVoiceProvider.allCases {
            guard let key = keys[provider], !key.isEmpty else { continue }
            if let cached = listed[provider] {
                all += cached
                continue
            }
            let (voices, complete) = await list(provider, key: key)
            guard revision == keysRevision, !Task.isCancelled else { return [] }
            // A list that couldn't be fetched is asked for again next time.
            if complete { listed[provider] = voices }
            all += voices
        }
        return all
    }

    public func owns(_ voice: SpeechVoice) -> Bool {
        voice.id.hasPrefix(Self.prefix)
    }

    public func prepare(_ text: String, voice: SpeechVoice, rate: Double) {
        _ = line(text, voice: voice, rate: rate)
    }

    public func speak(_ text: String, voice: SpeechVoice, rate: Double) async throws {
        try Task.checkCancellation()
        releaseTask?.cancel()
        defer { scheduleRelease() }
        guard let provider = Self.parse(voice.id)?.provider else { throw CloudSpeechError.noAudio(.gemini) }
        let line = line(text, voice: voice, rate: rate)
        let made: Samples
        do {
            made = try await awaitCancellable(line)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A line that failed is asked for afresh next time.
            lines.removeAll { $0.task == line }
            throw error
        }
        try Task.checkCancellation()
        try await player.play(made.samples, sampleRate: made.sampleRate,
                              tempo: CloudSpeechRequest.tempo(rate, for: provider))
    }

    /// The provider's voices, and whether that is its own answer rather than
    /// what can be offered without one.
    private func list(_ provider: CloudVoiceProvider, key: String) async -> (voices: [SpeechVoice], complete: Bool) {
        func voice(_ id: String, _ name: String, _ detail: String) -> SpeechVoice {
            SpeechVoice(id: "\(Self.prefix)\(provider.rawValue):\(id)", name: name,
                        detail: "\(provider.label) · \(detail)", kind: .cloud, language: "en-US")
        }
        switch provider {
        case .gemini:
            return (CloudSpeechRequest.geminiVoices.map { voice($0.name, $0.name, "\($0.style), \($0.gender)") }, true)
        case .xai:
            var request = URLRequest(url: URL(string: "https://api.x.ai/v1/tts/voices")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if let answer = try? await Self.answer(to: request, from: provider, in: session, within: Self.listTimeout),
               answer.status == 200,
               let json = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any],
               let voices = json["voices"] as? [[String: Any]] {
                let english = voices.compactMap { entry -> SpeechVoice? in
                    guard let id = entry["voice_id"] as? String, let name = entry["name"] as? String else { return nil }
                    let language = entry["language"] as? String
                    guard language == nil || language?.hasPrefix("en") == true else { return nil }
                    return voice(id, name, "English")
                }
                if !english.isEmpty { return (english, true) }
            }
            return (CloudSpeechRequest.xaiVoices.map { voice($0.lowercased(), $0, "English") }, false)
        case .elevenlabs:
            var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v2/voices?page_size=100")!)
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            guard let answer = try? await Self.answer(to: request, from: provider, in: session,
                                                      within: Self.listTimeout),
                  answer.status == 200,
                  let json = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any],
                  let voices = json["voices"] as? [[String: Any]]
            else { return ([], false) }
            let own = voices.compactMap { entry -> SpeechVoice? in
                guard let id = entry["voice_id"] as? String, let name = entry["name"] as? String else { return nil }
                let labels = entry["labels"] as? [String: String] ?? [:]
                let detail = [labels["accent"], labels["gender"], labels["description"] ?? labels["descriptive"]]
                    .compactMap { $0?.isEmpty == false ? $0 : nil }
                    .joined(separator: ", ")
                return voice(id, name.components(separatedBy: " - ").first ?? name, detail.isEmpty ? "Voice" : detail)
            }
            return (own.sorted { $0.name < $1.name }, true)
        }
    }

    /// What `request` is answered with, given up once it has taken longer than
    /// `limit` in all. Read as it arrives, so an answer that never ends is
    /// stopped rather than held in memory.
    private nonisolated static func answer(
        to request: URLRequest, from provider: CloudVoiceProvider, in session: URLSession, within limit: Duration
    ) async throws -> (status: Int, body: Data, type: String) {
        try await withThrowingTaskGroup(of: (status: Int, body: Data, type: String).self) { group in
            group.addTask {
                let (bytes, response) = try await session.bytes(for: request)
                guard response.expectedContentLength <= Int64(responseLimitBytes) else {
                    throw CloudSpeechError.noAudio(provider)
                }
                var body: [UInt8] = []
                body.reserveCapacity(max(0, Int(response.expectedContentLength)))
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > responseLimitBytes { throw CloudSpeechError.noAudio(provider) }
                }
                let http = response as? HTTPURLResponse
                return (http?.statusCode ?? 0, Data(body),
                        (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased())
            }
            group.addTask {
                try await Task.sleep(for: limit)
                throw CloudSpeechError.noAnswer(provider)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CloudSpeechError.noAnswer(provider) }
            return first
        }
    }

    // MARK: - Lines

    nonisolated static func parse(_ id: String) -> (provider: CloudVoiceProvider, voice: String)? {
        guard id.hasPrefix(prefix) else { return nil }
        let rest = id.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":"),
              let provider = CloudVoiceProvider(rawValue: String(rest[..<colon]))
        else { return nil }
        return (provider, String(rest[rest.index(after: colon)...]))
    }

    private func line(_ text: String, voice: SpeechVoice, rate: Double) -> Task<Samples, any Error> {
        guard let parsed = Self.parse(voice.id) else {
            return Task<Samples, any Error> { throw CloudSpeechError.noAudio(.gemini) }
        }
        let provider = parsed.provider
        let name = parsed.voice
        let speed = CloudSpeechRequest.providerSpeed(rate, for: provider)
        let key = "\(voice.id)|\(speed.map { String($0) } ?? "-")|\(text)"
        if let existing = lines.first(where: { $0.key == key }) { return existing.task }

        let secrets = secrets
        let session = session
        let cache = cacheDirectory.map { $0.appending(path: Self.cacheName(key)) }
        let task = Task<Samples, any Error>.detached(priority: .userInitiated) {
            if let cache, let saved = Self.saved(at: cache) { return saved }
            let apiKey = Self.key(for: provider, in: secrets)
            guard !apiKey.isEmpty else { throw CloudSpeechError.noKey(provider) }
            let request = try CloudSpeechRequest.request(text, provider: provider, voice: name, rate: rate, key: apiKey)
            let answer = try await Self.answer(to: request, from: provider, in: session, within: Self.lineTimeout)
            guard answer.status == 200 else {
                throw CloudSpeechRequest.failure(status: answer.status, body: answer.body, provider: provider)
            }
            // ElevenLabs' sound has no header to know it by, so words would
            // play as noise.
            if provider == .elevenlabs, answer.type.hasPrefix("text/") || answer.type.contains("json") {
                throw CloudSpeechError.noAudio(provider)
            }
            let decoded = try CloudSpeechRequest.decode(answer.body, from: provider)
            guard !decoded.samples.isEmpty else { throw CloudSpeechError.noAudio(provider) }
            if let cache {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? PCMAudio.wavData(decoded.samples, sampleRate: decoded.sampleRate)
                    .write(to: cache, options: .atomic)
                Self.trimCache(cache.deletingLastPathComponent())
            }
            return Samples(samples: decoded.samples, sampleRate: decoded.sampleRate)
        }
        lines.append((key, task))
        if lines.count > 3 { lines.removeFirst() }
        // One fetched ahead that failed is let go of at once, so that it is
        // asked for afresh when its turn comes.
        Task { [weak self] in
            if case .failure = await task.result { self?.lines.removeAll { $0.task == task } }
        }
        return task
    }

    /// The line saved at `file`. Every line is saved as `PCMAudio.wavData`
    /// makes it, so one of another length was cut short: it is fetched again
    /// rather than ending mid-word for good.
    nonisolated static func saved(at file: URL) -> Samples? {
        guard let data = try? Data(contentsOf: file), data.count >= 44, let wav = PCMAudio.wav(data) else { return nil }
        let declared = data.withUnsafeBytes {
            Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 40, as: UInt32.self)))
        }
        guard declared == data.count - 44, declared == wav.samples.count * 2 else { return nil }
        return Samples(samples: wav.samples, sampleRate: wav.sampleRate)
    }

    nonisolated static func cacheName(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".wav"
    }

    /// Deletes the least recently written lines once the cache passes its
    /// limit.
    nonisolated static func trimCache(_ directory: URL, limit: Int64 = cacheLimitBytes) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
        else { return }
        var entries = files.compactMap { url -> (URL, Int64, Date)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        entries.sort { $0.2 < $1.2 }
        for (url, size, _) in entries where total > limit {
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }

    /// Two minutes after the last line, let the audio engine go.
    private func scheduleRelease() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self, !self.player.isPlaying else { return }
            self.player.release()
        }
    }
}
