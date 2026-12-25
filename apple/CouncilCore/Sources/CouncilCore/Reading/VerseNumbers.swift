// Port of lib/src/services/verse_numbers.dart.
//
// Golden fixture: shared/golden/verse-numbers, checked here by
// VerseNumbersGoldenTests and in Flutter by test/verse_numbers_golden_test.dart.

/// Which King James verse a verse of another Bible is.
///
/// What the library says about a verse is found by the King James Version's
/// numbers (`ScriptureIndex`). In a few chapters another Bible has other words
/// under the same number, and would be answered with another verse's
/// commentaries (issue 323). The verses that differ are listed in
/// shared/verse-numbers.json, which tools/verse_numbers.py checks against the
/// Bibles' own words and turns into the table for both apps.
public struct VerseNumbers: Sendable, Hashable {
    /// Verses `first` to `last` of this Bible (`VerseKey.verseKey`s), and the
    /// King James verse the first one is: 0 where this Bible has no verse of
    /// these numbers. A verse in more than one row is all of them; a verse in
    /// none has the King James's own number.
    struct Row: Sendable, Hashable {
        let first: Int
        let last: Int
        let kingJames: Int
    }

    private let rows: [Row]

    private init(rows: [Row]) {
        self.rows = rows
    }

    /// A Bible numbered as the King James is throughout.
    public static let kingJames = VerseNumbers(rows: [])

    /// The numbers of the Bible whose source is `slug`, or nil for a work that
    /// isn't a Bible or whose verses haven't all been matched: the
    /// Douay-Rheims and Brenton's Septuagint number most of the Psalms, and
    /// more, their own way. The verse sheet isn't offered in those.
    public init?(slug: String?) {
        guard let slug, let rows = Self.rowsByBible[slug] else { return nil }
        self.init(rows: rows)
    }

    /// The King James verses that `verse` of this Bible is, in order: nearly
    /// always one, and two where it has the words of both.
    public func toKingJames(_ verse: VerseKey) -> [VerseKey] {
        let key = verse.verseKey
        let found = rows
            .filter { $0.kingJames != 0 && key >= $0.first && key <= $0.last }
            .map { $0.kingJames + key - $0.first }
            .sorted()
        return found.isEmpty ? [verse] : found.map(VerseKey.init(key:))
    }

    /// The verses of this Bible with the words of the King James's `verse`, in
    /// order. Empty when it has none.
    public func fromKingJames(_ verse: VerseKey) -> [VerseKey] {
        let key = verse.verseKey
        var found = rows
            .filter { $0.kingJames != 0 && key >= $0.kingJames && key <= $0.kingJames + $0.last - $0.first }
            .map { $0.first + key - $0.kingJames }
        if !rows.contains(where: { key >= $0.first && key <= $0.last }) { found.append(key) }
        return found.sorted().map(VerseKey.init(key:))
    }

    /// Where this Bible has the King James's `reference`, or nil when it has
    /// none of it. A run whose verses have moved apart is where it begins.
    public func referenceHere(_ reference: ScriptureReference) -> ScriptureReference? {
        guard !rows.isEmpty, let verse = reference.verse,
              let index = BibleBook.all.firstIndex(where: { $0.name == reference.book.name })
        else { return reference }
        let book = index + 1
        let last = VerseKey(book: book, chapter: reference.endChapter ?? reference.chapter,
                            verse: reference.endVerse ?? verse)
        let ends = fromKingJames(last)
        let here: [VerseKey] = if reference.endChapter != nil {
            fromKingJames(VerseKey(book: book, chapter: reference.chapter, verse: verse)) + ends
        } else if last.verse >= verse {
            (verse...last.verse).flatMap {
                fromKingJames(VerseKey(book: book, chapter: reference.chapter, verse: $0))
            }
        } else {
            []
        }
        guard let chapter = here.first?.chapter else { return nil }
        let verses = here.filter { $0.chapter == chapter }.map(\.verse).sorted()
        if let end = ends.last, end.chapter > chapter {
            return ScriptureReference(book: reference.book, chapter: chapter, verse: verses[0],
                                      endChapter: end.chapter, endVerse: end.verse)
        }
        let final = verses[verses.count - 1]
        return ScriptureReference(book: reference.book, chapter: chapter, verse: verses[0],
                                  endVerse: final == verses[0] ? nil : final)
    }

    /// What the King James calls `verse`, where that isn't just the same
    /// number: "Philippians 1:17", "Genesis 8:15–16", "John 7:53 and John 8:1".
    /// Nil where it is.
    public func kingJamesDisplay(_ verse: VerseKey) -> String? {
        let there = toKingJames(verse)
        if there == [verse] { return nil }
        var runs: [[VerseKey]] = []
        for verse in there {
            if let last = runs.last?.last, last.verseKey + 1 == verse.verseKey {
                runs[runs.count - 1].append(verse)
            } else {
                runs.append([verse])
            }
        }
        return runs.map { run in
            ScriptureReference(book: BibleBook.all[run[0].book - 1], chapter: run[0].chapter, verse: run[0].verse,
                               endVerse: run.count == 1 ? nil : run[run.count - 1].verse).display
        }.joined(separator: " and ")
    }
}
