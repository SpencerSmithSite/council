// Port of lib/src/services/search/entity_recogniser.dart.
//
// Golden stage: `entities` in shared/golden/search/search.json.

import GRDB

/// What a question named, resolved to rows in the database.
public struct RecognisedEntities: Sendable, Equatable {
    /// Source ids, in the order the recogniser added them (authors' works
    /// first, then named works). Dart keeps these in an insertion-ordered set,
    /// and callers that iterate them inherit the order.
    public let sourceIds: [Int]

    /// Tradition ids in the order recognised: whole names first (by ascending
    /// id), then single words in the order the question used them.
    /// `_ensureNamedTraditions` walks them in this order.
    public let traditionIds: [Int]

    /// Human-readable names of what matched, for showing the user what the app
    /// understood — a scoped search that silently narrows is worse than one
    /// that says "searching within Aquinas".
    public let labels: [String]

    /// The question's own words that named an author or a tradition, as the
    /// recogniser tokenised them (lowercase): "augustine" in "what does
    /// Augustine mean…", "lutherans" in "what do Lutherans believe…".
    ///
    /// Retrieval leaves them out of the words it searches for inside the scope
    /// they set, since the scope already says it: "Augustine" as a search term
    /// inside Augustine's own works matches the letters addressed to him and
    /// the editors' headings, not what he wrote. Words that named a *work* are
    /// not here, because titles are topics ("On Grace and Free Will") and the
    /// question still wants them matched.
    public let nameWords: Set<String>

    /// The people the question named as authors, and the works on the device
    /// that are theirs: `sourceIds` without anything a comparison added.
    ///
    /// Naming someone keeps the answer to them, so a question that found
    /// nothing of theirs is not answered from other writers as one that named
    /// only a work or a tradition may be.
    public let authors: [String]
    public let authorSourceIds: [Int]

    public init(sourceIds: [Int] = [], traditionIds: [Int] = [], labels: [String] = [],
                nameWords: Set<String> = [], authors: [String] = [], authorSourceIds: [Int] = []) {
        self.sourceIds = sourceIds
        self.traditionIds = traditionIds
        self.labels = labels
        self.nameWords = nameWords
        self.authors = authors
        self.authorSourceIds = authorSourceIds
    }

    public static let none = RecognisedEntities()

    public var isEmpty: Bool { sourceIds.isEmpty && traditionIds.isEmpty }
}

/// Recognises authors, works and traditions named in a question.
///
/// Retrieval scores passages on text similarity alone, so a question like
/// "what did Aquinas say about Mary?" treats "Aquinas" as one more word to
/// match rather than as a constraint. The result is passages about Mary from
/// whoever wrote most about her — and, in one observed case, a hit on "the
/// most blessed Thomas", meaning the apostle.
///
/// Matching is on metadata rather than body text, which also disambiguates the
/// opposite failure: "Catholic" in a question means the modern communion,
/// while "Catholic" in Augustine means the universal church against the
/// Donatists. Matching the tradition row cannot confuse the two.
public struct EntityRecogniser: Sendable {
    /// A `sources` row as the recogniser reads it.
    public struct SourceRow: Sendable {
        public let id: Int
        public let title: String?
        public let author: String?

        public init(id: Int, title: String?, author: String?) {
            self.id = id
            self.title = title
            self.author = author
        }
    }

    /// A `traditions` row as the recogniser reads it.
    public struct TraditionRow: Sendable {
        public let id: Int
        public let name: String

        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// Words too common to identify anything on their own.
    static let stopwords: Set<String> = [
        "the", "of", "and", "on", "in", "to", "a", "an", "for", "from", "by",
        "with", "against", "concerning", "book", "books", "part", "volume", "vol",
        "saint", "st", "selections", "fragments", "epistle", "epistles", "letter",
        "letters", "homily", "homilies", "treatise", "works", "church", "holy",
        "christian", "god", "first", "second", "third", "new", "old",
        // The persons of the Trinity, and the names for Christ. These are rare
        // in *titles* and ubiquitous in *questions*, which is the combination
        // the rarity rule below cannot survive: "Is the Son equal to the
        // Father?" supplied two tokens rare enough to look distinctive and
        // scoped the whole question to Owen's *Of Communion with God the
        // Father, Son and Holy Ghost*. That is the "saved"/"virgin"/"topics"
        // failure again — a word can be rare among titles and still identify
        // nothing — arriving through two rare words at once rather than one.
        "father", "son", "spirit", "ghost", "lord", "jesus", "christ",
    ]

