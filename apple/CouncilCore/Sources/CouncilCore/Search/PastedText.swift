// Tells a passage that a reader pasted into a question from what they ask about
// it. Ported from lib/src/services/search/pasted_text.dart, and held to the same
// answers by shared/golden/pasted (test/pasted_text_golden_test.dart,
// PastedTextGoldenTests.swift).

import Foundation

/// Where a passage holds words of a question (`PastedText.cover`).
public struct PastedCover: Sendable, Hashable {
    /// Which words of the question it holds, by position, ascending.
    public let words: [Int]
    /// Of those, the ones that say how much of the question it is: each at a
    /// place of its own in the passage, and in the order they have there. A line
    /// written out four times isn't a long passage.
    public let counted: [Int]
    /// From the first of them to the last in the passage, as UTF-16 offsets
    /// into its content.
    public let start: Int
    public let end: Int
}

/// A question names whoever is to answer it ("What did Luther say about…"), and
/// Ask keeps to them (`EntityRecogniser`). A pasted paragraph has enough
/// ordinary words to seem to name somebody too. A canon of the Council of Trent
/// that begins "If any one saith…" goes on to say "no one", "does not" and
/// "himself", which are most of Chrysostom's *No One Can Harm the Man Who Does
/// Not Injure Himself*, so Ask answered it from Chrysostom alone and never
/// looked at Trent.
///
/// So only the reader's own words name anybody (`ownWords`, `named`). The rest
/// is told by finding it: short runs of the question are looked for word for
/// word (`probes`), and a passage that holds enough of it (`cover`) is what was
/// pasted. Ask puts that passage first. What isn't in the library is told by its
/// quote marks. Without them it can only be guessed at, from how much there is in
/// one go that neither asks anything nor speaks of the reader, and so whatever is
/// written there as a name still counts, and so does whoever or whatever is named
/// as such, however it is written.
public enum PastedText {
    /// The fewest words that are a passage and not a line. A question seldom has
    /// so many in the order that a work has them, unless they were taken from
    /// it. A shorter line in quote marks is `AskQuoteCheck`'s.
    public static let minWords = 20

    /// How many words in a row have to be the same to count as taken from a
    /// passage.
    static let runWords = 6

    /// How many words between two such runs still belong to what was pasted: a
    /// word changed, or a note's number left out.
    static let maxGap = 5

    /// How many words in a row, of sentences that aren't the reader's
    /// (`isReaders`), are taken for a passage that isn't in the library. Twice
    /// `minWords`, because nothing else shows that it is one.
    static let statedWords = 40

    /// The most runs of a question to look for.
    static let maxProbes = 12

    /// The most passages looked at for what was pasted, and the most of them put
    /// first: a reader may paste two to compare them, or one that runs on from
    /// one chapter into the next.
    static let maxCandidates = 8
    static let maxPassages = 3

    typealias Word = (text: String, start: Int, end: Int)

    /// Runs of `runWords` words of `question`, one after the other, as FTS5
    /// phrases, and none for a question shorter than `minWords`. There are at
    /// most `maxProbes` different ones, evenly spread. Half of them are kept for
    /// what is in quote marks, which would be missed among many words of other
    /// things.
    public static func probes(_ question: String) -> [String] {
        let words = QuoteCheck.words(in: question)
        if words.count < minWords { return [] }
        func runs(_ range: Range<Int>) -> [String] {
            stride(from: range.lowerBound, through: range.upperBound - runWords, by: runWords).map { at in
                "\"" + words[at..<(at + runWords)].map(\.text).joined(separator: " ") + "\""
            }
        }
        var quoted = OrderedSet<String>()
        var others = OrderedSet<String>()
        var from = 0
        for part in quotedWords(Array(question.utf16), words) {
            others.insert(contentsOf: runs(from..<max(from, part.lowerBound)))
            quoted.insert(contentsOf: runs(part.lowerBound..<(part.upperBound + 1)))
            from = part.upperBound + 1
        }
        others.insert(contentsOf: runs(from..<words.count))
        others.remove(contentsOf: quoted)

        func spread(_ runs: [String], _ most: Int) -> [String] {
            let count = min(runs.count, most)
            return (0..<count).map { runs[$0 * runs.count / count] }
        }
        let half = maxProbes / 2
        let first = spread(quoted.elements, half + max(0, half - others.count))
        return first + spread(others.elements, maxProbes - first.count)
    }

