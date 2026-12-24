import Foundation
import Testing
@testable import CouncilCore

// Ports of the Flutter unit tests for the search building blocks
// (test/wordpiece_tokenizer_test.dart, test/entity_recogniser_test.dart,
// test/search_query_test.dart, test/database_service_test.dart,
// test/hybrid_ranker_test.dart), for the behaviour the golden fixture does
// not reach: the core corpus has one source, so authors and works are never
// recognised there.

@Suite("WordPiece tokenizer")
struct WordPieceTokenizerTests {
    let tokenizer = SearchGoldenTests.tokenizer

    /// The output of `tokenizers.Tokenizer.from_file(tokenizer.json)`.
    @Test(arguments: [
        ("How is a person saved?", [101, 2129, 2003, 1037, 2711, 5552, 1029, 102]),
        ("the Nicene Creed, A.D. 325",
         [101, 1996, 3835, 2638, 16438, 1010, 1037, 1012, 1040, 1012, 19652, 102]),
        ("Chrysostom's homilies on Matthew",
         [101, 10381, 24769, 14122, 5358, 1005, 1055, 7570, 4328, 11983, 2006, 5487, 102]),
        ("transubstantiation", [101, 9099, 12083, 12693, 10711, 3508, 102]),
        ("ὁμοούσιος", [101, 1169, 29728, 29730, 26789, 29733, 18199, 15297, 102]),
        ("Νίκαια", [101, 1167, 18199, 29726, 14608, 27432, 102]),
        ("Grégoire de Nazianze", [101, 6754, 26250, 2139, 6394, 2319, 4371, 102]),
        ("Gre\u{0301}goire de Nazianze", [101, 6754, 26250, 2139, 6394, 2319, 4371, 102]),
        ("Küng", [101, 18577, 102]),
        ("façade", [101, 8508, 102]),
        ("", [101, 102]),
    ])
    func matchesThePythonTokenizer(_ text: String, _ expected: [Int]) {
        #expect(tokenizer.encode(text) == expected)
    }

    @Test func accentedWordsAreNeverUnknown() {
        for word in ["ὁμοούσιος", "Νίκαια", "Grégoire", "Küng", "façade", "Ἰησοῦς", "θεολογία"] {
            #expect(!tokenizer.encode(word).contains(100), "\(word) encoded to [UNK]")
        }
    }

    @Test func truncatesKeepingSeparator() {
        let ids = tokenizer.encode(String(repeating: "word ", count: 1000))
        #expect(ids.count == WordPieceTokenizer.maxTokens)
        #expect(ids.first == 101)
        #expect(ids.last == 102)
    }

    @Test func overlongWordIsOneUnknown() {
        #expect(tokenizer.encode(String(repeating: "a", count: 101)) == [101, 100, 102])
    }

    @Test func crlfVocabularyLinesAreTrimmed() throws {
        let tokenizer = try WordPieceTokenizer(vocabulary: "[PAD]\r\n[UNK]\r\n[CLS]\r\n[SEP]\r\nhi\r\n")
        #expect(tokenizer.encode("hi") == [2, 4, 3])
    }

    @Test func missingSpecialTokenIsAnError() {
        #expect(throws: WordPieceTokenizer.LoadError.missingSpecialToken("[UNK]")) {
            try WordPieceTokenizer(vocabulary: "[CLS]\n[SEP]\n")
        }
    }
}

@Suite("Dart string semantics")
struct DartTextTests {
    @Test func lowercasesCodePointToCodePoint() {
        // Swift's full mapping makes "İ" two scalars; the Dart VM makes it "i".
        #expect(Array(DartText.lowercased("İstanbul").unicodeScalars) == Array("istanbul".unicodeScalars))
        #expect(EntityRecogniser.tokenise("İstanbul") == ["istanbul"])
    }
}

@Suite("Entity recogniser")
struct EntityRecogniserTests {
    /// Fixtures mirroring the shape of the real corpus: an author with many
    /// works, multi-word confession titles, and titles whose words are also
    /// ordinary theological vocabulary.
    static let recogniser = EntityRecogniser(
        sources: (1...6).map {
            .init(id: $0, title: "On the Trinity, Book \($0)", author: "Augustine of Hippo")
        } + [
            .init(id: 10, title: "Council of Trent", author: nil),
            .init(id: 11, title: "The Heidelberg Catechism", author: nil),
            .init(id: 12, title: "The Belgic Confession", author: nil),
            .init(id: 13, title: "Homilies on Matthew", author: "John Chrysostom"),
            .init(id: 14, title: "Homilies on Acts", author: "John Chrysostom"),
            // A second John, so "John" alone genuinely disambiguates nothing.
            .init(id: 15, title: "Exposition of the Orthodox Faith", author: "John of Damascus"),
            // Titles built from ordinary vocabulary — the false-positive traps.
            .init(id: 20, title: "Who is the Rich Man That Shall Be Saved?", author: nil),
            .init(id: 21, title: "Apocalypse of the Virgin", author: nil),
            .init(id: 22, title: "Twelve Topics on the Faith", author: nil),
        ],
        traditions: [
            .init(id: 1, name: "Catholic"),
            .init(id: 2, name: "Lutheran"),
            .init(id: 3, name: "Reformed"),
            .init(id: 4, name: "Early Church"),
        ]
    )

    var recogniser: EntityRecogniser { Self.recogniser }

    /// Titles and names from the published collections that a question about
    /// something else also spells.
    static let shelf = EntityRecogniser(
        sources: [
            .init(id: 1, title: "The Bondage of the Will", author: "Martin Luther"),
            .init(id: 2, title: "The Small Catechism", author: "Martin Luther"),
            .init(id: 3, title: "Merits and Remission of Sin, and Infant Baptism", author: "Augustine of Hippo"),
            .init(id: 4, title: "Confessions", author: "Augustine of Hippo"),
            .init(id: 5, title: "Concerning Free Will", author: "Methodius"),
            .init(id: 6, title: "Summa Theologica", author: "Thomas Aquinas"),
            .init(id: 7, title: "The Westminster Confession of Faith", author: "Westminster Assembly"),
            .init(id: 8, title: "A Serious Call", author: "William Law"),
            .init(id: 9, title: "History of Armenia", author: "Moses of Chorene"),
            .init(id: 10, title: "The Holy Bible", author: nil),
            .init(id: 11, title: "The Imitation of Christ", author: "Thomas à Kempis"),
            .init(id: 12, title: "Brief Statement of the Doctrinal Position",
                  author: "Evangelical Lutheran Synod of Missouri, Ohio, and Other States"),
            // Names that are words in Scripture first.
            .init(id: 13, title: "The Christian's Secret of a Happy Life", author: "Hannah Whitall Smith"),
            .init(id: 14, title: "The Holy Bible: Webster's Revision", author: "Noah Webster"),
            .init(id: 15, title: "The Holy Bible: Literal Translation", author: "Robert Young"),
            .init(id: 16, title: "Institutes of the Christian Religion", author: "John Calvin"),
            .init(id: 17, title: "Systematic Theology", author: "Augustus Hopkins Strong"),
            .init(id: 18, title: "The Canons and Decrees of the Council of Trent", author: nil),
        ],
        traditions: [
            .init(id: 1, name: "Catholic"),
            .init(id: 2, name: "Lutheran"),
            .init(id: 3, name: "Reformed"),
            .init(id: 13, name: "Scripture"),
            .init(id: 17, name: "Eastern Catholic"),
        ]
    )

