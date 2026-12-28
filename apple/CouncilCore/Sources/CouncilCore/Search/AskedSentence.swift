// Port of `_Sentence` in lib/src/services/search/entity_recogniser.dart.

/// The words of a question, or of a part of it, and which of them come right
/// after a comma.
struct Asked {
    let words: [String]
    let commas: Set<Int>
    /// Whether a question mark ends it.
    let isQuestion: Bool

    init(words: [String], commas: Set<Int>, isQuestion: Bool) {
        self.words = words
        self.commas = commas
        self.isQuestion = isQuestion
    }

    init(_ text: String, isQuestion: Bool = false) {
        var words: [String] = []
        var commas = Set<Int>()
        for piece in text.unicodeScalars.split(separator: ",", omittingEmptySubsequences: false) {
            if !words.isEmpty { commas.insert(words.count) }
            words += EntityRecogniser.questionWords(String(String.UnicodeScalarView(piece)))
        }
        self.init(words: words, commas: commas, isQuestion: isQuestion)
    }

    func part(_ range: Range<Int>) -> Asked {
        Asked(
            words: Array(words[range]),
            commas: Set(commas.filter { range.contains($0) }.map { $0 - range.lowerBound }),
            isQuestion: isQuestion)
    }
}

/// Somebody or something a sentence names: its words from `start` up to `end`.
/// `author` is nil for a tradition, a work and a Bible.
struct Named: Equatable {
    let start: Int
    let end: Int
    let author: String?

    /// No two names of a sentence start at the same word.
    static func == (a: Named, b: Named) -> Bool { a.start == b.start }

    func isBy(_ other: Named) -> Bool {
        guard let author, let theirs = other.author else { return false }
        return DartText.equal(author, theirs)
    }
}

/// One sentence of a question, and whom it wants an answer from.
final class AskedSentence {
    private typealias Words = EntityRecogniser

    let asked: Asked

    /// Everyone and everything it names, in its order.
    let names: [Named]

    /// Where it starts to compare, or nil.
    private let compares: Int?

    private var kept: [Named] = []
    private var left: [Named] = []

    init(_ asked: Asked, names: [Named]) {
        self.asked = asked
        self.names = names
        let comparing = EntityRecogniser.comparing.union(AskedSentence.settingApart)
        compares = asked.words.firstIndex { comparing.contains($0) }
    }

    private static let settingApart: Set<String> = [
        "clash", "common", "conflict", "diverge", "fit", "overlap", "same", "square",
        "versus", "vs",
    ]

    var words: [String] { asked.words }
    private var commas: Set<Int> { asked.commas }

    private func word(_ at: Int) -> String { asked.words.indices.contains(at) ? asked.words[at] : "" }

    private func word(_ at: Int, isIn set: Set<String>) -> Bool { set.contains(word(at)) }

    /// Whether every word from `from` up to `to` is one `allowed` takes.
    private func only(_ from: Int, _ to: Int, _ allowed: (String) -> Bool) -> Bool {
        from >= to || asked.words[from..<to].allSatisfy(allowed)
    }

    func wordsOf(_ name: Named) -> [String] {
        asked.words[name.start..<name.end].flatMap { [$0, Words.withoutPossessive($0)] }
    }

    private func dropping(_ count: Int) -> AskedSentence {
        AskedSentence(
            asked.part(count..<words.count),
            names: names.filter { $0.start >= count }.map {
                Named(start: $0.start - count, end: $0.end - count, author: $0.author)
            })
    }

    // MARK: What a whole sentence does

    /// Whether it only says whom to leave out: "Please don't include Luther's
    /// view.", "Let's leave Luther out."
    var leavesOut: Bool {
        guard let first = names.first else { return false }
        // "No, what does Luther say?"
        if commas.contains(1), !word(0, isIn: Words.politely) { return false }
        if isMore { return false }
        let before = words[..<first.start]
        let start = before.joined(separator: " ")
        let after = words[first.end...]
        let end = after.joined(separator: " ")
        if before.contains(where: { ["keep", "leave", "leaving", "put", "set"].contains($0) }),
           words.contains("aside") || words.contains("out") || end.hasPrefix("for ") {
            return true
        }
        if before.contains("save"), after.contains("later") { return true }
        if end.hasSuffix("to one side") || start.contains("hold off") || start.contains("stay away") {
            return true
        }
        if asked.isQuestion, Words.politeness(of: words) == 0,
           !word(0, isIn: ["can", "can't", "could", "shall"]) {
            return false
        }
        // "Don't Luther and Calvin agree"
        if let last = before.last, ["don't", "dont"].contains(last) { return false }
        // "Without jargon explain Luther's view" wants it.
        if let opening = before.first, ["no", "without"].contains(opening),
           before.contains(where: { Words.requesting.contains($0) }) {
            return false
        }
        if before.contains(where: { Words.leaving.contains($0) }) { return true }
        return before.count > 1 && word(0) == "do" && word(1) == "not"
    }

