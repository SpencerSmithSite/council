// Port of `_Bible` and `_Typed` in lib/src/services/search/entity_recogniser.dart.
//
// Golden fixture: shared/golden/bibles/bibles.json.

/// One English Bible, and the ways a question names it.
///
/// A Bible is not found by single words, as an author or a work is. Its credits
/// and title are made of ordinary ones: with Webster's Bible installed, "Why did
/// Noah build the ark?" named Noah Webster and was answered from his Bible
/// alone, and "What should young people do?" named Robert Young. So a question
/// names a Bible by words of its name that stand together in it ("Geneva Bible",
/// "Robert Young", "Young's Literal", "King James"), by the letters it goes by
/// ("KJV"), or by its translator's surname, where that is no ordinary word.
struct NamedBible: Sendable {
    private static let titlePrefix = "The Holy Bible: "
    private static let septuagint = "The Septuagint"

    /// Words that name no Bible by themselves.
    private static let ordinary: Set<String> = ["bible", "version", "young"]

    /// What may follow the first word of its name: "Darby version".
    private static let kinds = ["bible", "translation", "version", "revision"]

    /// First words that say nothing even then: "the American Bible Society",
    /// "the first king in the Bible".
    private static let vague: Set<String> = ["american", "king", "world"]

    /// First words that need the whole of the name after them: "the American
    /// standard of living".
    private static let wholeOnly: Set<String> = ["american", "world"]

    /// What readers call them besides their titles. Each of these names nothing
    /// else.
    private static let alsoCalled: [String: [[String]]] = [
        "King James Version": [["kjv"]],
        "World English Bible": [["web", "bible"]],
        "American Standard Version": [["asv"]],
        "Berean Standard Bible": [["bsb"]],
        "Young's Literal Translation": [["ylt"]],
        "Geneva Bible (1599)": [["gnv"]],
        "Douay-Rheims (Challoner Revision)": [["dra"], ["drb"]],
    ]

    /// The King James's other name, which is said of more than a Bible: "is there
    /// an authorised version of the liturgy?".
    private static let authorised: Set<String> = ["authorised", "authorized"]

    /// What there can be an Authorised Version "of".
    private static let scripture: Set<String> = ["bible", "holy", "scripture", "scriptures"]

    /// Letters that are also a word, and name a Bible only in capitals: "the
    /// WEB".
    private static let inCapitals = ["World English Bible": "web"]

    /// Places and languages that name a Bible with "the" before them: "the
    /// Geneva has…", but not "the Geneva church".
    private static let places: Set<String> = ["douay", "geneva"]

    /// What a reader has a translation do: "the Geneva reads".
    private static let rendering: Set<String> = [
        "put", "puts", "read", "reads", "render", "renders", "say", "says",
        "translate", "translates",
    ]

    /// What a passage does, or has done to it, in a Bible: "what does John 1:1
    /// say in the LXX?".
    private static let worded: Set<String> = rendering.union([
        "appear", "appears", "mean", "means", "rendered", "translated", "worded", "written",
    ])

    /// What puts a passage in a Bible: "Romans 8:1 in the Berean".
    private static let within: Set<String> = ["from", "in", "per", "using", "via"]

    /// What may follow the short name of a Bible that is no other thing's: "the
    /// Geneva reading of…", "the Berean on…", but not "the Berean Jews".
    private static let following: Set<String> = rendering.union([
        "at", "compare", "compares", "differ", "differs", "has", "have", "in", "on", "reading",
        "rendering", "to", "versus", "vs", "with", "wording",
    ])

    /// What sets one Bible beside another: "Geneva or King James", "how does the
    /// Geneva differ from the Berean".
    private static let linking: Set<String> = [
        "against", "and", "compare", "compared", "compares", "differ", "differs", "different",
        "from", "in", "or", "than", "the", "to", "versus", "vs", "with",
    ]

    /// What says that a passage takes its words from somewhere: "what does
    /// Hebrews 1:6 quote from the Septuagint?".
    private static let quoting: Set<String> = [
        "allude", "alludes", "borrow", "borrowed", "borrows", "citation", "cite", "cited", "cites", "citing", "follow", "followed",
        "following", "follows", "quotation", "quotations", "quote", "quoted", "quotes", "quoting",
        "taken", "takes",
    ]

