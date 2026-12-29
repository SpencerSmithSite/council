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

    /// The Bibles that number most of the Psalms as the Greek and Latin do, one
    /// lower than the King James, by slug.
    static let greekNumbered: Set<String> = [
        "the-holy-bible-douay-rheims-challoner-revision",
        "the-septuagint-brenton-s-english-translation",
    ]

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
    /// order. Empty when it has none, or there is no such verse.
    public func fromKingJames(_ verse: VerseKey) -> [VerseKey] {
        let key = verse.verseKey
        var found = rows
            .filter { $0.kingJames > 0 && key >= $0.kingJames && key <= $0.kingJames + $0.last - $0.first }
            .map { $0.first + key - $0.kingJames }
        if Self.isInKingJames(key), !rows.contains(where: { key >= $0.first && key <= $0.last }) { found.append(key) }
        return found.sorted().map(VerseKey.init(key:))
    }

    /// Where this Bible has the King James's `reference`, or nil when it has
    /// none of it. Verses that have moved apart are where they begin.
    public func referenceHere(_ reference: ScriptureReference) -> ScriptureReference? {
        if rows.isEmpty || reference.verse == nil { return reference }
        let here = versesHere(reference)
        guard let start = here.first else { return nil }
        let all = Set(here)
        let first = run(around: start, in: all)
        var end = first.upperBound
        // It goes on into the next chapter: a psalm that is two here.
        while verse(beside: end, step: 1) == nil,
              let next = verse(beside: (end / 1000 + 1) * 1000, step: 1), all.contains(next) {
            end = run(around: next, in: all).upperBound
        }
        let from = VerseKey(key: first.lowerBound), to = VerseKey(key: end)
        if end == first.upperBound { return Self.within(reference.book, first) }
        return ScriptureReference(book: reference.book, chapter: from.chapter, verse: from.verse,
                                  endChapter: to.chapter, endVerse: to.verse)
    }

    /// Everywhere this Bible has the King James's `reference`, in order, each
    /// place within one chapter: Psalm 116:8-12 is 114:8-9 and 115:1-3 in the
    /// Greek numbering, and the whole psalm is those two. A whole chapter isn't
    /// also the one that has less than a fifth of its verses: the
    /// Douay-Rheims's Judges 18 has one of Judges 19. A reference that the King
    /// James hasn't got is this Bible's own number: the Douay-Rheims's Daniel
    /// 3:52.
    func passagesHere(_ reference: ScriptureReference) -> [ScriptureReference] {
        let book = (BibleBook.all.firstIndex { $0.name == reference.book.name } ?? -1) + 1
        if (reference.verse ?? 1) > Self.kingJamesLength(book: book, chapter: reference.chapter) { return [reference] }
        if reference.verse == nil {
            var chapters: [Int] = []
            for chapter in reference.chapter...max(reference.endChapter ?? reference.chapter, reference.chapter) {
                let whole = ScriptureReference(book: reference.book, chapter: chapter)
                for here in chaptersHere(whole) where !chapters.contains(here) { chapters.append(here) }
            }
            return chapters.map { ScriptureReference(book: reference.book, chapter: $0) }
        }
        let here = versesHere(reference)
        let all = Set(here)
        var runs: [ClosedRange<Int>] = []
        for key in here where !runs.contains(where: { $0.contains(key) }) {
            runs.append(run(around: key, in: all))
        }
        return runs.map { Self.within(reference.book, $0) }
    }

    /// The chapters of this Bible with a fifth or more of the King James's
    /// `chapter`, in its order.
    private func chaptersHere(_ chapter: ScriptureReference) -> [Int] {
        var verses: [Int] = []
        for key in versesHere(chapter) where !verses.contains(key) { verses.append(key) }
        let here = verses.map { $0 / 1000 % 1000 }
        var chapters: [Int] = []
        for number in here where !chapters.contains(number) { chapters.append(number) }
        return chapters.filter { number in here.filter { $0 == number }.count * 5 >= here.count }
    }

    private static func within(_ book: BibleBook, _ run: ClosedRange<Int>) -> ScriptureReference {
        ScriptureReference(book: book, chapter: run.lowerBound / 1000 % 1000, verse: run.lowerBound % 1000,
                           endVerse: run.count == 1 ? nil : run.upperBound % 1000)
    }

    /// This Bible's verses with any of the King James's `reference`, as
    /// `VerseKey.verseKey`s in the King James's order. A verse can be there
    /// more than once.
    private func versesHere(_ reference: ScriptureReference) -> [Int] {
        guard let index = BibleBook.all.firstIndex(where: { $0.name == reference.book.name }) else { return [] }
        let endChapter = max(reference.endChapter ?? reference.chapter, reference.chapter)
        let first = reference.verse ?? 1
        var found: [Int] = []
        for chapter in reference.chapter...endChapter {
            let whole = chapter < endChapter || reference.verse == nil
            let from = chapter == reference.chapter ? first : 1
            let to = whole ? Self.kingJamesLength(book: index + 1, chapter: chapter) : reference.endVerse ?? first
            guard from <= to else { continue }
            for verse in from...to {
                found += fromKingJames(VerseKey(book: index + 1, chapter: chapter, verse: verse)).map(\.verseKey)
            }
        }
        return found
    }

    /// The verses around `key` that follow on from it in `verses`, within its
    /// chapter.
    private func run(around key: Int, in verses: Set<Int>) -> ClosedRange<Int> {
        var from = key, to = key
        while let before = verse(beside: from, step: -1), verses.contains(before) { from = before }
        while let after = verse(beside: to, step: 1), verses.contains(after) { to = after }
        return from...to
    }

    /// The verse of this Bible after `key` in its chapter, or before it where
    /// `step` is -1, passing over the numbers that it skips and those that are
    /// no King James verse. Nil at the chapter's end.
    private func verse(beside key: Int, step: Int) -> Int? {
        let chapter = key / 1000
        var last = Self.kingJamesLength(book: chapter / 1000, chapter: chapter % 1000)
        for row in rows where row.kingJames > 0 && row.last / 1000 == chapter {
            last = max(last, row.last % 1000)
        }
        var number = key % 1000 + step
        while number >= 1, number <= last {
            let here = chapter * 1000 + number
            let found = rows.filter { here >= $0.first && here <= $0.last }
            let isVerse = found.isEmpty
                ? Self.isInKingJames(here)
                : found.contains { $0.kingJames > 0 && ($0.kingJames + here - $0.first) % 1000 > 0 }
            if isVerse { return here }
            number += step
        }
        return nil
    }

    private static func isInKingJames(_ key: Int) -> Bool {
        key % 1000 >= 1 && key % 1000 <= kingJamesLength(book: key / 1_000_000, chapter: key / 1000 % 1000)
    }

    /// How many verses a chapter of the King James has, 0 where it hasn't got
    /// the chapter.
    private static func kingJamesLength(book: Int, chapter: Int) -> Int {
        guard book >= 1, book <= BibleBook.all.count, chapter >= 1,
              chapter <= BibleBook.all[book - 1].chapters else { return 0 }
        let before = BibleBook.all[..<(book - 1)].reduce(0) { $0 + $1.chapters }
        return kingJamesLengths[before + chapter - 1]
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
