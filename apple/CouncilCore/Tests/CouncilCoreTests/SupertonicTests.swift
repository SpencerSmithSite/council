import Foundation
import Testing
@testable import CouncilCore

/// Supertonic's catalogue entry and the parts of its pipeline that need no
/// model. `SupertonicSmokeTests` below runs the model itself.
struct SupertonicTests {
    @Test func everyFileIsPinnedWithARealHash() {
        let model = SupertonicModel.model
        #expect(model.revision.count == 40)
        for file in model.files {
            #expect(file.sha256.count == 64 && file.sha256.allSatisfy { "0123456789abcdef".contains($0) },
                    "\(file.path)")
            #expect(file.sha256 != String(repeating: "0", count: 64), "\(file.path) has no hash yet")
            #expect(file.bytes > 0)
        }
        #expect(Set(model.files.map(\.path)).count == model.files.count)
    }

    @Test func everyVoiceHasItsStyleFile() {
        let paths = Set(SupertonicModel.model.files.map(\.path))
        #expect(SupertonicModel.voices.count == 10)
        for voice in SupertonicModel.voices {
            #expect(paths.contains("voice_styles/\(voice.file).json"))
        }
        #expect(paths.contains(SupertonicModel.licensePath))
    }

    @Test func theModelIsKeptApartFromTheLanguageModels() throws {
        let speech = try SupertonicModel.defaultRoot(bundleIdentifier: "site.spencersmith.council")
        let language = try LocalModelStore.defaultRoot(bundleIdentifier: "site.spencersmith.council")
        #expect(speech.lastPathComponent == "SpeechModels")
        #expect(speech.deletingLastPathComponent() == language.deletingLastPathComponent())
    }

    @Test func textIsTaggedAndClosedAsSupertoneDoes() {
        #expect(SupertonicSynthesizer.preprocess("In the beginning God created the heaven and the earth")
                == "<en>In the beginning God created the heaven and the earth.</en>")
        #expect(SupertonicSynthesizer.preprocess("“Who is he?”  he asked") == "<en>\"Who is he?\" he asked.</en>")
        #expect(SupertonicSynthesizer.preprocess("faith — and works , together.")
                == "<en>faith - and works, together.</en>")
        #expect(SupertonicSynthesizer.preprocess("The Lord's day;") == "<en>The Lord's day;</en>")
    }

    @Test func accentedLettersAreDecomposed() {
        // NFKD, as Supertone's preprocessing: the model has ids for the
        // combining marks rather than for every accented letter.
        #expect(SupertonicSynthesizer.preprocess("naïve").unicodeScalars.map(\.value).contains(0x0308))
    }

    @Test func unknownCharactersGetIdZero() {
        let indexer = [-1, 5, 7]
        #expect(SupertonicSynthesizer.textIDs("\u{0}\u{1}\u{2}\u{3}", indexer: indexer) == [0, 5, 7, 0])
    }

    @Test func speedUsesTheModelUpToOneAndAHalf() {
        #expect(SupertonicEngine.modelSpeed(1) == SupertonicSynthesizer.naturalSpeed)
        #expect(SupertonicEngine.tempo(1) == 1)
        #expect(SupertonicEngine.tempo(0.75) == 1)
        #expect(SupertonicEngine.modelSpeed(1.5) == SupertonicSynthesizer.naturalSpeed * 1.5)
        #expect(SupertonicEngine.modelSpeed(2) == SupertonicSynthesizer.naturalSpeed * 1.5)
        #expect(abs(SupertonicEngine.tempo(2) - 4.0 / 3.0) < 0.0001)
    }

    @Test func noiseIsStandardNormal() {
        let noise = SupertonicSynthesizer.gaussian(count: 20_001)
        #expect(noise.count == 20_001)
        let mean = noise.reduce(0, +) / Float(noise.count)
        let variance = noise.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(noise.count)
        #expect(abs(mean) < 0.05)
        #expect(abs(variance - 1) < 0.05)
    }
}

/// The real model on this Mac: download Supertonic 3 into the app's own
/// directory (≈400 MB), then say a verse in two voices and write them as WAV
/// files to listen to. Opt-in. Run it with:
///
///     TEST_RUNNER_COUNCIL_SUPERTONIC_SMOKE=1 xcodebuild test \
///       -project apple/Council.xcodeproj -scheme Council \
///       -destination 'platform=macOS' -derivedDataPath apple/.build/DerivedData \
///       CODE_SIGNING_ALLOWED=NO -only-testing:CouncilCoreTests/SupertonicSmokeTests
///
/// or `COUNCIL_SUPERTONIC_SMOKE=1 swift test --filter SupertonicSmokeTests` in
/// apple/CouncilCore. The WAVs go to the temporary directory, whose path the
/// test prints.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["COUNCIL_SUPERTONIC_SMOKE"] == "1"), .serialized)
struct SupertonicSmokeTests {
    @Test(.timeLimit(.minutes(30))) func downloadsAndSpeaksOnThisMac() async throws {
        let model = SupertonicModel.model
        let store = LocalModelStore(root: try SupertonicModel.defaultRoot(bundleIdentifier: "site.spencersmith.council"))
        if !store.isDownloaded(model) {
            for try await _ in store.download(model) {}
        }
        #expect(store.isDownloaded(model))

        let loadStart = ContinuousClock.now
        let synthesizer = try SupertonicSynthesizer(directory: store.directory(for: model))
        print("Supertonic loaded in \(ContinuousClock.now - loadStart)")

        let verse = "In the beginning God created the heaven and the earth. And the earth was without form, and void."
        for style in ["F1", "M1"] {
            let start = ContinuousClock.now
            let samples = try synthesizer.synthesize(verse, style: style, speed: SupertonicSynthesizer.naturalSpeed)
            let elapsed = ContinuousClock.now - start
            let seconds = Double(samples.count) / Double(synthesizer.sampleRate)
            let peak = samples.map(abs).max() ?? 0
            print("Supertonic \(style): \(String(format: "%.2f", seconds)) s of audio in \(elapsed), peak \(peak)")
            #expect(seconds > 2 && seconds < 15)
            #expect(peak > 0.01 && peak <= 1.5)
            #expect(samples.allSatisfy { $0.isFinite })

            let url = FileManager.default.temporaryDirectory.appending(path: "supertonic-\(style).wav")
            try Self.wav(samples, sampleRate: synthesizer.sampleRate).write(to: url)
            print("Supertonic \(style) WAV: \(url.path)")
        }
    }

    /// 16-bit PCM, mono.
    static func wav(_ samples: [Float], sampleRate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(bytes))
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * 32_767))
        }
        return data
    }
}