    /// What may follow a short name that stands right after the passage, beside
    /// `following`: "Romans 9:3 in the Septuagint about Israel".
    private static let onward: Set<String> = [
        "about", "concerning", "please", "regarding", "that", "when", "where", "which", "who",
    ]

    /// All that comes before a city that is meant as a Bible, beside the
    /// passage: "Show me Romans 8:1 in Geneva", but not "Calvin's sermons on
    /// Romans 8 in Geneva".
    private static let requesting: Set<String> = linking.union(worded).union(within).union([
        "according", "are", "can", "chapter", "could", "do", "does", "explain", "find", "give",
        "how", "is", "it", "me", "of", "on", "open", "passage", "please", "quote", "show", "tell",
        "text", "verse", "verses", "what", "would", "you",
    ])

    private static let wordings: Set<String> = ["reading", "rendering", "wording"]

    let id: Int

    /// Runs of words that name it, without a possessive's 's.
    private let names: [[String]]

    /// Of those, the ones that need the possessive: "Young's Bible" is his, and
    /// "the young Bible reader" isn't.
    private let owned: [[String]]

    /// The start of its title that means it by itself where it can mean nothing
    /// else (`isShort`): "geneva", "webster", "septuagint", "american standard".
    private let short: [String]

    private var first: String { short.first ?? "" }

    /// Every word of its title and its translator's name, and what a reader puts
    /// beside them: the rest of "the 1599 Geneva Bible".
    private let own: Set<String>

    private let letters: String?

    /// Whether a work with this title is a Bible.
    static func isOne(_ title: String?) -> Bool {
        guard let title else { return false }
        return [titlePrefix, septuagint].contains { title.unicodeScalars.starts(with: $0.unicodeScalars) }
    }

    /// The Bible with this title as a sentence names it: "the Darby
    /// Translation", "Young's Literal Translation".
    static func name(_ title: String) -> String {
        if !title.hasPrefix(titlePrefix), title.hasPrefix("The ") { return "the \(title.dropFirst(4))" }
        let name = title.hasPrefix(titlePrefix) ? String(title.dropFirst(titlePrefix.count)) : title
        // Its owner stands in place of the article.
        let first = name.prefix { $0 != " " }
        return first.hasSuffix("'s") || first.hasSuffix("\u{2019}s") ? name : "the \(name)"
    }

    init(id: Int, title: String, author: String, namesAnother: (String) -> Bool) {
        func words(_ text: String) -> [String] {
            EntityRecogniser.tokenise(text).map(EntityRecogniser.withoutPossessive)
        }
        let isSeptuagint = title.unicodeScalars.starts(with: Self.septuagint.unicodeScalars)
        let called = isSeptuagint ? Self.septuagint
            : String(String.UnicodeScalarView(title.unicodeScalars.dropFirst(Self.titlePrefix.unicodeScalars.count)))
        let edition = words(called)
        let credit = EntityRecogniser.isUncredited(author) ? [] : words(author)
        var names = Self.alsoCalled[called] ?? []
        var owned: [[String]] = []
        for name in [edition, credit] where name.count >= 2 {
            for length in (Self.wholeOnly.contains(name[0]) ? name.count : 2)...name.count {
                let part = Array(name.prefix(length))
                if Self.ordinary.contains(name[0]) { owned.append(part) } else { names.append(part) }
            }
        }
        // "Nelson Darby", but not the "English Bible" of the World English.
        if credit.count > 2, !Self.ordinary.contains(credit[credit.count - 1]) {
            names.append(Array(credit.suffix(2)))
        }
        let first = edition.first ?? ""
        if !first.isEmpty, !Self.vague.contains(first) {
            for kind in Self.kinds {
                if Self.ordinary.contains(first) { owned.append([first, kind]) } else { names.append([first, kind]) }
            }
        }
        if credit.count > 1, let surname = credit.last,
           !Self.ordinary.contains(surname), !namesAnother(surname) {
            names.append([surname])
        }
        self.id = id
        self.names = names
        self.owned = owned
        self.short = Array(edition.prefix(Self.vague.contains(first) ? 2 : 1))
        self.own = Set(edition).union(credit).union(Self.kinds)
        self.letters = Self.inCapitals[called]
    }