    /// Words of an author's name that a question also uses for something else.
    ///
    /// The catalogue's authors include churches, councils and Bible versions, a
    /// William Law, a Barton Stone and a Moses of Chorene, so "the law",
    /// "other churches" and "Moses" each match exactly one. They still bring
    /// that author in, as they did, but they don't settle whose answer the
    /// question wants: they don't keep it to that author, and beside a person
    /// who *is* named they are the subject.
    static let notAPerson: Set<String> = [
        // Churches, councils and translations.
        "american", "anonymous", "assembly", "baptists", "berean", "colored",
        "councils", "english", "episcopal", "evangelical", "general", "liturgies",
        "miscellaneous", "national", "other", "plenary", "states", "union",
        "version", "westminster", "world",
        // Places.
        "antioch", "baltimore", "caesarea", "cambridge", "carthage", "damascus",
        "ireland", "missouri", "moscow", "ohio", "wales",
    ]

    /// As `notAPerson`, but these do name the person with another word of the
    /// name beside them: "law" is a subject and "William Law" is a writer.
    static let notAPersonAlone: Set<String> = [
        // Ordinary words, and the pieces of foreign names.
        "ball", "brown", "gore", "hook", "law", "ller", "mar", "martyr",
        "philosopher", "rins", "stone", "strong", "van", "vila", "von",
        // Names from Scripture.
        "amos", "barnabas", "felix", "jacob", "jesse", "jonathan", "julius",
        "marcus", "matthew", "moses", "peter", "samuel", "stephen",
    ]

    /// How much of a work's title a question must use before it counts as
    /// naming that work.
    ///
    /// A single rare token is deliberately *not* enough. Tokens like "virgin",
    /// "topics" and "saved" appear in only one or two titles while being
    /// ordinary vocabulary, so treating rarity as identity scoped "how is a
    /// person saved?" to *Who is the Rich Man That Shall Be Saved?* and a
    /// question about the Virgin Mary to *Apocalypse of the Virgin*. Requiring
    /// two matching tokens costs the ability to resolve a bare surname and buys
    /// freedom from that whole class of false positive.
    static let minTokensNamingWork = 2
    static let minTitleFraction = 0.6

    /// A token appearing in at most this many works is distinctive enough that
    /// matching it, *alongside at least one other token*, names the work even
    /// if the title is long.
    ///
    /// Without this, renaming "Council of Trent" to "The Canons and Decrees of
    /// the Council of Trent" silently broke scoping: the question supplies
    /// "council" and "trent", which is two of four title tokens and falls under
    /// the fraction. Requiring two tokens still holds, so this does not reopen
    /// the single-rare-token false positives ("saved", "virgin", "topics").
    static let distinctiveWorkThreshold = 2

    /// A question naming more works than this is naming a topic, not a work.
    static let maxNamedWorks = 6

    /// Token -> the sources whose title or author contains it, ascending id.
    private let sourceTokens: [String: OrderedSet<Int>]
    private let sourceNames: [Int: String]
    private let sourceTokenCounts: [Int: Int]
    private let traditionTokens: [String: Int]
    private let traditionNames: [Int: String]

    /// Traditions whose names tokenise to more than one word, by ascending id,
    /// so a question that spells one out in full is matched to it rather than
    /// word by word.
    private let traditionPhrases: [(id: Int, words: Set<String>)]

    /// Distinctive token -> author name. Authors are a separate axis from works
    /// because they scope differently: Augustine names 45 works, which is a
    /// meaningful constraint even though no single work is meant.
    private let authorTokens: [String: String]
    /// Keyed by code units, as the Dart map is: two spellings of one name
    /// that differ only in normalisation are two authors there.
    private let authorSources: [ExactString: OrderedSet<Int>]

    /// `[a-z0-9']` runs of the Dart-lowercased text, longer than two
    /// characters and not stopwords, in order and with repeats.
    static func tokenise(_ text: String) -> [String] {
        // Only ASCII survives, so the scalar count is Dart's length.
        words(text).filter { $0.unicodeScalars.count > 2 && !stopwords.contains($0) }
    }

    /// Every `[a-z0-9']` run of the Dart-lowercased text.
    private static func words(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = String.UnicodeScalarView()
        func flush() {
            if !current.isEmpty { tokens.append(String(current)) }
            current = String.UnicodeScalarView()
        }
        for scalar in DartText.lowercased(text).unicodeScalars {
            switch scalar.value {
            case 0x61...0x7A, 0x30...0x39, 0x27: current.append(scalar)
            default: flush()
            }
        }
        flush()
        return tokens
    }

