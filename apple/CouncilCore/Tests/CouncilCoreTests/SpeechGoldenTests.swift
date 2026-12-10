import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/speech/speech.json: what the Flutter app's
// read-aloud (lib/src/speech/speech_script.dart) says for every passage of
// shared/golden/segments/segments.json, and for the speech-only passages the
// file carries itself, reproduced by CouncilCore/Reading/SpeechScript.swift.
// test/speech_golden_test.dart writes and checks the same file.
//
// Exact, by UTF-16 code unit: the ranges are what the reader marks while a
// voice reads, in the same offsets highlights use.

struct GoldenSpeechCase: Sendable, CustomTestStringConvertible {
    struct Utterance: Decodable, Sendable, Equatable {
        let segment: Int?
        let start: Int
        let end: Int
        let text: String

        /// Written as `[segment|null, start, end, text]`.
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            segment = try row.decodeIfPresent(Int.self)
            start = try row.decode(Int.self)
            end = try row.decode(Int.self)
            text = try row.decode(String.self)
        }

        init(_ utterance: SpeechUtterance) {
            segment = utterance.segment
            start = utterance.start
            end = utterance.end
            text = utterance.text
        }

        static func == (a: Utterance, b: Utterance) -> Bool {
            a.segment == b.segment && a.start == b.start && a.end == b.end
                && Array(a.text.utf16) == Array(b.text.utf16)
        }
    }

    let id: String
    let unitTitle: String?
    let content: String
    let utterances: [Utterance]

    var testDescription: String { id }
}

private struct GoldenSpeechFile: Decodable {
    struct Input: Decodable {
        let id: String
        let unitTitle: String?
        let content: String
    }

    struct Recorded: Decodable {
        let id: String
        let utterances: [GoldenSpeechCase.Utterance]
    }

    let extra: [Input]
    let cases: [Recorded]
}

private struct SegmentInputs: Decodable {
    let cases: [GoldenSpeechFile.Input]
}

enum GoldenSpeech {
    static let cases: [GoldenSpeechCase] = {
        do {
            let speech = try JSONDecoder().decode(
                GoldenSpeechFile.self, from: Data(contentsOf: Repo.golden("speech/speech.json")))
            let segments = try JSONDecoder().decode(
                SegmentInputs.self, from: Data(contentsOf: Repo.golden("segments/segments.json")))
            let recorded = Dictionary(speech.cases.map { ($0.id, $0.utterances) }, uniquingKeysWith: { a, _ in a })
            return (segments.cases + speech.extra).map { input in
                GoldenSpeechCase(id: input.id, unitTitle: input.unitTitle, content: input.content,
                                 utterances: recorded[input.id] ?? [])
            }
        } catch {
            fatalError("Could not read shared/golden/speech/speech.json: \(error)")
        }
    }()
}

@Suite("Speech golden fixture")
struct SpeechGoldenTests {
    @Test func fixtureIsPresent() {
        let cases = GoldenSpeech.cases
        #expect(cases.count > 93)
        // Most passages say something; a port that said nothing must not pass.
        #expect(cases.filter { !$0.utterances.isEmpty }.count > 80)
    }

    @Test(arguments: GoldenSpeech.cases)
    func utterances(_ golden: GoldenSpeechCase) {
        let actual = SpeechScript.utterances(title: golden.unitTitle, content: golden.content,
                                             passage: SegmentedPassage(golden.content))
            .map(GoldenSpeechCase.Utterance.init)
        for (i, (got, expected)) in zip(actual, golden.utterances).enumerated() where got != expected {
            Issue.record("\(golden.id) utterance \(i): got \(got) expected \(expected)")
            return
        }
        #expect(actual.count == golden.utterances.count, "\(golden.id): utterance count")
    }

    @Test func readsCitationsAndCapitalsAloud() {
        #expect(SpeechScript.speakable("The LORD is my shepherd") == "The Lord is my shepherd")
        #expect(SpeechScript.speakable("1 Cor. 2:9") == "First Corinthians 2 verse 9")
        #expect(SpeechScript.speakable("Psa. 119:105-112") == "Psalm 119 verses 105 to 112")
        #expect(SpeechScript.speakable("Rev. Baxter said") == "Rev. Baxter said")
        #expect(SpeechScript.speakable("having some inkling [4] of him") == "having some inkling of him")
        #expect(SpeechScript.speakable("Book IV") == "Book IV")
    }
}