    /// Where `question` names each of `bibles`, in their order.
    ///
    /// A name too short to be sure of by itself is sure beside another Bible's:
    /// "Romans 8:1 in Geneva, Darby and Young".
    static func allNamed(_ bibles: [NamedBible], in question: TypedQuestion)
        -> [(bible: NamedBible, spans: [Range<Int>])] {
        var named = bibles.map { (bible: $0, spans: $0.named(in: question)) }
        guard question.cites else { return named }
        var isMore = true
        while isMore {
            isMore = false
            for at in named.indices {
                let bible = named[at].bible
                var beside: [Range<Int>] = []
                for other in named.indices where other != at {
                    beside += named[other].spans
                    // "Compare Geneva and Young", but not "the exiles in Geneva
                    // and Douay".
                    let arePlaces = places.contains(bible.first) && places.contains(named[other].bible.first)
                    beside += named[other].bible.shortSpans(in: question).filter {
                        !arePlaces || isOnlyAsked(question, $0.lowerBound)
                    }
                }
                for span in bible.named(in: question, beside: beside) {
                    let isKnown = named[at].spans.contains {
                        $0.lowerBound <= span.lowerBound && $0.upperBound >= span.upperBound
                    }
                    if isKnown { continue }
                    named[at].spans.append(span)
                    isMore = true
                }
            }
        }
        return named
    }

    /// Where a short name of this Bible is, that may mean it.
    private func shortSpans(in question: TypedQuestion) -> [Range<Int>] {
        question.words.indices.compactMap { at -> Range<Int>? in
            if isAuthorisedAt(question, at) { return at..<(at + 2) }
            guard first != "king", isShortAt(question, at), !isQuotedFrom(question, at),
                  goesOn(question, at + short.count, isListed: true) else { return nil }
            return at..<(at + short.count)
        }
    }

    /// Whether only what sets two Bibles side by side is between `a` and `b`.
    private static func areLinked(_ question: TypedQuestion, _ a: Range<Int>, _ b: Range<Int>) -> Bool {
        let from = a.lowerBound < b.lowerBound ? a.upperBound : b.upperBound
        let to = a.lowerBound < b.lowerBound ? b.lowerBound : a.lowerBound
        guard from <= to else { return false }
        let between = question.words[from..<to]
        guard between.count < 5, between.allSatisfy(linking.contains) else { return false }
        return between.contains { $0 != "the" && $0 != "in" }
            || question.breaks.contains { $0 >= from && $0 <= to }
    }

    /// Where `question` names this Bible: by itself, or by a short name `beside`
    /// where it names others.
    private func named(in question: TypedQuestion, beside: [Range<Int>]? = nil) -> [Range<Int>] {
        let words = question.words
        let plain = question.plain
        func stands(_ name: [String], at start: Int) -> Bool {
            guard start + name.count <= words.count else { return false }
            return name.indices.allSatisfy {
                plain[start + $0] == name[$0] && ($0 == 0 || !question.breaks.contains(start + $0))
            }
        }
        var found: [Range<Int>] = []
        func add(_ start: Int, _ length: Int) {
            // "The New King James Version" is another Bible.
            if start > 0, words[start - 1] == "new", !question.breaks.contains(start) { return }
            // And Webster is better known for his dictionary.
            if start + length < words.count, words[start + length].hasPrefix("dictionar") { return }
            var from = start
            var end = start + length
            while end < words.count, !question.breaks.contains(end), own.contains(plain[end]) { end += 1 }
            // "The 1599 Geneva Bible".
            while from > 0, !question.breaks.contains(from), own.contains(words[from - 1]),
                  TypedQuestion.isNumber(words[from - 1]) {
                from -= 1
            }
            found.append(from..<end)
        }
        if let beside {
            for span in shortSpans(in: question) {
                if beside.contains(where: { Self.areLinked(question, span, $0) }) {
                    add(span.lowerBound, span.count)
                }
            }
            return found
        }
        for at in words.indices {
            for name in names where stands(name, at: at) { add(at, name.count) }
            if words[at] != plain[at] {
                for name in owned where stands(name, at: at) { add(at, name.count) }
            }
            if let letters, words[at] == letters, question.capitals.contains(at) { add(at, 1) }
            if isShort(question, at) { add(at, short.count) }
            if isAuthorised(question, at) { add(at, 2) }
        }
        return found
    }

