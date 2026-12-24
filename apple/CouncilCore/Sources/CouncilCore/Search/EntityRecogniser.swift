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

/// One naming of an author in a question: its words from `start` up to `end`.
private struct Naming {
    let author: String
    let start: Int
    let end: Int

    /// Whether it names a person, whose answer the question may want, rather
    /// than a church, a council or a translation.
    let isPerson: Bool

    /// Whether it names anyone, rather than being a word people also say.
    let isAnyone: Bool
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

    /// Words of an author's name that name no person.
    ///
    /// The catalogue's authors include churches and councils, so
    /// "Westminster" and "general" each match exactly one. They can bring that
    /// author in, but don't settle whose answer the question wants: they don't
    /// keep it to that author, and beside a person who *is* named they are the
    /// subject.
    static let notAPerson: Set<String> = [
        // Churches and councils.
        "anonymous", "assembly", "baptists", "colored", "councils", "episcopal",
        "evangelical", "general", "liturgies", "miscellaneous", "national",
        "other", "plenary", "states", "union", "westminster",
        // Places.
        "antioch", "baltimore", "caesarea", "cambridge", "carthage", "damascus",
        "ireland", "missouri", "moscow", "ohio", "wales",
    ]

    /// Of those, the ones that need another word of the name beside them to name
    /// anyone at all: "other churches" are not the Missouri Synod's "Other
    /// States".
    static let vague: Set<String> = [
        "anonymous", "assembly", "colored", "evangelical", "general",
        "miscellaneous", "national", "other", "states", "union",
    ]

