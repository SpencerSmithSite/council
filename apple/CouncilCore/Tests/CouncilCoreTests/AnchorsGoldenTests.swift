import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/anchors/anchors.json: where the Flutter
// reader's lib/src/reader/annotation_anchors.dart puts saved highlights and
// notes once a passage's text has changed, reproduced by
// CouncilCore/Reading/AnnotationAnchors.swift. The Flutter side writes and
// checks the same file in test/anchors_golden_test.dart; the README beside the
// fixture states the rules. Both apps write the offsets back to the user
// database, so they must agree exactly.

struct GoldenAnchorCase: Decodable, Sendable, CustomTestStringConvertible {
    struct Annotation: Decodable, Sendable {
        let start: Int
        let end: Int
        let quote: String?
        let reference: String?
        let title: String?
        let result: AnnotationAnchor

        enum CodingKeys: String, CodingKey { case start, end, quote, reference, title, result }

        /// `result` is `"inPlace"`, `"lost"` or `[start, end]`.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            start = try container.decode(Int.self, forKey: .start)
            end = try container.decode(Int.self, forKey: .end)
            quote = try container.decodeIfPresent(String.self, forKey: .quote)
            reference = try container.decodeIfPresent(String.self, forKey: .reference)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            if let word = try? container.decode(String.self, forKey: .result) {
                switch word {
                case "inPlace": result = .inPlace
                case "lost": result = .lost
                default:
                    throw DecodingError.dataCorruptedError(forKey: .result, in: container,
                                                           debugDescription: "unknown result \(word)")
                }
            } else {
                let range = try container.decode([Int].self, forKey: .result)
                result = .moved(start: range[0], end: range[1])
            }
        }
    }

    let id: String
    let content: String
    let annotations: [Annotation]

    var testDescription: String { id }
}

private struct GoldenAnchorsFile: Decodable {
    let cases: [GoldenAnchorCase]
}

enum GoldenAnchors {
    static let cases: [GoldenAnchorCase] = {
        do {
            let data = try Data(contentsOf: Repo.golden("anchors/anchors.json"))
            return try JSONDecoder().decode(GoldenAnchorsFile.self, from: data).cases
        } catch {
            fatalError("Could not read shared/golden/anchors/anchors.json: \(error)")
        }
    }()
}

@Suite("Anchors golden fixture")
struct AnchorsGoldenTests {
    @Test func fixtureIsPresent() {
        let cases = GoldenAnchors.cases
        // 56 written by hand, plus one per unit the catechism errata correct
        // (tools/data/catechism_errata.json), made from highlights saved on
        // the text before the fixes. Counted apart so that new errata cases
        // do not need this line changed in step.
        // Counted apart too: marks on numbered verses, found by the numbers in
        // their reference.
        let errata = cases.filter { $0.id.hasPrefix("catechism-errata-") }
        let verses = cases.filter { $0.id.hasPrefix("verses-") && $0.id != "verses-shift" }
        #expect(cases.count - errata.count - verses.count == 56)
        #expect(verses.count >= 20)
        #expect(errata.count >= 56)
        #expect(Set(cases.map(\.id)).count == cases.count)
        // Every outcome must be exercised, or a port that never moves
        // anything (say) could pass it.
        let results = cases.flatMap(\.annotations).map(\.result)
        #expect(results.contains(.inPlace))
        #expect(results.contains(.lost))
        #expect(results.contains { if case .moved = $0 { true } else { false } })
    }

    @Test(arguments: GoldenAnchors.cases)
    func anchors(_ golden: GoldenAnchorCase) {
        let anchors = PassageAnchors(passage: SegmentedPassage(golden.content), content: golden.content)
        for (i, annotation) in golden.annotations.enumerated() {
            let actual = anchors.locate(start: annotation.start, end: annotation.end, quote: annotation.quote,
                                        reference: annotation.reference, title: annotation.title)
            #expect(actual == annotation.result, "\(golden.id) annotation \(i): \(actual) != \(annotation.result)")
            // The result is written back, so a second look has to find it
            // where the first one put it.
            if case .moved(let start, let end) = actual {
                let again = anchors.locate(start: start, end: end, quote: annotation.quote,
                                           reference: annotation.reference, title: annotation.title)
                #expect(again == .inPlace, "\(golden.id) annotation \(i): \(again) on a second look")
            }
        }
    }
}