    /// Load from the corpus.
    ///
    /// Ordered, so nothing below depends on the query plan. Unordered, SQLite
    /// answers the traditions query from the UNIQUE index on `name`, and the
    /// order of work labels follows the order sources are read in.
    public static func load(from db: Database) throws -> EntityRecogniser {
        let sources = try Row.fetchAll(db, sql: "SELECT id, title, author FROM sources ORDER BY id")
            .map { SourceRow(id: $0["id"], title: $0["title"], author: $0["author"]) }
        let traditions = try Row.fetchAll(db, sql: "SELECT id, name FROM traditions ORDER BY id")
            .map { TraditionRow(id: $0["id"], name: $0["name"]) }
        return EntityRecogniser(sources: sources, traditions: traditions)
    }

    /// Build from plain rows, so the matching rules can be tested against
    /// fixtures without a database. Pass them in ascending id, as `load` does.
    public init(sources: [SourceRow], traditions: [TraditionRow]) {
        var sourceTokens: [String: OrderedSet<Int>] = [:]
        var sourceNames: [Int: String] = [:]
        var sourceTokenCounts: [Int: Int] = [:]

        for row in sources {
            sourceNames[row.id] = row.title ?? ""
            var tokens = OrderedSet(Self.tokenise(row.title ?? ""))
            tokens.insert(contentsOf: Self.tokenise(row.author ?? ""))
            sourceTokenCounts[row.id] = tokens.count
            for token in tokens {
                sourceTokens[token, default: OrderedSet()].insert(row.id)
            }
        }

        // Author index, keyed on tokens distinctive among authors rather than
        // among works: "john" names three authors and identifies none of them,
        // while "chrysostom" names exactly one.
        var authorSources: [ExactString: OrderedSet<Int>] = [:]
        var authorOrder: [String] = []
        for row in sources {
            let author = DartText.trimmed(row.author ?? "")
            if author.isEmpty || DartText.equal(author, "Miscellaneous") || DartText.equal(author, "Apocrypha") {
                continue
            }
            let key = ExactString(author)
            if authorSources[key] == nil { authorOrder.append(author) }
            authorSources[key, default: OrderedSet()].insert(row.id)
        }

        var tokenAuthors: [String: Set<ExactString>] = [:]
        for author in authorOrder {
            for token in Self.tokenise(author) {
                tokenAuthors[token, default: []].insert(ExactString(author))
            }
        }
        var authorTokens: [String: String] = [:]
        for (token, authors) in tokenAuthors where authors.count == 1 {
            authorTokens[token] = authors.first!.value
        }

        var traditionNames: [Int: String] = [:]
        for row in traditions {
            traditionNames[row.id] = row.name
        }

        // A word several traditions share goes to the one with the fewest
        // words in its name, then the shortest name, then the lowest id.
        // "Catholic" is in five names, and the reader who types it means
        // Catholic, not Polish National Catholic. This used to be
        // last-write-wins over the row order, which SQLite took from the name
        // index, so "catholic" went to Polish National Catholic and "orthodox"
        // to Oriental Orthodox. The rule is a total order, so the result does
        // not depend on row order.
        func beats(_ id: Int, _ other: Int) -> Bool {
            let a = traditionNames[id]!, b = traditionNames[other]!
            // `split(' ').length`: one more than the number of spaces.
            let aWords = a.utf16.count(where: { $0 == 0x20 })
            let bWords = b.utf16.count(where: { $0 == 0x20 })
            if aWords != bWords { return aWords < bWords }
            // Dart's `length` is UTF-16 code units.
            let aLength = a.utf16.count, bLength = b.utf16.count
            if aLength != bLength { return aLength < bLength }
            return id < other
        }

        var traditionTokens: [String: Int] = [:]
        func claim(_ token: String, _ id: Int) {
            if let held = traditionTokens[token], !beats(id, held) { return }
            traditionTokens[token] = id
        }

        for row in traditions {
            for token in Self.tokenise(row.name) {
                claim(token, row.id)
            }
            // Traditions are named in questions adjectivally far more often
            // than by their row name: "what do Lutherans believe", not
            // "Lutheran tradition".
            for form in Self.adjectivalForms(row.name) {
                claim(form, row.id)
            }
        }

        var traditionPhrases: [(id: Int, words: Set<String>)] = []
        for id in traditionNames.keys.sorted() {
            let words = Set(Self.tokenise(traditionNames[id]!))
            if words.count > 1 { traditionPhrases.append((id, words)) }
        }

        self.sourceTokens = sourceTokens
        self.sourceNames = sourceNames
        self.sourceTokenCounts = sourceTokenCounts
        self.traditionTokens = traditionTokens
        self.traditionNames = traditionNames
        self.traditionPhrases = traditionPhrases
        self.authorTokens = authorTokens
        self.authorSources = authorSources
    }

