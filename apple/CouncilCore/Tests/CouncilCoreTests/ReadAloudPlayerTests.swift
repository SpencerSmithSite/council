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
    private var said = 0
    var isSpeaking: Bool { speaking != nil }

    private let voice = SpeechVoice(id: "test:one", name: "Test", detail: "", kind: .system, language: "en-US")

    func voices() async -> [SpeechVoice] { [voice] }
    func owns(_ voice: SpeechVoice) -> Bool { voice.id.hasPrefix("test:") }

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
