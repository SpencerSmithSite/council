import Foundation
import Testing
@testable import CouncilCore

/// The cloud voices' requests and the audio they get back, without a network.
struct CloudSpeechTests {
    private func json(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func geminiAsksForAudioInTheChosenVoice() throws {
        let request = try CloudSpeechRequest.request("In the beginning.", provider: .gemini, voice: "Kore",
                                                     rate: 1.5, key: "g-key")
        #expect(request.url?.absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash-tts:generateContent")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "g-key")
        let body = try json(request)
        let config = try #require(body["generationConfig"] as? [String: Any])
        #expect(config["responseModalities"] as? [String] == ["AUDIO"])
        let speech = try #require(config["speechConfig"] as? [String: Any])
        let voice = try #require(speech["voiceConfig"] as? [String: Any])
        #expect((voice["prebuiltVoiceConfig"] as? [String: Any])?["voiceName"] as? String == "Kore")
        // No speed control: all of it is made up in playback.
        #expect(CloudSpeechRequest.tempo(1.5, for: .gemini) == 1.5)
    }

    @Test func grokAsksForWavWithItsOwnSpeed() throws {
        let request = try CloudSpeechRequest.request("Amen.", provider: .xai, voice: "eve", rate: 2, key: "x-key")
        #expect(request.url?.absoluteString == "https://api.x.ai/v1/tts")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer x-key")
        let body = try json(request)
        #expect(body["voice_id"] as? String == "eve")
        #expect(body["language"] as? String == "en")
        #expect(body["speed"] as? Double == 1.5)
        #expect((body["output_format"] as? [String: Any])?["codec"] as? String == "wav")
        #expect(abs(CloudSpeechRequest.tempo(2, for: .xai) - Float(2 / 1.5)) < 0.0001)
    }

    @Test func elevenLabsAsksForRawPCM() throws {
        let request = try CloudSpeechRequest.request("Selah.", provider: .elevenlabs, voice: "abc123", rate: 0.75,
                                                     key: "e-key")
        #expect(request.url?.absoluteString
                == "https://api.elevenlabs.io/v1/text-to-speech/abc123?output_format=pcm_24000")
        #expect(request.value(forHTTPHeaderField: "xi-api-key") == "e-key")
        let body = try json(request)
        #expect(body["model_id"] as? String == "eleven_multilingual_v2")
        #expect((body["voice_settings"] as? [String: Any])?["speed"] as? Double == 0.75)
    }

    @Test func wavRoundTrips() throws {
        let samples: [Float] = [0, 0.5, -0.5, 1]
        let data = PCMAudio.wavData(samples, sampleRate: 24_000)
        let decoded = try #require(PCMAudio.wav(data))
        #expect(decoded.sampleRate == 24_000)
        #expect(decoded.samples.count == 4)
        for (a, b) in zip(decoded.samples, samples) { #expect(abs(a - b) < 0.001) }
        #expect(PCMAudio.wav(Data("not audio".utf8)) == nil)
    }

    @Test func geminiAudioIsReadFromWavOrRawPCM() throws {
        let wav = PCMAudio.wavData([0.25, -0.25], sampleRate: 24_000)
        let wrapped = try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["inlineData": ["mimeType": "audio/wav",
                                                                   "data": wav.base64EncodedString()]]]]]],
        ])
        let fromWav = try CloudSpeechRequest.decode(wrapped, from: .gemini)
        #expect(fromWav.samples.count == 2 && fromWav.sampleRate == 24_000)

        let raw = Data([0x00, 0x40, 0x00, 0xC0]) // 16384, -16384
        let pcm = try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["inlineData": ["mimeType": "audio/L16;codec=pcm;rate=16000",
                                                                   "data": raw.base64EncodedString()]]]]]],
        ])
        let fromPCM = try CloudSpeechRequest.decode(pcm, from: .gemini)
        #expect(fromPCM.sampleRate == 16_000)
        #expect(fromPCM.samples == [0.5, -0.5])

        #expect(throws: CloudSpeechError.noAudio(.gemini)) {
            try CloudSpeechRequest.decode(Data("{}".utf8), from: .gemini)
        }
    }

    @Test func refusalsSayWhatToDo() {
        let body = Data(#"{"error":{"message":"API key not valid"}}"#.utf8)
        let error = CloudSpeechRequest.failure(status: 401, body: body, provider: .gemini)
        #expect(error == .refused(.gemini, status: 401, message: "API key not valid"))
        #expect(error.errorDescription == "Gemini didn't accept the API key. Check it in Settings.")
        let quota = CloudSpeechRequest.failure(status: 429, body: Data(#"{"detail":{"message":"quota"}}"#.utf8),
                                               provider: .elevenlabs)
        #expect(quota.errorDescription?.contains("out of credit") == true)
    }

    @Test func voiceIDsNameTheirProvider() {
        let parsed = CloudSpeechEngine.parse("cloud:elevenlabs:21m00Tcm4TlvDq8ikWAM")
        #expect(parsed?.provider == .elevenlabs)
        #expect(parsed?.voice == "21m00Tcm4TlvDq8ikWAM")
        #expect(CloudSpeechEngine.parse("cloud:openai:alloy") == nil)
        #expect(CloudSpeechEngine.parse("system:x") == nil)
    }

    @Test @MainActor func voicesAreOfferedOnlyWithAKey() async throws {
        let secrets = InMemorySecretStore()
        let engine = CloudSpeechEngine(secrets: secrets, cacheDirectory: nil)
        #expect(await engine.voices().isEmpty)
        try secrets.setAPIKey("g-key", for: .gemini)
        engine.keysChanged()
        let voices = await engine.voices()
        #expect(voices.count == 30)
        #expect(voices.allSatisfy { $0.kind == .cloud && $0.id.hasPrefix("cloud:gemini:") })
        #expect(voices.first { $0.name == "Kore" }?.detail == "Gemini · Firm, female")
    }

    @Test func theCacheKeepsTheNewestLines() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "cloud-cache-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (i, name) in ["old", "middle", "new"].enumerated() {
            let url = directory.appending(path: name)
            try Data(count: 100).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i) * 1000)],
                                                  ofItemAtPath: url.path)
        }
        CloudSpeechEngine.trimCache(directory, limit: 250)
        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(left == ["middle", "new"])
        #expect(CloudSpeechEngine.cacheName("a") != CloudSpeechEngine.cacheName("b"))
    }
}