    @Test(arguments: [
        ("What does Luther say about infant baptism?", [1, 2]),
        ("What did Aquinas say about the free will of man?", [6]),
        // Most of a title, a tradition and another author's surname.
        ("What does Luther say about the law?", [1, 2]),
        ("what does luther say about the law of moses", [1, 2]),
        ("What did Luther teach about Scripture?", [1, 2]),
        ("What did Luther think of the Catholic mass?", [1, 2]),
        ("What did Luther write on Eastern Catholic rites?", [1, 2]),
        ("Did Luther believe in free will?", [1, 2]),
        ("What does Luther say about sin and infant baptism?", [1, 2]),
        ("What does Luther say about the difference between free will and grace?", [1, 2]),
        // A possessive names them too.
        ("What is Luther's view of free will?", [1, 2]),
        ("What was Aquinas' view of infant baptism?", [6]),
        // "Law" is a subject until the rest of the name is beside it.
        ("What does William Law say about infant baptism?", [8]),
    ])
    func theSubjectBringsInNobodyBesideANamedAuthor(question: String, sources: [Int]) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == sources)
        #expect(found.authorSourceIds.sorted() == sources)
        #expect(found.traditionIds.isEmpty)
    }

    @Test func theSubjectStaysAmongTheWordsSearchedFor() {
        let found = Self.shelf.recognise("What does Luther say about the law?")
        #expect(found.nameWords == ["luther"])
    }

    @Test func aSecondAuthorIsASecondVoice() {
        #expect(Self.shelf.recognise("How do Luther and Augustine differ on free will?").sourceIds.sorted()
            == [1, 2, 3, 4])
        #expect(Self.shelf.recognise("Compare Aquinas with Augustine on infant baptism").authors.sorted()
            == ["Augustine of Hippo", "Thomas Aquinas"])
    }

    @Test(arguments: [
        "What do Luther and the Westminster Confession say about free will?",
        "What do the Westminster Confession and Martin Luther say on free will?",
        "How does Luther differ from the Westminster Confession on infant baptism?",
        "How does Luther on infant baptism differ from the Westminster Confession?",
        "Luther versus the Westminster Confession on free will",
    ])
    func aWorkSetBesideTheAuthorIsASecondVoice(question: String) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == [1, 2, 7])
        // The comparison widens the scope, not whose question it is.
        #expect(found.authorSourceIds.sorted() == [1, 2])
    }

    @Test(arguments: [
        "How do Luther and Catholics differ on infant baptism?",
        "Did Luther agree with the Catholic church about free will?",
    ])
    func aTraditionSetBesideTheAuthorIsASecondVoice(question: String) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == [1, 2])
        #expect(found.traditionIds == [1])
    }

    @Test(arguments: [
        ("What did Aquinas say about Hannah?", [6], "hannah"),
        ("What did Luther teach about Noah?", [1, 2], "noah"),
        ("What did Calvin say about the rich young ruler?", [16], "young"),
        ("On Noah, what did Luther say?", [1, 2], "noah"),
        ("How would Calvin answer the young?", [16], "young"),
        ("What was Luther's teaching on Hannah and Noah?", [1, 2], "hannah"),
        ("What did Luther say about Noah Webster?", [1, 2], "webster"),
        ("What did Aquinas say about Augustine?", [6], "augustine"),
        ("What did Luther think of Augustine's view of grace?", [1, 2], "augustine's"),
        ("Luther on Augustine", [1, 2], "augustine"),
        ("Was Augustine condemned by Luther?", [1, 2], "augustine"),
        // Nor does being one of several things.
        ("What does Luther say about grace and Augustine's view of free will?", [1, 2], "augustine's"),
        ("What does Luther say about grace and Augustine’s view of free will?", [1, 2], "augustine"),
        ("What is Luther's view of Aquinas and Augustine?", [1, 2], "augustine"),
        ("Luther on Aquinas and Augustine", [1, 2], "augustine"),
    ])
    func aNameInWhatAnAuthorIsAskedAboutIsAWordToSearchFor(question: String, sources: [Int], subject: String) {
        // Given in full, a name is still what they are asked about.
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == sources)
        #expect(found.authorSourceIds.sorted() == sources)
        #expect(found.traditionIds.isEmpty)
        #expect(!found.nameWords.contains(subject))
    }

    @Test(arguments: [
        ("How do Luther and Hannah Whitall Smith differ on holiness?", [1, 2, 13]),
        ("Did Luther agree with William Law about Hannah?", [1, 2, 8]),
        ("What do Aquinas, Luther and Calvin say about Noah?", [1, 2, 6, 16]),
        ("How does Luther's view of grace differ from Augustine's?", [1, 2, 3, 4]),
        ("Luther's view of grace compared with Augustine's", [1, 2, 3, 4]),
        ("What do Luther and Calvin teach on grace?", [1, 2, 16]),
        ("What are the views of Luther and Calvin on grace?", [1, 2, 16]),
        ("What did Luther teach about grace and what did Calvin teach?", [1, 2, 16]),
        ("Unlike Calvin, did Luther think grace could be lost?", [1, 2, 16]),
        ("Compare Luther on grace with Augustine", [1, 2, 3, 4]),
        ("Is Luther closer to Augustine or to Calvin on predestination?", [1, 2, 3, 4, 16]),
        // As a phone types it.
        ("Luther’s and Augustine’s views of grace", [1, 2, 3, 4]),
    ])
    func aNameGivenInFullIsASecondVoiceWhereItIsSetBesideOne(question: String, sources: [Int]) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == sources)
        #expect(found.authorSourceIds.sorted() == sources)
        #expect(found.traditionIds.isEmpty)
    }

    @Test(arguments: [
        "What did Luther teach about grace versus free will?",
        "How does Luther compare baptism with infant baptism?",
        "How does Luther compare infant baptism with circumcision?",
        "Did Luther agree with infant baptism?",
        "What does Luther say about grace compared with free will?",
        "Luther and free will",
        "Compare Luther on grace with free will",
        "What does Luther say about grace and free will?",
        "Did Luther think works matter more than infant baptism?",
        // Whatever else it names, one side of it is a topic.
        "What did Luther say about justification by faith versus Catholic teaching?",
        "What did Luther say about the gospel versus the Catholic tradition?",
        "What did Luther say about how grace differs from Catholic teaching?",
        "Luther on grace versus the Catholic church",
        "What did Luther teach about grace versus the Westminster Confession?",
        "What does Luther say about grace compared with Augustine?",
        // Somebody else's comparison.
        "What did Luther say about Augustine compared with Calvin?",
        "What did Luther say about the difference between Augustine and Calvin?",
    ])
    func comparingIdeasIsNotComparingAuthors(question: String) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == [1, 2])
        #expect(found.authorSourceIds.sorted() == [1, 2])
        #expect(found.traditionIds.isEmpty)
    }

    @Test(arguments: [
        "Compare Luther with the Westminster Confession",
        "Compare the Westminster Confession with Luther",
        "How does the Westminster Confession differ from Luther on grace?",
        "How does Luther's teaching on grace differ from the Westminster Confession?",
        "Luther's teaching on grace versus the Westminster Confession's teaching",
    ])
    func aWorkComparedWithTheAuthorIsASecondVoice(question: String) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == [1, 2, 7])
        #expect(found.authorSourceIds.sorted() == [1, 2])
    }

    @Test(arguments: [
        ("What did Luther say about the Webster Bible?", nil),
        ("What did Luther think of Young's Literal Translation?", nil),
        ("What did Luther say about Webster compared with Robert Young?", nil),
        ("Compare Luther with Robert Young on translation", 15),
        ("Did Luther agree with Noah Webster about Hannah?", 14),
        ("How do Luther and the Webster Bible put John 1?", 14),
        ("How does the Webster Bible differ from Luther on faith?", 14),
    ] as [(String, Int?)])
    func aBibleBesideTheAuthorCountsWhereItIsJoinedOrCompared(question: String, bible: Int?) {
        let found = Self.shelf.recognise(question)
        #expect(found.sourceIds.sorted() == [1, 2] + [bible].compactMap { $0 })
        // The answer is still Luther's to give.
        #expect(found.authorSourceIds.sorted() == [1, 2])
    }

    @Test func aBibleAskedAboutAnAuthorIsTheOneThatAnswers() {
        let webster = Self.shelf.recognise("What does the Webster Bible say about Luther?")
        #expect(webster.sourceIds == [14])
        #expect(webster.authors.isEmpty)
    }

    @Test func aTitleWithAndInItIsOneWork() {
        #expect(Self.shelf.recognise("Compare Luther with the Canons and Decrees of the Council of Trent")
            .sourceIds.sorted() == [1, 2, 18])
        // One word of a title names no work.
        #expect(Self.shelf.recognise("How does Luther compare with the Imitation of Christ on grace?")
            .sourceIds.sorted() == [1, 2])
    }

    /// Every shape is tried with every topic, because who is asked mustn't turn
    /// on who or what they are asked about.
    @Test(arguments: [
        "Compare {A} and {B} on {T}",
        "Compare {A} with {B} on {T}",
        "Compare {A} on {T} with {B} on {T}",
        "Compare {A} on {T} and {B} on {T}",
        "Compare what {A} says about {T} with what {B} says about it",
        "Compare what {A} taught about {T} and what {B} taught about it",
        "Compare how {A} and {B} read {T}",
        "Compare how {A} reads {T} with how {B} reads it",
        "Compare {A}'s view of {T} with {B}'s",
        "Compare {A}'s and {B}’s views of {T}",
        "Compare {A}'s teaching on {T} with {B}'s teaching on it",
        "Compare {A}'s use of {T} with {B}’s",
        "What is the difference between {A} and {B} on {T}?",
        "How do {A} and {B} compare on {T}?",
        "How do {A} and {B} differ on {T}?",
        "How does {A} compare with {B} on {T}?",
        "How does {A}'s view of {T} differ from {B}'s?",
        "How does {A}’s view of {T} compare with {B}’s?",
        "Do {A} and {B} agree about {T}?",
        "Does {A} agree with {B} on {T}?",
        "What do {A} and {B} say about {T}?",
        "What did {A} teach about {T}, and what did {B} teach?",
        "On {T}, compare {A} and {B}",
        "On {T}, how do {A} and {B} compare?",
        "With regard to {T}, compare {A} and {B}",
        "{A} and {B} on {T}",
        "{A} versus {B} on {T}",
    ])
    func bothSidesOfAComparisonAnswerWhateverItIsAbout(shape: String) {
        let topics = [
            "Augustine",
            "Augustine and Aquinas",
            "Augustine's view of grace",
            "grace and Augustine's view of free will",
            "Augustine’s dispute with Aquinas",
            "Augustine's letters to Aquinas",
            "Catholic teaching",
            "Noah Webster",
            "infant baptism",
            "grace versus free will",
            "what Augustine taught about grace",
            "how Augustine understood predestination",
            "what Augustine and Aquinas taught",
            "Augustine's reply to what Aquinas taught",
            "whether Augustine was right",
        ]
        for (a, b) in [("Luther", "Calvin"), ("John Calvin", "Martin Luther")] {
            for topic in topics {
                let question = shape
                    .replacingOccurrences(of: "{A}", with: a)
                    .replacingOccurrences(of: "{B}", with: b)
                    .replacingOccurrences(of: "{T}", with: topic)
                let found = Self.shelf.recognise(question)
                #expect(Set(found.sourceIds) == [1, 2, 16], "\(question)")
                #expect(Set(found.authorSourceIds) == [1, 2, 16], "\(question)")
                #expect(found.traditionIds.isEmpty, "\(question)")
            }
        }
    }

    @Test(arguments: [
        ("Compare Luther on grace with Augustine", [1, 2, 3, 4], []),
        ("Compare Luther on grace and Augustine", [1, 2, 3, 4], []),
        ("Compare Luther and Calvin to Augustine", [1, 2, 3, 4, 16], []),
        ("Compare Luther's and Calvin's views with Augustine's", [1, 2, 3, 4, 16], []),
        ("Compare what Luther and Calvin say about Augustine with what Aquinas says", [1, 2, 6, 16], []),
        ("Compare what Luther says, what Calvin says and what Aquinas says about Augustine", [1, 2, 6, 16], []),
        ("Compare Luther, Calvin and Aquinas on Augustine", [1, 2, 6, 16], []),
        ("Compare Luther's use of Augustine with Calvin's use of Aquinas", [1, 2, 16], []),
        ("Compare Luther on Augustine and Calvin on Aquinas", [1, 2, 16], []),
        ("Compare Luther's debt to Augustine with Calvin's", [1, 2, 16], []),
        ("Compare Luther's and Calvin's debt to Augustine", [1, 2, 16], []),
        ("Compare Luther and the Westminster Confession on Augustine", [1, 2, 7], []),
        ("Compare the Webster Bible and Luther on Augustine", [1, 2, 14], []),
        ("Compare Luther and Calvin on the Westminster Confession", [1, 2, 16], []),
        ("Compare Catholics and Luther on Augustine", [1, 2], [1]),
        ("Compare Luther on Augustine and Catholics on Augustine", [1, 2], [1]),
        ("How does the Catholic view of Augustine differ from Luther's?", [1, 2], [1]),
        ("What does Luther say about Augustine and what do Catholics say about it?", [1, 2], [1]),
        ("Compare Catholic teaching on Luther with Calvin's", [16], [1]),
        ("Compare Catholic and Reformed views of Augustine", [], [1, 3]),
        ("What is the difference between Luther's view of Augustine and Calvin's?", [1, 2, 16], []),
        ("What is the difference between Luther's view of Augustine's doctrine of grace and Calvin's?",
         [1, 2, 16], []),
        ("Compare what Luther and Calvin think about how Augustine understood predestination", [1, 2, 16], []),
        ("Compare Luther and Calvin on what Augustine taught and what Aquinas taught", [1, 2, 16], []),
        ("Compare Luther with Calvin on what Augustine and Aquinas taught", [1, 2, 16], []),
        ("Compare Luther and Calvin on what Catholics teach", [1, 2, 16], []),
        ("Compare Luther and Calvin on what the Westminster Confession says", [1, 2, 16], []),
        ("Compare Luther and Calvin on grace with what Augustine taught", [1, 2, 3, 4, 16], []),
        ("Compare Luther on grace with what Augustine taught", [1, 2, 3, 4], []),
        ("Compare what Luther says about grace, what Calvin says about it and what Aquinas says about it", [1, 2, 6, 16], []),
        ("Do Luther and Calvin agree on what Augustine taught?", [1, 2, 16], []),
        ("Luther on what Augustine taught", [1, 2], []),
        ("Catholic teaching according to Luther", [1, 2], []),
        ("Compare Luther on Augustine and Aquinas", [1, 2], []),
        ("What did Luther say about how Augustine differs from Calvin?", [1, 2], []),
        ("How would Luther compare Augustine and Aquinas?", [1, 2], []),
        ("Compare Augustine and Aquinas according to Luther", [1, 2], []),
        ("According to Luther, how do Augustine and Aquinas compare?", [1, 2], []),
        ("What did Augustine teach according to Luther?", [1, 2], []),
    ] as [(String, Set<Int>, Set<Int>)])
    func aComparisonAsksItsSidesAndNotWhatTheyAreComparedOn(
        question: String, sources: Set<Int>, traditions: Set<Int>
    ) {
        let found = Self.shelf.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(Set(found.traditionIds) == traditions)
    }

    @Test(arguments: [
        "According to {A}, what is {T}?",
        "What did {A} say about {T}?",
        "What is {A}'s view of {T}?",
        "{A} on {T}.",
        "Explain {A}'s teaching on {T}.",
    ], [
        "grace",
        "Augustine",
        "what Augustine taught",
        "St. Augustine on grace",
    ])
    func oneQuestionAfterAnotherIsAskedOfWhoeverEachNames(first: String, topic: String) {
        let asked = first
            .replacingOccurrences(of: "{A}", with: "Luther")
            .replacingOccurrences(of: "{T}", with: topic)
        for second in [
            "And what does {B} say about it?",
            "What did {B} teach about Aquinas?",
            "What about {B}?",
            "And {B}'s?",
            "According to {B}?",
            "Does {B} agree?",
            "How does that differ from {B}'s view?",
        ] {
            let question = asked + " " + second.replacingOccurrences(of: "{B}", with: "Calvin")
            let found = Self.shelf.recognise(question)
            #expect(Set(found.sourceIds) == [1, 2, 16], "\(question)")
            #expect(found.traditionIds.isEmpty, "\(question)")
        }
        // Whoever these name is only spoken of.
        for other in [
            "Who was Aquinas?",
            "Did he know Aquinas?",
            "Was Aquinas right?",
            "And what about baptism?",
            "What does the Bible say about it?",
        ] {
            for question in [asked + " " + other, other + " " + asked] {
                let found = Self.shelf.recognise(question)
                #expect(Set(found.sourceIds) == [1, 2], "\(question)")
                #expect(found.traditionIds.isEmpty, "\(question)")
            }
        }
    }

    @Test(arguments: [
        ("According to Luther, what is grace? And what does Calvin say about it?", [1, 2, 16], []),
        ("According to Luther what is grace and what does Calvin say about it", [1, 2, 16], []),
        ("According to Luther, what did Augustine teach about grace?", [1, 2], []),
        ("According to Luther, what is grace? And what do Catholics say?", [1, 2], [1]),
        ("According to Luther, what is grace? What does the Westminster Confession say?", [1, 2, 7], []),
        ("What does Luther say about St. Augustine? And Calvin?", [1, 2, 16], []),
        ("Compare Luther and Calvin on Augustine. Who is right?", [1, 2, 16], []),
        ("Compare Luther and Calvin on grace. What did Aquinas teach?", [1, 2, 6, 16], []),
        ("What is grace in Luther? And in Calvin?", [1, 2, 16], []),
        ("What did Luther say about grace versus Catholic teaching? Explain it simply.", [1, 2], []),
        ("I've been reading Augustine. What does Luther say about grace?", [1, 2], []),
    ] as [(String, Set<Int>, Set<Int>)])
    func eachPartOfAQuestionKeepsItsOwnAuthor(question: String, sources: Set<Int>, traditions: Set<Int>) {
        let found = Self.shelf.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(Set(found.traditionIds) == traditions)
    }

    @Test(arguments: [
        "Can you summarize {A}'s view of {T}?",
        "Describe {A}'s position on {T}.",
        "Could you please explain {A}’s doctrine of {T}?",
        "I'd like to know {A}'s thoughts on {T}.",
        "Help me understand {A}'s teaching on {T}.",
        "Give me a short summary of {A}'s view of {T}.",
        "Walk me through {A}'s argument about {T}.",
        "Summarise {A} on {T}.",
        "Can you tell me what {A} says about {T}?",
        "I want to know how {A} understood {T}.",
        "Explain how {A} saw {T}.",
        "What are the main points {A} makes about {T}?",
        "Show me where {A} writes about {T}.",
        "In {A}, what is {T}?",
    ], ["grace", "Augustine", "what Augustine taught"])
    func aRequestForWhatSomebodyHoldsAsksThemAndSoDoesTheNext(request: String, topic: String) {
        let asked = request
            .replacingOccurrences(of: "{A}", with: "Luther")
            .replacingOccurrences(of: "{T}", with: topic)
        let alone = Self.shelf.recognise(asked)
        #expect(Set(alone.sourceIds) == [1, 2], "\(asked)")
        #expect(alone.traditionIds.isEmpty, "\(asked)")
        for next in [
            "What about {B}?",
            "And {B}?",
            "What does {B} say?",
            "How about {B}'s view?",
            "Now do {B}.",
            "Can you do the same for {B}?",
            "Could you also summarize {B}'s view?",
            "Is {B} different?",
            "How is {B} different?",
            "Please compare with {B}.",
        ] {
            let question = asked + " " + next.replacingOccurrences(of: "{B}", with: "Calvin")
            let found = Self.shelf.recognise(question)
            #expect(Set(found.sourceIds) == [1, 2, 16], "\(question)")
            #expect(found.traditionIds.isEmpty, "\(question)")
        }
    }

    static let sides = [
        "what {A} says about {T}",
        "how {A} views {T}",
        "{A} on {T}",
        "{A}'s view of {T}",
        "{A}'s teaching on {T}",
        "why {A} defended {T}",
        "what {A} taught about {T}",
    ]

    @Test(arguments: EntityRecogniserTests.sides, EntityRecogniserTests.sides)
    func aComparisonAsksEverySideHoweverEachOfThemIsPut(one: String, two: String) {
        func side(_ shape: String, _ author: String, _ topic: String) -> String {
            shape
                .replacingOccurrences(of: "{A}", with: author)
                .replacingOccurrences(of: "{T}", with: topic)
        }
        for three in Self.sides {
            for list in [
                "Compare {1}, {2} and {3}",
                "Compare {1}, {2}, and {3}.",
                "Compare {1} with {2} and {3}",
            ] {
                let question = list
                    .replacingOccurrences(of: "{1}", with: side(one, "Luther", "grace"))
                    .replacingOccurrences(of: "{2}", with: side(two, "Calvin", "faith"))
                    .replacingOccurrences(of: "{3}", with: side(three, "Aquinas", "hope"))
                let found = Self.shelf.recognise(question)
                #expect(Set(found.sourceIds) == [1, 2, 6, 16], "\(question)")
                #expect(found.traditionIds.isEmpty, "\(question)")
            }
        }
        // Whoever they all speak about is none of them.
        for joined in ["with", "and"] {
            let first = side(one, "Luther", "Augustine")
            let second = side(two, "Calvin", "Augustine")
            let question = "Compare \(first) \(joined) \(second)"
            #expect(Set(Self.shelf.recognise(question).sourceIds) == [1, 2, 16], "\(question)")
        }
    }

    @Test(arguments: [
        ("Can you compare Luther and Calvin?", [1, 2, 16], []),
        ("Could you please compare Luther's view of grace with Calvin's?", [1, 2, 16], []),
        ("I want you to compare Luther and Calvin on Augustine.", [1, 2, 16], []),
        ("Summarise the Catholic view of grace. What about Luther?", [1, 2], [1]),
        ("Who was Augustine? What does Luther say about him?", [1, 2], []),
        ("Tell me about Luther's life. What did Calvin teach about baptism?", [16], []),
        ("Who was Aquinas? According to Luther, what is grace?", [1, 2], []),
        ("My pastor quoted Luther on grace. What does Calvin say?", [16], []),
        ("According to Calvin, was Luther right about grace?", [16], []),
        ("In Augustine, what does Luther find most helpful?", [1, 2], []),
        ("From Luther's works, what is grace?", [1, 2], []),
        ("Compare what Luther says about grace, what Calvin says about faith and what the Westminster Confession says about hope", [1, 2, 7, 16], []),
        ("Compare what Luther says about grace, what Catholics say about faith, and how Calvin views hope.", [1, 2, 16], [1]),
        ("Compare Luther, Calvin, and Aquinas on what Augustine taught.", [1, 2, 6, 16], []),
        ("Compare Luther's view of grace with Calvin's and Aquinas's.", [1, 2, 6, 16], []),
        ("Compare Luther and Calvin on where Augustine went wrong and why Aquinas followed him.", [1, 2, 16], []),
        ("Compare Luther and Calvin on grace, on faith, and on Augustine.", [1, 2, 16], []),
        ("Compare Luther and Calvin on Augustine, Aquinas and grace.", [1, 2, 16], []),
        ("Compare Luther on Augustine, grace and works with Calvin on the same.", [1, 2, 16], []),
        ("Compare where Luther agrees with Augustine and where Calvin agrees with Augustine.", [1, 2, 16], []),
        ("Compare what Luther says about how Augustine understood grace with how Calvin understood it.", [1, 2, 16], []),
        ("Compare Luther on grace and Augustine's view of free will with Calvin's", [1, 2, 16], []),
        ("What does Luther say about grace, and Calvin about faith?", [1, 2, 16], []),
        ("Luther on grace, Calvin on faith, Aquinas on hope", [1, 2, 6, 16], []),
        ("Luther on Augustine, Calvin on Aquinas", [1, 2, 16], []),
        ("Luther on Augustine, Aquinas and grace", [1, 2], []),
        ("What did Luther say about Zwingli, Calvin and grace?", [1, 2], []),
    ] as [(String, Set<Int>, Set<Int>)])
    func aQuestionPutInOtherWordsAsksWhoeverItNames(question: String, sources: Set<Int>, traditions: Set<Int>) {
        let found = Self.shelf.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(Set(found.traditionIds) == traditions)
    }

    @Test(arguments: [
        // What the reader says to leave out.
        "Please don't include {A}'s view.",
        "Leave {A}'s view out.",
        "I don't want {A}'s opinion.",
        "Ignore {A}'s commentary.",
        "Skip {A}'s sermons.",
        "Not {A}'s view.",
        "No need for {A}'s take.",
        "Tell me without using {A}'s view.",
        "Could you please avoid {A}'s teaching?",
        "You already gave me {A}'s view.",
        "Do not quote {A}.",
        "I'm not interested in {A}'s position.",
        // What the reader says before asking.
        "{A}'s theology changed the Reformation.",
        "The pastor cited {A}'s view.",
        "My small group is reading {A}'s commentary on Galatians.",
        "I grew up with {A}'s teaching on baptism.",
        "{A}'s view of the Mass caused an uproar.",
        "{A}'s position on the Supper is well known.",
        "{A}'s view of women upset her.",
        "Many people quote {A}'s teaching on work.",
        "Have you read {A}'s sermon on prayer?",
        "Let me tell you, {A}'s writing is wild.",
        "I disagree with {A}'s view of marriage.",
        "{A}'s life fascinates me.",
    ], [
        "What does {B} say about grace?",
        "How does {B} explain grace?",
        "Summarise {B}'s view of grace.",
        "Did {B} write about grace?",
    ])
    func whoeverIsLeftOutOrOnlySpokenOfAnswersNothing(aside: String, question: String) {
        for (a, b, sources) in [("Luther", "Calvin", Set([16])), ("Augustine", "Luther", Set([1, 2]))] {
            let said = aside.replacingOccurrences(of: "{A}", with: a)
            let asked = question.replacingOccurrences(of: "{B}", with: b)
            for whole in [said + " " + asked, asked + " " + said] {
                let found = Self.shelf.recognise(whole)
                #expect(Set(found.sourceIds) == sources, "\(whole)")
                #expect(found.traditionIds.isEmpty, "\(whole)")
            }
        }
    }

    @Test(arguments: [
        ("Compare what Luther says about Augustine and how Augustine reads Paul with what Calvin says about him.",
         [1, 2, 16], []),
        ("Compare what Luther says about grace, and why Augustine influenced him, with what Calvin says about grace.",
         [1, 2, 16], []),
        ("Compare Luther's view of original sin and how Augustine shaped it with Calvin's view.",
         [1, 2, 16], []),
        ("Compare Luther on free will, and how Augustine argued it, with Calvin on free will.", [1, 2, 16], []),
        ("Compare how Aquinas orders the virtues and where Augustine differs with how Luther treats them.",
         [1, 2, 6], []),
        ("Compare Calvin's teaching on the law and how Aquinas divides it to Luther's teaching on the law.",
         [1, 2, 16], []),
        ("Compare what Luther says about grace and what Augustine says about it with what Calvin says about it.",
         [1, 2, 3, 4, 16], []),
        ("Compare how Calvin preached, how Augustine preached, and how Luther preached.", [1, 2, 3, 4, 16], []),
        ("How does what Luther says about Augustine compare with what Calvin says about Augustine?",
         [1, 2, 16], []),
        ("Which is stricter, Luther's view of divorce or Calvin's?", [1, 2, 16], []),
        ("Is Calvin's view of election the same as Augustine's?", [3, 4, 16], []),
        ("I want Augustine's view of war and Aquinas's view of war.", [3, 4, 6], []),
        ("Instead of Luther's view of grace, give me Calvin's.", [16], []),
        ("Instead of Luther's view, what do Catholics say about grace?", [], [1]),
        ("Summarize Calvin's view of grace, but leave out Luther's.", [16], []),
        ("Compare Luther and Calvin on grace. Leave out Augustine's view.", [1, 2, 16], []),
        ("Don't tell me what Luther says. What does Calvin say?", [16], []),
        ("Don't Luther and Calvin agree on grace?", [1, 2, 16], []),
        ("How did Augustine influence Calvin?", [3, 4, 16], []),
        ("How was Calvin influenced by Augustine?", [3, 4, 16], []),
        ("Was Luther right about Augustine? Explain Calvin's position too.", [1, 2, 16], []),
        ("Why did the Catholic Church excommunicate Luther?", [], [1]),
        ("Do Catholics accept Luther's view of faith?", [], [1]),
        ("How is Luther viewed by Catholics?", [], [1]),
        ("Catholic response to Luther", [], [1]),
        ("Does the Westminster Confession quote Calvin?", [7], []),
        ("How does the Council of Trent answer Luther?", [18], []),
        ("Was Luther right according to the Council of Trent?", [18], []),
        ("According to Catholics, why was Luther excommunicated?", [], [1]),
        ("Compare Augustine's Confessions with the Westminster Confession", [3, 4, 7], []),
    ] as [(String, Set<Int>, Set<Int>)])
    func whatASideIsAboutStaysInsideItAndAChurchCanBeAsked(
        question: String, sources: Set<Int>, traditions: Set<Int>
    ) {
        let found = Self.shelf.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(Set(found.traditionIds) == traditions)
    }

    @Test func aNameThatIsAlsoAPoliteWordIsStillAName() {
        let shelf = EntityRecogniser(
            sources: [
                .init(id: 1, title: "Grace", author: "Christopher Love"),
                .init(id: 2, title: "Utopia", author: "Thomas More"),
                .init(id: 3, title: "Institutes", author: "John Calvin"),
            ],
            traditions: []
        )
        #expect(shelf.recognise("I would like Christopher Love").sourceIds.sorted() == [1])
        #expect(shelf.recognise("I want to hear Thomas More on Calvin").sourceIds.sorted() == [2])
        #expect(shelf.recognise("Could you please help me?").sourceIds.isEmpty)
    }

    @Test func aTraditionOrAWorkAskedAboutAnAuthorSpeaksForItself() {
        let catholics = Self.shelf.recognise("What do Catholics say about Luther?")
        #expect(catholics.traditionIds == [1])
        #expect(catholics.sourceIds.isEmpty)
        #expect(!catholics.nameWords.contains("luther"))

        // All of a list is what they are asked about.
        let list = Self.shelf.recognise("What do Catholics say about Martin Luther and John Calvin?")
        #expect(list.traditionIds == [1])
        #expect(list.sourceIds.isEmpty)

        let trent = Self.shelf.recognise("What does the Council of Trent say about Luther?")
        #expect(trent.sourceIds == [18])
        #expect(trent.authors.isEmpty)

        let both = Self.shelf.recognise("What do Catholics teach about grace and what does Luther teach?")
        #expect(both.traditionIds == [1])
        #expect(both.authorSourceIds.sorted() == [1, 2])

        // Nothing here speaks but the author it asks.
        let luther = Self.shelf.recognise("On Catholic teaching about Mary, what did Luther say?")
        #expect(luther.traditionIds.isEmpty)
        #expect(luther.sourceIds.sorted() == [1, 2])
    }

    @Test(arguments: [
        "What is the law?",
        "Who was the rich young ruler?",
        "Why did Noah build the ark?",
        "What did Hannah pray for?",
        "What do other churches say?",
        "What did Moses say about divorce?",
        "What does law mean in Romans?",
        "What does the law teach about sin?",
    ])
    func anOrdinaryWordBringsNobodyInByItself(question: String) {
        #expect(Self.shelf.recognise(question).sourceIds.isEmpty)
    }

    @Test func aSurnameThatIsAWordStillNamesItsWriterWhereItIsAsked() {
        #expect(Self.shelf.recognise("What does Strong say about the atonement?").sourceIds == [17])
        #expect(Self.shelf.recognise("What did Moses of Chorene write?").authors == ["Moses of Chorene"])
    }

    @Test func aWordThatIsOnlySometimesANameKeepsNobodyOut() {
        // "Other" is in the Missouri Synod's name, "Lutheran" is a tradition.
        let other = Self.shelf.recognise("What do other Catholic writers say?")
        #expect(other.traditionIds == [1])
        #expect(other.authors.isEmpty)
        let lutheran = Self.shelf.recognise("What does the Lutheran church teach?")
        #expect(lutheran.traditionIds == [2])
        #expect(lutheran.authors.isEmpty)
        #expect(Self.shelf.recognise("What is the law?").authors.isEmpty)
    }

    @Test func traditionNamedAdjectivally() {
        let result = recogniser.recognise("What are the differences between Catholic and Lutheran beliefs?")
        #expect(result.traditionIds == [1, 2])
        #expect(result.labels == ["Catholic", "Lutheran"])
    }

    @Test func calvinistIsReformed() {
        #expect(recogniser.recognise("Calvinist predestination").traditionIds == [3])
    }

    @Test(arguments: [false, true])
    func sharedWordGoesToShortestNameWhateverTheRowOrder(reversed: Bool) {
        // SQLite once returned these alphabetically, and the last row to claim
        // a word kept it: "catholic" meant Polish National Catholic.
        let rows: [EntityRecogniser.TraditionRow] = [
            .init(id: 2, name: "Catholic"),
            .init(id: 3, name: "Eastern Orthodox"),
            .init(id: 4, name: "Oriental Orthodox"),
            .init(id: 18, name: "Eastern Catholic"),
            .init(id: 28, name: "Polish National Catholic"),
        ]
        let r = EntityRecogniser(sources: [], traditions: reversed ? rows.reversed() : rows)
        #expect(r.recognise("Catholic teaching").traditionIds == [2])
        #expect(r.recognise("Roman Catholics").traditionIds == [2])
        #expect(r.recognise("Eastern icons").traditionIds == [3])
        #expect(r.recognise("Orthodox icons").traditionIds == [3])
        // A name given in full is that tradition, not its words separately.
        #expect(r.recognise("Oriental Orthodox").traditionIds == [4])
        #expect(r.recognise("Eastern Catholic rites").traditionIds == [18])
        #expect(r.recognise("Polish National Catholic").traditionIds == [28])
    }

    @Test func authorScopesToEverythingTheyWrote() {
        let result = recogniser.recognise("What did Augustine say about grace?")
        #expect(result.sourceIds == [1, 2, 3, 4, 5, 6])
        #expect(result.labels == ["Augustine of Hippo"])
    }

    @Test func authorByDistinctiveSurname() {
        #expect(recogniser.recognise("What does Chrysostom say about wealth?").sourceIds == [13, 14])
    }

    @Test func sharedForenameScopesNothing() {
        #expect(recogniser.recognise("what did John teach").isEmpty)
    }

    @Test func workNamedInFull() {
        let result = recogniser.recognise("What topics were covered at the Council of Trent?")
        #expect(result.sourceIds.contains(10))
        #expect(result.labels.contains("Council of Trent"))
    }

    @Test func longTitleFromDistinctiveTokenPlusOneMore() {
        let long = EntityRecogniser(
            sources: [
                .init(id: 30, title: "The Canons and Decrees of the Council of Trent", author: nil),
                .init(id: 31, title: "Twelve Topics on the Faith", author: nil),
            ],
            traditions: []
        )
        #expect(long.recognise("What did the Council of Trent decree about justification?")
            .sourceIds.contains(30))
        // Still must not fire on one ordinary token.
        #expect(long.recognise("What topics matter most?").sourceIds.isEmpty)
    }

    @Test func multiWordConfessionTitles() {
        #expect(recogniser.recognise("the Heidelberg Catechism on the sacraments").sourceIds.contains(11))
        #expect(recogniser.recognise("what does the Belgic Confession say").sourceIds.contains(12))
    }

    @Test func topicalQuestionsDoNotScope() {
        #expect(recogniser.recognise("How is a person saved?").isEmpty)
        #expect(recogniser.recognise("What topics matter most?").isEmpty)
        #expect(!recogniser.recognise("What did Aquinas say about the Virgin Mary?").sourceIds.contains(21))
        // "Trinity" appears in six titles; the question is about the doctrine.
        #expect(recogniser.recognise("Explain the doctrine of the Trinity").sourceIds.isEmpty)
        #expect(recogniser.recognise("Is the Son equal to the Father?").isEmpty)
        #expect(recogniser.recognise("").isEmpty)
    }

    @Test func authorAndWorkLabelsInOrder() {
        // Author scope first, then each named work, even one already in scope.
        let result = recogniser.recognise("Augustine On the Trinity, Book 1")
        #expect(result.sourceIds == [1, 2, 3, 4, 5, 6])
        #expect(result.labels.first == "Augustine of Hippo")
    }

    static let kjv = EntityRecogniser.SourceRow(
        id: 970, title: "The Holy Bible: King James Version", author: "Anonymous")
    static let bibles: [EntityRecogniser.SourceRow] = [
        kjv,
        .init(id: 1100, title: "The Holy Bible: World English Bible", author: "World English Bible"),
        .init(id: 1101, title: "The Holy Bible: American Standard Version", author: "American Standard Version"),
        .init(id: 1102, title: "The Holy Bible: Douay-Rheims (Challoner Revision)", author: "Richard Challoner"),
        .init(id: 1800, title: "The Holy Bible: Berean Standard Bible", author: "Berean Standard Bible"),
        .init(id: 1801, title: "The Holy Bible: Young's Literal Translation", author: "Robert Young"),
        .init(id: 1802, title: "The Holy Bible: Darby Translation", author: "John Nelson Darby"),
        .init(id: 1803, title: "The Holy Bible: Webster's Revision", author: "Noah Webster"),
        .init(id: 1804, title: "The Holy Bible: Geneva Bible (1599)", author: "Geneva Bible"),
    ]

    @Test(arguments: [
        "Why did Noah build the ark?",
        "What did God promise Noah?",
        "Where in the Bible is Noah?",
        "What should young people do?",
        "What does the Bible say to young people?",
        "What does the Bible say about the rich young ruler?",
        "Should we read the Bible as literal?",
        "What does the Bible teach about grace?",
        "What did Calvin do in Geneva?",
        "Did Robert write to John?",
        "Who was James, and which king killed him?",
        "Is the English Bible a good translation?",
        "What is the standard for an elder?",
    ])
    func ordinaryQuestionNamesNoBible(question: String) {
        for bible in Self.bibles {
            let one = EntityRecogniser(sources: [Self.kjv, bible], traditions: [])
            #expect(one.recognise(question).isEmpty)
        }
        #expect(EntityRecogniser(sources: Self.bibles, traditions: []).recognise(question).isEmpty)
    }

    @Test(arguments: [
        ("What does the King James Bible say about grace?", 970),
        ("faith in the World English Bible", 1100),
        ("the American Standard Version on hope", 1101),
        ("Tobit in the Douay-Rheims", 1102),
        ("What does the Berean Bible say about grace?", 1800),
        ("Romans 3 in Young's Literal Translation", 1801),
        ("Romans 3 in Young’s translation", 1801),
        ("How did Robert Young put John 1?", 1801),
        // Its words are spent, and don't name a "Letter to a Young Widow" too.
        ("How did Robert Young translate John 1?", 1801),
        ("What did Darby say about the church?", 1802),
        ("love in Darby's Bible", 1802),
        ("the John Nelson Darby translation", 1802),
        ("What did Noah Webster change?", 1803),
        ("What did Webster change?", 1803),
        ("Webster's Revision on marriage", 1803),
        ("What does the Geneva Bible say about bishops?", 1804),
    ])
    func bibleNamedByNameOrTranslator(question: String, id: Int) {
        // Shares a word with a translator's name.
        let letter = EntityRecogniser.SourceRow(id: 760, title: "Letter to a Young Widow", author: nil)
        let library = EntityRecogniser(sources: Self.bibles + [letter], traditions: [])
        #expect(library.recognise("What does the Letter to a Young Widow say?").sourceIds == [760])
        #expect(library.recognise(question).sourceIds == [id])
    }

    @Test func wordsThatNamedABibleAreNotSearchedFor() {
        let library = EntityRecogniser(sources: Self.bibles, traditions: [])
        #expect(library.recognise("What did Noah Webster say of the ark?").nameWords == ["noah", "webster"])
        #expect(library.recognise("the ark in Webster").nameWords == ["webster"])
        #expect(library.recognise("grace in the King James Bible").nameWords.isEmpty)
    }

    @Test func translatorWithOtherWorksIsStillTheirAuthor() {
        let library = EntityRecogniser(sources: Self.bibles + [
            .init(id: 5, title: "Synopsis", author: "John Nelson Darby"),
            .init(id: 6, title: "Sermons", author: "Daniel Webster"),
        ], traditions: [])
        #expect(Set(library.recognise("What did Darby say?").sourceIds) == [5, 1802])
        // Two Websters now, so the surname alone is the other one's.
        #expect(library.recognise("What did Webster say?").sourceIds == [6])
    }
}