    /// As `vague`, but these name a person with another word of the name beside
    /// them: "law" is a subject and "William Law" is a writer.
    static let notAPersonAlone: Set<String> = [
        // Ordinary words, and the pieces of foreign names.
        "badger", "ball", "barber", "brown", "gore", "hook", "jewel", "law",
        "ller", "mar", "martyr", "philosopher", "rainy", "rins", "stone", "strong",
        "stump", "van", "vila", "von", "young",
        // Names from Scripture, and places in it.
        "amos", "archelaus", "augustus", "barnabas", "felix", "hannah", "jacob",
        "jesse", "jonathan", "julius", "marcus", "matthew", "moses", "noah",
        "peter", "samuel", "stephen", "syrian",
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

    private let bibles: [Bible]

    /// One English Bible, and the ways a question names it.
    ///
    /// A Bible is not found by single words, as an author or a work is. Its
    /// credits and title are made of ordinary ones: with Webster's Bible
    /// installed, "Why did Noah build the ark?" named Noah Webster and was
    /// answered from his Bible alone, and "What should young people do?" named
    /// Robert Young. So a question names a Bible by consecutive words of its
    /// name ("Geneva Bible", "Robert Young", "Young's Literal", "King James"),
    /// or by its translator's surname, where that is no ordinary word.
    private struct Bible: Sendable {
        static let titlePrefix = "The Holy Bible: "

        /// Words that name no Bible by themselves.
        static let ordinary: Set<String> = ["bible", "version", "young"]

        /// What may follow the first word of its name: "Darby version".
        static let kinds = ["bible", "translation", "version", "revision"]

        /// First words that say nothing even then: "the American Bible
        /// Society".
        static let vague: Set<String> = ["american", "world"]

        let id: Int

        /// Whether the question's words for it are left out of the search, as
        /// an author's name is. Not for the King James, which credits nobody:
        /// it is named by its title alone, and a title's words stay.
        let credited: Bool

        /// Runs of words that name it, without a possessive's 's.
        let names: [[String]]

        static func isOne(_ title: String?) -> Bool {
            title?.unicodeScalars.starts(with: titlePrefix.unicodeScalars) ?? false
        }

        static func plain(_ word: String) -> String {
            word.hasSuffix("'s") ? String(word.dropLast(2)) : word
        }

        init(id: Int, title: String, author: String, namesAnother: (String) -> Bool) {
            func words(_ text: String) -> [String] {
                EntityRecogniser.tokenise(text).map(Self.plain)
            }
            let edition = words(String(title.unicodeScalars.dropFirst(Self.titlePrefix.unicodeScalars.count)))
            let credited = !EntityRecogniser.isUncredited(author)
            let credit = credited ? words(author) : []
            var names: [[String]] = []
            for name in [edition, credit] where name.count >= 2 {
                for length in 2...name.count { names.append(Array(name.prefix(length))) }
            }
            // "Nelson Darby", but not the "English Bible" of the World English.
            if credit.count > 2, !Self.ordinary.contains(credit.last!) {
                names.append(Array(credit.suffix(2)))
            }
            if let first = edition.first, !Self.vague.contains(first) {
                // "Young Bible readers" are not reading Robert Young's.
                for kind in Self.kinds where kind != "bible" || !Self.ordinary.contains(first) {
                    names.append([first, kind])
                }
            }
            if credit.count > 1, let surname = credit.last,
               !Self.ordinary.contains(surname), !namesAnother(surname) {
                names.append([surname])
            }
            self.id = id
            self.credited = credited
            self.names = names
        }

        /// Where `question`, as every word of it, names this Bible. The words
        /// of a name follow one another but for those that names leave out
        /// ("the", "of").
        func named(in question: [String]) -> [Range<Int>] {
            let at = question.indices.filter { EntityRecogniser.isTelling(question[$0]) }
            let plain = at.map { Self.plain(question[$0]) }
            var found: [Range<Int>] = []
            for name in names where !name.isEmpty && name.count <= at.count {
                for first in 0...(at.count - name.count)
                where plain[first..<(first + name.count)].elementsEqual(name) {
                    found.append(at[first]..<(at[first + name.count - 1] + 1))
                }
            }
            return found
        }
    }

    /// Whether `author` is a placeholder rather than somebody's name.
    private static func isUncredited(_ author: String) -> Bool {
        author.isEmpty || ["Anonymous", "Miscellaneous", "Apocrypha"]
            .contains { DartText.equal(author, $0) }
    }

    /// `[a-z0-9']` runs of the Dart-lowercased text, longer than two
    /// characters and not stopwords, in order and with repeats.
    static func tokenise(_ text: String) -> [String] {
        words(text).filter(isTelling)
    }

    private static func isTelling(_ word: String) -> Bool {
        // Only ASCII survives `words`, so the scalar count is Dart's length.
        word.unicodeScalars.count > 2 && !stopwords.contains(word)
    }

    /// The words of a question, "Luther’s" one of them however the reader's
    /// phone types the apostrophe.
    private static func questionWords(_ query: String) -> [String] {
        words(String(query.map { $0 == "\u{2018}" || $0 == "\u{2019}" ? "'" : $0 }))
    }

    /// The words of a question, or of a part of it, and which of them come right
    /// after a comma.
    private struct Asked {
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
            if Bible.isOne(row.title) { continue }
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
        for row in sources where !Bible.isOne(row.title) {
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

        let bibles = sources.filter { Bible.isOne($0.title) }.map { row in
            let author = DartText.trimmed(row.author ?? "")
            return Bible(id: row.id, title: row.title ?? "", author: author) { word in
                tokenAuthors[word]?.contains { $0 != ExactString(author) } ?? false
            }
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
        self.bibles = bibles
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

    /// Words that say one voice agrees with another or differs from it.
    static let comparing: Set<String> = setting.union([
        "agree", "agreed", "agreement", "agrees", "closer", "differ", "differed",
        "different", "differently", "differs",
        "disagree", "disagreed", "disagrees", "similar",
    ])

    /// Of those, the ones that are what a voice does itself where the question
    /// asks it: "does Luther agree with…".
    static let ownVerbs: Set<String> = ["agree", "compare", "differ", "disagree"]

    /// Of the first, the ones that set two things side by side, whoever does it:
    /// "compare Luther with Calvin", and "how does Luther compare baptism with
    /// circumcision?".
    static let setting: Set<String> = [
        "compare", "compared", "compares", "comparing", "comparison", "contrast",
        "contrasted", "contrasting", "difference", "differences",
    ]

    /// What joins those to what is compared.
    static let towards: Set<String> = ["with", "to", "from", "than", "versus", "vs", "unlike"]

    static let joiners: Set<String> = ["and", "or", "nor"]

    /// What a question puts before whoever it asks: "what did Luther…".
    static let asking: Set<String> = [
        "can", "could", "did", "do", "does", "had", "has", "have", "might",
        "should", "would",
    ]

    /// Where a voice ends and what it says is about begins.
    static let abouts: Set<String> = ["about", "concerning", "on", "over", "regard", "regarding"]

    /// What voices do, and so what stands between them and their subject.
    static let doing: Set<String> = abouts.union([
        "believe", "believed", "believes", "condemn", "condemned", "condemns",
        "define", "defined", "defines", "describe", "described", "describes",
        "doctrine", "explain", "explained", "explains", "held", "hold", "holds",
        "interpret", "interpreted", "interprets", "mean", "means", "meant", "said",
        "say", "saying", "says", "taught", "teach", "teaches", "teaching",
        "teachings", "think", "thinks", "thought", "understand", "understanding",
        "understands", "understood", "view", "views", "write", "writes", "wrote",
    ])

    /// Of those, what a voice has rather than does: "Catholic teaching".
    static let sayings: Set<String> = [
        "doctrine", "teaching", "teachings", "understanding", "view", "views",
    ]

    /// What a question puts first: "what does", "how is".
    static let questioning: Set<String> = ["how", "what", "when", "where", "which", "who", "why"]
    static let putting: Set<String> = asking.union(["are", "is", "was", "were"])

    /// Those that put one question inside another: "compare why Luther…".
    static let inner: Set<String> = ["how", "what", "when", "where", "whether", "why"]

    /// What puts a question, or what somebody said, inside something else: "on
    /// what Augustine taught".
    static let telling: Set<String> = questioning.union(["that", "whether"])

    /// What stands for something said before: "how does that differ from…".
    static let pronouns: Set<String> = [
        "he", "her", "him", "his", "it", "she", "that", "their", "them", "these",
        "they", "this", "those",
    ]

    /// What a part of a question may put before the name it goes on with: "And
    /// Calvin?", "Then the same for Calvin."
    static let continuing: Set<String> = leadIns.union(joiners).union([
        "again", "also", "but", "for", "from", "now", "same", "something", "then",
        "with",
    ])

    /// What asks for something to be shown or told, where a sentence starts with
    /// it: "Summarise Luther's view of grace."
    static let requesting: Set<String> = [
        "analyse", "analyze", "assess", "break", "cite", "clarify", "condense",
        "define", "describe", "detail", "discuss", "elaborate", "evaluate", "examine",
        "expand", "explain", "explore", "expound", "find", "gather", "get", "give",
        "identify", "illustrate", "interpret", "lay", "let's", "list", "name", "offer",
        "outline", "paraphrase", "point", "present", "provide", "put", "quote",
        "recap", "remind", "rephrase", "restate", "review", "share", "show",
        "simplify", "sketch", "state", "sum", "summarise", "summarize", "teach",
        "tell", "trace", "translate", "unpack", "walk",
    ]

    /// What a request may put before that, or have in its place: "Now explain…",
    /// "A quick summary of…".
    static let leadingUp: Set<String> = joiners.union([
        "a", "again", "also", "an", "brief", "briefly", "finally", "first", "next",
        "now", "quick", "quickly", "short", "simply", "the", "then",
    ])
    static let requested: Set<String> = ["explanation", "overview", "recap", "summary"]

    /// What a request may have between its start and the name.
    static let openers: Set<String> = continuing.union(putting).union(requesting)
        .union(leadingUp).union(requested).union([
        "how", "main", "me", "please", "points", "talk", "through", "understand", "up",
        "us",
    ])

    /// What leaves out whoever is named after it: "not Luther", "without Luther's
    /// view", "instead of Luther".
    static let excluding: Set<String> = [
        "except", "excluding", "ignoring", "not", "omitting", "skipping", "without",
    ]

    /// What a sentence that says what not to bring starts with.
    static let declining: Set<String> = excluding.union([
        "avoid", "cut", "disregard", "drop", "exclude", "forget", "ignore", "never",
        "no", "nothing", "omit", "remove", "skip", "stop",
    ])

    /// Words that only a statement has after what it is about: "Luther's position
    /// on the Supper is well known".
    static let finite: Set<String> = [
        "are", "came", "can", "could", "did", "does", "had", "has", "have", "is",
        "led", "made", "makes", "may", "should", "was", "were", "will", "would",
    ]

    /// Words that end as a verb does in the past and aren't one.
    static let notPast: Set<String> = [
        "blessed", "creed", "creeds", "deed", "hundred", "indeed", "need", "sacred",
        "seed", "speed",
    ]

    /// What one person does to another that is as much about the other.
    static let influencing: Set<String> = [
        "affect", "affected", "change", "changed", "influence", "influenced",
        "influences", "inspire", "inspired", "shape", "shaped", "shapes",
    ]

    /// Words that ask politely, and those of "I would like to know".
    static let politely: Set<String> = [
        "hello", "help", "hey", "hi", "just", "kindly", "ok", "okay", "please",
        "so", "well",
    ]
    static let wishes: Set<String> = [
        "curious", "hoping", "interested", "looking", "need", "trying", "want",
        "wish", "wondering",
    ]
    static let wishing: Set<String> = wishes.union([
        "about", "also", "am", "appreciate", "for", "get", "hear", "if", "in", "know",
        "learn", "like", "love", "me", "more", "see", "to", "understand", "whether",
        "would", "you",
    ])

    /// What somebody has whose words are wanted.
    static let havings: Set<String> = sayings.union([
        "account", "answer", "approach", "argument", "arguments", "attitude", "belief",
        "beliefs", "case", "commentary", "conception", "concept", "criticism",
        "critique", "defence", "defense", "definition", "exposition", "explanation",
        "idea", "ideas", "interpretation", "notion", "objection", "objections",
        "opinion", "opinions", "perspective", "position", "positions", "reaction",
        "reading", "reasoning", "response", "sermon", "sermons", "stance", "take",
        "theology", "thinking", "thought", "thoughts", "treatment", "use", "words",
        "work", "works", "writing", "writings",
    ])

    static let living: Set<String> = ["die", "grow", "live", "marry", "study", "travel"]

    /// What somebody has that says nothing of what they taught.
    static let life: Set<String> = [
        "birth", "birthplace", "brother", "children", "death", "enemies", "family",
        "father", "friend", "friends", "home", "life", "mother", "parents",
        "parish", "sister", "son", "sons", "student", "students", "teacher",
        "tomb", "wife",
    ]

    /// Words a full stop shortens and doesn't end.
    static let shortened: Set<String> = [
        "abp", "bp", "cf", "ch", "chas", "cor", "dr", "eph", "etc", "fr",
        "gal", "gen", "geo", "heb", "jas", "jno", "jr", "matt", "mr", "mrs", "mt",
        "pp", "prof", "ps", "q", "rev", "rom", "sr", "st", "sts", "thos",
        "tim", "vol", "vs", "wm",
    ]

    /// What leads on to the word after it: "Augustine's view of what…".
    static let leading: Set<String> = abouts.union(clauses).union(towards).union([
        "against", "at", "by", "for", "in", "into", "of", "upon",
    ])

    /// Where a clause of a question starts afresh.
    static let clauses: Set<String> = asking.union(comparing).union([
        "are", "between", "but", "how", "is", "was", "were", "what", "when",
        "where", "which", "while", "who", "why",
    ])

    /// Where a name in a question must have ended.
    static let breaks: Set<String> = clauses.union(doing).union(joiners).union(towards)

    /// Words before a name that aren't part of it: "with that of St Augustine".
    static let leadIns: Set<String> = titles.union([
        "between", "both", "either", "in", "of", "that", "those", "what",
    ])

    static let titles: Set<String> = ["bishop", "father", "pope", "saint", "st", "the"]

    /// Words of a name that don't start or end one.
    static let joining: Set<String> = ["of", "the"]

    /// What a tradition's name goes with where the tradition is what is meant,
    /// not something it does: "the Catholic church", but not "the Catholic
    /// mass".
    static let ofTradition: Set<String> = [
        "christians", "church", "churches", "confessions", "position",
        "theologians", "theology", "tradition", "writers",
    ]

    /// Words that say a title is meant as a work: "the Westminster Confession".
    static let kindsOfWork: Set<String> = [
        "articles", "bible", "book", "canons", "catechism", "confession",
        "confessions", "council", "councils", "creed", "decrees", "directory",
        "synod", "westminster",
    ]

    /// `word` without the ending of a possessive: "luther" of "luther's".
    private static func withoutPossessive(_ word: String) -> String {
        if word.hasSuffix("'s") { return String(word.dropLast(2)) }
        if word.hasSuffix("'") { return String(word.dropLast()) }
        return word
    }

    private static func isPlain(_ word: String) -> Bool { withoutPossessive(word) == word }

    /// The author `word` names, whether or not it is a possessive: "Luther's"
    /// as well as "Luther".
    private func authorNamed(_ word: String) -> String? {
        authorTokens[word] ?? authorTokens[Self.withoutPossessive(word)]
    }

    /// Where `question` names an author, in the order it does.
    ///
    /// A naming runs over every word of the name beside the one that gives it
    /// away, "of" and initials included: all of "Ignatius of Antioch", and
    /// "Hannah Whitall Smith's". Who it names depends on that. "Hannah" by
    /// itself is a woman in Samuel, and "young" is how old the rich ruler was.
    private func namings(in question: [String]) -> [Naming] {
        var found: [Naming] = []
        var i = 0
        while i < question.count {
            guard let author = authorNamed(question[i]) else {
                i += 1
                continue
            }
            let name = Set(Self.words(author))
            func isPart(_ at: Int) -> Bool {
                question.indices.contains(at) && name.contains(Self.withoutPossessive(question[at]))
            }

            var start = i
            var end = i + 1
            let after = found.last?.end ?? 0
            while start > after, isPart(start - 1), Self.isPlain(question[start - 1]) { start -= 1 }
            while isPart(end), Self.isPlain(question[end - 1]) { end += 1 }
            while Self.joining.contains(question[start]) { start += 1 }
            while Self.joining.contains(question[end - 1]) { end -= 1 }

            let parts = question[start..<end].map(Self.withoutPossessive)
            let own = Self.tokenise(author)
            let isSpelled = Set(own.filter(parts.contains)).count > 1
            let telling = parts.filter { part in
                authorTokens[part].map { DartText.equal($0, author) } ?? false
            }
            let isPerson = telling.contains { word in
                !Self.notAPerson.contains(word)
                    && traditionTokens[word] == nil
                    && (isSpelled || !Self.notAPersonAlone.contains(word))
            }
            // "What does Strong say…" is asked of Augustus Strong, though
            // "strong" is a word. A forename doesn't do that, and nor do "the
            // law" and "what does law mean".
            var isSurname = false
            if start > 0, end < question.count, own.last == parts.last {
                let next = question[end]
                isSurname = Self.asking.contains(question[start - 1])
                    && Self.doing.contains(next)
                    && !Self.abouts.contains(next)
                    && next != "mean"
            }
            let isTelling = telling.contains { word in
                !Self.notAPersonAlone.contains(word) && !Self.vague.contains(word)
            }
            found.append(Naming(
                author: author, start: start, end: end, isPerson: isPerson,
                isAnyone: isPerson || isSpelled || isSurname || isTelling))
            i = end
        }
        return found
    }

    /// The word before `at`, past a title: "does" in "what does St Augustine…".
    private static func wordBefore(_ at: Int, in question: [String]) -> String {
        let i = indexBefore(at, in: question)
        return i < 0 ? "" : question[i]
    }

    private static func indexBefore(_ at: Int, in question: [String]) -> Int {
        var i = at - 1
        while i >= 0, titles.contains(question[i]) { i -= 1 }
        return i
    }

    /// How many words of `question` only ask it politely: "Could you please",
    /// "I'd like to know".
    private static func politeness(of question: [String]) -> Int {
        func word(_ at: Int) -> String { at < question.count ? question[at] : "" }
        var at = 0
        while at < question.count {
            if politely.contains(word(at)) {
                at += 1
            } else if ["can", "could", "will", "would"].contains(word(at)),
                      ["someone", "we", "you"].contains(word(at + 1)) {
                at += 2
                if word(at) == "mind" { at += 1 }
            } else if ["i", "i'd", "i'm"].contains(word(at)) {
                var end = at + 1
                while wishing.contains(word(end)) { end += 1 }
                let wish = question[at..<end]
                let isLiking = wish.contains { ["appreciate", "like", "love"].contains($0) }
                let isWish = wish.contains { wishes.contains($0) }
                    || (isLiking && (word(at) == "i'd" || wish.contains("would")))
                if !isWish { break }
                at = end
            } else {
                break
            }
        }
        // Nothing but politeness is no politeness at all.
        return at < question.count ? at : 0
    }

    /// Whom a part of a question that puts nothing to anybody outright still
    /// wants the words of: "Summarise Luther's view of grace.", "Luther on
    /// grace.", "And Calvin?", "What is grace in Luther?". Anybody else named
    /// in it is only spoken of: "Who was Augustine?", "I've been reading
    /// Augustine."
    ///
    /// A name and a view beside each other don't show that anybody wants them:
    /// "The pastor cited Luther's view." So it has to be a request or a question
    /// (`isAsked`), or no more than the name and what goes with it.
    private static func given(
        in question: [String], people: [Naming], isAsked: Bool, goesOn: Bool, isSpeaking: (Int) -> Bool
    ) -> [Naming] {
        guard let first = people.first else { return [] }
        // "Tell me without using Luther's view."
        if question[..<first.start].contains(where: { declining.contains($0) }) { return [] }
        func word(_ at: Int) -> String { question.indices.contains(at) ? question[at] : "" }
        let before = wordBefore(first.start, in: question)
        let isPossessive = !isPlain(word(first.end - 1))
        let after = question[first.end...]

        var listed = [first]
        var end = first.end
        while true {
            while joiners.contains(word(end)) || towards.contains(word(end)) || titles.contains(word(end)) {
                end += 1
            }
            guard let next = people.first(where: { $0.start == end }) else { break }
            listed.append(next)
            end = next.end
        }

        /// Whether they are given them wherever they are named in it.
        func isGiven() -> Bool {
            // "Where can I find Luther's view of grace?"
            if isPossessive, havings.contains(word(first.end)) { return true }
            // "What is distinctive about Luther's theology? And what is about
            // Calvin's?"
            if isPossessive { return goesOn && first.end == question.count }
            // "What can you tell me about Luther on grace?"
            if abouts.contains(word(end)) || isSpeaking(end) { return true }
            // "Explain how Luther saw grace."
            if telling.contains(before), end < question.count, !putting.contains(word(end)) { return true }
            // "The main points Luther makes about grace.", and "Was Luther right
            // about grace?"
            if after.contains(where: { abouts.contains($0) }),
               !leading.contains(before) || putting.contains(before) {
                return true
            }
            // "The position of Luther."
            if before == "of",
               havings.contains(wordBefore(indexBefore(first.start, in: question), in: question)) {
                return true
            }
            // "What is grace in Luther?", and "In Luther, what is grace?"
            if ["for", "from", "in"].contains(before),
               end == question.count || questioning.contains(word(end)) {
                return true
            }
            // "How is Calvin different?"
            return after.contains { comparing.contains($0) }
        }
        if isAsked {
            if isGiven() { return listed }
        } else {
            // Only at its start, and only by themselves: "Luther's view of
            // grace.", but not "Luther's view of the Mass caused an uproar."
            for at in 0..<first.start where !continuing.contains(word(at)) {
                if word(at) != "about" || !["how", "what"].contains(word(at - 1)) { return [] }
            }
            if isStated(question, from: end) { return [] }
        }

        // Or at its start: "Summarise Luther.", "And Calvin's?", "What about
        // Calvin?", but not "And about Calvin?"
        for at in 0..<first.start where !openers.contains(word(at)) {
            let isAbout = word(at) == "about"
                && (isPossessive || ["how", "what"].contains(word(at - 1)))
            if !isAbout { return [] }
        }
        if end == question.count || ["instead", "please", "then", "too"].contains(word(end)) { return listed }
        let isTheirs: Bool
        if isAsked {
            isTheirs = questioning.contains(word(end)) || (isPossessive && !life.contains(word(end)))
        } else if isPossessive {
            // With no sign that it is asked for, only what nobody has without
            // its being words.
            let rest = question.dropFirst(end + 2).filter { !titles.contains($0) }
            isTheirs = sayings.contains(word(end))
                && (end + 1 == question.count || (leading.contains(word(end + 1)) && rest.count < 2))
        } else {
            isTheirs = abouts.contains(word(end)) || isSpeaking(end)
        }
        return isTheirs ? listed : []
    }

    /// Whether `question` says something, from `from` on, of what it has named.
    private static func isStated(_ question: [String], from: Int) -> Bool {
        for i in question.indices where i >= from {
            let word = question[i]
            let last = i == 0 ? "" : question[i - 1]
            // "Luther on what grace is" asks.
            if inner.contains(word) { return false }
            if finite.contains(word) { return true }
            // "Haunts me."
            if ["him", "me", "them", "us"].contains(word), !leading.contains(last) { return true }
            if i > from, word.hasSuffix("ed"), !notPast.contains(word),
               !leading.contains(last), !joiners.contains(last), !["a", "all", "an", "the"].contains(last) {
                return true
            }
        }
        return false
    }

    /// Whether a part of a question asks for something: it is a question, or
    /// starts as a request does. A wish ("I'd like to know") was one already.
    private static func isRequest(_ part: Asked, isWish: Bool) -> Bool {
        if isWish { return true }
        let words = part.words
        func word(_ at: Int) -> String { at < words.count ? words[at] : "" }
        // "Have you read Luther's sermon?" tells more than it asks.
        if ["did", "had", "has", "have"].contains(word(0)),
           ["anyone", "he", "i", "my", "our", "she", "they", "we", "you"].contains(word(1)) {
            return false
        }
        if part.isQuestion { return true }
        var at = 0
        while leadingUp.contains(word(at)) { at += 1 }
        if at >= words.count { return false }
        let first = word(at)
        if requesting.contains(first) || requested.contains(first) || setting.contains(first) { return true }
        if questioning.contains(first) || questioning.contains(withoutPossessive(first)) { return true }
        if putting.contains(first) { return true }
        if first == "read", ["me", "us"].contains(word(at + 1)) { return true }
        // "Let me see Luther's words", but not "Let me tell you, Luther's…"
        if first == "let", ["hear", "read", "see", "think"].contains(word(at + 2)) { return true }
        if ["dig", "go", "look"].contains(first), ["at", "into", "over", "through"].contains(word(at + 1)) {
            return true
        }
        // "For a sermon, summarise…"
        return part.commas.contains { requesting.contains(word($0)) }
    }

    /// Whether a part of a question only says what to leave out: "Please don't
    /// include Luther's view.", "Skip Luther."
    private func declines(_ whole: Asked) -> Bool {
        let polite = Self.politeness(of: whole.words)
        let part = whole.part(polite..<whole.words.count)
        let words = part.words
        // "Could you leave Luther out?" is no question.
        guard let first = words.first, !part.isQuestion || polite > 0 else { return false }
        // "No, what does Luther say?"
        if part.commas.contains(1) { return false }
        if Self.declining.contains(first) { return true }
        if first == "leave" { return words.contains("aside") || words.contains("out") }
        let isDoNot = first == "do" && words.count > 1 && words[1] == "not"
        if first != "don't", first != "dont", !isDoNot { return false }
        // "Don't Luther and Calvin agree"
        let next = isDoNot ? 2 : 1
        return !namings(in: words).contains { $0.start == next }
    }

    /// Finds whose answer a question wants among the people and the works it
    /// names, and leaves the rest as what it is about.
    ///
    /// Titles and surnames are made of ordinary words, so naming somebody is
    /// not enough. What Luther is asked about ("Noah", "grace versus free
    /// will", "the rich young ruler") is never a second voice. A voice is
    ///
    ///  * a person the question puts the words to: "did Luther…", "Luther
    ///    says", "according to Luther". Where nobody is given them, it is
    ///    whoever is named, unless they are only spoken about: Luther in
    ///    "Luther on Augustine";
    ///  * whoever is joined to a voice: "Luther and Calvin";
    ///  * whoever a voice is set against: "differ from", "compared with";
    ///  * a tradition or a work that speaks for itself: "what do Catholics say
    ///    about Luther?".
    ///
    /// A joined or compared work has to be named as one, by a word such as
    /// "confession" or "council", since the title of a treatise is its topic. A
    /// Bible is named as one wherever `Bible` finds it, in `bibles`.
    /// Anything this doesn't follow stays with the voices it has found.
    ///
    /// The answer holds the words of the voices, and nil when the question
    /// names no person and every name in it counts.
    ///
    /// A question of more than one of `parts(of:)` is asked part by part:
    /// "According to Luther, what is grace? And what does Calvin say?" gives
    /// Luther the first and not the second. Where no part says whose answer it
    /// wants, the whole of it is read as one.
    private func voices(in query: String) -> Set<String>? {
        let whole = Asked(query)
        if !namings(in: whole.words).contains(where: \.isPerson) { return nil }
        let parts = Self.parts(of: query)
        var words = Set<String>()
        // A part that names somebody without saying that it asks them.
        var unsure: Asked?
        // Those that may be all there is to it: "Luther's view of free will."
        var fragments: [Asked] = []
        for part in parts where parts.count > 1 {
            if declines(part) { continue }
            let given = voices(in: part, isPart: true, goesOn: !words.isEmpty)
            if given.isEmpty {
                if isFragment(part) {
                    fragments.append(part)
                    unsure = part
                } else if Self.isRequest(part, isWish: false),
                          namings(in: part.words).contains(where: \.isPerson) {
                    // "Who was Luther?", but not "My pastor quoted Luther."
                    unsure = part
                }
                continue
            }
            // "Who was Luther? And Calvin?" goes on about the one before it.
            if words.isEmpty, let unsure, followsOn(part.words) {
                words.formUnion(voices(in: unsure, isPart: false, goesOn: false))
            }
            words.formUnion(given)
        }
        if words.isEmpty {
            for part in fragments { words.formUnion(voices(in: part, isPart: false, goesOn: false)) }
        }
        return words.isEmpty ? voices(in: whole, isPart: false, goesOn: false) : words
    }

    /// Whether a part of a question is somebody's view of something and no more
    /// than that, as far as can be told: "Luther's view of free will.", though
    /// "Luther's view of women upset her." looks the same.
    private func isFragment(_ part: Asked) -> Bool {
        let words = part.words
        guard let first = namings(in: words).first(where: \.isPerson), first.end < words.count else {
            return false
        }
        return !Self.isPlain(words[first.end - 1])
            && Self.havings.contains(words[first.end])
            && words[..<first.start].allSatisfy { Self.continuing.contains($0) }
            && !Self.isStated(words, from: first.end)
    }

    /// Whether a part of a question only makes sense after the one before it:
    /// "And Calvin?", "What about Calvin?", "Is Calvin different?".
    private func followsOn(_ part: [String]) -> Bool {
        let people = namings(in: part).filter(\.isPerson)
        guard people.count == 1, let person = people.first, let opening = part.first else { return false }
        // "Is Calvin different?" and "Does Calvin agree?", but not "What does
        // Calvin say of the difference between them?"
        if person.end < part.count, Self.comparing.contains(part[person.end]) { return true }
        let before = part[..<person.start]
        let isNext = Self.joiners.contains(opening) || before.contains("about")
            || ["but", "now", "same", "then"].contains(opening)
        return isNext
            && before.allSatisfy { ["about", "how", "what"].contains($0) || Self.continuing.contains($0) }
            && (person.end == part.count || Self.havings.contains(part[person.end]))
    }

    /// What a question asks, one thing after another: its sentences, and "and
    /// what does Calvin say?" by itself where it follows something else.
    private static func parts(of query: String) -> [Asked] {
        let scalars = Array(query.unicodeScalars)
        func text(_ range: Range<Int>) -> String {
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars[range])
            return String(text)
        }
        var sentences: [(text: String, isQuestion: Bool)] = []
        var from = 0
        for at in scalars.indices {
            let ends: Bool
            switch scalars[at] {
            case "?", "!", ";", "\n":
                ends = true
            case ".":
                ends = (at + 1 == scalars.count || scalars[at + 1].properties.isWhitespace)
                    && !isShortened(text(from..<at))
            default:
                ends = false
            }
            if !ends { continue }
            sentences.append((text(from..<at), scalars[at] == "?"))
            from = at + 1
        }
        sentences.append((text(from..<scalars.count), false))

        var parts: [Asked] = []
        for sentence in sentences {
            let asked = Asked(sentence.text, isQuestion: sentence.isQuestion)
            let words = asked.words
            func word(_ at: Int) -> String { at < words.count ? words[at] : "" }
            var start = 0
            for at in words.indices.dropFirst() where joiners.contains(words[at]) || words[at] == "but" {
                let next = word(at + 1)
                if putting.contains(next)
                    || (questioning.contains(next) && (putting.contains(word(at + 2)) || word(at + 2) == "about")) {
                    parts.append(asked.part(start..<at))
                    start = at
                }
            }
            if start < words.count { parts.append(asked.part(start..<words.count)) }
        }
        return parts
    }

    /// Whether the full stop after `text` only shortens a word: "St.
    /// Augustine".
    private static func isShortened(_ text: String) -> Bool {
        guard let word = words(text).last else { return true }
        if shortened.contains(word) { return true }
        return word.count == 1 && !"0123456789".contains(word)
    }

    /// The words of one part of a question (`isPart`), or of the whole of it,
    /// that say whose answer it wants. `goesOn` where a part before it said so
    /// too.
    private func voices(in asked: Asked, isPart: Bool, goesOn: Bool) -> Set<String> {
        // "Could you please" says nothing of whom it asks, unless it names one:
        // "I'd like more" and "I'd like More".
        let polite = Self.politeness(of: asked.words)
        let namesOne = self.namings(in: asked.words).contains { $0.start < polite }
        let request = namesOne ? asked : asked.part(polite..<asked.words.count)
        let isWish = asked.words[..<polite].contains {
            Self.wishes.contains($0) || ["appreciate", "help", "like", "love"].contains($0)
        }
        let isRequest = Self.isRequest(request, isWish: isWish)
        let question = request.words
        let commas = request.commas
        let namings = self.namings(in: question)
        let bibles = self.bibles.flatMap { $0.named(in: question) }
        var people = namings.filter(\.isPerson)
        // Where the first of them is named, or the end of a part that names
        // nobody.
        var firstStart = people.first?.start ?? question.count

        func word(_ at: Int) -> String { question.indices.contains(at) ? question[at] : "" }
        var words = Set<String>()
        var voices: [Naming] = []

        /// Where the question says what is compared is about. Whoever or
        /// whatever is named there is never a voice.
        var subjects = Set<Int>()

        func isVoice(_ naming: Naming) -> Bool { voices.contains { $0.start == naming.start } }
        func addWords(_ start: Int, _ end: Int) {
            for word in question[start..<end] { words.formUnion([word, Self.withoutPossessive(word)]) }
        }
        func addVoice(_ naming: Naming) {
            if isVoice(naming) || subjects.contains(naming.start) { return }
            voices.append(naming)
            addWords(naming.start, naming.end)
        }

        func isTradition(_ at: Int) -> Bool { traditionTokens[Self.withoutPossessive(word(at))] != nil }

        /// Where the tradition or work named at `at` ends, and nil when the
        /// words there name neither. `anyTitle` takes a work by its title alone.
        func source(_ at: Int, anyTitle: Bool) -> Int? {
            if let bible = bibles.filter({ $0.lowerBound == at }).map(\.upperBound).max() { return bible }
            var end = at
            // "Catholic", of "the Catholic Church", also where another church
            // has "Church" in its name.
            while isTradition(end), end == at || !Self.ofTradition.contains(word(end)) { end += 1 }
            if end > at,
               end == question.count
                || word(end - 1).hasSuffix("s")
                || Self.ofTradition.contains(word(end))
                || Self.breaks.contains(word(end)) {
                return end
            }
            // Past "and" too, for "the Canons and Decrees of the Council of
            // Trent".
            var part = at
            while true {
                end = part
                while end < question.count, !Self.breaks.contains(word(end)) { end += 1 }
                if end <= part { return nil }
                let isWork = question[part..<end].contains { Self.kindsOfWork.contains($0) }
                if !isWork, !anyTitle || part > at { return nil }
                let phrase = OrderedSet(Self.tokenise(question[at..<end].joined(separator: " ")))
                if !worksNamed(by: phrase.elements).isEmpty
                    || namings.contains(where: {
                        !$0.isPerson && $0.isAnyone && $0.start >= at && $0.end <= end
                    }) {
                    return end
                }
                if !Self.joiners.contains(word(end)) { return nil }
                part = end + 1
            }
        }

        /// Takes in whoever is named at `at`, if anyone is, and whoever is
        /// joined to them after that.
        func operand(_ at: Int, anyTitle: Bool = false) {
            var i = at
            while Self.leadIns.contains(word(i)) { i += 1 }
            if subjects.contains(i) { return }
            if let person = people.first(where: { $0.start == i }) {
                addVoice(person)
                return // What is joined to it is found with the other voices'.
            }
            guard let end = source(i, anyTitle: anyTitle) else { return }
            addWords(i, end)
            if Self.joiners.contains(word(end)) { operand(end + 1) }
        }

        /// Where the clause that `at` is in starts.
        func clause(_ at: Int) -> Int {
            var i = at
            while i > 0, !Self.clauses.contains(word(i - 1)) { i -= 1 }
            return i
        }

        /// Whether the word at `at` is said of somebody: "taught", and not the
        /// noun in "Luther's teaching" or "Catholic teaching".
        func isSpeaking(_ at: Int) -> Bool {
            if !Self.doing.contains(word(at)) || Self.abouts.contains(word(at)) { return false }
            if !Self.isPlain(word(at - 1)) { return false }
            return !(Self.sayings.contains(word(at)) && isTradition(at - 1))
        }

        /// Whether what is spoken about begins at `at`: at "about", at "of" in
        /// "think of", and at the "of" or "to" in "Luther's view of", "Luther's
        /// use of" and "Luther's debt to". Everything named from there on is
        /// what somebody says something of, however long the list.
        func opensSubject(_ at: Int) -> Bool {
            if Self.abouts.contains(word(at)) { return true }
            let last = word(at - 1)
            if word(at) == "of", Self.doing.contains(last) { return true }
            guard ["against", "of", "to", "with"].contains(word(at)) else { return false }
            if Self.doing.contains(last) || Self.comparing.contains(last) { return false }
            if ["according", "that", "those"].contains(last) { return false }
            return people.contains { $0.end < at && !Self.isPlain(word($0.end - 1)) }
        }

        /// Where what is spoken about begins, looking from `at` on.
        func subject(_ at: Int) -> Int {
            var i = at
            while i < question.count, !opensSubject(i) { i += 1 }
            return i
        }

        /// Where the tradition or work ends that says something before anybody
        /// is named: "Catholics" in "what do Catholics say about Luther?".
        var spoken = 0
        var isSpokenAsked = false

        /// Where the last voice before `at` ends, if there is one.
        func lastVoice(_ at: Int) -> Int? {
            var ends = voices.map(\.end).filter { $0 <= at }
            if spoken > 0, spoken <= at { ends.append(spoken) }
            return ends.max()
        }

        /// Whether anything between a voice and `at` is named and isn't a
        /// voice: "Zwingli" in "what did Luther say about Zwingli compared with
        /// Calvin?". The comparison is then theirs. Nil when no voice comes
        /// before it.
        func isInterrupted(_ at: Int) -> Bool? {
            guard let from = lastVoice(at) else { return nil }
            return people.contains { $0.start >= from && $0.end <= at && !isVoice($0) }
                || bibles.contains {
                    $0.lowerBound >= from && $0.upperBound <= at && !words.contains(word($0.lowerBound))
                }
                || (from..<at).contains { isTradition($0) && !words.contains(word($0)) }
        }

        /// Whether what `naming` says is only what somebody else is asked about:
        /// "Luther and Calvin on what Augustine and Pelagius taught".
        func isTold(_ naming: Naming) -> Bool {
            var at = Self.indexBefore(naming.start, in: question)
            while Self.joiners.contains(word(at)) {
                guard let other = people.first(where: { $0.end == at }) else { return false }
                at = Self.indexBefore(other.start, in: question)
            }
            if !Self.telling.contains(word(at)) { return false }
            if (0..<at).contains(where: opensSubject) { return true }
            // "How Luther saw what Augustine taught".
            guard let first = people.first else { return false }
            return first.end < at && Self.wordBefore(first.start, in: question) == "how"
        }

        /// Whether the comparison at `at` sets a voice against something, and
        /// not two of the things a voice speaks about: "grace versus Catholic
        /// merit". `against` is where the other side starts. Nil when no voice
        /// comes before it.
        func isOfVoice(_ at: Int, against: Int) -> Bool? {
            // "How does Luther's view of Augustine differ from Calvin's?" The
            // verb is the asked voice's own, whoever else is named before it.
            if Self.ownVerbs.contains(word(at)) {
                var asked = voices
                    .filter { $0.end <= at && Self.asking.contains(Self.wordBefore($0.start, in: question)) }
                    .map(\.end)
                if isSpokenAsked, spoken <= at { asked.append(spoken) }
                if let from = asked.max() {
                    // "How does Luther's view of what Augustine taught differ"
                    // is too.
                    let isView = Self.sayings.contains(word(from))
                    let isBroken = (from..<at).contains { i in
                        isView
                            ? Self.asking.contains(word(i)) || Self.comparing.contains(word(i))
                            : Self.clauses.contains(word(i)) || isSpeaking(i)
                    }
                    if !isBroken { return true }
                }
            }
            // "How does what Luther says about Augustine compare with…"
            if Self.ownVerbs.contains(word(at)) {
                let isAskedOfWhat = voices.contains { voice in
                    let before = Self.indexBefore(voice.start, in: question)
                    return voice.end <= at && Self.inner.contains(word(before))
                        && Self.asking.contains(word(before - 1))
                }
                if isAskedOfWhat { return true }
            }
            guard let from = lastVoice(at), let interrupted = isInterrupted(at) else { return nil }
            if interrupted || (from..<at).contains(where: isSpeaking) { return false }
            // "Luther's view of grace differs from", but in "Luther on grace
            // versus" the nearer word is what is compared, unless the other is
            // somebody's.
            if Self.comparing.contains(word(at)), word(at) != "compared" { return true }
            if !(from..<at).contains(where: { Self.abouts.contains(word($0)) || word($0) == "of" })
                || people.contains(where: { $0.start == against && !Self.isPlain(word($0.end - 1)) }) {
                return true
            }
            // "Luther's view of grace versus the Catholic view."
            guard let end = source(against, anyTitle: false) else { return false }
            return Self.doing.contains(word(end))
                && Self.doing.contains(word(from)) && !Self.isPlain(word(from - 1))
        }

        /// Whether somebody named before `at` is given what follows:
        /// "Luther's", "Luther says" and "Luther on".
        func givesWords(_ naming: Naming) -> Bool {
            !Self.isPlain(word(naming.end - 1)) || isSpeaking(naming.end)
                || Self.abouts.contains(word(naming.end))
        }

        /// Takes in what is compared from `start` on, each side with its own
        /// subject: "compare what Luther says about Augustine with what Calvin
        /// says about him". A side is whoever is named before its "on", "about"
        /// or "view of". Whoever is named after that is what it is about, until
        /// the other side begins. Returns where that is, wherever it does.
        func compare(_ start: Int) -> [Int] {
            var begins: [Int] = []
            var sources = 0
            var isAbout = false
            // Of the people the side is about.
            var discussed: Naming?
            // How many are named for one subject: two in "Luther and Calvin on
            // grace", and one at a time in "Luther on grace, Calvin on works".
            var sharing = 0
            // Whether the sides are a list, with commas.
            var isListed = false
            // "View" in "Luther's view of grace, Calvin's view of works and…".
            var noun: String?
            var opened = start
            // Whether the side is what somebody says or how they do something:
            // "how Luther reads".
            var asks = ""
            // Where a question first stands in what the side is about: "Luther
            // on what Augustine taught". Whoever it asks is discussed.
            var nested: Int?

            /// The "what", "how" or "why" that whoever is named at `at` comes
            /// after.
            func askedAt(_ at: Int) -> Int? {
                var i = at - 1
                while i >= start, Self.titles.contains(word(i)) { i -= 1 }
                return i >= start && Self.inner.contains(word(i)) ? i : nil
            }

            func past(_ at: Int) -> Int {
                var i = at
                while Self.leadIns.contains(word(i)) { i += 1 }
                return i
            }

            /// Whether whoever comes after the word at `at` is given what
            /// follows.
            func leadsToWords(_ at: Int) -> Bool {
                var next = past(at + 1)
                // "What" is among the words that `past` goes by.
                let isAsked = Self.inner.contains(word(next))
                if isAsked { next = past(next + 1) }
                let isGiven = isAsked || word(next - 1) == "what"
                if let person = people.first(where: { $0.start == next }) {
                    return isGiven || givesWords(person)
                }
                guard let end = source(next, anyTitle: false) else { return false }
                return isGiven || Self.doing.contains(word(end)) || !Self.isPlain(word(end - 1))
            }

            func leadsToSource(_ at: Int) -> Bool {
                let next = past(at + 1)
                return people.contains { $0.start == next } || source(next, anyTitle: false) != nil
            }

            /// Whether whoever is named up to `end` is given what follows, as in
            /// "Luther says", "Luther on" and "does Luther".
            func says(_ end: Int) -> Bool {
                isSpeaking(end) || Self.abouts.contains(word(end)) || Self.asking.contains(word(end))
            }

            /// Whether somebody or something named after `at` begins a side,
            /// joined to this one: "and Calvin on".
            func isJoinedLater(_ at: Int) -> Bool {
                var i = at + 1
                while i < question.count {
                    if Self.joiners.contains(word(i)) {
                        var next = past(i + 1)
                        let isInner = Self.inner.contains(word(next))
                        if isInner { next = past(next + 1) }
                        let end = people.first { $0.start == next }?.end ?? source(next, anyTitle: false)
                        if let end, isInner || says(end) { return true }
                    }
                    i += 1
                }
                return false
            }

            /// Whether a "with" or a "to" after `at` begins the other side
            /// outright.
            func isDividedLater(_ at: Int) -> Bool {
                for i in question.indices where i >= at {
                    // "And where Calvin agrees with Augustine", though not
                    // "differs, with how Calvin…".
                    if Self.comparing.contains(word(i - 1)), !Self.inner.contains(word(i + 1)) { continue }
                    if word(i) == "with", leadsToWords(i) || leadsToSource(i) { return true }
                    if word(i) == "to", leadsToWords(i) { return true }
                }
                return false
            }

            /// Whether the other side still comes after `at`.
            func leadsOnLater(_ at: Int) -> Bool {
                if isDividedLater(at + 1) { return true }
                if isJoinedLater(at) { return true }
                // "…and Calvin's?"
                guard let last = people.last, last.start > at, last.end == question.count else { return false }
                return !Self.isPlain(word(last.end - 1))
                    && Self.joiners.contains(Self.wordBefore(last.start, in: question))
            }

            /// Whether whoever is joined on at `joiner` only makes a list of whom
            /// a question in the subject asks: "on what Augustine and Pelagius
            /// taught".
            func isDiscussed(_ joiner: Int) -> Bool {
                guard let nested, let discussed else { return false }
                return nested < joiner && discussed.end == joiner
            }

            /// Whether whoever is named at `at` is what an earlier side is about.
            func isSpokenOf(_ at: Int) -> Bool {
                guard let named = people.first(where: { $0.start == at }) else { return false }
                return people.contains { subjects.contains($0.start) && $0.author == named.author }
            }

            /// Whether whoever is named from `at` to `end` is only part of the
            /// side before them, because the other side is still to come: "what
            /// Luther says about Augustine and how Augustine reads Paul with what
            /// Calvin says". Not where they say something of their own, put as
            /// that side was: "what Luther says about grace and what Augustine
            /// says about it with…".
            func belongsToSide(_ at: Int, _ end: Int) -> Bool {
                guard begins.isEmpty, isDividedLater(end), let asked = askedAt(at) else { return false }
                let isAlike = asks == word(asked) && isSpeaking(end) && Self.abouts.contains(word(end + 1))
                return !isAlike || isSpokenOf(at)
            }

            /// Whether whoever is named from `at` to `end` is one more side with
            /// words of its own: "what Luther says about grace, what Calvin says
            /// about works and how Aquinas views hope".
            func isAnother(_ at: Int, _ end: Int) -> Bool {
                // Two who share a subject have it to the end: "Luther and Calvin
                // on what Augustine taught and what Pelagius taught".
                if sharing > 1, asks.isEmpty { return false }
                let asked = askedAt(at)
                var from = asked ?? at
                while asked == nil, from > start, Self.titles.contains(word(from - 1)) { from -= 1 }
                if nested != nil, nested != asked { return false }
                let isJoined = Self.joiners.contains(word(from - 1))
                let isAfterComma = commas.contains(from) || (isJoined && commas.contains(from - 1))
                if !isAfterComma, !isJoined { return false }
                let isPossessive = !Self.isPlain(word(end - 1))
                if asked == nil, !says(end), !isPossessive || !Self.havings.contains(word(end)) {
                    return false
                }
                if belongsToSide(at, end) { return false }
                // "Luther on grace and Augustine's view of it" can be one
                // subject.
                if isPossessive, asked == nil, !isAfterComma, !isListed,
                   begins.isEmpty || isSpokenOf(at) {
                    return false
                }
                if isAfterComma { isListed = true }
                return true
            }

            /// Whether the other side begins after the word at `at`.
            func divides(_ at: Int) -> Bool {
                let isTo = word(at) == "to"
                if !isTo, word(at) != "with" { return false }
                // "Compare Luther and Calvin on Augustine's reply to what
                // Pelagius taught."
                if let discussed, discussed.end == at - 1, !Self.isPlain(word(discussed.end - 1)),
                   sources + begins.count > 1 || leadsOnLater(at) {
                    return false
                }
                // "Where Luther agrees with Augustine and where Calvin does."
                if !asks.isEmpty, Self.comparing.contains(word(at - 1)), leadsOnLater(at) {
                    return false
                }
                if leadsToWords(at) { return true }
                // "The difference between Luther's debt to Augustine and
                // Calvin's", "what Luther taught about Augustine's letters to
                // Jerome and what Calvin taught" and "Luther's debt to Augustine
                // with Calvin's".
                if isTo, !word(start - 1).hasPrefix("compar") { return false }
                if sources == 1, isJoinedLater(at) { return false }
                var i = at + 1
                while i < question.count {
                    let isWith = word(i) == "with"
                    if isWith || word(i) == "to" {
                        if leadsToWords(i) { return false }
                        if isWith, isTo || (discussed != nil && leadsToSource(i)) { return false }
                    }
                    i += 1
                }
                // "Compare Luther and Calvin on Augustine's dispute with
                // Pelagius" and "Luther's and Calvin's debt to Augustine" have
                // their two sides already.
                if sources + begins.count < 2 { return true }
                return discussed == nil && (!isTo || !isAbout) && !opensSubject(at)
            }

            /// Whether `person`, named where the side is already about
            /// something, is the other side all the same.
            func isOtherSide(_ person: Naming, before: Int) -> Bool {
                let at = person.start
                if isAnother(at, person.end) { return true }
                let isPossessive = !Self.isPlain(word(person.end - 1))
                // "Compare what Luther says and what Calvin says", but not "on
                // what Augustine taught" nor "on what Augustine taught and what
                // Pelagius taught", which is all one subject.
                if let asked = askedAt(at) {
                    if !says(person.end) || belongsToSide(at, person.end) { return false }
                    let isAlike = asks == word(asked) && nested == asked
                    if Self.joiners.contains(word(asked - 1)) {
                        if isAlike { return true }
                        return sources + begins.count == 1 && (nested == asked || !leadsOnLater(at))
                    }
                    // In a list with its "and" still to come: "what Luther says,
                    // what Calvin says and what Zwingli says".
                    if !isAlike { return false }
                    if opened == asked - 1 { return isSpeaking(opened) }
                    return !Self.leading.contains(word(asked - 1)) && !isSpeaking(asked - 1)
                }
                if isPossessive, let noun, word(person.end) == noun, before > opened,
                   !question[person.end...].contains("with") {
                    return true
                }
                if sources != 1 { return false }
                if !Self.joiners.contains(word(before)), !Self.towards.contains(word(before)) { return false }
                if says(person.end) { return !isDiscussed(before) }
                // Two sides are wanted, and nothing after this can be the other.
                if !begins.isEmpty || question[person.end...].contains("with") || isJoinedLater(at) {
                    return false
                }
                guard let discussed else { return true }
                return isPossessive
                    && (Self.isPlain(word(discussed.end - 1)) || person.end == question.count)
            }

            var at = start
            while at < question.count {
                if let person = people.first(where: { $0.start == at }) {
                    var before = at - 1
                    while before > start, Self.leadIns.contains(word(before)) { before -= 1 }
                    if !isAbout || isOtherSide(person, before: before) {
                        addVoice(person)
                        if sources == 0 || isAbout { asks = askedAt(at).map(word) ?? "" }
                        sources += 1
                        sharing = isAbout ? 1 : sharing + 1
                        isAbout = false
                        nested = nil
                    } else {
                        discussed = person
                        subjects.formUnion(at..<person.end)
                    }
                    at = person.end
                    // "Luther's Small Catechism" is his, and no side of its own.
                    if !Self.isPlain(word(at - 1)), !isTradition(at), let own = source(at, anyTitle: false) {
                        if !isAbout { addWords(at, own) }
                        at = own
                    }
                    continue
                }
                // "Compare Luther on Augustine and Catholics on Augustine" too.
                if let end = source(at, anyTitle: false),
                   !isAbout || isAnother(at, end)
                    || (sources == 1 && says(end)
                        && Self.joiners.contains(Self.wordBefore(at, in: question))
                        && !isDiscussed(Self.indexBefore(at, in: question))) {
                    addWords(at, end)
                    if sources == 0 || isAbout { asks = askedAt(at).map(word) ?? "" }
                    sources += 1
                    sharing = isAbout ? 1 : sharing + 1
                    isAbout = false
                    nested = nil
                    at = end
                    continue
                }
                if divides(at) {
                    begins.append(at)
                    sources = 0
                    if isAbout { sharing = 0 }
                    isAbout = false
                    discussed = nil
                    noun = nil
                    nested = nil
                } else if sources > 0 {
                    // At a verb too: "how Luther and Calvin interpret
                    // Augustine", where whatever comes after the names is one.
                    let speaks = isSpeaking(at)
                    let isVerb = speaks && !Self.sayings.contains(word(at))
                        || !asks.isEmpty && (speaks || !Self.breaks.contains(word(at)))
                    if opensSubject(at) || word(at) == "to" || word(at) == "with" || isVerb {
                        if !isAbout {
                            opened = at
                            let isNoun = sources == 1 && word(at) == "of"
                                && Self.doing.contains(word(at - 1)) && !Self.isPlain(word(at - 2))
                            noun = isNoun ? word(at - 1) : nil
                        }
                        isAbout = true
                    }
                }
                if isAbout {
                    subjects.insert(at)
                    if nested == nil, Self.inner.contains(word(at)) { nested = at }
                }
                at += 1
            }
            return begins
        }

        // "Calvin's view, not Luther's" and "instead of Luther" leave him out, so
        // long as they leave somebody, or a church or a work.
        func isExcluded(_ naming: Naming) -> Bool {
            var before = naming.start - 1
            while Self.leadIns.contains(word(before)) || ["about", "by", "for", "from"].contains(word(before)) {
                before -= 1
            }
            if Self.excluding.contains(word(before)) { return true }
            if word(before) == "instead", word(before + 1) == "of" { return true }
            // "Leaving out Luther", "setting aside Luther", "apart from Luther".
            if ["apart", "aside", "out"].contains(word(before)),
               word(before + 1) == "from" || ["leave", "leaving", "setting"].contains(word(before - 1)) {
                return true
            }
            return word(before) == "than" && word(before - 1) == "rather"
        }
        let excluded = people.filter { isExcluded($0) }
        if isPart || excluded.count < people.count
            || question.indices.contains(where: { source($0, anyTitle: false) != nil }) {
            subjects.formUnion(excluded.map(\.start))
            people.removeAll { naming in excluded.contains { $0.start == naming.start } }
            firstStart = people.first?.start ?? question.count
        }

        /// Where the tradition or work ends that a question names at `at` and
        /// asks something of before anybody else: "the Westminster Confession"
        /// in "does the Westminster Confession quote Calvin?". Nil where it only
        /// goes with the name ("the Catholics Augustine and Aquinas") or is
        /// joined to it.
        func askedSource(_ at: Int) -> Int? {
            if at >= firstStart { return nil }
            guard let whole = source(at, anyTitle: false) else { return nil }
            var end = min(whole, firstStart)
            // A work runs on to the next word that breaks it off.
            while !isTradition(end - 1), end - 1 > at {
                let phrase = OrderedSet(Self.tokenise(question[at..<(end - 1)].joined(separator: " ")))
                if worksNamed(by: phrase.elements).isEmpty { break }
                end -= 1
            }
            return end >= firstStart || Self.joiners.contains(word(end)) ? nil : end
        }

        // "According to Luther" gives him everything else in it.
        let accorded = people.filter { naming in
            var before = naming.start - 1
            while Self.leadIns.contains(word(before)) { before -= 1 }
            if word(before) == "to", word(before - 1) == "according" { return true }
            // "In Luther, what is grace?" and "From Luther's works, what is
            // grace?", but not "In Augustine, what does Luther see?"
            guard Self.indexBefore(naming.start, in: question) == 0,
                  ["for", "from", "in"].contains(word(0)) else { return false }
            let end = Self.havings.contains(word(naming.end)) ? naming.end + 1 : naming.end
            return Self.questioning.contains(word(end)) && !people.contains {
                $0.start != naming.start && Self.asking.contains(Self.wordBefore($0.start, in: question))
            }
        }
        for naming in accorded { addVoice(naming) }
        // So does "according to the Council of Trent", whoever else is named.
        var isAccorded = !accorded.isEmpty
        for i in question.indices where !isAccorded && word(i) == "to" && word(i - 1) == "according" {
            var start = i + 1
            while Self.leadIns.contains(word(start)) { start += 1 }
            guard let end = source(start, anyTitle: false) else { continue }
            addWords(start, end)
            if Self.joiners.contains(word(end)) { operand(end + 1) }
            isAccorded = true
        }

        // Traditions and works that say something before anybody is named.
        var isSaid = false
        for i in 0..<firstStart where !isAccorded {
            // "The Catholic response to Luther" is something said too.
            let before = Self.wordBefore(i - 1, in: question)
            let isHeld = Self.havings.contains(word(i)) && isTradition(i - 1)
                // But not "on Catholic teaching".
                && (!Self.leading.contains(before) || Self.clauses.contains(before))
            if !Self.doing.contains(word(i)) && !isHeld || Self.abouts.contains(word(i)) { continue }
            var start = clause(i)
            while Self.leadIns.contains(word(start)) { start += 1 }
            if start >= i || Self.abouts.contains(word(start - 1)) { continue }
            if let end = isHeld ? i : source(start, anyTitle: false), end <= i {
                addWords(start, end)
                spoken = end
                isSaid = Self.doing.contains(word(i))
                isSpokenAsked = Self.asking.contains(Self.wordBefore(start, in: question))
            }
            break
        }
        // And those that are asked about somebody, whatever it is they do: "why
        // did the Catholic Church excommunicate Luther?".
        for i in 0..<firstStart where !isAccorded && spoken == 0 && Self.putting.contains(word(i)) {
            var start = i + 1
            while Self.leadIns.contains(word(start)) { start += 1 }
            guard let end = askedSource(start) else { continue }
            addWords(start, end)
            spoken = end
            isSpokenAsked = true
        }
        // Whoever else is named is then who they are asked about.
        var speaksAlone = spoken > 0 && !isSaid
        // "How is Luther viewed by Catholics?"
        if !isAccorded, Self.putting.contains(Self.wordBefore(firstStart, in: question)) {
            for i in firstStart..<question.count where word(i) == "by" {
                if Self.influencing.contains(word(i - 1)) { continue }
                var start = i + 1
                while Self.leadIns.contains(word(start)) { start += 1 }
                guard let end = source(start, anyTitle: false) else { continue }
                addWords(start, end)
                speaksAlone = true
            }
        }
        let isSpokenFor = spoken > 0

        // People who are given the words. "Compare Calvin with Luther on grace"
        // gives them to both, and so does "on Augustine, compare Calvin with
        // Luther", which is about whoever comes before it.
        let compares = question.firstIndex { Self.setting.contains($0) }
        var comparesAll = false
        var begins: [Int] = []
        if let compares, !isAccorded,
           let compared = people.first(where: { $0.start > compares }),
           !(0..<compared.start).contains(where: {
               Self.asking.contains(word($0)) && !["i", "one", "we", "you"].contains(word($0 + 1))
           }),
           compares < firstStart
            || question[..<firstStart].contains(where: { Self.abouts.contains($0) }) {
            comparesAll = true
            subjects.formUnion(0..<compares)
            begins = compare(compares + 1)
        }
        if !comparesAll, !isAccorded {
            for naming in people {
                let before = Self.wordBefore(naming.start, in: question)
                // "When did Calvin live?" asks nothing of him.
                let isAsked = Self.asking.contains(before) && !Self.living.contains(word(naming.end))
                let speaks = isSpeaking(naming.end)
                if voices.isEmpty, !isSpokenFor {
                    // "Passages by Luther", and not "I was surprised by Luther".
                    let isBy = before == "by"
                        && (isRequest || !question[..<naming.start].contains { Self.finite.contains($0) })
                    if isAsked
                        || (speaks && word(naming.end + 1) != "by" && !isTold(naming))
                        || isBy {
                        // "How was Calvin influenced by Augustine?" asks after
                        // both.
                        let verb = Self.indexBefore(naming.start, in: question) - 1
                        if before == "by", Self.influencing.contains(word(verb)) {
                            for other in people where other.end <= naming.start
                                && Self.putting.contains(Self.wordBefore(other.start, in: question)) {
                                addVoice(other)
                            }
                        }
                        addVoice(naming)
                    }
                } else if isAsked
                            || (Self.joiners.contains(before) && speaks
                                && isInterrupted(naming.start) == false) {
                    addVoice(naming)
                }
            }
        }
        if voices.isEmpty, isAccorded {
            // They have the words already.
        } else if voices.isEmpty, !comparesAll, isPart {
            // "What do Catholics say about Augustine's view of grace?" asks them.
            if !isSpokenFor, !speaksAlone {
                let given = Self.given(
                    in: question, people: people, isAsked: isRequest, goesOn: goesOn, isSpeaking: isSpeaking)
                for naming in given { addVoice(naming) }
            }
            if people.isEmpty, words.isEmpty {
                // "Can you summarise the Catholic view of grace?"
                for i in question.indices {
                    if opensSubject(i) { break }
                    guard let end = source(i, anyTitle: false) else { continue }
                    if Self.havings.contains(word(end)) || Self.abouts.contains(word(end)) {
                        addWords(i, end)
                    }
                    break
                }
            }
        } else if voices.isEmpty, !comparesAll, !speaksAlone, !people.isEmpty {
            // "Luther on Augustine and Calvin" asks Luther, and "what do
            // Catholics say about Luther and Calvin?" asks neither.
            let opens = isSpokenFor ? spoken : people[0].end
            // "How Luther saw Augustine": whatever comes after "how" and the
            // names is a verb.
            let isHow = !isSpokenFor
                && Self.wordBefore(people[0].start, in: question) == "how"
                && !Self.breaks.contains(word(opens))
                && !people.contains { $0.start == opens }
            let about = isHow ? opens : subject(opens)
            let others = people.filter { $0.start < about }
            for naming in others.isEmpty && !isSpokenFor ? people : others { addVoice(naming) }
        }

        // "…and what do Catholics say about it?"
        for i in (isPart ? 0 : firstStart)..<question.count where Self.asking.contains(word(i)) {
            var start = i + 1
            while Self.leadIns.contains(word(start)) { start += 1 }
            if let end = source(start, anyTitle: false),
               Self.doing.contains(word(end)) || (isPart && end == question.count) {
                addWords(start, end)
            }
        }

        // One thing after another, with commas: "Luther on grace, Calvin on
        // works" and "what does Luther say about grace, and Calvin about works?".
        for naming in people where !comparesAll && !isAccorded {
            guard let first = voices.first, naming.start >= first.end else { continue }
            let before = Self.indexBefore(naming.start, in: question)
            let isThen = word(before) == "then"
            let isNext = isThen || commas.contains(before + 1)
                || (Self.joiners.contains(word(before)) && commas.contains(before))
            if !isNext { continue }
            let isTheirs: Bool
            if Self.isPlain(word(naming.end - 1)) {
                isTheirs = Self.abouts.contains(word(naming.end)) || (isThen && naming.end == question.count)
            } else {
                isTheirs = !Self.isPlain(word(first.end - 1))
                    && (Self.havings.contains(word(naming.end)) || (isThen && naming.end == question.count))
            }
            if !isTheirs { continue }
            // Whoever ends what comes before it is part of that.
            for other in people where other.end == naming.start && !isVoice(other) {
                subjects.insert(other.start)
            }
            addVoice(naming)
        }

        if !comparesAll, let first = voices.first, let last = people.last {
            // "Luther's view of divorce or Calvin's?" and "the same as Calvin's?":
            // nothing after it, so it is the same thing of somebody else.
            let before = Self.wordBefore(last.start, in: question)
            if last.end == question.count, !Self.isPlain(word(last.end - 1)),
               Self.joiners.contains(before) || Self.towards.contains(before) || ["as", "like"].contains(before),
               voices.contains(where: { $0.end < last.start && !Self.isPlain(word($0.end - 1)) }) {
                addVoice(last)
            }
            // "Luther's view of war and Calvin's view of war."
            if !Self.isPlain(word(first.end - 1)), Self.havings.contains(word(first.end)) {
                for naming in people where naming.start > first.end && word(naming.end) == word(first.end) {
                    if !Self.isPlain(word(naming.end - 1)),
                       Self.joiners.contains(Self.wordBefore(naming.start, in: question)),
                       isInterrupted(naming.start) == false,
                       !question[naming.end...].contains(where: { Self.comparing.contains($0) }) {
                        addVoice(naming)
                    }
                }
            }
            // "How did Augustine influence Calvin?" is as much about Calvin.
            for voice in voices {
                // "How did Augustine's theology influence Calvin?" too.
                let verb = Self.havings.contains(word(voice.end)) ? voice.end + 1 : voice.end
                if !Self.influencing.contains(word(verb)) { continue }
                var next = verb + 1
                while Self.titles.contains(word(next)) { next += 1 }
                for naming in people where naming.start == next { addVoice(naming) }
            }
        }

        /// Takes in whoever a voice is set against.
        func comparisons() {
            for at in question.indices {
                let verb = question[at]
                let after: Int
                switch verb {
                case "versus", "vs", "unlike", "than":
                    after = at + 1
                case _ where Self.comparing.contains(verb) && Self.towards.contains(word(at + 1)):
                    after = at + 2
                // "Differ sharply from", though what Luther compares with
                // something is between the same two words.
                case _ where Self.comparing.contains(verb) && !Self.setting.contains(verb)
                    && Self.towards.contains(word(at + 2)):
                    after = at + 3
                default:
                    continue
                }
                var against = after
                while Self.leadIns.contains(word(against)) { against += 1 }
                // "And how does that differ from Calvin's view?" is still theirs.
                let isTheirs = isOfVoice(at, against: against)
                    ?? (verb == "unlike" || goesOn && question[..<at].contains { Self.pronouns.contains($0) })
                if !isTheirs { continue }
                operand(after, anyTitle: Self.setting.contains(verb) && voices.contains { $0.end == at })
            }
        }

        comparisons()
        // Whoever is joined to them, or set against them. A voice found here
        // can bring in others, so this goes on until it finds no more.
        var next = 0
        while next < voices.count {
            let voice = voices[next]
            next += 1
            comparisons()
            if Self.joiners.contains(word(voice.end)) { operand(voice.end + 1) }
            // "Luther, Zwingli and Calvin", without its comma.
            for naming in people where naming.start == voice.end { addVoice(naming) }
            for naming in people where naming.end == voice.start { addVoice(naming) }

            var before = voice.start - 1
            while before >= 0, Self.leadIns.contains(word(before)) { before -= 1 }
            if Self.joiners.contains(word(before)) {
                if let person = people.first(where: { $0.end == before }) {
                    addVoice(person)
                } else {
                    var start = before
                    while start > 0, !Self.breaks.contains(word(start - 1)) { start -= 1 }
                    operand(start)
                }
            }
            // "How do Catholics differ from Luther?"
            if Self.towards.contains(word(before)),
               !accorded.contains(where: { $0.start == voice.start }) {
                var verb = before - 1
                if !Self.comparing.contains(word(verb)) { verb -= 1 }
                let isVerb = Self.comparing.contains(word(verb))
                if isVerb || ["than", "versus", "vs"].contains(word(before)) {
                    let at = isVerb ? verb : before
                    if isOfVoice(at, against: voice.start) != true { operand(clause(at)) }
                } else if let compares, compares < before {
                    operand(compares + 1)
                }
            }

            // "Compare Luther on grace with Augustine", or with a work set
            // directly beside him.
            if comparesAll {
                for at in begins { operand(at + 1, anyTitle: at == voice.end) }
                if Self.joiners.contains(word(voice.end)) || Self.towards.contains(word(voice.end)) {
                    operand(voice.end + 1, anyTitle: true)
                }
            }
        }
        return words
    }

    /// The works whose titles and authors `tokens`, each given once, use enough
    /// of.
    private func worksNamed(by tokens: [String]) -> OrderedSet<Int> {
        var hitOrder: [Int] = []
        var hits: [Int: Int] = [:]
        var withDistinctive = Set<Int>()
        for token in tokens {
            guard let candidates = sourceTokens[token] else { continue }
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

        var named = OrderedSet<Int>()
        for id in hitOrder {
            let count = hits[id]!
            let total = sourceTokenCounts[id] ?? 0
            if total == 0 || count < Self.minTokensNamingWork { continue }
            if count >= total
                || Double(count) >= Double(total) * Self.minTitleFraction
                || withDistinctive.contains(id) {
                named.insert(id)
            }
        }
        return named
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
        // works in.
        let words = Self.questionWords(query)
        let namings = self.namings(in: words)
        let named = bibles.map { (bible: $0, spans: $0.named(in: words)) }
        let voices = self.voices(in: query)
        func isVoice(_ token: String) -> Bool { voices?.contains(token) ?? true }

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
        for naming in namings where naming.isAnyone {
            let own = words[naming.start..<naming.end]
            guard own.allSatisfy({
                isVoice($0) || !tokenSet.contains($0) && !tokenSet.contains(Self.withoutPossessive($0))
            }) else { continue }
            let author = naming.author
            for token in own {
                guard let named = authorNamed(token), DartText.equal(named, author) else { continue }
                nameWords.insert(token)
                nameWords.insert(Self.withoutPossessive(token))
            }
            if !labels.contains(where: { DartText.equal($0, author) }) {
                sourceIds.insert(contentsOf: authorSources[ExactString(author)]!)
                labels.append(author)
            }
            if naming.isPerson, !authors.contains(where: { DartText.equal($0, author) }) {
                authors.append(author)
                authorSourceIds.insert(contentsOf: authorSources[ExactString(author)]!)
            }
        }
        for (bible, spans) in named {
            let own = spans.filter { words[$0].allSatisfy(isVoice) }
                .flatMap { words[$0] }
                .flatMap { [$0, Self.withoutPossessive($0)] }
                .filter(tokenSet.contains)
            if own.isEmpty { continue }
            if bible.credited { nameWords.formUnion(own) }
            sourceIds.insert(bible.id)
            labels.append(sourceNames[bible.id]!)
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
        //
        // The words that name an edition of the Bible have done their work:
        // "Robert Young" doesn't also ask for a "Letter to a Young Widow".
        var others = Set<String>()
        var ofEdition = Set<String>()
        for (at, word) in words.enumerated() {
            let forms = [word, Self.withoutPossessive(word)]
            if named.contains(where: { $0.spans.contains { $0.contains(at) } }) {
                ofEdition.formUnion(forms)
            } else {
                others.formUnion(forms)
            }
        }
        ofEdition.subtract(others)
        let namedWorks = worksNamed(by: tokens.filter { isVoice($0) && !ofEdition.contains($0) })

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