    /// The words of `question` that `content` holds in runs of `runWords` or
    /// more, or nil when it holds none.
    public static func cover(_ question: String, _ content: String) -> PastedCover? {
        // The question's words as numbers, so that comparing runs is quick: a
        // chapter can have thirty thousand words.
        var numbers: [String: Int] = [:]
        var asked: [Int] = []
        for word in QuoteCheck.words(in: question) {
            let number = numbers[word.text] ?? numbers.count
            numbers[word.text] = number
            asked.append(number)
        }
        if asked.count < runWords { return nil }
        let words = QuoteCheck.words(in: content)
        let held = words.map { numbers[$0.text] ?? -1 }

        // Where each run of the question's words starts in the passage.
        let starts = 0...(asked.count - runWords)
        let run = { (from: [Int], at: Int) in from[at..<(at + runWords)] }
        let wanted = Set(starts.map { run(asked, $0) })
        var places: [ArraySlice<Int>: [Int]] = [:]
        var known = 0
        for j in held.indices {
            known = held[j] < 0 ? 0 : known + 1
            if known < runWords { continue }
            let key = run(held, j - runWords + 1)
            if wanted.contains(key) { places[key, default: []].append(j - runWords + 1) }
        }
        if places.isEmpty { return nil }

        var covered = Set<Int>()
        // How far along the passage the question's words are, by how many runs
        // say so: a phrase that the passage repeats is taken where the rest of
        // it is.
        var shifts: [Int: Int] = [:]
        for i in starts {
            guard let at = places[run(asked, i)] else { continue }
            covered.formUnion(i..<(i + runWords))
            for j in at { shifts[j - i, default: 0] += 1 }
        }
        let shift = shifts.min(by: { a, b in a.value == b.value ? a.key < b.key : a.value > b.value })!.key
        var first = Int.max
        var last = Int.min
        var counted = Set<Int>()
        // Which word of the question each place in the passage is taken by.
        var taken: [Int: Int] = [:]
        for i in starts {
            func distance(_ j: Int) -> Int { abs(j - i - shift) }
            var nearest: Int?
            // A few words more or fewer than the question has.
            for j in places[run(asked, i)] ?? [] where distance(j) <= asked.count / 4 {
                first = min(first, j)
                last = max(last, j)
                let isFree = (0..<runWords).allSatisfy { (taken[j + $0] ?? i + $0) == i + $0 }
                if isFree, nearest.map({ distance(j) < distance($0) }) ?? true { nearest = j }
            }
            guard let nearest else { continue }
            for k in 0..<runWords {
                taken[nearest + k] = i + k
                counted.insert(i + k)
            }
        }
        return PastedCover(words: covered.sorted(), counted: counted.sorted(),
                           start: words[first].start, end: words[last + runWords - 1].end)
    }

    /// Which of `covers` hold what was pasted, best first: each has `minWords` or
    /// more words of the question that the ones before it don't. Of two that
    /// hold as much, the work that was written first, as `QuoteCheck.judge` has
    /// it, and then the lower id.
    public static func choose(_ covers: [(id: Int, date: String?, cover: PastedCover)]) -> [Int] {
        var chosen: [Int] = []
        var held = Set<Int>()
        while chosen.count < maxPassages {
            let best = covers
                .filter { !chosen.contains($0.id) }
                .map { passage in
                    (id: passage.id, words: passage.cover.words,
                     adds: passage.cover.counted.count(where: { !held.contains($0) }),
                     year: QuoteCheck.yearOf(passage.date))
                }
                .filter { $0.adds >= minWords }
                .min { a, b in
                    if a.adds != b.adds { return a.adds > b.adds }
                    return a.year == b.year ? a.id < b.id : a.year < b.year
                }
            guard let best else { break }
            chosen.append(best.id)
            held.formUnion(best.words)
        }
        return chosen
    }

