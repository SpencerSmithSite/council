// Port of lib/src/reader/annotation_anchors.dart.
//
// Golden fixture: shared/golden/anchors/anchors.json, written by
// test/anchors_golden_test.dart. Its README states the rules exactly.
//
// Finding a saved highlight or note again after the passage's text changed.
//
// Highlights and notes are stored as UTF-16 offsets into a content unit, and
// the corpus can correct a unit's text in place, keeping its id
// (`tools/correct_in_place.py`). Corpus v19 did that to 27,109 units: stray
// spaces closed up, web-page footers and proof-text lists dropped, lines
// Heidelberg had lost restored. The offsets stay as they were, so without this
// a highlight slides onto the wrong words by however much text was removed in
// front of it.
//
// Every annotation also keeps its quote, the words it was made on, and that is
// what this goes by. The comparison ignores everything but letters: spacing,
// punctuation and digits are exactly what such corrections touch, and digits
// also take verse numbers out of the comparison, which a quote never includes
// but a verse's span does. Where the letters are unchanged the quote is found
// exactly; where words changed too, the first and last few dozen letters are
// looked for instead. The result is always whole segments, as the reader makes
// them.
//
// A mark made on numbered verses has something surer. Its reference names them
// ("John 8:4–6"), and a correction in place never renumbers a verse, so those
// verses are looked at before anything else, and taken unless they no longer
// have even half of the quote in common. However much was corrected, and
// wherever in the selection, the mark stays on its verses and off a refrain
// that reads the same a few verses away.
//
// Like PassageSegments.swift this works on UTF-16 code units throughout, and
// decides what a letter is per code unit with no Unicode tables, so that it
// cannot disagree with Dart.

/// Where an annotation belongs in a passage as it now reads.
/// Dart's `Anchor`, renamed so it can't be confused with SwiftUI's.
public enum AnnotationAnchor: Sendable, Hashable {
    /// Its stored offsets still cover its quote. Nothing to do.
    case inPlace
    /// Its quote is now at `start..<end`: store those instead.
    case moved(start: Int, end: Int)
    /// Its quote is no longer in the passage, or never could be looked for.
    /// Its offsets would mark words it was never made on, so it isn't
    /// painted; the stored row, quote and all, is left alone.
    case lost
}

/// The anchoring of every annotation on one passage. Make one per passage and
/// ask it about each annotation: the passage's letters are read once, the
/// first time one has to be looked for.
public final class PassageAnchors {
    /// The first and last letters looked for when the quote as a whole is no
    /// longer in the passage: 32, or for a quote of fewer than 64 letters half
    /// of it (at least 12), so that a short line with one word corrected in its
    /// middle is still found by the half that wasn't touched. As
    /// `_edgeLength` in annotation_anchors.dart.
    static func edgeLength(_ total: Int) -> Int {
        total >= 64 ? 32 : max(12, total / 2)
    }

    public let passage: SegmentedPassage
    private let units: [UInt16]
    private var lettersCache: Letters?
    private var spansCache: [Span]?

    public init(passage: SegmentedPassage, content: String) {
        self.passage = passage
        self.units = Array(content.utf16)
    }

    /// Where the annotation stored at `start..<end` with `quote` belongs now.
    /// `reference` is the citation stored with it and `title` the title of the
    /// passage it was made on, if there are any.
    ///
    /// A quote with no letters in it can't be looked for. Its offsets are kept
    /// while they still fall within the passage and cover a segment.
    public func locate(start: Int, end: Int, quote: String?, reference: String? = nil,
                       title: String? = nil) -> AnnotationAnchor {
        let pieces = Self.pieces(quote ?? "")
        if pieces.isEmpty {
            let valid = start >= 0 && start < end && end <= units.count
                && passage.segments.contains { $0.overlaps(start, end) }
            return valid ? .inPlace : .lost
        }

        // The reference before the offsets: words that read the same can have
        // come to stand exactly where the mark was. But a mark that takes in
        // anything without a number has only a title for a reference, and any
        // numbers in that are the title's own.
        let exact = inPlace(start, end, pieces)
        if exact, passage.segments.contains(where: { $0.number == nil && $0.start >= start && $0.end <= end }) {
            return .inPlace
        }
        var found = byVerse(Self.verses(in: reference, title: title), start, end, pieces, exact: exact)
        if found == nil {
            if exact { return .inPlace }
            found = search(oldStart: start, oldEnd: end, pieces)
        }
        guard let snapped = found else { return .lost }
        if snapped.start == start && snapped.end == end { return .inPlace }
        return .moved(start: snapped.start, end: snapped.end)
    }