    /// The forms a tradition is named by in a question: the last word of its
    /// name, lowercased but not tokenised, and its plurals and synonyms.
    static func adjectivalForms(_ name: String) -> [String] {
        let lower = DartText.lowercased(name)
        // `split(' ').last`: everything after the last space.
        let base: String
        if let space = lower.unicodeScalars.lastIndex(of: " ") {
            base = String(lower.unicodeScalars[lower.unicodeScalars.index(after: space)...])
        } else {
            base = lower
        }
        var forms = [base, base + "s"]
        if base.utf16.reversed().starts(with: "an".utf16.reversed()) { forms.append(base + "s") }
        if DartText.equal(base, "orthodoxy") { forms.append("orthodox") }
        if DartText.equal(base, "reformed") { forms.append("calvinist") }
        if DartText.equal(base, "catholic") { forms.append("roman") }
        return forms
    }

    /// The words that say a question sets one voice beside another.
    static let comparing: Set<String> = [
        "agree", "agreed", "agrees", "compare", "compared", "compares",
        "comparing", "comparison", "contrast", "contrasted", "differ",
        "differed", "difference", "differences", "different", "differs",
        "disagree", "disagreed", "disagrees",
    ]

    /// Where a voice ends and what it says begins.
    static let saying: Set<String> = [
        "about", "believe", "believed", "believes", "concerning", "held", "hold",
        "holds", "mean", "means", "meant", "on", "over", "regarding", "said",
        "say", "saying", "says", "taught", "teach", "teaches", "teaching",
        "teachings", "think", "thinks", "thought", "view", "views",
    ]

    /// The words of `words` that name a second voice beside the author at each
    /// of the places in `named`: "Westminster Confession" in "how does Luther
    /// differ from the Westminster Confession on baptism?", and nothing in
    /// "what does Luther say about infant baptism?".
    ///
    /// A question that names an author is answered from that author, so what
    /// else it seems to name is its subject unless it is set beside them:
    /// joined to the name by "and" or "or", or on the far side of "versus" or
    /// "compared with". It lasts until the question says what they speak about.
    private static func besideAuthor(_ words: [String], named: Set<Int>) -> Set<String> {
        var beside = Set<String>()
        let isComparing = words.contains { comparing.contains($0) }

        func take(from start: Int, step: Int) {
            var i = start
            while words.indices.contains(i) {
                if saying.contains(words[i]) { return }
                if !named.contains(i) { beside.insert(words[i]) }
                i += step
            }
        }

        for (i, word) in words.enumerated() {
            switch word {
            case "versus", "vs", "unlike":
                take(from: i + 1, step: 1)
            case "with", "to", "from", "than":
                if isComparing { take(from: i + 1, step: 1) }
            case "and", "or", "nor":
                if named.contains(i - 1) { take(from: i + 1, step: 1) }
                // The name may take a word or two to reach: "and St Thomas
                // Aquinas".
                var j = i + 1
                while j <= i + 3, j < words.count, !saying.contains(words[j]) {
                    if named.contains(j) {
                        take(from: i - 1, step: -1)
                        break
                    }
                    j += 1
                }
            default:
                break
            }
        }
        return beside
    }

    /// `word` without the ending of a possessive: "luther" of "luther's".
    private static func withoutPossessive(_ word: String) -> String {
        if word.hasSuffix("'s") { return String(word.dropLast(2)) }
        if word.hasSuffix("'") { return String(word.dropLast()) }
        return word
    }

    /// The author `word` names, whether or not it is a possessive: "Luther's"
    /// as well as "Luther".
    private func authorNamed(_ word: String) -> String? {
        authorTokens[word] ?? authorTokens[Self.withoutPossessive(word)]
    }

    /// Whether `word`, in a question of `tokens`, names a person whose answer
    /// it wants, rather than a church, a tradition or something people also
    /// say.
    private func namesPerson(_ word: String, in tokens: Set<String>) -> Bool {
        guard let author = authorNamed(word) else { return false }
        let name = Self.withoutPossessive(word)
        if Self.notAPerson.contains(name) || traditionTokens[name] != nil { return false }
        return !Self.notAPersonAlone.contains(name)
            || Self.tokenise(author).contains { $0 != name && tokens.contains($0) }
    }

