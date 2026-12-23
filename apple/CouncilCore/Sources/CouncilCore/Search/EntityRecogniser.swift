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

    /// Of those, the ones that set two things side by side, whoever does it:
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
        "did", "do", "does", "had", "has", "have", "might", "would",
    ]

    /// Where a voice ends and what it says is about begins.
    static let abouts: Set<String> = ["about", "concerning", "on", "over", "regarding"]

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
        var i = at - 1
        while i >= 0, titles.contains(question[i]) { i -= 1 }
        return i < 0 ? "" : question[i]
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
    private func voices(in question: [String], namings: [Naming], bibles: [Range<Int>]) -> Set<String>? {
        let people = namings.filter(\.isPerson)
        guard let first = people.first else { return nil }

        func word(_ at: Int) -> String { question.indices.contains(at) ? question[at] : "" }
        var words = Set<String>()
        var voices: [Naming] = []

        func isVoice(_ naming: Naming) -> Bool { voices.contains { $0.start == naming.start } }
        func addWords(_ start: Int, _ end: Int) {
            for word in question[start..<end] { words.formUnion([word, Self.withoutPossessive(word)]) }
        }
        func addVoice(_ naming: Naming) {
            if isVoice(naming) { return }
            voices.append(naming)
            addWords(naming.start, naming.end)
        }

        func isTradition(_ at: Int) -> Bool { traditionTokens[Self.withoutPossessive(word(at))] != nil }

        /// Where the tradition or work named at `at` ends, and nil when the
        /// words there name neither. `anyTitle` takes a work by its title alone.
        func source(_ at: Int, anyTitle: Bool) -> Int? {
            if let bible = bibles.filter({ $0.lowerBound == at }).map(\.upperBound).max() { return bible }
            var end = at
            while isTradition(end) { end += 1 }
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
        /// noun in "Luther's teaching".
        func isSpeaking(_ at: Int) -> Bool {
            Self.doing.contains(word(at)) && !Self.abouts.contains(word(at)) && Self.isPlain(word(at - 1))
        }

        /// Where what is spoken about begins, looking from `at` on: at "about",
        /// or at "of" in "think of" and "Luther's view of". Everything named
        /// from there on is what somebody says something of, however long the
        /// list.
        func subject(_ at: Int) -> Int {
            var i = at
            while i < question.count, !Self.abouts.contains(word(i)),
                  !(word(i) == "of" && Self.doing.contains(word(i - 1))) {
                i += 1
            }
            return i
        }

        /// Whether anything between a voice and `at` is named and isn't a
        /// voice: "Zwingli" in "what did Luther say about Zwingli compared with
        /// Calvin?". The comparison is then theirs. Nil when no voice comes
        /// before it.
        func isInterrupted(_ at: Int) -> Bool? {
            guard let from = voices.map(\.end).filter({ $0 <= at }).max() else { return nil }
            return people.contains { $0.start >= from && $0.end <= at && !isVoice($0) }
                || bibles.contains {
                    $0.lowerBound >= from && $0.upperBound <= at && !words.contains(word($0.lowerBound))
                }
                || (from..<at).contains { isTradition($0) && !words.contains(word($0)) }
        }

        /// Whether the comparison at `at` sets a voice against something, and
        /// not two of the things a voice speaks about: "grace versus Catholic
        /// merit". `against` is where the other side starts. Nil when no voice
        /// comes before it.
        func isOfVoice(_ at: Int, against: Int) -> Bool? {
            guard let from = voices.map(\.end).filter({ $0 <= at }).max(),
                  let interrupted = isInterrupted(at) else { return nil }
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

        // Traditions and works that say something before anybody is named.
        var spoken = 0
        for i in 0..<first.start {
            if !Self.doing.contains(word(i)) || Self.abouts.contains(word(i)) { continue }
            var start = clause(i)
            while Self.leadIns.contains(word(start)) { start += 1 }
            if start >= i || Self.abouts.contains(word(start - 1)) { continue }
            if let end = source(start, anyTitle: false), end <= i {
                addWords(start, end)
                spoken = end
            }
            break
        }
        let isSpokenFor = spoken > 0

        // People who are given the words. "Compare Calvin with Luther on grace"
        // gives them to both.
        let compares = question.firstIndex { Self.setting.contains($0) }
        let comparesAll = compares.map { $0 < first.start } ?? false
            && !question[..<first.start].contains { Self.asking.contains($0) }
        if !comparesAll {
            for naming in people {
                let before = Self.wordBefore(naming.start, in: question)
                let isAsked = Self.asking.contains(before)
                let speaks = isSpeaking(naming.end)
                if voices.isEmpty, !isSpokenFor {
                    if isAsked
                        || (speaks && word(naming.end + 1) != "by")
                        || before == "by"
                        || (before == "to" && question.contains("according")) {
                        addVoice(naming)
                    }
                } else if isAsked
                            || (Self.joiners.contains(before) && speaks
                                && isInterrupted(naming.start) == false) {
                    addVoice(naming)
                }
            }
        }
        if voices.isEmpty {
            // "Luther on Augustine and Calvin" asks Luther, and "what do
            // Catholics say about Luther and Calvin?" asks neither.
            let about = comparesAll ? question.count : subject(isSpokenFor ? spoken : first.end)
            let others = people.filter { $0.start < about }
            for naming in others.isEmpty && !isSpokenFor ? people : others { addVoice(naming) }
        }

        // Whoever is joined to them, or set against them. A voice found here
        // can bring in others, so this goes on until it finds no more.
        var next = 0
        while next < voices.count {
            let voice = voices[next]
            next += 1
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
            if Self.towards.contains(word(before)) {
                var verb = before - 1
                if !Self.comparing.contains(word(verb)) { verb -= 1 }
                if Self.comparing.contains(word(verb)) || word(before) == "than" {
                    operand(clause(verb < 0 ? before : verb))
                } else if let compares, compares < before {
                    operand(compares + 1)
                }
            }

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
                guard isOfVoice(at, against: against) ?? (verb == "unlike") else { continue }
                operand(after, anyTitle: Self.setting.contains(verb) && voices.contains { $0.end == at })
            }

            // "Compare Luther on grace with Augustine."
            if comparesAll {
                for at in voice.end..<question.count {
                    let isBeside = at == voice.end
                    if question[at] == "with"
                        || (isBeside && (Self.towards.contains(question[at])
                                            || Self.joiners.contains(question[at]))) {
                        operand(at + 1, anyTitle: isBeside)
                        break
                    }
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
        let voices = self.voices(in: words, namings: namings, bibles: named.flatMap(\.spans))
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
        let namedWorks = worksNamed(by: tokens.filter(isVoice))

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