    // MARK: Letters

    /// A stretch of the passage as the search sees it: its letters, each with
    /// where it sits in the text.
    struct Letters {
        var units: [UInt16] = []
        var at: [Int] = []

        var count: Int { units.count }

        init(_ text: [UInt16], from: Int = 0, to: Int? = nil) {
            let end = to ?? text.count
            var i = from
            while i < end {
                let unit = text[i]
                if PassageAnchors.isLetter(unit) {
                    units.append(unit)
                    at.append(i)
                }
                i += 1
            }
        }

        /// How many letters come before `offset`.
        func countBefore(_ offset: Int) -> Int {
            var low = 0
            var high = at.count
            while low < high {
                let mid = (low + high) >> 1
                if at[mid] < offset { low = mid + 1 } else { high = mid }
            }
            return low
        }
    }

    /// Whether a UTF-16 code unit is kept for comparison: ASCII letters, and
    /// from U+00C0 up everything but the blocks of punctuation and symbols.
    /// Dart's `_isLetter`; both halves of a surrogate pair count.
    static func isLetter(_ unit: UInt16) -> Bool {
        if unit < 0x80 {
            return (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
        }
        if unit < 0xC0 { return false }
        if unit == 0xD7 || unit == 0xF7 { return false }
        if unit >= 0x2000 && unit <= 0x2BFF { return false }
        if unit >= 0x3000 && unit <= 0x303F { return false }
        if unit >= 0xFE10 && unit <= 0xFE1F { return false }
        if unit >= 0xFE30 && unit <= 0xFE6F { return false }
        if unit == 0xFEFF { return false }
        if unit >= 0xFF00 && unit <= 0xFF20 { return false }
        return true
    }

    /// The quote's letters, in the pieces a `…` divides it into (the gaps
    /// `quoteFor` marks; every `…` is a cut, which only lets pieces be further
    /// apart). Pieces with no letters are dropped.
    static func pieces(_ quote: String) -> [[UInt16]] {
        var pieces: [[UInt16]] = []
        var current: [UInt16] = []
        for unit in quote.utf16 {
            if unit == 0x2026 {
                if !current.isEmpty { pieces.append(current) }
                current = []
            } else if isLetter(unit) {
                current.append(unit)
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    private var all: Letters {
        if let lettersCache { return lettersCache }
        let letters = Letters(units)
        lettersCache = letters
        return letters
    }

    /// A segment that has letters: where its own begin and end, as letter
    /// indices, and where it stands in the text.
    private struct Span {
        let first: Int
        let last: Int
        let start: Int
        let end: Int
    }

    /// Every segment that has letters, in the order of the page.
    private var spans: [Span] {
        if let spansCache { return spansCache }
        let letters = all
        let spans = passage.segments.compactMap { segment -> Span? in
            let first = letters.countBefore(segment.start)
            let last = letters.countBefore(segment.end)
            return last > first ? Span(first: first, last: last, start: segment.start, end: segment.end) : nil
        }
        spansCache = spans
        return spans
    }

    // MARK: Verses

    /// The verses `reference` names, from the start of the first on the page to
    /// the end of the last, if the passage has each of them once and together
    /// they still read as the quote could.
    ///
    /// Every mark's reference is written with its quote, from the same verses,
    /// so they should never disagree. If they do, the quote decides: where it
    /// still stands (`exact`), where it stands whole across some of these
    /// verses, or where it stands whole elsewhere, if these verses have less
    /// than three quarters of it. Verses that have more keep the mark: they were
    /// corrected, and the other place is a refrain that reads as they used to.
    private func byVerse(_ named: [Int], _ start: Int, _ end: Int, _ pieces: [[UInt16]],
                         exact: Bool) -> (start: Int, end: Int)? {
        let numbers = Set(named)
        if numbers.isEmpty { return nil }
        let verses = passage.segments.filter { segment in segment.number.map(numbers.contains) ?? false }
        // As many as were named, and none named twice: each once.
        guard verses.count == numbers.count, Set(verses.map(\.number)).count == numbers.count,
              let first = verses.first, let last = verses.last else { return nil }
        let now = verses.flatMap { Letters(units, from: $0.start, to: $0.end).units }
        let then = pieces.flatMap { $0 }
        let place = (start: first.start, end: last.end)
        if now == then { return place }
        if exact || !Self.reads(now, then) { return nil }

        guard let whole = search(oldStart: start, oldEnd: end, pieces),
              inPlace(whole.start, whole.end, pieces) else { return place }
        // Across only some of these verses, or past them. Not for a quote with
        // a gap whose verses have one too: between its pieces it may have
        // stretched from another refrain.
        let unbroken = pieces.count == 1 || last.index - first.index == verses.count - 1
        if unbroken && whole.start < place.end && place.start < whole.end { return whole }
        return Self.readsClosely(now, then) ? place : whole
    }

    /// The verses `reference` names in the passage titled `title`: the numbers
    /// after the title and a colon, which is how `PassageCitation.reference`
    /// puts them, or with no title to go by, after the last colon. A reference
    /// that is only the title names none, and neither does one that begins with
    /// another title. Trimmed and compared as Dart does it, by code unit.
    static func verses(in reference: String?, title: String?) -> [Int] {
        guard let reference else { return [] }
        let unit = DartText.trimmed(title ?? "")
        if unit.isEmpty { return verseNumbers(reference) }
        let prefix = Array((unit + ":").utf16)
        let named = Array(reference.utf16)
        guard named.starts(with: prefix) else { return [] }
        let verses = named.dropFirst(prefix.count)
        return verses.contains(0x3A) ? [] : verseNumbers(String(decoding: verses, as: UTF16.self))
    }

    /// The verse numbers a reference ends in, as `PassageCitation.reference`
    /// writes them (`Genesis 1:4–6, 9`); empty when it names none. That only
    /// ever counts up, so a list that doesn't isn't one of its own.
    /// Dart's `_verseNumbers`, whose pattern this reads by hand: numbers of one
    /// to three ASCII digits, or two of them joined by an en dash, set apart by
    /// a comma and a space.
    static func verseNumbers(_ reference: String) -> [Int] {
        let units = Array(reference.utf16)
        let from = units.lastIndex(of: 0x3A).map { $0 + 1 } ?? 0
        var numbers: [Int] = []
        var i = from

        func number() -> Int? {
            let first = i
            var value = 0
            while i < units.count, units[i] >= 0x30, units[i] <= 0x39 {
                value = value * 10 + Int(units[i] - 0x30)
                i += 1
                if i - first > 3 { return nil }
            }
            return i > first ? value : nil
        }

        while true {
            guard let first = number() else { return [] }
            var last = first
            if i < units.count, units[i] == 0x2013 {
                i += 1
                guard let end = number() else { return [] }
                last = end
            }
            if last < first { return [] }
            if let before = numbers.last, first <= before { return [] }
            numbers.append(contentsOf: first...last)
            if i == units.count { return numbers }
            guard i + 1 < units.count, units[i] == 0x2C, units[i + 1] == 0x20 else { return [] }
            i += 2
        }
    }

    /// Whether `now` could be `then` after corrections: at least half of the
    /// runs of three letters in the shorter are in the other too.
    ///
    /// Counting runs rather than lining the two up means it doesn't matter
    /// where the corrections are, how many verses apart, or whether a note was
    /// taken out as well. One wrong letter costs three runs. Measured on the
    /// Geneva Bible: its corrected verses keep 85% or more, verses with one
    /// letter in twelve spoilt 76%, and a neighbouring verse has 20% at the
    /// median.
    ///
    /// Any few words have most of their runs somewhere in a long enough text,
    /// so where one is more than twice the other only that much of its
    /// beginning, or of its end, is looked at: what a cut or an added note
    /// would leave.
    static func reads(_ now: [UInt16], _ then: [UInt16]) -> Bool {
        let (shorter, longer) = now.count < then.count ? (now, then) : (then, now)
        let most = shorter.count * 2
        if longer.count <= most { return sharesHalf(shorter[...], longer[...]) }
        return sharesHalf(shorter[...], longer.prefix(most)) || sharesHalf(shorter[...], longer.suffix(most))
    }

    private static func sharesHalf(_ shorter: ArraySlice<UInt16>, _ longer: ArraySlice<UInt16>) -> Bool {
        shorter.count > 2 && shared(shorter, longer) * 2 >= shorter.count - 2
    }

    /// Whether at least three quarters of the runs of three letters in the
    /// longer of the two are in the other: `reads`, but for all of both.
    static func readsClosely(_ now: [UInt16], _ then: [UInt16]) -> Bool {
        shared(now[...], then[...]) * 4 >= (max(now.count, then.count) - 2) * 3
    }

    /// How many runs of three letters `a` and `b` have in common.
    private static func shared(_ a: ArraySlice<UInt16>, _ b: ArraySlice<UInt16>) -> Int {
        func runs(_ of: ArraySlice<UInt16>) -> [UInt64] {
            guard of.count > 2 else { return [] }
            return (of.startIndex..<(of.endIndex - 2)).map {
                UInt64(of[$0]) << 32 | UInt64(of[$0 + 1]) << 16 | UInt64(of[$0 + 2])
            }
        }
        var left: [UInt64: Int] = [:]
        for run in runs(b) { left[run, default: 0] += 1 }
        var shared = 0
        for run in runs(a) {
            guard let n = left[run], n > 0 else { continue }
            left[run] = n - 1
            shared += 1
        }
        return shared
    }

    // MARK: Matching

    static func matches(_ hay: [UInt16], _ needle: [UInt16], at: Int) -> Bool {
        if at < 0 || at + needle.count > hay.count { return false }
        for i in 0..<needle.count where hay[at + i] != needle[i] { return false }
        return true
    }

    /// Every place `needle` starts in `hay`, in order.
    static func occurrences(_ hay: [UInt16], _ needle: [UInt16]) -> [Int] {
        guard !needle.isEmpty, hay.count >= needle.count else { return [] }
        var found: [Int] = []
        let first = needle[0]
        for i in 0...(hay.count - needle.count) where hay[i] == first && matches(hay, needle, at: i) {
            found.append(i)
        }
        return found
    }

    /// The first place at or after `from` that `needle` starts, or -1.
    static func index(_ hay: [UInt16], _ needle: [UInt16], from: Int) -> Int {
        let last = hay.count - needle.count
        guard from <= last else { return -1 }
        for i in from...last where matches(hay, needle, at: i) { return i }
        return -1
    }

    /// Whether `pieces` make up `hay` from end to end: the first at its
    /// start, the last at its end, and the rest in order between them.
    static func fills(_ hay: [UInt16], _ pieces: [[UInt16]]) -> Bool {
        let first = pieces[0]
        let last = pieces[pieces.count - 1]
        if pieces.count == 1 {
            return hay.count == first.count && matches(hay, first, at: 0)
        }
        let lastAt = hay.count - last.count
        if lastAt < first.count { return false }
        if !matches(hay, first, at: 0) || !matches(hay, last, at: lastAt) { return false }
        var end = first.count
        for piece in pieces[1..<(pieces.count - 1)] {
            let next = index(hay, piece, from: end)
            if next < 0 || next + piece.count > lastAt { return false }
            end = next + piece.count
        }
        return true
    }

    /// Whether `start..<end` is still a run of whole segments holding the
    /// quote's letters. Letters alone would accept a short quote that a
    /// correction slid onto the same word in the next paragraph.
    private func inPlace(_ start: Int, _ end: Int, _ pieces: [[UInt16]]) -> Bool {
        if start < 0 || end > units.count || start >= end { return false }
        let segments = passage.segments
        guard segments.contains(where: { $0.start == start }),
              segments.contains(where: { $0.end == end }) else { return false }
        return Self.fills(Letters(units, from: start, to: end).units, pieces)
    }

    /// A run of whole segments a quote may be on, as letter indices, and
    /// whether the quote's words begin and end where theirs do.
    private struct Place {
        let start: Int
        let end: Int
        var opens = false
        var closes = false

        var aligned: Bool { opens && closes }
    }

    /// The first segment that ends after the letter at `at`, or as many as
    /// there are when none does.
    private func segment(at: Int) -> Int {
        let spans = self.spans
        var low = 0
        var high = spans.count
        while low < high {
            let mid = (low + high) >> 1
            if spans[mid].last <= at { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The letters `from..<to` as the segments they touch, or nil when they
    /// touch none.
    private func snapped(_ from: Int, _ to: Int) -> Place? {
        let spans = self.spans
        let first = segment(at: from)
        var last = segment(at: to - 1)
        if last == spans.count || spans[last].first >= to { last -= 1 }
        if first > last { return nil }
        return Place(start: spans[first].first, end: spans[last].last,
                     opens: spans[first].first == from, closes: spans[last].last == to)
    }

    /// The segments the quote is on now, as `locate` stores them.
    ///
    /// Candidates that begin and end on segment boundaries win; then the
    /// nearest the stored offsets; then the first found. The stored offsets do
    /// nothing else. What the candidates are, and which are the better ones, is
    /// read from the quote and the passage alone, and nearness is measured
    /// between whole segments. So once a mark has been moved its own place is
    /// at no distance, and looking again finds it there: the result is written
    /// back, and may not wander or grow with each opening.
    private func search(oldStart: Int, oldEnd: Int, _ pieces: [[UInt16]]) -> (start: Int, end: Int)? {
        let near = (all.countBefore(oldStart), all.countBefore(oldEnd))
        guard let found = nearest(whole(pieces), near) ?? inParts(pieces, near) else { return nil }
        let spans = self.spans
        return (spans[segment(at: found.start)].start, spans[segment(at: found.end - 1)].end)
    }

    /// Every place all of `pieces` stand unchanged and in order: the pieces
    /// between the first and the last each at its earliest, and the last at any
    /// later occurrence.
    private func whole(_ pieces: [[UInt16]]) -> [Place] {
        let hay = all.units
        let first = pieces[0]
        let last = pieces[pieces.count - 1]
        let lasts = pieces.count == 1 ? [] : Self.occurrences(hay, last)
        var found: [Place] = []
        for at in Self.occurrences(hay, first) {
            if pieces.count == 1 {
                if let place = snapped(at, at + last.count) { found.append(place) }
                continue
            }
            var end = at + first.count
            var fits = true
            for piece in pieces[1..<(pieces.count - 1)] {
                let next = Self.index(hay, piece, from: end)
                if next < 0 {
                    fits = false
                    break
                }
                end = next + piece.count
            }
            if !fits { continue }
            for lastAt in lasts where lastAt >= end {
                if let place = snapped(at, lastAt + last.count) { found.append(place) }
            }
        }
        return found
    }

    /// Of `places`, the one `search` describes, the first of two as near.
    private func nearest(_ places: [Place], _ near: (Int, Int)) -> Place? {
        var best: Place?
        var bestDistance = 0
        for place in places {
            let distance = abs(place.start - near.0) + abs(place.end - near.1)
            if let best, best.aligned && !place.aligned
                || best.aligned == place.aligned && distance >= bestDistance { continue }
            best = place
            bestDistance = distance
        }
        return best
    }

    /// The quote found by what is left of it, for text whose words were
    /// corrected inside the quote itself. See the README's rule 6.
    ///
    /// A quote with a gap is looked for by its first piece and its last, each
    /// by itself, and the mark runs from the one to the other. What was skipped
    /// isn't in the quote, so how far apart they may be is judged by the
    /// letters the mark took in before: twice as many at most. Failing that,
    /// the mark keeps its length, measured from the one that was found. Measured
    /// in whole segments, so it comes to the same place the next time; and
    /// where the mark already stands on one of these places, it stays.
    private func inParts(_ pieces: [[UInt16]], _ near: (Int, Int)) -> Place? {
        let firstPiece = pieces[0]
        let lastPiece = pieces[pieces.count - 1]
        if pieces.count == 1 { return nearest(places(of: firstPiece), near) }
        let firsts = places(of: firstPiece)
        let lasts = places(of: lastPiece)
        let before = near.1 - near.0
        let most = 2 * max(before, pieces.reduce(0) { $0 + $1.count })
        var across: [Place] = []
        for first in firsts {
            for last in lasts where last.start >= first.start && last.end >= first.end
                && last.end - first.start <= most {
                across.append(Place(start: first.start, end: last.end))
            }
        }
        var alone: [Place]
        if lasts.isEmpty || (!firsts.isEmpty && firstPiece.count >= lastPiece.count) {
            alone = firsts.compactMap { snapped($0.start, max($0.end, clamped($0.start + before))) }
        } else {
            alone = lasts.compactMap { snapped(min($0.start, clamped($0.end - before)), $0.end) }
        }
        // Whether the end counted from its length meets a segment's is chance.
        alone = alone.map { Place(start: $0.start, end: $0.end) }
        if let same = (across + alone).first(where: { $0.start == near.0 && $0.end == near.1 }) { return same }
        return nearest(across.isEmpty ? alone : across, near)
    }

    /// Everywhere `piece` may stand now: where all of it does; or else where
    /// its first and last few dozen letters do, half to twice its length apart;
    /// or else the segments one of those is on, with as many more as have the
    /// rest of the piece. A place found by one end takes in nothing else.
    private func places(of piece: [UInt16]) -> [Place] {
        let whole = self.whole([piece])
        if !whole.isEmpty { return whole }
        let edge = Self.edgeLength(piece.count)
        if piece.count <= edge { return [] }
        let hay = all.units
        let head = Array(piece.prefix(edge))
        let tail = Array(piece.suffix(edge))
        let heads = Self.occurrences(hay, head)
        let tails = Self.occurrences(hay, tail)
        var pairs: [Place] = []
        for headAt in heads {
            for tailAt in tails where tailAt >= headAt {
                let found = tailAt + edge - headAt
                if found * 2 >= piece.count, found <= piece.count * 2,
                   let place = snapped(headAt, tailAt + edge) {
                    pairs.append(place)
                }
            }
        }
        if !pairs.isEmpty { return pairs }

        // One end alone. If the other end's letters are there too, only
        // corrected, that is where the piece is, unless another place has more
        // of it: a note names the words it belongs to, and those can be the
        // piece's own first.
        var corrected: [Place] = []
        var most = 0
        var mostCorrected = 0
        func check(_ place: Place, _ other: [UInt16], _ from: Int, _ to: Int) {
            let has = Self.shared(piece[...], hay[place.start..<place.end])
            most = max(most, has)
            if has * 2 >= piece.count - 2 && hasNearly(other, from, to) {
                corrected.append(place)
                mostCorrected = max(mostCorrected, has)
            }
        }
        var opened: [Place] = []
        for at in heads {
            let to = clamped(at + piece.count)
            guard let place = grown(piece, at, to, forward: true) else { continue }
            opened.append(place)
            check(place, tail, at + edge, to)
        }
        var closed: [Place] = []
        for at in tails {
            let from = clamped(at + edge - piece.count)
            guard let place = grown(piece, from, at + edge, forward: false) else { continue }
            closed.append(place)
            check(place, head, from, at)
        }
        if !corrected.isEmpty && mostCorrected == most { return corrected }
        // Otherwise the piece has been taken apart. A scan runs a
        // page's footnotes into its paragraphs, and a correction moves them to
        // the end of the passage. So what comes first in the passage is the
        // text and what comes after it the note, whichever is longer.
        guard let firstTail = tails.first else { return opened }
        guard let firstHead = heads.first else { return closed }
        return firstHead < firstTail ? opened : closed
    }

    /// `at`, or as near it as the passage's letters go.
    private func clamped(_ at: Int) -> Int { min(max(at, 0), all.count) }

    /// Whether `letters` stand somewhere in `from..<to` but for corrections:
    /// half of their runs of three letters within twice their length.
    private func hasNearly(_ letters: [UInt16], _ from: Int, _ to: Int) -> Bool {
        let hay = all.units
        var at = from
        while at < to {
            let end = at + letters.count * 2
            if Self.sharesHalf(letters[...], hay[at..<min(end, to)]) { return true }
            if end >= to { break }
            at += letters.count
        }
        return false
    }

    /// The segments of `from..<to` that `piece` is on, given that it is on the
    /// first of them (`forward`) or on the last: as far as the furthest one with
    /// half its runs of three letters in what the ones before leave of the
    /// piece.
    private func grown(_ piece: [UInt16], _ from: Int, _ to: Int, forward: Bool) -> Place? {
        guard let reach = snapped(from, to) else { return nil }
        let hay = all.units
        let spans = self.spans
        let first = segment(at: from)
        let last = segment(at: reach.end - 1)
        var edge = forward ? first : last
        var had = 0
        for i in stride(from: edge, through: forward ? last : first, by: forward ? 1 : -1) {
            let has = Self.shared(forward ? hay[from..<spans[i].last] : hay[spans[i].first..<to], piece[...])
            let most = min(spans[i].last - spans[i].first - 2, piece.count - 2 - had)
            if most > 0 && (has - had) * 2 >= most { edge = i }
            had = has
        }
        return forward
            ? Place(start: reach.start, end: spans[edge].last, opens: reach.opens)
            : Place(start: spans[edge].first, end: reach.end, closes: reach.closes)
    }
}

extension Highlight {
    /// This highlight at `start..<end` instead.
    public func moved(to start: Int, _ end: Int) -> Highlight {
        Highlight(id: id, contentUnitId: contentUnitId, charStart: start, charEnd: end, colour: colour,
                  quote: quote, sourceTitle: sourceTitle, unitTitle: unitTitle, reference: reference,
                  createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// A passage's text and its segmentation, for `anchoredHighlights`.
public struct AnchoringPassage: Sendable {
    public let content: String
    public let passage: SegmentedPassage

    public init(content: String, passage: SegmentedPassage) {
        self.content = content
        self.passage = passage
    }
}

extension PassageAnchors {
    /// Where `highlight` belongs now, by all that was stored with it. Dart's
    /// `locateHighlight`.
    ///
    /// Painting a mark and choosing the marks to recolour or erase both ask
    /// here. Asked with less, the second can find a mark on another verse than
    /// the page shows it on, and take away one the reader never touched.
    func locate(_ highlight: Highlight) -> AnnotationAnchor {
        locate(start: highlight.charStart, end: highlight.charEnd, quote: highlight.quote,
               reference: highlight.reference, title: highlight.unitTitle)
    }
}

extension AnnotationStore {
    /// The highlights to paint on each passage, each where its quote now is.
    /// Dart's `anchoredHighlights`.
    ///
    /// Reads the passages' highlights and notes, stores any that corrected
    /// text has moved (so the next open finds them in place), and leaves out
    /// any highlight whose quote is gone. Run wherever highlights are read for
    /// painting: corrections arrive with the bundled corpus and with packs
    /// alike, so there is no one moment to do it all at once.
    ///
    /// Every requested id has an entry, as `highlights(forUnits:)`.
    public func anchoredHighlights(for passages: [Int: AnchoringPassage]) async throws -> [Int: [Highlight]] {
        let ids = Array(passages.keys)
        let storedHighlights = try await self.highlights(forUnits: ids)
        let storedNotes = try await self.notes(forUnits: ids)

        var visible: [Int: [Highlight]] = [:]
        var movedHighlights: [Int: (Int, Int)] = [:]
        var movedNotes: [Int: (Int, Int)] = [:]
        var highlightPlacement: [Int: Bool] = [:]
        var notePlacement: [Int: Bool] = [:]
        for (id, source) in passages {
            let anchors = PassageAnchors(passage: source.passage, content: source.content)
            var shown: [Highlight] = []
            for highlight in storedHighlights[id] ?? [] {
                let result = anchors.locate(highlight)
                if highlight.needsPlacement { highlightPlacement[highlight.id] = result != .lost }
                switch result {
                case .inPlace:
                    shown.append(highlight)
                case let .moved(start, end):
                    shown.append(highlight.moved(to: start, end))
                    movedHighlights[highlight.id] = (start, end)
                case .lost:
                    break
                }
            }
            for note in storedNotes[id] ?? [] {
                // A note without offsets belongs to the whole unit.
                let result = note.charStart.flatMap { start in
                    note.charEnd.map {
                        anchors.locate(start: start, end: $0, quote: note.quote, reference: note.reference,
                                       title: note.unitTitle)
                    }
                }
                if note.needsPlacement { notePlacement[note.id] = result != .lost }
                if case let .moved(start, end)? = result {
                    movedNotes[note.id] = (start, end)
                }
            }
            shown.sort { ($0.charStart, $0.id) < ($1.charStart, $1.id) }
            visible[id] = shown
        }

        try await moveAnchors(highlights: movedHighlights, notes: movedNotes,
                              highlightPlacement: highlightPlacement, notePlacement: notePlacement)
        return visible
    }
}
