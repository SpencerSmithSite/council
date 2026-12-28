import Foundation

/// Which sections of a continuous reader to have the text of, around one
/// that came on screen, and how tall to make one whose text hasn't come.
///
/// Both are there to keep the page still while the reader scrolls up. A lazy
/// stack holds the topmost visible section by its top edge, so when a section
/// half scrolled in from above trades a stand-in for its text, the difference
/// in height moves everything the reader is looking at. The text should be in
/// before the section is, and a stand-in seen anyway should be close to the
/// height it stands in for.
public enum ReaderPrefetch {
    /// At least this many sections either side, however long they are.
    static let fewestBehind = 3
    static let fewestAhead = 6
    /// Then on until there is this much to read either side, as characters:
    /// two or three screens. Three questions of a catechism are not half of
    /// one.
    static let charactersBehind = 8_000
    static let charactersAhead = 12_000
    /// But no more than this many, so a work of one-line sections doesn't
    /// read hundreds at once.
    static let most = 40
    /// The room a section's title and padding take, as characters.
    static let titleAllowance = 150
    /// For a section of unknown length: about a chapter of Scripture.
    public static let unknownLength = 3_400

    /// The sections to fetch around `index`, of `count`; `length` gives a
    /// section's length in characters, nil where it isn't known.
    public static func window(around index: Int, count: Int, length: (Int) -> Int?) -> ClosedRange<Int>? {
        guard (0..<max(count, 0)).contains(index) else { return nil }
        func reach(_ step: Int, fewest: Int, characters: Int) -> Int {
            var at = index, sections = 0, read = 0
            while sections < most, sections < fewest || read < characters {
                let next = at + step
                guard (0..<count).contains(next) else { break }
                at = next
                sections += 1
                read += (length(next) ?? unknownLength) + titleAllowance
            }
            return at
        }
        return reach(-1, fewest: fewestBehind, characters: charactersBehind)
            ... reach(1, fewest: fewestAhead, characters: charactersAhead)
    }

    /// About how tall `characters` of running text will be, set in lines of
    /// `lineHeight` at `width`, each character `advance` wide on average.
    public static func height(characters: Int, advance: Double, lineHeight: Double, width: Double) -> Double {
        guard advance > 0, width > 0 else { return lineHeight }
        // A line breaks at a word, so on average it ends half a word short.
        let perLine = max(width / advance - 2.5, 1)
        return max((Double(characters) / perLine).rounded(.up), 1) * lineHeight
    }
}
