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
    /// these numbers, and -1 where the King James hasn't got the verses. A
    /// psalm's title is the King James's verse 0. A verse in more than one row
    /// is all of them; a verse in none has the King James's own number.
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
    /// isn't a Bible or whose verses haven't all been matched. The verse sheet
    /// isn't offered in those.
    public init?(slug: String?) {
        guard let slug, let table = Self.table(of: slug) else { return nil }
        self.init(rows: stride(from: 0, to: table.count, by: 3).map {
            Row(first: table[$0], last: table[$0 + 1], kingJames: table[$0 + 2])
        })
    }

    /// Whether this Bible has the chapter of `verse` under a number that the
    /// King James's book doesn't go up to: the Septuagint's Joel 4.
    func hasChapter(_ verse: VerseKey) -> Bool {
        rows.contains { $0.kingJames > 0 && $0.first / 1000 == verse.chapterKey }
    }

    /// The King James verses that `verse` of this Bible is, in order: nearly
    /// always one, two or more where it has the words of several, and none
    /// where the King James hasn't got it. A psalm's title, a verse here and
    /// only a heading there, is verse 0, which nothing is indexed under but
    /// what treats the whole psalm.
    public func toKingJames(_ verse: VerseKey) -> [VerseKey] {
        let key = verse.verseKey
        let found = rows
            .filter { $0.kingJames != 0 && key >= $0.first && key <= $0.last }
            .map { $0.kingJames < 0 ? $0.kingJames : $0.kingJames + key - $0.first }
            .sorted()
        return found.isEmpty ? [verse] : found.filter { $0 > 0 }.map(VerseKey.init(key:))
    }

    /// The verses of this Bible with the words of the King James's `verse`, in
    /// order. Empty when it has none.
    public func fromKingJames(_ verse: VerseKey) -> [VerseKey] {
        let key = verse.verseKey
        var found = rows
            .filter { $0.kingJames > 0 && key >= $0.kingJames && key <= $0.kingJames + $0.last - $0.first }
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
        let crosses = reference.endChapter != nil
        let endChapter = reference.endChapter ?? reference.chapter
        let last = VerseKey(book: book, chapter: endChapter, verse: reference.endVerse ?? verse)
        let ends = fromKingJames(last)
        let here: [VerseKey] = if crosses {
            fromKingJames(VerseKey(book: book, chapter: reference.chapter, verse: verse)) + ends
        } else if last.verse >= verse {
            (verse...last.verse).flatMap {
                fromKingJames(VerseKey(book: book, chapter: reference.chapter, verse: $0))
            }
        } else {
            []
        }
        guard let start = here.first else { return nil }
        let chapter = start.chapter
        let verses = Set(here.filter { $0.chapter == chapter }.map(\.verse))
        // The verses on either side that are in the run too, or that this
        // Bible skips or adds.
        func joins(_ verse: Int, _ inside: (Int) -> Bool) -> Bool {
            if crosses { return verses.contains(where: inside) }
            return verses.contains(verse)
                || isExtra(VerseKey(book: book, chapter: chapter, verse: verse)) && verses.contains(where: inside)
        }
        var from = start.verse
        var to = from
        while joins(from - 1, { $0 < from }) { from -= 1 }
        while joins(to + 1, { $0 > to }) { to += 1 }
        // It goes on into the next chapter, or into the two halves here of a
        // psalm there. A verse that is only found again further on isn't a run.
        let next = chapter + 1 + endChapter - reference.chapter
        if let end = ends.last, end.chapter > chapter, end.chapter <= next,
           crosses || here.contains(where: { $0.chapter == end.chapter && $0.verse == 1 }) {
            return ScriptureReference(book: reference.book, chapter: chapter, verse: from,
                                      endChapter: end.chapter, endVerse: end.verse)
        }
        return ScriptureReference(book: reference.book, chapter: chapter, verse: from,
                                  endVerse: to == from ? nil : to)
    }

    /// Whether nothing in the King James is this verse: a number that this
    /// Bible skips, or a verse of its own.
    private func isExtra(_ verse: VerseKey) -> Bool {
        let key = verse.verseKey
        return rows.contains { $0.kingJames <= 0 && key >= $0.first && key <= $0.last }
    }

    /// What the King James calls `verse`, where that isn't just the same
    /// number: "Philippians 1:17", "Genesis 8:15–16", "John 7:53 and John 8:1",
    /// "The title of Psalm 51". Nil where it is, and where the King James
    /// hasn't got the verse.
    public func kingJamesDisplay(_ verse: VerseKey) -> String? {
        let there = toKingJames(verse)
        guard let first = there.first, there != [verse] else { return nil }
        if first.verse == 0 {
            let psalm = ScriptureReference(book: BibleBook.all[first.book - 1], chapter: first.chapter, verse: nil)
            return "The title of \(psalm.display)"
        }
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