    /// Whether the King James's other name is at `at`.
    private func isAuthorisedAt(_ question: TypedQuestion, _ at: Int) -> Bool {
        first == "king" && Self.authorised.contains(question.words[at]) && at + 1 < question.words.count
            && question.plain[at + 1] == "version" && !question.breaks.contains(at + 1)
    }

    /// Whether it is there and means the King James: "the Authorised Version",
    /// but not "an authorised version" or "the authorised version of the creed".
    private func isAuthorised(_ question: TypedQuestion, _ at: Int) -> Bool {
        guard isAuthorisedAt(question, at) else { return false }
        if question.word(at + 2) == "of", !question.breaks.contains(at + 2) {
            let what = question.word(question.word(at + 3) == "the" ? at + 4 : at + 3)
            if !Self.scripture.contains(what), !Self.isPassage(what) { return false }
        }
        let before = question.word(at - 1)
        if at == 0 || before == "the" || TypedQuestion.isNumber(before) { return true }
        return question.cites && (Self.within.contains(before) || Self.linking.contains(before))
    }

    /// Whether the start of its title is at `at`.
    private func isShortAt(_ question: TypedQuestion, _ at: Int) -> Bool {
        if first == "septuagint", question.plain[at] == "lxx" { return true }
        guard !short.isEmpty, at + short.count <= question.words.count else { return false }
        return short.indices.allSatisfy {
            question.plain[at + $0] == short[$0] && ($0 == 0 || !question.breaks.contains(at + $0))
        }
    }

    /// Whether a short name that ends before `end` can be a Bible's there, and
    /// is not the start of something else's: "the Geneva church", "young
    /// people", "the American standard of living".
    private func goesOn(_ question: TypedQuestion, _ end: Int, isListed: Bool = false) -> Bool {
        if end >= question.words.count || question.breaks.contains(end) { return true }
        let next = question.words[end]
        if Self.following.contains(next) || Self.isPassage(next) { return true }
        if next == "for" || next == "of" { return Self.isPassage(question.word(end + 1)) }
        return (next == "and" || next == "or") && (isListed || !Self.places.contains(first))
    }

    /// Whether `word` is one of a passage's: "Romans" or "8".
    private static func isPassage(_ word: String) -> Bool {
        TypedQuestion.isNumber(word) || EntityRecogniser.bookWords.contains(word)
    }

    /// Whether nothing but a request for a passage comes before the word at
    /// `at`.
    private static func isOnlyAsked(_ question: TypedQuestion, _ at: Int) -> Bool {
        question.words[..<at].allSatisfy { requesting.contains($0) || isPassage($0) }
    }