    /// Whether it asks for more than the one it names: "Not just Luther", "Don't
    /// only quote Luther" and "Don't forget Calvin", but not "My pastor doesn't
    /// just quote Luther".
    private var isMore: Bool {
        guard let first = names.first else { return false }
        return !word(0, isIn: ["he", "my", "our", "she", "someone", "they"]) && isNotAlone(first)
    }

    /// Whether what refuses `name` refuses only that they stand alone: "don't
    /// just quote Luther", "let's not stop at Luther", "not Luther alone". Or
    /// refuses to leave them out: "don't skip Luther".
    private func isNotAlone(_ name: Named) -> Bool {
        // From where the words about them start.
        var start = name.start
        while start > 0, !commas.contains(start), !word(start - 1, isIn: Words.joiners) {
            // "Don't use nothing but Luther".
            let isExcept = word(start - 1) == "but"
                && word(start - 2, isIn: ["anyone", "anything", "nobody", "nothing", "one"])
            if word(start - 1, isIn: Words.turning), !isExcept { break }
            start -= 1
        }
        var isRefused = false
        for at in start..<name.start {
            let next = word(at + 1)
            if word(at) == "beyond" || (word(at) == "more" && next == "than") { return true }
            if !isRefused {
                // "Just don't quote Luther" refuses him.
                isRefused = Self.refuses(word(at))
                continue
            }
            if word(at, isIn: Words.alone), next != "now", next != "yet" { return true }
            if word(at, isIn: Words.omitting) || word(at, isIn: Words.overlooking)
                || word(at, isIn: Words.limiting) {
                return true
            }
            // "Don't stop at Luther", but not "can't you stop quoting Luther?".
            if word(at, isIn: ["end", "finish", "keep", "settle", "stay", "stop"]),
               ["at", "for", "on", "to", "with"].contains(next) {
                return true
            }
            if at == name.start - 1, word(at) == "all" || word(at) == "but" { return true }
        }
        // "Don't quote Luther alone", and "Luther alone isn't enough".
        var isLone = false
        var at = name.end
        while at < words.count, !commas.contains(at), !word(at, isIn: Words.joiners) {
            if word(at, isIn: ["alone", "enough", "exclusively", "only", "solely"]),
               !word(at + 1, isIn: ["because", "if", "now", "to", "when", "yet"]) {
                isLone = true
            }
            if Self.refuses(word(at)) { isRefused = true }
            at += 1
        }
        return isRefused && isLone
    }

    private static func refuses(_ word: String) -> Bool {
        word.hasSuffix("n't") || Words.refusing.contains(word)
    }

    /// Whether it tells something and asks for nothing: "The pastor cited
    /// Luther's view."
    var tells: Bool {
        if word(0, isIn: ["did", "had", "has", "have"]),
           word(1, isIn: ["anyone", "i", "my", "our", "we", "you"]) {
            return true
        }
        guard !asked.isQuestion, let first = names.first, !isMore else { return false }
        let polite = Words.politeness(of: words)
        if polite > 0 {
            // "So that's Luther's view." is no request.
            let greetings: Set<String> = ["hello", "hey", "hi", "ok", "okay", "so", "well"]
            return only(0, polite, greetings.contains) && dropping(polite).tells
        }
        if Words.questioning.contains(Words.withoutPossessive(word(0))) || word(0, isIn: Words.putting) {
            return false
        }
        let isTold = word(0, isIn: Words.tellers)
        if !isTold, let at = (0..<first.start).first(where: requests) {
            return word(at) == "start" && word(at + 1) == "by"
        }
        // "To start with, Luther's view of grace."
        let comma = commas.filter { $0 <= first.start }.max() ?? 0
        if comma > 0, comma < 5, !isTold { return dropping(comma).tells }
        if isOrder(upTo: first.start) { return false }
        if !only(0, first.start, Words.bare.contains) { return true }
        return saysSomething(of: first)
    }

