// Port of lib/src/services/search/entity_recogniser.dart.
//
// Golden stage: `entities` in shared/golden/search/search.json.

import Foundation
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
    /// question still wants them matched. Those that named a Bible are, unless
    /// the question also has them outside its name: "How does Noah Webster's
    /// Bible tell of Noah?" is about Noah.
    public let nameWords: Set<String>

    /// The people the question named as authors, and the works on the device
    /// that are theirs: `sourceIds` without anything a comparison added.
    ///
    /// Naming someone keeps the answer to them, so a question that found
    /// nothing of theirs is not answered from other writers as one that named
    /// only a work or a tradition may be.
    public let authors: [String]
    public let authorSourceIds: [Int]

    /// The Bibles the question names, in its order: where a passage it cites is
    /// taken from. Also one that names nobody's works to answer from, as in
    /// "what did Luther say about Romans 3:28 in the Geneva Bible?", and not one
    /// it says to leave out.
    public let bibles: [Int]

    public init(sourceIds: [Int] = [], traditionIds: [Int] = [], labels: [String] = [],
                nameWords: Set<String> = [], authors: [String] = [], authorSourceIds: [Int] = [],
                bibles: [Int] = []) {
        self.sourceIds = sourceIds
        self.traditionIds = traditionIds
        self.labels = labels
        self.nameWords = nameWords
        self.authors = authors
        self.authorSourceIds = authorSourceIds
        self.bibles = bibles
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

    /// The Westminster Confession, which the library has in two editions that
    /// say the same section by section: as the Scottish Parliament ratified it,
    /// and the Assembly's own text with its Scripture proofs. With each, the
    /// words of a question that ask for that one, its years as the library shows
    /// them among them.
    private static let editions: [(title: String, asked: Set<String>)] = [
        (title: "The Westminster Confession of Faith", asked: ["1646", "1690"]),
        (title: "The Westminster Confession with Proofs", asked: ["1647", "proof", "proofs", "prooftexts"]),
    ]

    /// Whose name "Westminster" is as well, and whose other works a question
    /// that asks for one edition of the Confession does not.
    private static let assembly = "Westminster Assembly"

    /// Which section of the Westminster Confession a passage is, "11.1" in
    /// either edition, or nil where it is of another work.
    static func confessionSection(sourceTitle: String?, title: String?) -> String? {
        guard let sourceTitle, let title,
              editions.contains(where: { DartText.equal($0.title, sourceTitle) }),
              let space = title.utf8.firstIndex(of: UInt8(ascii: " ")) else { return nil }
        let number = title[..<space].split(separator: ".", omittingEmptySubsequences: false)
        let isNumber = { (part: Substring) in
            !part.isEmpty && part.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        }
        guard number.count == 3, number[2].isEmpty, isNumber(number[0]), isNumber(number[1]) else { return nil }
        return "\(number[0]).\(number[1])"
    }

    /// Whether `named` asks for the Westminster Confession in both editions, to
    /// set them side by side.
    func comparesEditions(_ named: RecognisedEntities) -> Bool {
        Self.editions.allSatisfy { edition in
            named.sourceIds.contains { isTitled($0, edition.title) }
        }
    }

    private func isTitled(_ id: Int, _ title: String) -> Bool {
        sourceNames[id].map { DartText.equal($0, title) } ?? false
    }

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

    /// Words of titles that a request uses for what it wants, whoever wrote it.
    /// However rare among titles, one identifies none: "Can you give excerpts
    /// from Clement of Rome?" had "excerpts" and "Clement" of the *Excerpts
    /// (Eclogues)* of Clement of Alexandria. It still counts towards the title.
    static let askedFor: Set<String> = ["excerpts"]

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

    /// Words that questions are put in, whatever they are about. They say
    /// nothing of a title that has them too: "who" and "rich" of "Who was the
    /// rich young ruler?" are not *Who is the Rich Man That Shall Be Saved?*
    /// Not "will", which is a subject as well.
    static let ofQuestions: Set<String> = [
        "are", "can", "could", "did", "does", "had", "has", "have", "how", "must",
        "not", "shall", "should", "that", "this", "was", "were", "what", "when",
        "where", "which", "who", "whom", "whose", "why", "would",
    ]

    /// A question naming more works than this is naming a topic, not a work.
    static let maxNamedWorks = 6

    /// Token -> the sources whose title or author contains it, ascending id.
    private let sourceTokens: [String: OrderedSet<Int>]
    private let sourceNames: [Int: String]
    private let sourceTokenCounts: [Int: Int]

    /// Works whose title is itself a question, with the words of their authors.
    /// Such a title shares its words with any question on its subject ("the
    /// rich man and Lazarus"), so a rare one and another don't name it: most of
    /// the title does, or a word of its author's name beside them.
    private let askedInTitle: [Int: Set<String>]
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

    private let bibles: [NamedBible]

    /// Whether `author` is a placeholder rather than somebody's name.
    static func isUncredited(_ author: String) -> Bool {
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
    static func questionWords(_ query: String) -> [String] {
        words(String(query.map { $0 == "\u{2018}" || $0 == "\u{2019}" ? "'" : $0 }))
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
        var askedInTitle: [Int: Set<String>] = [:]

        for row in sources {
            sourceNames[row.id] = row.title ?? ""
            if NamedBible.isOne(row.title) { continue }
            var tokens = OrderedSet(Self.tokenise(row.title ?? ""))
            tokens.insert(contentsOf: Self.tokenise(row.author ?? ""))
            sourceTokenCounts[row.id] = tokens.count
            for token in tokens {
                sourceTokens[token, default: OrderedSet()].insert(row.id)
            }
            if (row.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
                askedInTitle[row.id] = Set(Self.tokenise(row.author ?? ""))
            }
        }

        // Author index, keyed on tokens distinctive among authors rather than
        // among works: "john" names three authors and identifies none of them,
        // while "chrysostom" names exactly one.
        var authorSources: [ExactString: OrderedSet<Int>] = [:]
        var authorOrder: [String] = []
        for row in sources where !NamedBible.isOne(row.title) {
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

        let bibles = sources.filter { NamedBible.isOne($0.title) }.map { row in
            let author = DartText.trimmed(row.author ?? "")
            return NamedBible(id: row.id, title: row.title ?? "", author: author) { word in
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
        self.askedInTitle = askedInTitle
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
        "agree", "agreed", "agreement", "agrees", "closer", "closest", "differ",
        "differed", "different", "differently", "differs", "disagree", "disagreed",
        "disagrees", "nearer", "nearest", "similar",
    ])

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

    /// What leaves out whoever is named after it: "not Luther", "without Luther's
    /// view", "instead of Luther".
    static let excluding: Set<String> = [
        "except", "excluding", "ignoring", "not", "omitting", "skipping", "without",
    ]

    /// What a sentence that says what not to bring starts with.
    static let declining: Set<String> = excluding.union(omitting).union([
        "never", "no", "nothing", "stop",
    ])
    static let omitting: Set<String> = [
        "avoid", "cut", "disregard", "drop", "exclude", "forget", "ignore", "omit",
        "remove", "skip",
    ]

    /// What says no to what comes after it, beside "don't" and the like.
    static let refusing: Set<String> = [
        "avoid", "cannot", "dont", "enough", "never", "not", "sick", "stop", "tired",
        "without",
    ]

    /// After one of those, what says that somebody shouldn't stand alone: "don't
    /// just quote Luther", "don't limit it to Luther".
    static let alone: Set<String> = [
        "always", "enough", "entirely", "exclusively", "just", "mainly", "merely",
        "mostly", "only", "purely", "simply", "solely",
    ]
    static let limiting: Set<String> = [
        "confine", "confining", "limit", "limited", "limiting", "restrict",
        "restricting", "stick", "sticking",
    ]

    /// After one of those, what says that somebody shouldn't be left out, beside
    /// `omitting`.
    static let overlooking: Set<String> = [
        "avoiding", "dropping", "excluding", "forgetting", "ignoring", "leave",
        "leaving", "miss", "missing", "neglect", "neglecting", "omitting",
        "overlook", "overlooking", "skipping",
    ]

    /// What turns from what one person does to what another does: "but Aquinas
    /// defended it".
    static let turning: Set<String> = [
        "although", "because", "but", "if", "once", "since", "so", "though", "unless",
        "until", "when", "whereas", "while", "whilst", "yet",
    ]

    /// What a sentence that says whom to leave out has before the name.
    static let leaving: Set<String> = declining.union([
        "dispense", "dont", "don't", "enough", "later", "minus", "sick", "spare",
        "tired",
    ])

    /// Who or what a sentence is told by: "I", "my pastor".
    static let tellers: Set<String> = [
        "he", "i", "i'll", "i'm", "i've", "it", "it's", "my", "our", "she",
        "someone", "that", "that's", "there", "they", "this", "we", "we're",
        "we've", "you",
    ]
    static let many: Set<String> = [
        "everybody", "everyone", "few", "many", "most", "nobody", "people",
        "scholars",
    ]

    /// Words that only a sentence that tells something has after a name, beside
    /// verbs in "ed".
    static let told: Set<String> = [
        "always", "became", "began", "brought", "gave", "grew", "kept", "knew",
        "met", "said", "saw", "says", "split", "spoke", "still", "taught", "told",
        "took", "went", "wrote",
    ]

    /// What a sentence may have before a name and still be no more than the name
    /// and what goes with it: "And now Luther's view of grace."
    static let bare: Set<String> = abouts.union(continuing).union(leadingUp)
        .union(requested).union(havings).union([
        "according", "any", "anything", "do", "just", "more", "please", "question",
        "same", "some", "to",
    ])

    /// What starts words that only lead up to a question: "Since Luther's view is
    /// clear, …", "On Augustine, …".
    static let leads: Set<String> = abouts.union([
        "after", "although", "as", "because", "before", "despite", "given", "if",
        "now", "once", "since", "though", "when", "while", "with",
    ])

    /// Words that only a statement has after what it is about: "Luther's position
    /// on the Supper is well known".
    static let finite: Set<String> = [
        "are", "aren't", "came", "can", "can't", "could", "did", "didn't", "does",
        "doesn't", "had", "has", "have", "is", "isn't", "led", "made", "makes",
        "may", "should", "was", "wasn't", "were", "weren't", "will", "won't",
        "would",
    ]

    /// Words that end as a verb does in the past and aren't one.
    static let notPast: Set<String> = [
        "blessed", "creed", "creeds", "deed", "hundred", "indeed", "need", "sacred",
        "seed", "speed",
    ]

    /// What one person does to another that is as much about the other.
    static let influencing: Set<String> = [
        "affect", "affected", "change", "changed", "convert", "converted",
        "debate", "debated", "influence", "influenced",
        "influences", "inspire", "inspired", "meet", "met", "shape", "shaped",
        "shapes",
    ]

    /// What something does that has its beginning in somebody, by the word that
    /// leads on to them.
    static let coming: [String: Set<String>] = [
        "from": [
            "borrow", "borrowed", "borrows", "came", "come", "comes", "derive",
            "derived", "derives", "descend", "descended", "descends", "draw",
            "drawn", "draws", "inherited", "learned", "learnt", "originate",
            "originated", "originates", "stem", "stemmed", "stems", "taken",
        ],
        "in": [
            "begin", "begins", "grounded", "originate", "originated", "originates",
            "rooted",
        ],
        "on": [
            "based", "build", "builds", "built", "depend", "depended", "dependent",
            "depends", "draw", "draws", "drew", "relied", "relies", "rely",
        ],
        "to": [
            "due", "go", "goes", "indebted", "owe", "owed", "owes", "trace",
            "traceable", "traced", "traces",
        ],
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
        "about", "also", "am", "appreciate", "for", "get", "hear", "if", "in", "just",
        "know", "learn", "like", "love", "me", "more", "only", "see", "to",
        "understand", "whether", "would", "you",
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
    static func withoutPossessive(_ word: String) -> String {
        if word.hasSuffix("'s") { return String(word.dropLast(2)) }
        if word.hasSuffix("'") { return String(word.dropLast()) }
        return word
    }

    static func isPlain(_ word: String) -> Bool { withoutPossessive(word) == word }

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
            // "A. H. Strong" is as good as his name in full.
            var initials = 0
            while start - initials > 0 {
                let letter = question[start - initials - 1]
                if letter.count != 1 || !name.contains(where: { $0.hasPrefix(letter) }) { break }
                initials += 1
            }
            let isSpelled = Set(own.filter(parts.contains)).count > 1 || initials > 1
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

    /// Where the word before `at` is, past a title: "does" in "what does St
    /// Augustine…".
    static func indexBefore(_ at: Int, in question: [String]) -> Int {
        var i = at - 1
        while i >= 0, titles.contains(question[i]) { i -= 1 }
        return i
    }

    /// How many words of `question` only ask it politely: "Could you please",
    /// "I'd like to know".
    static func politeness(of question: [String]) -> Int {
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

    /// The words of everyone a question names, but for those it gives a reason
    /// to leave out, and nil when it names no person and every name in it counts.
    ///
    /// Leaving out somebody the reader asked for is the worse mistake: the answer
    /// is then missing half of what they wanted, and nothing on the screen looks
    /// wrong. Taking in somebody they only mentioned costs a passage or two. So
    /// whoever is named stays, and is left out only for one of these reasons:
    ///
    ///  * a sentence says to leave them out ("Please don't include Luther's
    ///    view"), only tells something ("My pastor quoted Luther") or asks about
    ///    the person ("Who was Luther?"), while another sentence asks somebody;
    ///  * inside a sentence, they are what somebody else is asked about
    ///    (`AskedSentence.isSubject`): Augustine in "what does Luther say about
    ///    Augustine?".
    ///
    /// Where a sentence can be read both ways, it is read as naming one more.
    private func voices(in sentences: [AskedSentence]) -> Set<String>? {
        let namesPerson = sentences.contains { $0.names.contains { $0.author != nil } }
        if !namesPerson { return nil }
        var words = Set<String>()
        // Those that ask about somebody, and not for what they said.
        var abouts: [AskedSentence] = []
        for sentence in sentences {
            if sentences.count > 1 {
                if sentence.leavesOut || sentence.tells { continue }
                if sentence.asksAbout {
                    abouts.append(sentence)
                    continue
                }
                // "Who was Luther? And Calvin?" goes on about the one before it.
                if words.isEmpty, let last = abouts.last, followsOn(sentence.words) {
                    words.formUnion(last.keptWords)
                }
            }
            words.formUnion(sentence.keptWords)
        }
        if !words.isEmpty { return words }
        // "Calvin was a lawyer. What did Luther study?" is about Luther.
        for sentence in abouts { words.formUnion(sentence.keptWords) }
        if !abouts.isEmpty { return words }
        for sentence in sentences {
            for name in sentence.names { words.formUnion(sentence.wordsOf(name)) }
        }
        return words
    }

    /// The words of a question, by their places in it, that name whom it says to
    /// leave out: "the Geneva Bible, not the King James".
    private static func refused(in sentences: [AskedSentence]) -> Set<Int> {
        var refused = Set<Int>()
        var from = 0
        for sentence in sentences {
            let isLeft = sentences.count > 1 && sentence.leavesOut
            for name in sentence.names where isLeft || sentence.isExcluded(name) {
                refused.formUnion((from + name.start)..<(from + name.end))
            }
            from += sentence.words.count
        }
        return refused
    }

    /// The sentences of `query`, which cites `references`, with whom each of them
    /// names.
    private func sentences(of query: String, citing references: [ScriptureReference]) -> [AskedSentence] {
        let scalars = Array(query.unicodeScalars)
        func text(_ range: Range<Int>) -> String {
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars[range])
            return String(text)
        }
        var sentences: [AskedSentence] = []
        var from = 0
        func add(upTo end: Int, isQuestion: Bool) {
            let own = text(from..<end)
            let asked = Asked(own, isQuestion: isQuestion)
            if asked.words.isEmpty { return }
            sentences.append(AskedSentence(asked, names: named(in: TypedQuestion(own, citing: references))))
        }
        for at in scalars.indices {
            let ends: Bool
            switch scalars[at] {
            case "?", "!", ";", "\n":
                ends = true
            case ".":
                ends = (at + 1 == scalars.count || scalars[at + 1].properties.isWhitespace)
                    && !Self.isShortened(text(from..<at))
            default:
                ends = false
            }
            if !ends { continue }
            add(upTo: at, isQuestion: scalars[at] == "?")
            from = at + 1
        }
        add(upTo: scalars.count, isQuestion: false)
        return sentences
    }

    /// The books of the Bible, and what readers shorten them to.
    private static let books = Set(BibleBook.all.flatMap(\.aliases))

    /// The words of those: "song" of "Song of Songs".
    static let bookWords = Set(books.flatMap { $0.split(separator: " ").map(String.init) })
        .subtracting(["the", "of"])

    /// Those of `question` that aren't part of the name of one of `bibles`:
    /// "Darby's Bible" asks for his Bible, and not for the rest of his works, and
    /// "the John Nelson Darby translation" for no other John. Nor is "John 3:16"
    /// any John's, where the library has only one.
    private func namings(in question: [String], beside bibles: [Range<Int>]) -> [Naming] {
        namings(in: question).filter { naming in
            if naming.end - naming.start == 1, naming.end < question.count,
               TypedQuestion.isNumber(question[naming.end]), Self.books.contains(question[naming.start]) {
                return false
            }
            return !bibles.contains {
                $0.lowerBound <= naming.start && naming.end <= $0.upperBound
                    && $0.count > naming.end - naming.start
            }
        }
    }

    /// The people, churches, works and Bibles `question` names, in its order.
    private func named(in typed: TypedQuestion) -> [Named] {
        let question = typed.words
        let bibles = NamedBible.allNamed(self.bibles, in: typed).flatMap(\.spans)
        let namings = self.namings(in: question, beside: bibles)
        let people = namings.filter(\.isPerson)
        var found: [Named] = []
        var at = 0
        while at < question.count {
            if let person = people.first(where: { $0.start == at }) {
                found.append(Named(start: at, end: person.end, author: person.author))
                at = person.end
                continue
            }
            // Nothing else is named across a person: "the Council of Trent and
            // Luther".
            let next = people.first { $0.start > at }?.start ?? question.count
            if !Self.titles.contains(question[at]),
               let end = source(in: Array(question[..<next]), at: at, namings: namings, bibles: bibles) {
                found.append(Named(start: at, end: end, author: nil))
                at = end
                continue
            }
            at += 1
        }
        return found
    }

    /// Where the tradition, work or Bible named at `at` ends, and nil when the
    /// words there name none of them. A work has to be named as one, by a word
    /// such as "confession" or "council", since the title of a treatise is its
    /// topic.
    private func source(
        in question: [String], at: Int, namings: [Naming], bibles: [Range<Int>]
    ) -> Int? {
        if let bible = bibles.filter({ $0.lowerBound == at }).map(\.upperBound).max() { return bible }
        func word(_ at: Int) -> String { at < question.count ? question[at] : "" }
        // "Catholic", of "the Catholic Church", also where another church has
        // "Church" in its name.
        func isOfOne(_ at: Int) -> Bool { Self.ofTradition.contains(Self.withoutPossessive(word(at))) }
        var end = at
        while traditionTokens[Self.withoutPossessive(word(end))] != nil, end == at || !isOfOne(end) { end += 1 }
        if end > at {
            if isOfOne(end) { return end + 1 }
            if end == question.count || word(end - 1).hasSuffix("s") || word(end) == "one"
                || Self.havings.contains(word(end)) || Self.breaks.contains(word(end)) {
                return end
            }
        }
        func isNamed(_ end: Int) -> Bool {
            !worksNamed(by: asTitled(question[at..<end].joined(separator: " ")).elements).isEmpty
        }
        // Past "and" too, for "the Canons and Decrees of the Council of Trent".
        var part = at
        while true {
            end = part
            while end < question.count, !Self.breaks.contains(word(end)) { end += 1 }
            if end <= part || !question[part..<end].contains(where: { Self.kindsOfWork.contains($0) }) {
                return nil
            }
            let isAnyone = namings.contains {
                !$0.isPerson && $0.isAnyone && $0.start >= at && $0.end <= end
            }
            if isAnyone || isNamed(end) {
                // Only as far as its name goes.
                while end - 1 > at, isNamed(end - 1) { end -= 1 }
                return end
            }
            if !Self.joiners.contains(word(end)) { return nil }
            part = end + 1
        }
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

    /// Whether the full stop after `text` only shortens a word: "St.
    /// Augustine".
    private static func isShortened(_ text: String) -> Bool {
        guard let word = words(text).last else { return true }
        if shortened.contains(word) { return true }
        return word.count == 1 && !"0123456789".contains(word)
    }

    /// The works whose titles and authors `tokens`, each given once, use enough
    /// of.
    private func worksNamed(by tokens: [String]) -> OrderedSet<Int> {
        var hitOrder: [Int] = []
        var hits: [Int: Int] = [:]
        var telling: [Int: Int] = [:]
        var withDistinctive = Set<Int>()
        for token in tokens {
            guard let candidates = sourceTokens[token] else { continue }
            if candidates.count <= Self.distinctiveWorkThreshold, !Self.askedFor.contains(token) {
                withDistinctive.formUnion(candidates.elements)
            }
            let isTelling = !Self.ofQuestions.contains(token)
            for id in candidates {
                if isTelling { telling[id, default: 0] += 1 }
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
            if total == 0 || telling[id, default: 0] < Self.minTokensNamingWork { continue }
            let isMostOfIt = Double(count) >= Double(total) * Self.minTitleFraction
            let isEnough = askedInTitle[id].map { author in tokens.contains(where: author.contains) } ?? true
            if isMostOfIt || (withDistinctive.contains(id) && isEnough) { named.insert(id) }
        }
        return named
    }

    /// The telling words of `text` as the titles have them: "luther's" of
    /// "Luther's Small Catechism", and "trent" of "the Council of Trent's view",
    /// however the reader's phone types the apostrophe.
    private func asTitled(_ text: String) -> OrderedSet<String> {
        OrderedSet(Self.questionWords(text).filter(Self.isTelling).map {
            sourceTokens[$0] == nil ? Self.withoutPossessive($0) : $0
        })
    }

    /// Whether a work with this title is a Bible.
    static func isBible(_ title: String?) -> Bool { NamedBible.isOne(title) }

    /// `query` without the Bible it names and the words that joined them, so
    /// that "Romans 3:28 in the Geneva Bible" is left as "Romans 3:28". Nil where
    /// it names none.
    func withoutBible(_ query: String) -> String? {
        let typed = TypedQuestion(query, citing: ScriptureReference.findAll(query))
        let spans = NamedBible.allNamed(bibles, in: typed).flatMap(\.spans)
        if spans.isEmpty { return nil }
        let scalars = Array(query.unicodeScalars)
        var kept = String.UnicodeScalarView()
        var from = 0
        for at in typed.words.indices where spans.contains(where: { $0.contains(at) }) {
            kept.append(contentsOf: scalars[from..<typed.places[at].lowerBound])
            kept.append(" ")
            from = typed.places[at].upperBound
        }
        kept.append(contentsOf: scalars[from...])
        let text = String(kept)
        return Self.besideBible.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static let besideBible: NSRegularExpression = {
        let marks = "[\\s,;:()\\[\\]\u{2013}\u{2014}-]"
        let words = "(?:according to|and|from|in|the)"
        // The pattern is a constant, so a failure here is a typo in it.
        return try! NSRegularExpression(
            pattern: "^(?:\(marks)|\(words)\\b)+|(?:\(marks)|\\b\(words))+$",
            options: .caseInsensitive)
    }()

    /// Resolve whatever `query` names. Returns empty when it names nothing,
    /// which is the common case and must stay cheap.
    public func recognise(_ query: String) -> RecognisedEntities {
        let tokens = asTitled(query)
        if tokens.isEmpty { return .none }
        let tokenSet = Set(tokens.elements)

        var traditionIds = OrderedSet<Int>()
        var labels: [String] = []
        var nameWords = Set<String>()

        // Whose answer the question wants, when it names a person. Everything
        // else it seems to name is then its subject, and brings nobody else's
        // works in.
        let references = ScriptureReference.findAll(query)
        let typed = TypedQuestion(query, citing: references)
        let words = typed.words
        let sentences = self.sentences(of: query, citing: references)
        let voices = self.voices(in: sentences)
        let named = NamedBible.allNamed(bibles, in: typed)
        let namings = self.namings(in: words, beside: named.flatMap { $0.spans })
        let about = NamedBible.askedAbout(typed, named.flatMap { $0.spans })
        // Those it says to leave out. Where that is every one it names, "not"
        // may only ask after them.
        let refusedWords = Self.refused(in: sentences)
        func isRefused(_ span: Range<Int>) -> Bool { span.contains { refusedWords.contains($0) } }
        let refusesAll = named.allSatisfy { $0.spans.allSatisfy(isRefused) }
        func isKept(_ span: Range<Int>) -> Bool {
            !isRefused(span) || refusesAll && NamedBible.isAskedAfter(typed, span)
        }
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
        // The words of a Bible's name have done their work, but not where they
        // are said of something else as well.
        let outside = Set(words.indices.filter { at in
            !named.contains { $0.spans.contains { $0.contains(at) } }
        }.map { typed.plain[$0] })
        var cited: [(start: Int, id: Int)] = []
        for (bible, all) in named {
            let spans = all.filter { !about.contains($0) }
            let kept = spans.filter(isKept)
            let answering = kept.filter { words[$0].allSatisfy(isVoice) }
            for span in spans where !kept.contains(span) || answering.contains(span) {
                for at in span where !outside.contains(typed.plain[at]) {
                    nameWords.insert(words[at])
                    nameWords.insert(typed.plain[at])
                }
            }
            if let first = kept.first { cited.append((first.lowerBound, bible.id)) }
            if answering.isEmpty { continue }
            sourceIds.insert(bible.id)
            labels.append(sourceNames[bible.id]!)
        }
        let cites = cited.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.map { $0.id }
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
        var namedWorks = worksNamed(by: tokens.filter { isVoice($0) && !ofEdition.contains($0) })

        // The Westminster Confession is answered from one edition: the one the
        // question asks for, and then not from the Assembly's other works, or
        // else the first. Both only where it asks for both.
        let editions = Self.editions.compactMap { edition in
            namedWorks.first { isTitled($0, edition.title) }
        }
        if editions.count == Self.editions.count {
            let saysWithout = words.contains("without")
            let asked = Self.editions.map { edition in
                words.filter { word in
                    // "The Westminster Confession without the proofs".
                    isVoice(word) && edition.asked.contains(word)
                        && !(saysWithout && word.hasPrefix("proof"))
                }
            }
            let asksForOne = asked.contains { !$0.isEmpty }
            for (at, id) in editions.enumerated() {
                if asksForOne ? asked[at].isEmpty : at > 0 { namedWorks.remove(contentsOf: [id]) }
                nameWords.formUnion(asked[at])
            }
            if asksForOne, let label = labels.firstIndex(where: { DartText.equal($0, Self.assembly) }) {
                labels.remove(at: label)
                sourceIds.remove(contentsOf: authorSources[ExactString(Self.assembly)]!)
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
                authorSourceIds: authorSourceIds.elements,
                bibles: cites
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
            authorSourceIds: authorSourceIds.elements,
            bibles: cites
        )
    }
}