@Suite("Query shaping")
struct QueryShapingTests {
    @Test func stopwordOnlyQueryKeepsWordsAndQuotesThem() {
        // `WHY* OR NOT*` was an FTS5 syntax error.
        #expect(QueryShaping.ftsMatchQuery("WHY NOT") == "\"WHY\"* OR \"NOT\"*")
        #expect(QueryShaping.ftsMatchQuery("What of \"faith alone\" (sola)?")
            == "\"faith\"* OR \"alone\"* OR \"sola\"*")
    }

    @Test func keepsLettersFromAnyScript() {
        #expect(QueryShaping.ftsMatchQuery("Küng") == "\"Küng\"*")
        #expect(QueryShaping.ftsMatchQuery("Νίκαια") == "\"Νίκαια\"*")
        #expect(QueryShaping.ftsMatchQuery("") == "")
        #expect(QueryShaping.ftsMatchQuery("a of  ?") == "")
    }

    @Test func escapesLikeWildcards() {
        #expect(QueryShaping.escapeLike("100%") == #"100\%"#)
        #expect(QueryShaping.escapeLike("__init__") == #"\_\_init\_\_"#)
        #expect(QueryShaping.escapeLike(#"a\b"#) == #"a\\b"#)
    }

    @Test func tagsMatchWholeWordsOnly() {
        for query in ["hello there", "a sincere question", "evangelical theology",
                      "that was a massive council", "it fell into disgrace", "what should I read next"] {
            #expect(QueryShaping.extractTags(query).isEmpty, "\(query)")
        }
        #expect(QueryShaping.extractTags("our sins") == ["sin"])
        #expect(QueryShaping.extractTags("THE TRINITY") == ["trinity"])
        #expect(QueryShaping.extractTags("is communion the same as the eucharist") == ["eucharist", "sacraments"])
        #expect(QueryShaping.extractTags("what is soteriology") == ["salvation"])
        // ASCII word boundaries, as in a non-Unicode Dart RegExp: "é" is not
        // a word character.
        #expect(QueryShaping.extractTags("siné") == ["sin"])
    }

    @Test func everyMappedSlugIsInTheVocabulary() {
        for (_, slugs) in QueryShaping.tagSynonyms {
            #expect(slugs.allSatisfy(QueryShaping.tagSlugs.contains))
        }
    }
}