    /// Whether the word at `at` asks for something: "explain" in "in simple
    /// terms explain", but not in "the pastor will explain".
    private func requests(_ at: Int) -> Bool {
        let last = word(at - 1)
        let isKnown = word(at, isIn: Words.requesting) || word(at, isIn: Words.setting)
            || word(at, isIn: ["begin", "go", "look", "read", "start", "talk", "turn"])
        // "Let me see Luther's words", but not "Let me tell you, Luther's…"
        let isLet = word(at) == "let" && word(at + 1) == "me" && word(at + 2, isIn: ["hear", "read", "see"])
        guard isKnown || isLet, word(at + 1) != "you" else { return false }
        if word(at) == "read", words[..<at].contains(where: { Words.tellers.contains($0) }) { return false }
        if Words.many.contains(last) || ["he", "i", "she", "they", "we"].contains(last) { return false }
        // "As simply as you can explain…"
        if Words.putting.contains(last), word(0) != "as" { return false }
        return !["a", "might", "must", "the", "to", "who", "will"].contains(last)
    }

    /// Whether it starts with an order the lists don't know: "Dig into Luther's
    /// view of grace."
    private func isOrder(upTo start: Int) -> Bool {
        var at = 0
        while word(at, isIn: Words.leadingUp) { at += 1 }
        guard at < start else { return false }
        let first = word(at)
        let leadsOn = only(at + 1, start) {
            (Words.leading.contains($0) && !Words.putting.contains($0))
                || Words.leadIns.contains($0) || ["me", "through", "us"].contains($0)
        }
        if !leadsOn || Words.continuing.contains(first) || Words.tellers.contains(first) { return false }
        if Words.many.contains(first) || Words.leading.contains(first) || Words.leads.contains(first) {
            return false
        }
        return !["ed", "ing", "ly", "s"].contains { first.hasSuffix($0) }
    }

    /// Whether what follows `name` says something of it: "Luther's view of women
    /// upset her", but not "Luther's view of free will".
    private func saysSomething(of name: Named) -> Bool {
        var from = name.end
        func goesOn(_ at: Int) -> Bool {
            at >= words.count || word(at, isIn: Words.leading) || word(at, isIn: Words.joiners)
                || word(at, isIn: Words.havings)
        }
        if isOwner(name) {
            // "Luther's writings spread quickly."
            if !goesOn(from) || word(from, isIn: Words.havings) { from += 1 }
            if !goesOn(from), !commas.contains(from),
               !word(from, isIn: ["instead", "please", "then", "too"]) {
                return true
            }
        } else {
            // "Luther says faith alone saves" puts his words to the question.
            if word(from, isIn: Words.doing) { return false }
            // "Presbyterians hold Calvin's view."
            if name.author == nil, !goesOn(from) { return true }
        }
        var at = from
        while at < words.count {
            defer { at += 1 }
            let last = word(at - 1)
            // "Luther on what grace is" asks.
            if word(at, isIn: Words.inner) { return false }
            if word(at) == "will", ["free", "human", "the"].contains(last) { continue }
            if word(at, isIn: Words.finite) || word(at, isIn: Words.told) { return true }
            if Words.leading.contains(last) { continue }
            if word(at, isIn: ["her", "him", "me", "them", "us"]) { return true }
            if at > name.end || !isOwner(name),
               word(at).hasSuffix("ed"), !word(at, isIn: Words.notPast),
               !Words.joiners.contains(last), !["a", "all", "an", "the"].contains(last) {
                return true
            }
        }
        return false
    }

    /// Whether it asks about somebody and not for what they said: "Who was
    /// Luther?", "Was Calvin right?", "Did he know Aquinas?".
    var asksAbout: Bool {
        guard let first = names.first else { return false }
        if words.contains(where: { Words.comparing.contains($0) || Words.havings.contains($0) })
            || words[first.end...].contains(where: { Words.abouts.contains($0) }) {
            return false
        }
        let before = Words.indexBefore(first.start, in: words)
        let isAsked = word(before, isIn: Words.asking)
        if names.count == 1 {
            if word(before, isIn: ["are", "is", "was", "were"]), before < 2, word(0) != "what", !isOwner(first) {
                return true
            }
            // "Who taught Calvin?" and "Tell me who Luther was."
            if words.contains("who"), !isAsked { return true }
        }
        if isAsked, word(first.end, isIn: Words.living) { return true }
        if word(0, isIn: Words.asking), word(1, isIn: ["he", "she", "they"]) { return true }
        // "And Augustine's friends?"
        return names.allSatisfy { isOwner($0) && word($0.end, isIn: Words.life) }
    }

    // MARK: How a name stands in it

    /// Where the word is that puts a name where it is: "does" in "does St
    /// Augustine", "with" in "with that of Calvin".
    private func before(_ name: Named) -> Int {
        var at = name.start - 1
        while word(at, isIn: Words.leadIns), word(at) != "what" { at -= 1 }
        return at
    }

