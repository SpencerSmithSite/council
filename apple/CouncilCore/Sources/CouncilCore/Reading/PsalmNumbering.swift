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
    /// psalm, or two for the whole of a psalm that is divided there. `reference`
    /// itself where it isn't in the Psalms.
    static func of(_ reference: ScriptureReference) -> [GreekPsalm] {
        guard reference.book.name == "Psalms", reference.endChapter == nil else {
            return [GreekPsalm(reference: reference, shift: 0)]
        }
        func at(_ psalm: Int, _ shift: Int?) -> GreekPsalm {
            GreekPsalm(reference: ScriptureReference(book: reference.book, chapter: psalm, verse: reference.verse,
                                                     endVerse: reference.endVerse), shift: shift)
        }
        /// A psalm whose verses after `last` are another there.
        func divided(after last: Int, _ one: GreekPsalm, _ two: GreekPsalm) -> [GreekPsalm] {
            guard let verse = reference.verse else { return [one, two] }
            return (verse <= last ? [one] : []) + ((reference.endVerse ?? verse) > last ? [two] : [])
        }
        switch reference.chapter {
        case 9: return [at(9, 1)]
        case 10: return [at(9, 21)]
        case 114: return [at(113, 0)]
        case 115: return [at(113, 8)]
        case 116: return divided(after: 9, at(114, 0), at(115, -9))
        case 147: return divided(after: 11, at(146, 0), at(147, -11))
        case ..<9, 148...: return [at(reference.chapter, nil)]
        default: return [at(reference.chapter - 1, nil)]
        }
    }
}