    /// Resolve whatever `query` names. Returns empty when it names nothing,
    /// which is the common case and must stay cheap.
    public func recognise(_ query: String) -> RecognisedEntities {
        let tokens = OrderedSet(Self.tokenise(query))
        if tokens.isEmpty { return .none }
        let tokenSet = Set(tokens.elements)

        var traditionIds = OrderedSet<Int>()
        var labels: [String] = []
        var nameWords = Set<String>()

        // Whose answer the question wants, when it names a person. Everything
        // else it seems to name is then its subject, and brings nobody else's
        // works in, unless it is set beside them (`besideAuthor`).
        let people = Set(tokens.filter { namesPerson($0, in: tokenSet) }
            .map { ExactString(authorNamed($0)!) })
        let beside: Set<String>?
        if people.isEmpty {
            beside = nil
        } else {
            let words = Self.words(query)
            // Every word of the name: "Ignatius of Antioch and…".
            let named = words.indices.filter { i in
                tokenSet.contains(words[i])
                    && authorNamed(words[i]).map { people.contains(ExactString($0)) } == true
            }
            beside = Self.besideAuthor(words, named: Set(named))
        }
        func isVoice(_ token: String) -> Bool { beside?.contains(token) ?? true }

        // A name given in full wins its words: "Eastern Catholic" is one
        // tradition, not Eastern Orthodox plus Catholic.
        var unclaimed = tokens
        for (id, phrase) in traditionPhrases where phrase.isSubset(of: tokenSet) && phrase.allSatisfy(isVoice) {
            unclaimed.remove(contentsOf: phrase)
            nameWords.formUnion(phrase)
            if traditionIds.insert(id) { labels.append(traditionNames[id]!) }
        }

        for token in unclaimed {
            if let id = traditionTokens[token], isVoice(token) {
                nameWords.insert(token)
                if traditionIds.insert(id) { labels.append(traditionNames[id]!) }
            }
        }

        // Authors first: naming one scopes to everything they wrote.
        var sourceIds = OrderedSet<Int>()
        var authors: [String] = []
        var authorSourceIds = OrderedSet<Int>()
        for token in tokens {
            guard let author = authorNamed(token) else { continue }
            let isPerson = people.contains(ExactString(author))
            if !isPerson, !isVoice(token) { continue }
            nameWords.insert(token)
            nameWords.insert(Self.withoutPossessive(token))
            if !labels.contains(where: { DartText.equal($0, author) }) {
                sourceIds.insert(contentsOf: authorSources[ExactString(author)]!)
                labels.append(author)
            }
            if isPerson, !authors.contains(where: { DartText.equal($0, author) }) {
                authors.append(author)
                authorSourceIds.insert(contentsOf: authorSources[ExactString(author)]!)
            }
        }
        let namedAuthor = !sourceIds.isEmpty

        // Then individual works. Score each candidate by how much of its
        // identity the question used, so "On the Trinity" does not match every
        // work with "trinity" in the title — except where a token is rare
        // enough to identify its work by itself.
        //
        // Beside a named author a title has to be named as a voice too. Titles
        // are topics: "infant baptism" and "free will" are each most of one,
        // and asked of Luther they brought Augustine's and Methodius's works
        // in with his.
        var hitOrder: [Int] = []
        var hits: [Int: Int] = [:]
        var withDistinctive = Set<Int>()
        for token in tokens {
            guard isVoice(token), let candidates = sourceTokens[token] else { continue }
            if candidates.count <= Self.distinctiveWorkThreshold {
                withDistinctive.formUnion(candidates.elements)
            }
            for id in candidates {
                if let count = hits[id] {
                    hits[id] = count + 1
                } else {
                    hits[id] = 1
                    hitOrder.append(id)
                }
            }
        }

        var namedWorks = OrderedSet<Int>()
        for id in hitOrder {
            let count = hits[id]!
            let total = sourceTokenCounts[id] ?? 0
            if total == 0 || count < Self.minTokensNamingWork { continue }
            if count >= total
                || Double(count) >= Double(total) * Self.minTitleFraction
                || withDistinctive.contains(id) {
                namedWorks.insert(id)
            }
        }

        // Naming many works at once is naming a topic. An author scope is
        // exempt: it legitimately covers dozens of works.
        if namedWorks.count > Self.maxNamedWorks {
            return RecognisedEntities(
                sourceIds: namedAuthor ? sourceIds.elements : [],
                traditionIds: traditionIds.elements,
                labels: labels,
                nameWords: nameWords,
                authors: authors,
                authorSourceIds: authorSourceIds.elements
            )
        }

        for id in namedWorks {
            sourceIds.insert(id)
            labels.append(sourceNames[id]!)
        }

        return RecognisedEntities(
            sourceIds: sourceIds.elements,
            traditionIds: traditionIds.elements,
            labels: labels,
            nameWords: nameWords,
            authors: authors,
            authorSourceIds: authorSourceIds.elements
        )
    }
}