    /// "Luther's".
    private func isOwner(_ name: Named) -> Bool { !Words.isPlain(word(name.end - 1)) }

    /// "Luther's view" and "the Catholic view".
    private func has(_ name: Named) -> Bool {
        if isOwner(name), !word(name.end, isIn: Words.life) { return true }
        return name.author == nil && (word(name.end, isIn: Words.havings) || word(name.end) == "one")
    }

    /// "Luther says".
    private func speaks(_ name: Named) -> Bool {
        !isOwner(name) && word(name.end, isIn: Words.doing) && !word(name.end, isIn: Words.abouts)
    }

    /// Any of those, and "Luther on".
    private func gives(_ name: Named) -> Bool {
        has(name) || speaks(name) || word(name.end, isIn: Words.abouts)
    }

    /// "Does Luther".
    private func isAsked(_ name: Named) -> Bool { word(before(name), isIn: Words.asking) }

    /// "What Luther", "why Luther".
    private func isInner(_ name: Named) -> Bool { word(before(name), isIn: Words.inner) }

    /// "According to Luther", and "In Luther, what is grace?".
    private func isAccorded(_ name: Named) -> Bool {
        let at = before(name)
        if word(at) == "to", word(at - 1) == "according" { return true }
        let next = word(name.end, isIn: Words.havings) ? name.end + 1 : name.end
        return word(0, isIn: ["for", "from", "in"])
            && only(1, name.start, Words.leadIns.contains)
            && word(next, isIn: Words.questioning)
            && !names.contains(where: isAsked)
    }

    /// "Not Luther", "without comparing it to Luther", "instead of Luther".
    private func isExcluded(_ name: Named) -> Bool {
        if isNotAlone(name) { return false }
        var at = name.start - 1
        while true {
            // "Rather than quoting Luther".
            let isDoing = word(at).hasSuffix("ing") && word(at - 1, isIn: ["of", "than", "without"])
            guard isDoing || word(at, isIn: Words.leadIns) || word(at, isIn: ["about", "by", "for", "from"])
            else { break }
            at -= 1
        }
        if word(at, isIn: Words.excluding) { return true }
        if word(at) == "instead", word(at + 1) == "of" { return true }
        // "Luther please, no Calvin", but not "no, Calvin".
        if word(at) == "no", !commas.contains(at + 1) { return true }
        if word(at) == "than", word(at - 1, isIn: ["other", "rather"]) { return true }
        // "Leaving out Luther", "setting aside Luther", "apart from Luther".
        if word(at, isIn: ["apart", "aside", "out"]),
           word(at + 1) == "from" || word(at - 1, isIn: ["leave", "leaving", "setting"]) {
            return true
        }
        while at >= 0 {
            if word(at) == "without" { return true }
            // "And skip Luther", "and don't quote Luther", but not "don't forget
            // Luther" and "why don't Luther and Calvin".
            let isRefused = word(at - 1, isIn: ["don't", "dont", "not"])
            if word(at, isIn: Words.omitting) { return !isRefused }
            if word(at, isIn: Words.requesting) { return isRefused }
            if word(at, isIn: Words.joiners) || word(at, isIn: Words.turning) || commas.contains(at + 1) {
                return false
            }
            at -= 1
        }
        return false
    }

    /// Whether `word` can stand between two names set beside each other.
    private static func joins(_ word: String) -> Bool {
        Words.joiners.contains(word) || (Words.leadIns.contains(word) && word != "what")
    }

    /// Whether another side still comes after `at`, begun by "with" or "to".
    private func divides(after at: Int) -> Bool {
        names.contains { name in
            let put = before(name)
            let link = isInner(name) ? put - 1 : put
            guard name.start > at, put >= at else { return false }
            return word(link) == "with" || (word(link) == "to" && word(link - 1) != "according")
        }
    }

    /// Whether somebody named after `at` is joined on with words of their own:
    /// "and what Calvin taught".
    private func joinsOn(after at: Int, isInnerOnly: Bool) -> Bool {
        names.contains { name in
            guard name.start > at, isInner(name) || (!isInnerOnly && has(name)) else { return false }
            return word(isInner(name) ? before(name) - 1 : before(name), isIn: Words.joiners)
        }
    }

    // MARK: Whom it wants an answer from

    /// The words of everyone it names, but for those it gives a reason to leave
    /// out.
    lazy var keptWords = Set(self.keep().flatMap { self.wordsOf($0) })

