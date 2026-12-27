// Port of lib/src/services/psalm_numbering.dart.
//
// Golden fixture: shared/golden/bibles/bibles.json.

/// A psalm of the King James Version, or a part of one, as the Greek and Latin
/// Bibles number it.
///
/// The Douay-Rheims and Brenton's Septuagint count most of the Psalms one lower
/// than the King James Version does, and count a psalm's title as a verse or two
/// of it: "The LORD is my shepherd" is Psalm 23 in one and Psalm 22 in the
/// others. A passage is always cited as its own Bible numbers it, so this is
/// needed only where a question sets two Bibles side by side that number the
/// psalm differently.
struct GreekPsalm: Sendable {
    /// The Bibles that number the Psalms so, by slug.
    static let bibles: Set<String> = [
        "the-holy-bible-douay-rheims-challoner-revision",
        "the-septuagint-brenton-s-english-translation",
    ]

    /// The psalm there; its verses still as the King James numbers them.
    let reference: ScriptureReference

    /// What to add to those verses. Nil where it is the difference between the
    /// number of verses that the two psalms have, which is the title's.
    let shift: Int?

    /// Where `reference`, a King James one, is in the Greek numbering: one
    /// psalm, or two for a psalm that is divided there, each with its own part
    /// of the verses. `reference` itself where it isn't in the Psalms.
    static func of(_ reference: ScriptureReference) -> [GreekPsalm] {
        guard reference.book.name == "Psalms", reference.endChapter == nil else {
            return [GreekPsalm(reference: reference, shift: 0)]
        }
        func at(_ psalm: Int, _ shift: Int?, verses: ClosedRange<Int>? = nil) -> GreekPsalm {
            let verses = verses ?? reference.verse.map { $0...max($0, reference.endVerse ?? $0) }
            let end = verses.flatMap { $0.count > 1 ? $0.upperBound : nil }
            return GreekPsalm(reference: ScriptureReference(book: reference.book, chapter: psalm,
                                                            verse: verses?.lowerBound, endVerse: end), shift: shift)
        }
        /// A psalm whose verses after `last` are another there, counted from 1.
        func divided(after last: Int, _ one: Int, _ two: Int) -> [GreekPsalm] {
            guard let verse = reference.verse else { return [at(one, 0), at(two, -last)] }
            let end = max(verse, reference.endVerse ?? verse)
            var parts: [GreekPsalm] = []
            if verse <= last { parts.append(at(one, 0, verses: verse...min(end, last))) }
            if end > last { parts.append(at(two, -last, verses: max(verse, last + 1)...end)) }
            return parts
        }
        switch reference.chapter {
        case 9: return [at(9, 1)]
        case 10: return [at(9, 21)]
        case 114: return [at(113, 0)]
        case 115: return [at(113, 8)]
        case 116: return divided(after: 9, 114, 115)
        case 147: return divided(after: 11, 146, 147)
        case ..<9, 148...: return [at(reference.chapter, nil)]
        default: return [at(reference.chapter - 1, nil)]
        }
    }
}
