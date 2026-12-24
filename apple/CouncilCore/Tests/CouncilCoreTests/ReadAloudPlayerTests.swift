import Foundation
import Testing
@testable import CouncilCore

/// The read-aloud session, with a voice that says nothing and finishes only
/// when a test lets it.
@MainActor
struct ReadAloudPlayerTests {
    private let voice = TestVoice()
    private let library = Library(database: GoldenCorpus.database)
    private let scratch = ScratchDefaults()
    private static let kjv = 970

    private func player() -> ReadAloudPlayer {
        ReadAloudPlayer(engines: [voice], defaults: scratch.defaults)
    }

    /// Waits until `condition` holds; the reading runs in tasks of its own.
    private func eventually(_ condition: () -> Bool, _ comment: Comment? = nil,
                            sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(), comment, sourceLocation: sourceLocation)
    }

    private func genesis() async throws -> [SectionHeader] {
        Array(try await library.sections(ofSource: Self.kjv).prefix(3))
    }

    @Test func aVoiceThatStopsByItselfLeavesTheReadingPaused() async throws {
        let player = player()
        player.play(sourceID: Self.kjv, title: "Bible", sections: try await genesis(), start: 0, library: library)
        try await eventually({ player.status == .playing && voice.isSpeaking })
        voice.stop()
        try await eventually({ player.status == .paused }, "not playing with nothing being said")
        #expect(player.isActive)
        player.resume()
        try await eventually({ player.status == .playing && voice.isSpeaking })
        player.stop()
    }

    @Test func aCloudVoiceIsSentNothingUntilItsServiceIsAllowed() async throws {
        let cloud = TestVoice(id: "cloud:gemini:Kore")
        let player = ReadAloudPlayer(engines: [cloud], defaults: scratch.defaults)
        await player.loadVoices()
        player.select(cloud.voice)
        let sections = try await genesis()
        player.play(sourceID: Self.kjv, title: "Bible", sections: sections, start: 0, library: library)
        try await eventually({ player.consentNeeded != nil && player.status == .paused })
        let request = try #require(player.consentNeeded)
        #expect(request.provider == .gemini)
        #expect(!request.inSettings)
        #expect(cloud.said == 0)
        #expect(cloud.prepared == 0)

        // A no leaves it paused, and playing asks again.
        player.refuse(request)
        #expect(player.consentNeeded == nil)
        player.resume()
        try await eventually({ player.consentNeeded != nil && player.status == .paused })
        #expect(cloud.said == 0)

        player.allow(try #require(player.consentNeeded))
        try await eventually({ player.status == .playing && cloud.isSpeaking })
        player.stop()

        // Once is enough.
        player.play(sourceID: Self.kjv, title: "Bible", sections: sections, start: 0, library: library)
        try await eventually({ player.status == .playing && cloud.isSpeaking })
        #expect(player.consentNeeded == nil)
        player.stop()
    }

    @Test func aSampleOfACloudVoiceAsksInSettings() async throws {
        let cloud = TestVoice(id: "cloud:elevenlabs:one")
        let player = ReadAloudPlayer(engines: [cloud], defaults: scratch.defaults)
        player.preview(cloud.voice)
        let request = try #require(player.consentNeeded)
        #expect(request.inSettings)
        #expect(cloud.said == 0)
        player.allow(request)
        try await eventually({ cloud.isSpeaking })
        player.stopPreview()
    }

    @Test func aYesAfterTheReadingWasStoppedStartsNothing() async throws {
        let cloud = TestVoice(id: "cloud:xai:eve")
        let player = ReadAloudPlayer(engines: [cloud], defaults: scratch.defaults)
        await player.loadVoices()
        player.select(cloud.voice)
        player.play(sourceID: Self.kjv, title: "Bible", sections: try await genesis(), start: 0, library: library)
        try await eventually({ player.consentNeeded != nil })
        let request = try #require(player.consentNeeded)
        player.stop()
        #expect(player.consentNeeded == nil)
        player.allow(request)
        #expect(player.status == .idle)
        #expect(cloud.said == 0)

        // Nor is it kept for the next time.
        player.play(sourceID: Self.kjv, title: "Bible", sections: try await genesis(), start: 0, library: library)
        try await eventually({ player.consentNeeded != nil })
        #expect(cloud.said == 0)
        player.stop()
    }

    /// The same question on screen in two windows, answered in both.
    @Test func onlyTheFirstAnswerToAQuestionCounts() async throws {
        for allowFirst in [false, true] {
            let scratch = ScratchDefaults()
            let cloud = TestVoice(id: "cloud:xai:eve")
            let player = ReadAloudPlayer(engines: [cloud], defaults: scratch.defaults)
            await player.loadVoices()
            player.select(cloud.voice)
            player.play(sourceID: Self.kjv, title: "Bible", sections: try await genesis(), start: 0, library: library)
            try await eventually({ player.consentNeeded != nil && player.status == .paused })
            let request = try #require(player.consentNeeded)
            if allowFirst {
                player.allow(request)
                player.refuse(request)
                try await eventually({ player.status == .playing && cloud.isSpeaking })
            } else {
                player.refuse(request)
                player.allow(request)
                #expect(player.status == .paused)
                #expect(cloud.said == 0)
                // Asked again, and the old answer is not an answer to that.
                player.resume()
                try await eventually({ player.consentNeeded != nil })
                player.allow(request)
                #expect(player.consentNeeded != nil)
                #expect(cloud.said == 0)
            }
            player.stop()
            withExtendedLifetime(scratch) {}
        }
    }

    @Test func skippingBeforeTheTextArrivesKeepsTheSection() async throws {
        let player = player()
        let sections = try await genesis()
        player.play(sourceID: Self.kjv, title: "Bible", sections: sections, start: 0, library: library)
        player.skipForward()
        try await eventually({ player.status == .playing })
        #expect(player.position?.unitID == sections[0].id)
        player.stop()
    }

    @Test func pausingBeforeTheTextArrivesKeepsTheVerse() async throws {
        let player = player()
        player.play(sourceID: Self.kjv, title: "Bible", sections: try await genesis(), start: 0,
                    segment: 4, library: library)
        player.pause()
        player.resume()
        try await eventually({ player.status == .playing && player.position?.segment != nil })
        #expect(player.position?.segment == 4)
        player.stop()
    }
}

@MainActor
private final class TestVoice: SpeechEngine {
    private var speaking: CheckedContinuation<Void, any Error>?
    private(set) var said = 0
    private(set) var prepared = 0
    var isSpeaking: Bool { speaking != nil }

    let voice: SpeechVoice

    init(id: String = "test:one") {
        voice = SpeechVoice(id: id, name: "Test", detail: "",
                            kind: id.hasPrefix("cloud:") ? .cloud : .system, language: "en-US")
    }

    func voices() async -> [SpeechVoice] { [voice] }
    func owns(_ voice: SpeechVoice) -> Bool { voice.id == self.voice.id }
    func prepare(_ text: String, voice: SpeechVoice, rate: Double) { prepared += 1 }

    func speak(_ text: String, voice: SpeechVoice, rate: Double) async throws {
        try Task.checkCancellation()
        stop()
        said += 1
        let turn = said
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { speaking = $0 }
        } onCancel: {
            Task { @MainActor in if turn == self.said { self.stop() } }
        }
    }

    /// Ends the line without its having been said.
    func stop() {
        speaking?.resume(throwing: CancellationError())
        speaking = nil
    }
}