    private func keep() -> [Named] {
        guard let first = names.first, let ending = names.last else { return [] }
        let lead = self.lead
        var last: Named?
        for name in names {
            // "Luther's Small Catechism" is his.
            if name.author == nil, let last, last.end == name.start, isOwner(last) { continue }
            if isExcluded(name) || (name.start < lead && ending.start >= lead) {
                left.append(name)
                continue
            }
            if let last, !kept.isEmpty, !isAccorded(name), isSubject(name, after: last) {
                left.append(name)
            } else {
                kept.append(name)
            }
            last = name
        }
        let accorded = kept.filter(isAccorded)
        if !accorded.isEmpty { return accordedWith(accorded) }

        // What is asked about before whoever is asked: "What view of Augustine
        // did Luther take?".
        if let asks = names.firstIndex(where: isAsked), asks > 0, kept.count > 1 {
            let until = names[asks].start
            let isTopic = !gives(kept[0])
                && !word(before(kept[0]), isIn: Words.towards)
                && only(names[asks - 1].end, until) {
                    !Words.joiners.contains($0) && !Words.comparing.contains($0)
                }
            if isTopic, kept.contains(where: { $0.start >= until }) {
                kept.removeAll { $0.start < until }
            }
        }
        // "How is Luther seen by Catholics?" and "where Augustine is quoted by
        // Calvin".
        if let by = words.firstIndex(of: "by"), by > 0,
           words[..<by].contains(where: { ["are", "been", "is", "was", "were"].contains($0) }),
           !words.contains(where: { Words.influencing.contains($0) }) {
            let seers = names.filter { before($0) == by }
            if !seers.isEmpty {
                if !isOwner(first) { kept.removeAll { $0.end <= by } }
                for seer in seers where !kept.contains(seer) { kept.append(seer) }
            }
        }
        return kept
    }

    /// Everyone a question with "according to" wants: whoever that names,
    /// whoever is joined to them, and whoever is asked next: "According to
    /// Luther, what is grace, and what does Calvin say?".
    private func accordedWith(_ accorded: [Named]) -> [Named] {
        func isNext(_ name: Named) -> Bool {
            if !isAsked(name) || name.start < accorded[0].start { return false }
            var at = before(name)
            while word(at, isIn: Words.putting) || word(at, isIn: Words.questioning) { at -= 1 }
            return word(at, isIn: Words.joiners)
        }

        var given: [Named] = []
        for name in names {
            let isJoined = given.last.map { only($0.end, name.start, Self.joins) } ?? false
            if accorded.contains(name) || isNext(name) || isJoined { given.append(name) }
        }
        return given
    }

    /// Where the words end that only lead up to what it asks: "Since Luther's
    /// view is clear, …", "Having read Luther, …", "On Augustine, …". 0 where it
    /// has none.
    private var lead: Int {
        let first = word(0)
        if !Words.leads.contains(first) {
            if !first.hasSuffix("ing") || first == "according" || Words.setting.contains(first) { return 0 }
        }
        if first == "now", word(1) != "that" { return 0 }
        let end = commas.sorted().first { comma in
            word(comma, isIn: Words.questioning) || word(comma, isIn: Words.putting)
                || word(comma, isIn: Words.requesting) || word(comma, isIn: Words.setting)
        }
        // "When Calvin says 'sacrament', does he mean…?" still asks him.
        guard let end, !words[end...].contains(where: { ["he", "his", "she"].contains($0) }) else { return 0 }
        return end
    }

    /// Whether the last two kept are asked about the same thing: "Luther and
    /// Calvin on grace".
    private var isShared: Bool {
        guard kept.count > 1 else { return false }
        return only(kept[kept.count - 2].end, kept[kept.count - 1].start) {
            Self.joins($0) || Words.towards.contains($0) || Words.comparing.contains($0)
        }
    }