    /// A question without what was pasted into it (`ownWords`).
    public struct Words: Sendable, Hashable {
        /// Without what only looks pasted, either.
        public let own: String
        /// Without what certainly was.
        public let all: String
    }

    /// `question` without what was pasted into it. `all` leaves out what was
    /// certainly pasted: the words that `covers` hold, and `minWords` or more in
    /// quote marks. `own` also leaves out what only looks it: `statedWords` or
    /// more in a row that aren't the reader's sentences, but for the words
    /// written as names. A question is never left out, wherever it stands.
    ///
    /// Both are the question itself when nothing was pasted, which is every
    /// question shorter than `minWords`.
    public static func ownWords(_ question: String, _ covers: [PastedCover] = []) -> Words {
        let words = QuoteCheck.words(in: question)
        if words.count < minWords { return Words(own: question, all: question) }
        let text = Array(question.utf16)

        var isPasted = Array(repeating: false, count: words.count)
        func mark(_ range: ClosedRange<Int>) {
            for i in range { isPasted[i] = true }
        }
        for cover in covers {
            var last: Int?
            for at in cover.words {
                if let last, at - last - 1 <= maxGap { mark(last...at) } else { mark(at...at) }
                last = at
            }
        }
        for part in quotedWords(text, words) { mark(part) }
        let all = without(question, text, words, isPasted)

        var stated: [Int] = []
        func leaveOut() {
            if stated.count >= statedWords {
                for at in stated where !isNameLike(text, words[at]) { isPasted[at] = true }
            }
            stated = []
        }
        for sentence in sentences(text, words) {
            let left = sentence.filter { !isPasted[$0] }
            if left.isEmpty { continue }
            if isReaders(text, words, left, endingAt: sentence.upperBound) {
                leaveOut()
            } else {
                stated += left
            }
        }
        leaveOut()
        return Words(own: without(question, text, words, isPasted), all: all)
    }

    /// Whether a word is written as names are: "Heidelberg", and not "no one" or
    /// a heading in capitals.
    private static func isNameLike(_ text: [UInt16], _ word: Word) -> Bool {
        let letters = String(decoding: text[word.start..<word.end], as: UTF16.self).unicodeScalars.prefix(2)
        guard let first = letters.first, let last = letters.last else { return false }
        return isCapital(first) && (letters.count < 2 || !isCapital(last))
    }

    private static func isCapital(_ scalar: Unicode.Scalar) -> Bool {
        DartText.lowercased(scalar) != scalar
    }

    /// Whom `words` name, as `ownWords` gave them.
    ///
    /// An author or a Bible is named wherever they are in what wasn't certainly
    /// pasted: "luther wrote that… Was he right?" A work or a tradition only in the
    /// reader's own words, unless it is named as such, since ordinary words are
    /// enough to seem to name one.
    static func named(_ recogniser: EntityRecogniser, _ words: Words) -> RecognisedEntities {
        recogniser.recognise(words.all, own: words.own)
    }

    /// `question` without the words that are pasted, `text` being its code units.
    private static func without(_ question: String, _ text: [UInt16], _ words: [Word],
                                _ isPasted: [Bool]) -> String {
        if !isPasted.contains(true) { return question }
        var left: [UInt16] = []
        var from = 0
        var i = 0
        while i < words.count {
            if isPasted[i] {
                left += text[from..<words[i].start]
                while i + 1 < words.count, isPasted[i + 1] { i += 1 }
                left.append(0x20)
                from = words[i].end
            }
            i += 1
        }
        left += text[from...]
        return String(decoding: left, as: UTF16.self)
    }

    /// The first and last word of each part of `text` in quote marks that is long
    /// enough to be a passage.
    private static func quotedWords(_ text: [UInt16], _ words: [Word]) -> [ClosedRange<Int>] {
        quoted(text).compactMap { part in
            guard let first = words.firstIndex(where: { $0.start >= part.lowerBound }),
                  let last = words.lastIndex(where: { $0.end <= part.upperBound }),
                  last - first + 1 >= minWords else { return nil }
            return first...last
        }
    }