    /// Whether the start of its title is at `at` and means this Bible by
    /// itself: "the Geneva" in "what does the Geneva say?", and "Geneva" in
    /// "Romans 3:28 Geneva".
    private func isShort(_ question: TypedQuestion, _ at: Int) -> Bool {
        guard isShortAt(question, at), first != "king" else { return false }
        let words = question.words
        func word(_ at: Int) -> String { question.word(at) }
        let end = at + short.count
        let isOwner = words[end - 1] != question.plain[end - 1]
        let isLast = end == words.count || question.breaks.contains(end)
        // Nothing, where a comma or a stop ends the name.
        let next = isLast ? "" : words[end]
        let isRendered = Self.rendering.contains(next)
        let hasThe = word(at - 1) == "the" && !question.breaks.contains(at)
        let link = hasThe ? at - 2 : at - 1
        // "The young" are not a Bible.
        let isOrdinary = Self.ordinary.contains(first) && !isOwner
        if isOrdinary, hasThe { return false }
        if isQuotedFrom(question, at) { return false }
        // "In world English".
        if Self.vague.contains(first), !hasThe {
            return question.cites && isLast && Self.isPassage(word(at - 1))
        }
        // Right after the passage.
        if question.cites, isLast || Self.onward.contains(next), !isOrdinary,
           TypedQuestion.isNumber(word(at - 1)) { return true }
        // "Romans 8:1 in the Berean", "What does John 1:1 say in the LXX?" and
        // "according to the Geneva". Not "Romans 3 was translated from the
        // Septuagint".
        let isPlaced = Self.within.contains(word(link))
            && (TypedQuestion.isNumber(word(link - 1))
                || word(link) != "from" && Self.worded.contains(word(link - 1)))
        let isAccording = word(link) == "to" && word(link - 1) == "according"
        let isOnward = Self.onward.contains(next) && TypedQuestion.isNumber(word(link - 1))
            && (hasThe || !Self.places.contains(first))
        let isIn = question.cites && (isOnward || goesOn(question, end)) && (isPlaced || isAccording)
        if first == "septuagint" {
            // It is as often what is asked about ("Who translated the
            // Septuagint?", "Why does Hebrews 10:5 follow the Septuagint?"), so
            // beside a passage of the Old Testament it has to stand where a
            // Bible does. One of the New is asked of it only where nothing is
            // said of quoting it.
            if !question.citesOld {
                // "Is Romans 3:10 from the Septuagint?"
                let asksWhence = word(link) == "from" && ["are", "is", "was", "were"].contains(word(0))
                return (isRendered || isIn) && !asksWhence
            }
            if isRendered || isIn || isOwner || next == "has" || next == "have" { return true }
            let places: Set<String> = [
                "and", "between", "from", "in", "or", "per", "than", "to", "using", "versus", "vs", "with",
            ]
            if places.contains(word(link)) { return true }
            return (next == "of" || Self.wordings.contains(next)) && goesOn(question, end)
                && !Self.isOfQuoting(words)
        }
        if Self.places.contains(first) {
            // Without "the" it is the city, unless nothing else is said.
            guard hasThe else { return isIn && Self.isOnlyAsked(question, at) }
            if isLast || isRendered || isIn { return true }
            let after: Set<String> = ["at", "differ", "has", "have", "on", "to", "versus", "vs", "with"]
            if after.contains(next) || question.cites && Self.wordings.contains(next) { return true }
            // "The Geneva and the King James", but not "the Geneva and Zurich
            // churches".
            return (next == "and" || next == "or") && word(end + 1) == "the"
        }
        // "What does the Berean say in Romans 8:1?", "Young's on Romans 8:1".
        return isIn || question.cites && (hasThe || isOwner) && Self.following.contains(next)
    }

    /// What is done to a Bible: "Who translated the Geneva Bible?"
    private static let madeOf: Set<String> = [
        "commissioned", "made", "printed", "produced", "published", "translated",
        "wrote",
    ]

    /// What asks after a Bible where `told` or nothing follows its name: "What
    /// is the Geneva Bible?", but not "What is the King James definition of
    /// charity?"
    private static let asked: Set<String> = ["about", "are", "is", "was", "were"]

    /// What is told of a Bible: "Is the Geneva Bible older than…", but not "Is
    /// the King James clear on divorce?"
    private static let told: Set<String> = madeOf.union([
        "a", "accurate", "an", "and", "based", "better", "different", "first",
        "known", "newer", "older", "or", "reliable", "still", "the", "used",
        "worse", "written",
    ])

    /// What a Bible has of its own, beside its words: "the history of the
    /// Douay-Rheims".
    private static let historyOf: Set<String> = [
        "age", "author", "authors", "background", "date", "history", "making",
        "origin", "origins", "publication", "story", "translation", "translator",
        "translators",
    ]

    /// What after its name asks for its words: "what is the King James word for
    /// love?".
    private static let wordsOf: Set<String> = following.union([
        "account", "teaching", "text", "verse", "verses", "view", "word", "words",
    ])