    /// Whether `name` is only what the ones before it are asked about,
    /// `previous` being the last of those.
    private func isSubject(_ name: Named, after previous: Named) -> Bool {
        if isAsked(name) { return false }
        // Named on both sides, he is what they are compared on: "where Luther
        // agrees with Augustine and where Calvin agrees with Augustine".
        if name.author != nil, !names[0].isBy(name) {
            let own = names.count(where: { $0.isBy(name) })
            if own > 1, names.count - own > 1 { return true }
        }
        let isKept = kept.contains(previous)
        let from = previous.end
        let to = name.start

        // Beside the one before: "Luther and Calvin", "Luther, Calvin". "On
        // Augustine and Calvin on Pelagius" begins another side.
        if only(from, to, { Self.joins($0) || $0 == "also" || $0 == "then" }) {
            if isKept { return false }
            // "What does Calvin say about Augustine and Luther on grace?"
            if !gives(name) || (compares == nil && names.contains(where: isAsked)) { return true }
            if from == to, !commas.contains(to) { return true }
            return words[from..<to].contains("of") || isInner(previous) || (has(name) && has(previous))
        }
        let link = word(before(name))
        // "How did Augustine influence Calvin?" is as much about Calvin, and "how
        // was Calvin influenced by Augustine?" about Augustine.
        let put = link == "by" ? before(name) - 1 : before(name)
        if isKept, word(put, isIn: Words.influencing) { return false }
        if standsAlone(name, after: previous, isKept: isKept) { return false }
        // "How does Luther compare Augustine with Pelagius?" compares for
        // himself.
        if let compares, compares > 0, to > compares,
           word(compares, isIn: Words.setting), !word(compares + 1, isIn: Words.towards),
           names.contains(where: { $0.end == compares && isAsked($0) }) {
            return true
        }
        if let clause = clauseStart(from, to) {
            if Words.questioning.contains(link) || Words.inner.contains(link) {
                return isInnerSubject(name, after: previous, isKept: isKept)
            }
            // "…and what does Calvin say?", "…and what about Calvin?"
            if Words.putting.contains(link) || link == "about" { return false }
            let isAfterComma = commas.contains(clause)
            // "Who shaped Luther more, Augustine or Aquinas?"
            if isAfterComma,
               only(to, words.count, { word in
                   Self.joins(word) || names.contains { self.word($0.start) == word }
               }) {
                return false
            }
            if has(name) {
                return isOwnedSubject(name, after: previous, isKept: isKept, isAfterComma: isAfterComma)
            }
            if gives(name) { return false }
        }
        if saysMore(name, after: previous, isKept: isKept) { return false }
        return !isOtherSide(name, after: previous, isKept: isKept)
    }

    /// Whether `name` is somebody apart from the ones before it, who can't be
    /// what they are asked about.
    private func standsAlone(_ name: Named, after previous: Named, isKept: Bool) -> Bool {
        let from = previous.end
        let to = name.start
        let put = before(name)
        // "Why did Luther reject it while Aquinas defended it?", and "Luther's
        // view of grace plus Calvin's".
        if isKept || !isInner(previous), actsAlone(name, after: from) { return true }
        // "Tell me what Luther says, include Calvin on grace."
        let isOrdered = commas.contains { at in
            at > from && at < to
                && (word(at, isIn: Words.requesting) || word(at, isIn: ["add", "include"]))
                && only(at + 1, to, Words.leadIns.contains)
        }
        if isOrdered { return true }
        // "I grew up on Luther but I'd like to see what Calvin says", and "from
        // Augustine through Aquinas to Luther": nobody before is asked anything.
        let earlier = names.filter { $0.start < to }
        // Not "was Luther right about Augustine?".
        let isToldOf = word(put - 1, isIn: ["hear", "learn", "me", "read", "us"])
        let isTopic = (word(put, isIn: Words.abouts) && !isToldOf) || word(put - 1, isIn: Words.abouts)
        if !isTopic, !earlier.contains(where: { gives($0) || isAsked($0) || isInner($0) || isAccorded($0) }) {
            return true
        }
        // "Start with Augustine on pride and end with Aquinas": nothing before
        // is a question put to somebody, that this could go on with.
        let turn = words[..<to].lastIndex(where: Words.joiners.contains) ?? -1
        let begins = max(turn + 1, commas.filter { $0 <= to }.max() ?? 0)
        if isKept, begins > from,
           !earlier.contains(where: { isAsked($0) || isInner($0) || speaks($0) }),
           !only(begins, to, { Words.leading.contains($0) || Words.leadIns.contains($0) }) {
            return true
        }
        // "How do I reconcile Luther on works with Aquinas on works?"
        if isKept, word(put, isIn: ["to", "with"]),
           word(from, isIn: Words.abouts), word(name.end, isIn: Words.abouts) {
            return true
        }
        // "Can Augustine be blamed for what Calvin taught?", and "where did
        // Luther learn it, was it Augustine?".
        if isInner(name), word(put - 1) == "for" { return true }
        if word(put) == "it", word(put - 1, isIn: Words.putting) { return true }
        // "Is Calvin's doctrine of election in Augustine?"
        return isKept && word(to - 1) == "in" && has(previous)
    }