@Suite("Hybrid ranker")
struct HybridRankerTests {
    @Test func agreementPromotesAndDuplicatesCountOnce() {
        #expect(HybridRanker.fuse(lexical: [1, 2, 2], semantic: [2, 3]) == [2, 1, 3])
        // Exact ties break by ascending id.
        #expect(HybridRanker.fuse(lexical: [9], semantic: [4]) == [4, 9])
        #expect(HybridRanker.fuse(lexical: [1, 2, 3], semantic: [], limit: 2) == [1, 2])
    }

    @Test func proximityLiftsAPassageTheOrRankingAlsoFound() {
        // The paraphrase case: 20 is fourth by bm25, and the only passage
        // holding two of the question's words together.
        #expect(HybridRanker.fuse(lexical: [10, 11, 12, 20], semantic: [30, 31], proximity: [20]).first == 20)
        // Alone, it counts half as much as another engine.
        #expect(HybridRanker.fuse(lexical: [], semantic: [9], proximity: [1]) == [9, 1])
    }

    struct Result: Equatable {
        let source: String
        let tradition: String
    }

    func diversify(_ input: [Result], limit: Int = 6) -> [Result] {
        HybridRanker.diversify(input, sourceOf: \.source, traditionOf: \.tradition, limit: limit)
    }

    @Test func letsMinorityTraditionThrough() {
        let ranked = (0..<10).map { Result(source: "Augustine \($0)", tradition: "Early Church") }
            + [Result(source: "Heidelberg", tradition: "Reformed")]
        let result = diversify(ranked)
        #expect(result.count == 6)
        #expect(result.map(\.tradition).contains("Reformed"))
    }

    @Test func stopsOneSourceMonopolising() {
        let ranked = Array(repeating: Result(source: "City of God", tradition: "Early Church"), count: 8)
            + [Result(source: "Confessions", tradition: "Early Church"),
               Result(source: "Heidelberg", tradition: "Reformed")]
        let result = diversify(ranked)
        #expect(Set(result.map(\.source)).count > 1)
        #expect(result.map(\.source).contains("Heidelberg"))
    }

    @Test func refillsAndPreservesOrder() {
        #expect(diversify(Array(repeating: Result(source: "Only", tradition: "X"), count: 6)).count == 6)
        let varied = [Result(source: "A", tradition: "1"), Result(source: "B", tradition: "2"),
                      Result(source: "C", tradition: "3"), Result(source: "D", tradition: "4")]
        #expect(diversify(varied, limit: 4) == varied)
        #expect(diversify([]).isEmpty)
    }
}