    /// Of `spans`, where `question` names Bibles, those that it is about and
    /// asks for nothing they say: "What is the Geneva Bible?", "Who translated
    /// the Douay-Rheims?". They are answered from what others say of them. One
    /// it asks as well is not among them: "What is the Geneva Bible, and what
    /// does the King James say about grace?"
    static func askedAbout(_ question: TypedQuestion, _ spans: [Range<Int>]) -> Set<Range<Int>> {
        if question.cites { return [] }
        func word(_ at: Int) -> String { question.word(at) }
        // "Who translated the Geneva Bible, and what does it teach about grace?"
        for (at, said) in question.words.enumerated() {
            if rendering.contains(said) && !spans.contains(where: { $0.upperBound == at }) { return [] }
            if said == "does" && word(at + 1) == "it" { return [] }
        }
        func isLast(_ span: Range<Int>) -> Bool {
            span.upperBound >= question.words.count || question.breaks.contains(span.upperBound)
        }
        func isAsking(_ span: Range<Int>) -> Bool {
            !EntityRecogniser.isPlain(word(span.upperBound - 1))
                || !isLast(span) && wordsOf.contains(word(span.upperBound))
        }
        func isTold(_ span: Range<Int>) -> Bool {
            !isAsking(span) && (isLast(span) || told.contains(word(span.upperBound)))
        }
        func link(_ span: Range<Int>) -> Int {
            word(span.lowerBound - 1) == "the" ? span.lowerBound - 2 : span.lowerBound - 1
        }
        func isAbout(_ span: Range<Int>) -> Bool {
            let at = link(span)
            if asked.contains(word(at)) { return isTold(span) }
            return !isAsking(span)
                && (madeOf.contains(word(at)) || word(at) == "of" && historyOf.contains(word(at - 1)))
        }

        var about: Set<Range<Int>> = []
        // One and those set beside it are asked about together, or not at all:
        // "Is the Geneva Bible better than the King James?"
        var together: [Range<Int>] = []
        var isTogether = false
        let beside: Set<String> = ["than", "versus", "vs", "with"]
        let inOrder = spans.sorted {
            $0.lowerBound != $1.lowerBound ? $0.lowerBound < $1.lowerBound : $0.upperBound > $1.upperBound
        }
        for span in inOrder {
            // The same name again, by the title and by the credits.
            if let last = together.last, span.lowerBound < last.upperBound {
                together.append(span)
                continue
            }
            let at = link(span)
            let isJoined = word(at) == "and" || word(at) == "or"
            let isCompared = beside.contains(word(at))
                || word(at) == "from" && word(at - 1) == "different"
                || word(at) == "to" && word(at - 1) != "according"
            if let last = together.last, isJoined || isCompared,
               !question.breaks.contains(where: { $0 >= last.upperBound && $0 <= span.lowerBound }) {
                together.append(span)
                isTogether = isTogether && (isJoined ? isTold(span) : !isAsking(span))
            } else {
                if isTogether { about.formUnion(together) }
                together = [span]
                isTogether = isAbout(span)
            }
        }
        if isTogether { about.formUnion(together) }
        return about
    }

    /// Whether "not" before the Bible at `span` asks after it rather than leaving
    /// it out: "Is Noah not in the King James?" and "Why not the King James?", but
    /// not "Explain grace, not from the King James".
    static func isAskedAfter(_ question: TypedQuestion, _ span: Range<Int>) -> Bool {
        func word(_ at: Int) -> String { question.word(at) }
        var not = span.lowerBound - 1
        if word(not) == "the" { not -= 1 }
        if word(not) == "not", word(not - 1) == "why" { return true }
        if word(not) == "from" || word(not) == "in" { not -= 1 }
        // "What is grace, but not from the King James?"
        if word(not) != "not" || word(not - 1) == "and" || word(not - 1) == "but" { return false }
        let asking: Set<String> = ["are", "is", "was", "were", "why"]
        var at = not
        while at > 0, !question.breaks.contains(at) {
            if asking.contains(word(at - 1)) { return true }
            at -= 1
        }
        return false
    }