    /// Whether `name` does something of their own, or is one more beside whoever
    /// came before `start`.
    private func actsAlone(_ name: Named, after start: Int) -> Bool {
        var at = name.start - 1
        while word(at, isIn: Words.titles) { at -= 1 }
        // "But more importantly Calvin".
        while at > start,
              word(at).hasSuffix("ly") || word(at, isIn: ["also", "even", "more", "now", "then"]) {
            at -= 1
        }
        if at < start { return false }
        let link = word(at)
        let last = word(at - 1)
        let next = word(name.end)
        if link == "plus" { return true }
        // "Calvin over Aquinas on free will", and "…, with Luther as a foil".
        if link == "over", at == start, compares == nil { return true }
        if link == "with", commas.contains(at) || last == "along" || last == "together" { return true }
        if link == "as", last == "well" { return true }
        if link == "by", last == "followed" { return true }
        if Words.turning.contains(link) {
            // "Does Calvin say when Augustine wrote?" and "on when Augustine
            // wrote".
            return !Words.abouts.contains(last) && !Words.doing.contains(last)
        }
        if isOwner(name) { return false }
        let isHelped = Words.putting.contains(next) || Words.finite.contains(next) || next.hasSuffix("n't")
        // "The way Calvin did" and "what does Luther teach that Aquinas
        // doesn't?".
        if ["as", "than", "that", "way", "which"].contains(link) {
            if isHelped { return true }
            guard link == "that", name.end < words.count, !Words.doing.contains(last) else { return false }
            return only(start, at) { $0 != "of" && !Words.abouts.contains($0) }
        }
        // "Why does Luther keep two and the Catholic Church seven?", and
        // "Aquinas needs reason, Luther distrusts it".
        guard Words.joiners.contains(link) || commas.contains(at + 1),
              name.end < words.count, !commas.contains(name.end)
        else { return false }
        return !Words.joiners.contains(next) && !Words.leading.contains(next)
            && !Words.towards.contains(next) && !Words.abouts.contains(next)
    }

    /// Whether `name` is one more who says or does something, however the
    /// question leads up to it.
    private func saysMore(_ name: Named, after previous: Named, isKept: Bool) -> Bool {
        let from = previous.end
        let to = name.start
        let link = word(before(name))
        let isJoined = !only(from, to) { !Words.joiners.contains($0) }
        // "And three things Luther says about it", "then the way Augustine
        // does", "noting where Luther differs". Not "and works that Augustine
        // taught".
        let does = speaks(name) || word(name.end, isIn: Words.putting) || word(name.end, isIn: Words.comparing)
        if does, !word(to - 1, isIn: ["that", "which", "whom"]),
           isJoined || commas.contains(where: { $0 > from && $0 <= to }),
           !isShared {
            return true
        }
        // "Something by Augustine and something by Aquinas".
        if isJoined, ["by", "for", "from", "in", "like", "through", "to", "with"].contains(link), let last = kept.last,
           link == word(before(last)) {
            return true
        }
        // "Does Luther's catechism teach what Calvin's teaches?", and "Can
        // Luther's view stand beside Calvin's?"
        if ["alongside", "beside"].contains(link) { return true }
        if isOwner(name), word(name.end, isIn: Words.doing),
           !word(name.end, isIn: Words.havings), !word(name.end, isIn: Words.abouts) {
            return true
        }
        // ", then bring in Aquinas"
        if commas.contains(where: { $0 >= from && $0 < to && word($0) == "then" }) { return true }
        guard isKept else { return false }
        // "Where does the Council of Trent part from Calvin?"
        if link == "from", only(from, to, { $0 != "of" && !Words.abouts.contains($0) }) { return true }
        if isOrigin(name, of: previous) { return true }
        // "Does what Calvin says fit with what Luther says?"
        return isInner(previous) && isInner(name) && speaks(name)
            && word(before(name) - 1, isIn: ["to", "with"])
    }

    /// Whether `name` is whom something of the one before it, `previous`, is said
    /// to come from: "Can Calvin's teaching on election be traced to Augustine?"
    /// is as much about what Augustine taught. Not "What is Luther's view of the
    /// works taken from Augustine?", nor "Can Calvin's letters be traced to
    /// Luther's house?", which asks for nothing Luther taught.
    private func isOrigin(_ name: Named, of previous: Named) -> Bool {
        let at = before(name)
        guard let coming = Words.coming[word(at)], has(previous) else { return false }
        if isOwner(name), !ownsWords(name) { return false }
        let put = before(previous)
        if word(put, isIn: Words.abouts) { return false }
        if word(put, isIn: Words.putting), word(put - 1, isIn: ["what", "which"]) { return false }
        // Past "back", "directly" and "anything".
        var verb = at - 1
        while verb >= previous.end, verb > at - 4 {
            if word(verb, isIn: coming) { return !word(verb - 1, isIn: ["that", "which"]) }
            verb -= 1
        }
        return false
    }

