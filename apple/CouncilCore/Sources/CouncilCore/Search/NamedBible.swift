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
        "King James Version": [["kjv"], ["authorised", "version"], ["authorized", "version"]],
        "World English Bible": [["web", "bible"]],
        "American Standard Version": [["asv"]],
        "Berean Standard Bible": [["bsb"]],
        "Young's Literal Translation": [["ylt"]],
        "Geneva Bible (1599)": [["gnv"]],
        "Douay-Rheims (Challoner Revision)": [["dra"], ["drb"]],
    ]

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

    let id: Int

    /// Runs of words that name it, without a possessive's 's.
    private let names: [[String]]

    /// Of those, the ones that need the possessive: "Young's Bible" is his, and
    /// "the young Bible reader" isn't.
    private let owned: [[String]]

    /// The first word of its title: "geneva", "webster", "septuagint".
    private let first: String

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
        self.first = first
        self.own = Set(edition).union(credit).union(Self.kinds)
        self.letters = Self.inCapitals[called]
    }

    /// Where `question` names this Bible.
    func named(in question: TypedQuestion) -> [Range<Int>] {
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
        for at in words.indices {
            for name in names where stands(name, at: at) { add(at, name.count) }
            if words[at] != plain[at] {
                for name in owned where stands(name, at: at) { add(at, name.count) }
            }
            if let letters, words[at] == letters, question.capitals.contains(at) { add(at, 1) }
            if isShort(question, at) { add(at, 1) }
        }
        return found
    }

    /// Whether the word at `at` is the first of its title and means this Bible
    /// by itself: "the Geneva" in "what does the Geneva say?", and "Geneva" in
    /// "Romans 3:28 Geneva".
    private func isShort(_ question: TypedQuestion, _ at: Int) -> Bool {
        let words = question.words
        func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }
        let isSeptuagint = first == "septuagint"
        let isOwner = words[at] != question.plain[at]
        guard question.plain[at] == first || isSeptuagint && words[at] == "lxx" else { return false }
        if Self.vague.contains(first) || Self.ordinary.contains(first) && !isOwner { return false }
        let next = word(at + 1)
        let isLast = at + 1 == words.count || question.breaks.contains(at + 1)
        // Right after the passage.
        if question.cites, isLast, TypedQuestion.isNumber(word(at - 1)) { return true }
        let isRendered = !isLast && Self.rendering.contains(next)
        let before = word(at - 1) == "the" ? word(at - 2) : word(at - 1)
        if isSeptuagint {
            // It is as often what is asked about ("Who translated the
            // Septuagint?", "Why does Hebrews 10:5 follow the Septuagint?"), so
            // beside a passage of the Old Testament it has to stand where a
            // Bible does. One of the New is asked of it only by "Romans 3:28 in
            // the Septuagint".
            if isRendered { return true }
            let inIt = word(at - 1) == "the" ? at - 2 : at - 1
            if question.cites, word(inIt) == "in", TypedQuestion.isNumber(word(inIt - 1)) { return true }
            let places: Set<String> = ["and", "between", "from", "in", "or", "than", "to", "versus", "vs", "with"]
            let stands = places.contains(before) || isOwner || !isLast && ["has", "have"].contains(next)
            return question.citesOld && stands
        }
        guard Self.places.contains(first), word(at - 1) == "the", !question.breaks.contains(at) else { return false }
        let following: Set<String> = ["at", "differ", "has", "have", "on", "to", "versus", "vs", "with"]
        // "The Geneva and the King James", but not "the Geneva and Zurich
        // churches".
        let isJoined = ["and", "or"].contains(next) && word(at + 2) == "the"
        return isLast || isRendered || following.contains(next) || isJoined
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

    /// Whether the question cites a passage of Scripture, and one of the Old
    /// Testament.
    let cites: Bool
    let citesOld: Bool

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
    }
}