    /// Whether the Septuagint at `at` is what a passage of the New Testament is
    /// said to quote, and isn't asked for its own words: "Does Hebrews 1:6 quote
    /// Deuteronomy 32:43 from the Septuagint?", but not "What does the
    /// Septuagint say in Deuteronomy 32:43, which Hebrews 1:6 quotes?".
    private func isQuotedFrom(_ question: TypedQuestion, _ at: Int) -> Bool {
        guard first == "septuagint", question.citesNew, Self.isOfQuoting(question.words) else { return false }
        let link = question.word(question.word(at - 1) == "the" ? at - 2 : at - 1)
        let isAsked = (link == "did" || link == "does") && Self.rendering.contains(question.word(at + 1))
        return !(question.citesOld && isAsked)
    }

    /// Whether a question about a passage and the Septuagint is about the one
    /// quoting the other, and doesn't ask to have it quoted: "Quote John 1:1
    /// from the LXX".
    private static func isOfQuoting(_ words: [String]) -> Bool {
        guard let at = words.firstIndex(where: quoting.contains) else { return false }
        let polite: Set<String> = ["can", "could", "please", "would", "you"]
        return !(words[at] == "quote" && words[..<at].allSatisfy(polite.contains))
    }
}

/// The words of a question as they were typed, which is how it names a Bible.
struct TypedQuestion {
    /// As `EntityRecogniser.questionWords` splits them.
    let words: [String]

    /// `words` without a possessive's ending.
    let plain: [String]

    /// Those with a comma or a stop before them, which ends a name.
    let breaks: Set<Int>

    /// Those typed in capitals.
    let capitals: Set<Int>

    /// Where each is in the text, by its scalars.
    let places: [Range<Int>]

    /// Whether the question cites a passage of Scripture, one of the Old
    /// Testament and one of the New.
    let cites: Bool
    let citesOld: Bool
    let citesNew: Bool

    /// The word at `at`, and nothing past either end.
    func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }

    static let oldTestament = Set(BibleBook.all.prefix(39).map(\.name))

    static func isNumber(_ word: String) -> Bool {
        !word.isEmpty && word.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// `text` of a question that cites `references`.
    init(_ text: String, citing references: [ScriptureReference]) {
        let typed = Array(text.unicodeScalars)
        // One scalar for one, so a place in either is the same.
        let lower = typed.map { scalar -> Unicode.Scalar in
            scalar == "\u{2018}" || scalar == "\u{2019}" ? "'" : DartText.lowercased(scalar)
        }
        func isInWord(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x61...0x7A, 0x30...0x39, 0x27: true
            default: false
            }
        }
        let stops: Set<Unicode.Scalar> = [",", ".", "?", "!", ";", ":", "\n"]
        var words: [String] = []
        var breaks = Set<Int>()
        var capitals = Set<Int>()
        var places: [Range<Int>] = []
        var at = 0
        var isStopped = false
        while at < lower.count {
            guard isInWord(lower[at]) else {
                if stops.contains(lower[at]) { isStopped = true }
                at += 1
                continue
            }
            let start = at
            while at < lower.count, isInWord(lower[at]) { at += 1 }
            if isStopped { breaks.insert(words.count) }
            isStopped = false
            let own = typed[start..<at]
            let hasSmall = own.contains { $0.value >= 0x61 && $0.value <= 0x7A }
            let hasCapital = own.contains { $0.value >= 0x41 && $0.value <= 0x5A }
            if hasCapital, !hasSmall { capitals.insert(words.count) }
            var word = String.UnicodeScalarView()
            word.append(contentsOf: lower[start..<at])
            words.append(String(word))
            places.append(start..<at)
        }
        self.words = words
        self.plain = words.map(EntityRecogniser.withoutPossessive)
        self.breaks = breaks
        self.capitals = capitals
        self.places = places
        self.cites = !references.isEmpty
        self.citesOld = references.contains { Self.oldTestament.contains($0.book.name) }
        self.citesNew = references.contains { !Self.oldTestament.contains($0.book.name) }
    }
}