    /// "Augustine's", "Augustine's teaching", "Luther's Large Catechism", and
    /// not "Luther's house".
    private func ownsWords(_ name: Named) -> Bool {
        word(name.end).isEmpty || [name.end, name.end + 1].contains {
            word($0, isIn: Words.havings) || word($0, isIn: Words.kindsOfWork)
        }
    }

    private static let joining: Set<String> = ["but", "then", "whereas", "while"]

    /// Where one more clause starts that leads up to the name at `to`, after
    /// `from`: "and" in "and how Calvin sees it". Nil where none does.
    private func clauseStart(_ from: Int, _ to: Int) -> Int? {
        let start = stride(from: to, through: from, by: -1).first { at in
            if commas.contains(at) { return true }
            return at < to && (word(at, isIn: Words.joiners) || word(at, isIn: Self.joining))
        }
        guard let start else { return nil }
        let leadsUp = only(start, to) { word in
            if Self.joins(word) || Self.joining.contains(word) { return true }
            if Words.questioning.contains(word) || Words.inner.contains(word) { return true }
            return Words.putting.contains(word) || word == "about" || word == "also"
        }
        return leadsUp ? start : nil
    }

    /// Of a `name` in a clause such as "and how Calvin views it", whether that is
    /// part of what somebody else is asked about.
    private func isInnerSubject(_ name: Named, after previous: Named, isKept: Bool) -> Bool {
        let divides = self.divides(after: name.end)
        // "What Luther says about Augustine and how Augustine reads Paul".
        if isAgain(name), divides || compares == nil { return true }
        // "On how Augustine read Paul and why Aquinas read him differently."
        if !isKept { return isInner(previous) && (compares == nil || kept.count > 1 || divides) }
        let isPutSo = isInner(kept[0])
        if !isPutSo {
            // "What does Luther say about grace and what Augustine taught?"
            if compares == nil { return names.contains(where: isAsked) }
            if isShared, !divides { return true }
        }
        // "…and why Augustine influenced him, with what Calvin says": the clause
        // looks back at the side it is in.
        return divides
            && words[name.end...].prefix(while: { $0 != "with" && $0 != "to" }).contains {
                ["her", "him", "his"].contains($0) || ($0 == "it" && !isPutSo)
            }
    }

    /// Of "and Calvin's view of works", whether it is one more thing somebody
    /// else is asked about.
    private func isOwnedSubject(
        _ name: Named, after previous: Named, isKept: Bool, isAfterComma: Bool
    ) -> Bool {
        // "Luther's view of grace and Calvin's view of works", but "Luther on
        // grace and Augustine's view of it".
        if has(previous) {
            if isKept { return isShared || isAgain(name) }
            return compares == nil || kept.count > 1 || name.end < words.count
        }
        if isAfterComma { return false }
        if compares == nil || isAgain(name) || isShared || divides(after: name.end) { return true }
        // "What Luther taught about grace and Augustine's view of it and what
        // Calvin taught".
        return isInner(kept[0]) && joinsOn(after: name.start, isInnerOnly: true)
    }

    /// Whether `name` was what somebody is asked about already.
    private func isAgain(_ name: Named) -> Bool { left.contains { $0.isBy(name) } }

    /// Whether `name` is set against somebody: "differ from Calvin", "with what
    /// Calvin says".
    private func isOtherSide(_ name: Named, after previous: Named, isKept: Bool) -> Bool {
        var link = before(name)
        if word(link, isIn: Words.questioning) { link -= 1 }
        // "Did Luther write about Augustine compared with Calvin?"
        if !isKept, kept.count > 1 || names.contains(where: isAsked), !gives(name),
           word(previous.end, isIn: ["compared", "than", "versus", "vs"]), link <= previous.end + 1 {
            return false
        }
        if word(link, isIn: ["than", "unlike", "versus", "vs"]) { return true }
        if word(link) == "as", words[previous.end..<name.start].contains("same") { return true }
        guard let compares, compares < name.start,
              word(link, isIn: Words.towards) || word(link, isIn: Words.joiners)
        else { return false }
        if !isKept {
            // "Whether Calvin agreed with Aquinas".
            if compares == previous.end, isInner(previous), !word(compares, isIn: Words.setting) {
                return false
            }
            // "Augustine's reply to what Pelagius taught".
            if isOwner(previous), link == previous.end + 1,
               kept.count > 1 || divides(after: name.end) || joinsOn(after: name.end, isInnerOnly: false) {
                return false
            }
        }
        if gives(name) { return true }
        // "Closer to Luther or to Aquinas".
        if isKept, word(link - 1, isIn: Words.comparing) { return true }
        return !divides(after: name.end) && (kept.count < 2 || (isKept && !isOwner(previous)))
    }
}