    /// The parts of `text` in quote marks: of a quotation with others in it, the
    /// outer one. A mark is closed by one of its own kind, or by the next of any
    /// kind when there is none.
    private static func quoted(_ text: [UInt16]) -> [Range<Int>] {
        let marks = text.indices.filter { [0x22, 0x201C, 0x201D, 0x201E].contains(text[$0]) }
        var parts: [Range<Int>] = []
        var i = 0
        while i + 1 < marks.count {
            let close = closing(text, marks, i) ?? i + 1
            parts.append(marks[i]..<marks[close])
            i = close + 1
        }
        return parts
    }

    /// Which of `marks` closes the one numbered `open`.
    private static func closing(_ text: [UInt16], _ marks: [Int], _ open: Int) -> Int? {
        let kind = text[marks[open]]
        var depth = 1
        for i in marks.indices.dropFirst(open + 1) {
            let at = marks[i]
            let before = text[at - 1]
            switch (kind, text[at]) {
            case (0x22, 0x22):
                let opens = at + 1 < text.count && [0x20, 0x0A, 0x28, 0x5B, 0x2014].contains(before)
                    && ![0x20, 0x0A].contains(text[at + 1])
                // Each paragraph of one quotation may open with a mark.
                if !opens {
                    depth -= 1
                } else if before != 0x0A {
                    depth += 1
                }
            case (0x201C, 0x201C):
                if before != 0x0A { depth += 1 }
            case (0x201C, 0x201D), (0x201D, 0x201D), (0x201E, 0x201C), (0x201E, 0x201D):
                depth -= 1
            default:
                break
            }
            if depth == 0 { return i }
        }
        return nil
    }

    /// The first and last word of each sentence of `text`. A colon ends one, as
    /// in "What does this mean: …". A full stop after one or two letters
    /// doesn't: "St. Augustine", "J. C. Ryle".
    private static func sentences(_ text: [UInt16], _ words: [Word]) -> [ClosedRange<Int>] {
        var found: [ClosedRange<Int>] = []
        var from = 0
        for i in words.indices {
            if i + 1 < words.count,
               !ends(text[words[i].end..<words[i + 1].start], after: words[i].text) { continue }
            found.append(from...i)
            from = i + 1
        }
        return found
    }

    private static func ends(_ between: ArraySlice<UInt16>, after word: String) -> Bool {
        // "?", "!" and a new line; a colon, but not that of "Psalm 22:1"; and a
        // full stop.
        between.contains { [0x3F, 0x21, 0x0A].contains($0) }
            || between.contains(0x3A) && between.count > 1
            || between.contains(0x2E) && word.utf16.count > 2
    }

    /// Whether a sentence is the reader's own: of its words, the ones `left` when
    /// what was pasted is taken out, and `to` its last.
    ///
    /// It is when it asks for something, or when it isn't long and speaks of the
    /// reader: "My new pastor is Reformed." One that asks without a question mark
    /// is short: "Tell me who wrote this", and not a relative clause that a
    /// passage was cut at.
    private static func isReaders(_ text: [UInt16], _ words: [Word], _ left: [Int], endingAt to: Int) -> Bool {
        let after = to + 1 < words.count ? words[to + 1].start : text.count
        if text[words[to].end..<after].contains(0x3F) { return true }
        if left.count < minWords, asking.contains(words[left[0]].text) { return true }
        return left.count < statedWords && left.contains { reader.contains(words[$0].text) }
    }

    /// What a sentence that asks starts with.
    private static let asking: Set<String> = [
        "answer", "are", "can", "cite", "compare", "could", "define",
        "describe", "did", "discuss", "do", "does", "explain", "find", "give",
        "help", "how", "identify", "is", "list", "please", "should", "show",
        "summarise", "summarize", "tell", "was", "were", "what", "when",
        "where", "which", "who", "whom", "whose", "why", "would",
    ]
    private static let reader: Set<String> = ["i", "me", "mine", "my", "myself"]
}
