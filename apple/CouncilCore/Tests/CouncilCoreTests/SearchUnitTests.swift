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
                // "Luther's view of grace and Augustine's view of free will with
                // Calvin's" is as good as three sides.
                let isPossessive = ["{A}'s view of", "{A}’s view of", "{A}'s teaching on", "{A}'s use of"]
                    .contains { shape.contains($0) }
                let isThree = isPossessive && topic == "grace and Augustine's view of free will"
                let sides: Set<Int> = isThree ? [1, 2, 3, 4, 16] : [1, 2, 16]
                let question = shape
                    .replacingOccurrences(of: "{A}", with: a)
                    .replacingOccurrences(of: "{B}", with: b)
                    .replacingOccurrences(of: "{T}", with: topic)
                let found = Self.shelf.recognise(question)
                #expect(Set(found.sourceIds) == sides, "\(question)")
                #expect(Set(found.authorSourceIds) == sides, "\(question)")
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
        ("What did Luther say about grace versus Catholic teaching? Explain it simply.", [1, 2], [1]),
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
        "What did {a} and {b} teach about grace?",
        "What do {a} and {b} believe about baptism?",
        "How did {a} and {b} disagree on justification?",
        "How do {a} and {b} view good works?",
        "Where do {a} and {b} agree?",
        "Do {a} and {b} agree on baptism?",
        "Why did {a} and {b} disagree?",
        "Compare {a} and {b} on grace.",
        "Compare {a} with {b} on grace.",
        "Compare what {a} and {b} say about grace.",
        "What is the difference between {a} and {b} on grace?",
        "Explain what {a} and {b} teach about grace.",
        "What do both {a} and {b} say about sin?",
        "Summarise {a} and {b} on the Lord's Supper.",
        "{a} and {b} on baptism",
        "{a} versus {b} on justification",
        "How does {a} differ from {b} on grace?",
        "According to {a} and {b}, what is grace?",
        "What did {a} teach about grace, and what did {b} teach?",
        "What does {a} say about grace? And {b}?",
        "Who was right about justification, {a} or {b}?",
        "What did {a} or {b} teach about purgatory?",
        "Show me passages from {a} and {b} on hope.",
        "What did {a}, {b} and Aquinas teach about communion?",
    ], [
        "the Catholic Church", "Catholics", "the Council of Trent", "the Westminster Confession",
    ])
    func somebodyJoinedToAChurchACouncilOrAConfessionAnswersToo(shape: String, source: String) {
        let own: Set<Int> = source.hasSuffix("Trent") ? [18] : source.hasSuffix("Confession") ? [7] : []
        for (person, theirs) in [("Luther", Set([1, 2])), ("Martin Luther", Set([1, 2])), ("Calvin", Set([16]))] {
            for (a, b) in [(source, person), (person, source)] {
                let question = shape.replacingOccurrences(of: "{a}", with: a)
                    .replacingOccurrences(of: "{b}", with: b)
                let found = Self.shelf.recognise(question)
                let other: Set<Int> = shape.contains("Aquinas") ? [6] : []
                #expect(Set(found.sourceIds) == own.union(theirs).union(other), "\(question)")
                #expect(found.traditionIds == (own.isEmpty ? [1] : []), "\(question)")
            }
        }
    }

    @Test(arguments: [
        ("What did Luther say about justification by faith versus Catholic teaching?", [1, 2], [1]),
        ("What did Luther say about the gospel versus the Catholic tradition?", [1, 2], [1]),
        ("What did Luther say about how grace differs from Catholic teaching?", [1, 2], [1]),
        ("Luther on grace versus the Catholic church", [1, 2], [1]),
        ("What did Luther teach about grace versus the Westminster Confession?", [1, 2, 7], []),
        ("What does Luther say about grace compared with Augustine?", [1, 2, 3, 4], []),
    ] as [(String, Set<Int>, Set<Int>)])
    func aTopicSetAgainstSomebodyTakesThemInAsWell(question: String, sources: Set<Int>, traditions: Set<Int>) {
        let found = Self.shelf.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(Set(found.traditionIds) == traditions)
    }

    /// Ways to ask for more than Luther.
    static let more: [String] = [
        "Don't just quote Luther",
        "Don't only quote Luther",
        "Don't only ask Luther",
        "Do not just quote Luther",
        "Do not only use Luther",
        "Please don't just quote Luther",
        "Please do not only quote Luther",
        "Don't merely quote Luther",
        "Don't simply quote Luther",
        "Don't solely quote Luther",
        "Don't quote only Luther",
        "Don't quote just Luther",
        "Don't quote Luther only",
        "Don't quote Luther alone",
        "Don't rely on Luther alone",
        "Don't rely only on Luther",
        "Don't stop at Luther",
        "Don't stop with Luther",
        "Don't limit it to Luther",
        "Don't limit yourself to Luther",
        "Don't restrict it to Luther",
        "Don't confine yourself to Luther",
        "Don't stick to Luther",
        "Don't end with Luther",
        "Don't leave Luther out",
        "Don't leave out Luther",
        "Don't forget Luther",
        "Don't skip Luther",
        "Don't ignore Luther",
        "Don't omit Luther",
        "Please don't exclude Luther",
        "Do not drop Luther",
        "Can we not just quote Luther",
        "Can you not just quote Luther?",
        "Could you not only use Luther?",
        "Can we not stop at Luther?",
        "Let's not just quote Luther",
        "Let's not stop at Luther",
        "I don't just want Luther",
        "I don't want only Luther",
        "I don't want just Luther's view",
        "I don't only want Luther's view",
        "Not just Luther",
        "Not only Luther",
        "Not Luther alone",
        "Not Luther only",
        "Not merely Luther",
        "No, not just Luther",
        "Never just quote Luther",
        "Stop just quoting Luther",
        "Stop quoting only Luther",
        "You don't need to stick to Luther",
        "It shouldn't be only Luther",
        "This isn't just about Luther",
        "Don't just give me Luther's view",
        "Don't give me Luther's view only",
        "Don't just tell me what Luther says",
        "Go beyond Luther",
        "More than Luther, please",
        "More than just Luther",
        "Look beyond Luther",
        "Don't let it be all Luther",
        "Use more than Luther",
        "Don't use Luther exclusively",
        "Don't use nothing but Luther",
    ]

    /// Ways to ask for an answer without him.
    static let without: [String] = [
        "Don't quote Luther",
        "Do not quote Luther",
        "Please don't quote Luther",
        "Don't use Luther",
        "Don't ask Luther",
        "Don't include Luther's view",
        "Can we not quote Luther",
        "Can you not quote Luther?",
        "Let's not use Luther",
        "Let's not include Luther",
        "I don't want Luther",
        "I don't want Luther's view",
        "Just don't quote Luther",
        "Only don't quote Luther",
        "Please just don't use Luther",
        "Simply leave Luther out",
        "Just leave Luther out",
        "Just skip Luther",
        "Not Luther",
        "Never quote Luther",
        "Stop quoting Luther",
        "No Luther",
        "No more Luther",
        "Leave Luther out",
        "Forget Luther",
        "Ignore Luther",
        "Skip Luther",
        "Don't bring up Luther at all",
        "Don't quote Luther again",
        "Don't even quote Luther",
        "Don't bother with Luther",
        "Don't mention Luther",
        "Don't just now quote Luther",
    ]

    @Test(arguments: EntityRecogniserTests.more + EntityRecogniserTests.without)
    func notOnlySomebodyIsNotWithoutThem(saying: String) {
        let isMore = Self.more.contains(saying)
        let sources: Set<Int> = isMore ? [1, 2, 16] : [16]
        let isQuestion = saying.hasSuffix("?")
        let stop = isQuestion ? "" : "."
        var questions = [
            "\(saying)\(stop) What does Calvin say about grace?",
            "\(saying)\(isQuestion ? "" : ";") include Calvin on grace.",
            "\(saying)\(stop) Ask Calvin too.",
            "What does Calvin say about grace? \(saying)\(stop)",
        ]
        // Beside a comma it is one sentence, that may take in one more.
        if isMore, !isQuestion { questions.append("\(saying), include Calvin on grace.") }
        for question in questions {
            for typed in [question, question.replacingOccurrences(of: "'", with: "’")] {
                let found = Self.shelf.recognise(typed)
                #expect(Set(found.sourceIds) == sources, "\(typed)")
                #expect(Set(found.authorSourceIds) == sources, "\(typed)")
            }
        }
    }

    /// Questions, each after the ids of whose works answer it and of the
    /// traditions that do.
    static let asked: [String] = [
        "1 2 16||You keep quoting Luther. I want Calvin too, not just Luther.",
        "1 2 16||Don't make it only about Luther. What does Calvin say?",
        "1 2 16||I'd rather not hear only from Luther; what does Calvin say about grace?",
        "1 2 16||We can't only read Luther. What does Calvin say about grace?",
        "1 2 16||Please don't focus only on Luther. Calvin on grace?",
        "1 2 16||Don't focus solely on Luther; add Calvin.",
        "1 2 16||Don't just summarise Luther. Summarise Calvin as well.",
        "1 2 16||Don't use Luther by himself; bring in Calvin.",
        "1 2 16||Don't use Luther on his own; bring in Calvin.",
        "1 2 16||Could you quote more people than just Luther? Calvin on grace, say.",
        "1 2 16||Isn't there more than Luther? Show me Calvin.",
        "1 2 16||There must be more than Luther here. Show me Calvin.",
        "1 2 16||Don't only cite Luther's catechism; cite Calvin's too.",
        "1 2|1|Don't just cite the Catholic Church. What does Luther say?",
        "7 16||Don't only use the Westminster Confession; what does Calvin say?",
        "1 2 18||Don't stop at the Council of Trent. What does Luther say on merit?",
        "1 2 6 16||Don't just quote Luther and Calvin; include Aquinas on grace.",
        "1 2 6 16||Don't only ask Luther or Calvin. Ask Aquinas too.",
        "1 2 6 16||Don't just quote Luther on grace; quote Calvin on grace and Aquinas on grace.",
        "16||What does Calvin say about grace? And don't just quote Calvin.",
        "1 2 16||What does Luther say about grace? Don't just give his view; what about Calvin?",
        "1 2 16||Luther alone won't do; include Calvin on grace.",
        "1 2 16||Include Calvin on grace, and don't just quote Luther.",
        "1 2 16||Explain grace from Calvin but don't leave out Luther.",
        "1 2 16||Explain grace from Calvin without leaving out Luther.",
        "1 2 16||Do not merely repeat Luther. What does Calvin add?",
        "16||Don't cite Luther. What does Calvin say about grace?",
        "16||Don't bring Luther into it; what does Calvin say about grace?",
        "16||Don't tell me about Luther. What does Calvin say about grace?",
        "16||I just don't want Luther. What does Calvin say about grace?",
        "16||I only want Calvin on grace. Don't quote Luther.",
        "16||Just Calvin on grace please. Don't quote Luther.",
        "16||Only quote Calvin on grace. Don't quote Luther.",
        "16||Don't quote Luther because he's not relevant. What does Calvin say?",
        "16||Don't quote Luther just yet. What does Calvin say?",
        "16||We don't need Luther. What does Calvin say about grace?",
        "16||I'm not asking about Luther. What does Calvin say about grace?",
        "16||Stop using Luther; what does Calvin say about grace?",
        "16||Can't you stop quoting Luther? What does Calvin say about grace?",
        "16||Enough Luther. What does Calvin say about grace?",
        "16||Enough of Luther. What does Calvin say about grace?",
        "16||Don't rely on Luther. What does Calvin say about grace?",
        "16||Don't explain it with Luther; use Calvin.",
        "16||Explain Calvin on grace and don't quote Luther.",
        "16||Explain Calvin on grace without Luther.",
        "16||Explain Calvin on grace without quoting Luther.",
        "16||My pastor doesn't just quote Luther. What does Calvin say about grace?",
        "16||My pastor only quotes Luther. What does Calvin say about grace?",
        "16||Don't quote Luther or Aquinas. What does Calvin say about grace?",
        "16||Not Luther, only Calvin: what is grace?",
        "1 2|1|What did the Catholic Church and Luther teach about grace?",
        "1 2|1|What did the Catholic Church and Luther say about grace?",
        "1 2|1|How did the Catholic Church and Luther disagree on justification?",
        "16|1|How do the Catholic Church and Calvin differ on grace?",
        "1 2|1|What did Luther and the Catholic Church teach about grace?",
        "1 2 6 16||Compare what Luther says about grace and how Calvin views faith with what Aquinas says about hope.",
        "1 2 6 16||Compare how Luther explains grace and what Calvin says about grace, with what Aquinas says.",
        "1 2 6 16||Compare where Luther sees grace and why Calvin believes it with what Aquinas writes about it.",
        "1 2 6 16||Compare what Luther says about grace, how Calvin views faith, and what Aquinas says about hope.",
        "3 4 6||In simple terms explain Augustine’s view of the soul. What about Aquinas?",
        "3 4 6||In simple terms, explain Augustine’s view of the soul. What about Aquinas?",
        "1 2 16||In brief explain Luther’s view on grace. What about Calvin?",
        "1 2 16||Start with Luther’s view of grace. Then Calvin’s.",
        "1 2 16||In a few words give me Luther’s view of grace. What does Calvin say?",
        "1 2 16||Keep it simple and explain Luther’s view of grace. What about Calvin?",
        "1 2 16||Read Luther’s view of grace to me. And Calvin?",
        "1 2 16||Luther’s view of free will. What does Calvin teach on grace?",
        "1 2 16||Luther’s view of predestination. What does Calvin teach on grace?",
        "1 2 16||Luther’s position on predestination. What does Calvin teach on grace?",
        "1 2 16||Luther’s view of free will. Calvin’s view of grace.",
        "16||What does Calvin say about grace? Let’s leave Luther’s view out.",
        "16||What does Calvin say about grace? Can we dispense with Luther’s view?",
        "16||What does Calvin say about grace? Please skip Luther’s view.",
        "16||What does Calvin say about grace? Could you leave Luther out?",
        "16||What does Calvin say about grace? Please don’t include Luther’s view.",
        "16||Luther’s theology changed the Reformation. What does Calvin teach?",
        "16||The pastor cited Luther’s view. What does Calvin say?",
        "1 2 16||Compare what Luther says about Augustine and how Augustine reads Paul with what Calvin says about him.",
        "1 2 16||Compare what Luther says about grace, and why Augustine influenced him, with what Calvin says about grace.",
        "1 2 3 4 16||Compare what Luther says about grace and what Augustine says about it with what Calvin says about it.",
        "3 4|1|What did Augustine and the Catholic Church teach about original sin?",
        "1 2 18||Where did the Council of Trent and Luther part ways?",
        "18||How did the Council of Trent answer Luther?",
        "7 16||What do the Westminster Confession and Calvin say about assurance?",
        "7 16||Is Calvin or the Westminster Confession stricter on the Sabbath?",
        "1 2|1|Did Luther or the Catholic Church first use that phrase?",
        "1 2|1|Explain the Catholic Church's and Luther's views of penance.",
        "1 2|1|Explain Luther's and the Catholic Church's views of penance.",
        "1 2|1|Why couldn't Luther and the Catholic Church agree?",
        "1 2|1|Why couldn't the Catholic Church and Luther agree?",
        "|1|Did the Catholic Church condemn Luther?",
        "1 2||How did Rome and Luther differ?",
        "1 2 16|1|What have the Catholic Church, Luther and Calvin said about Mary?",
        "1 2 3 4 16||Compare how Luther prays and why Calvin fasts with what Augustine says about both.",
        "1 2 6 16||Compare Luther's view of grace and how Calvin views faith with what Aquinas says about hope.",
        "1 2 6 16||Compare what Luther says about grace, and why Calvin disagrees, with what Aquinas says.",
        "1 2 16||Tell me how Luther explains faith and where Calvin goes further.",
        "1 2 16||Explain why Luther rejected indulgences and how Calvin treated them.",
        "1 2 3 4 6||Show how Augustine defines love, how Aquinas builds on it, and what Luther changes.",
        "1 2 3 4 16||Contrast how Calvin reads Romans 9 with how Luther and Augustine read it.",
        "1 2 16||Compare when Luther fasted and how Calvin fasted.",
        "1 2 6||Set out what Luther taught on vows and whether Aquinas would agree.",
        "1 2 3 4 16||Compare Luther on prayer, Calvin on fasting and how Augustine did both.",
        "1 2 16||In plain English explain Calvin's view of providence. What about Luther?",
        "1 2 6||For a school essay give me Luther's view of works. And Aquinas?",
        "3 4 6||Begin with Augustine's view of time. Then Aquinas's.",
        "1 2 16||Keep it short and tell me Luther's view of music. What did Calvin say?",
        "1 2 16||Without jargon explain Luther's view of faith. And Calvin's?",
        "1 2 16||Unpick Calvin's argument about idols. What does Luther say?",
        "1 2 6||As simply as you can explain Aquinas's view of law. And Luther's?",
        "1 2 16||To start with, Luther's view of baptism. What did Calvin teach?",
        "1 2 3 4||In your own words describe Luther's view of prayer. What about Augustine?",
        "1 2 16||In two sentences sum up Calvin's teaching on work. Does Luther agree?",
        "1 2 6||Luther's stance on usury. What does Aquinas say?",
        "1 2 16||Calvin's idea of free will. How does Luther see it?",
        "3 4 6||Augustine's take on lying. Aquinas's take on lying.",
        "1 2 16||Luther's hymns. Calvin's psalms.",
        "3 4 6||Aquinas on angels. What does Augustine teach about them?",
        "1 2 3 4||Luther's position on the free will debate. Now Augustine's.",
        "1 2 16||Calvin's use of the law. What did Luther write?",
        "1 2|1|Luther's belief about purgatory. What do Catholics say?",
        "1 2 16||Calvin's doctrine of the will. Is Luther's the same?",
        "1 2 3 4||Luther's thoughts on marriage. What would Augustine say?",
        "6||What does Aquinas say about fasting? Let's skip Luther for now.",
        "6||What does Aquinas say about fasting? Let's not bring Luther's view into it.",
        "6||What does Aquinas say about fasting? Can we leave Luther aside?",
        "6||What does Aquinas say about fasting? We can do without Luther's view.",
        "6||What does Aquinas say about fasting? I'd rather not hear Luther's view.",
        "6||What does Aquinas say about fasting? Keep Luther out of it.",
        "6||What does Aquinas say about fasting? Luther's view isn't needed.",
        "6||What does Aquinas say about fasting? No quotes from Luther.",
        "6||What does Aquinas say about fasting? Set Luther aside.",
        "6||What does Aquinas say about fasting, leaving Luther out of it?",
        "6||What does Aquinas say about fasting? Luther can wait.",
        "6||What does Aquinas say about fasting? Put Luther's view to one side.",
        "16||My sister thinks Luther's view is harsh. What does Calvin say about mercy?",
        "16||We sang Luther's hymn today. What does Calvin say about music?",
        "16||Luther's Bible shaped German. What does Calvin say about translation?",
        "6||Last night I finished Augustine's Confessions. What does Aquinas say about memory?",
        "1 2||Our church follows Calvin's order of worship. What did Luther say about worship?",
        "3 4||The film about Luther's life was good. What does Augustine say about courage?",
        "16||Having read Luther's sermon, what does Calvin say about it?",
        "6||I agree with Luther's view of faith. What does Aquinas say about faith?",
        "16||Luther's opponents were many. What did Calvin say about enemies?",
        "1 2||Somebody told me Calvin's view was strict. What did Luther teach about dancing?",
        "1 2||What did Luther think of Aquinas?",
        "16||Did Calvin ever quote Augustine?",
        "3 4||What does Augustine say about Paul's thorn?",
        "16||How did Calvin use Augustine's writings?",
        "1 2||What was Luther's opinion of Aquinas?",
        "16||What is Calvin's reply to the Council of Trent?",
        "1 2||What did Luther write to Erasmus?",
        "1 2||What did Luther say against the pope?",
        "1 2||Does Luther mention Aquinas in his sermons?",
        "16||What does Calvin say in answer to Luther about communion?",
        "16||Which passages of Augustine does Calvin quote?",
        "6||What did Aquinas teach about Augustine's doctrine of grace?",
        "|1|Has the Catholic Church changed its view of Luther?",
        "1 2||What would Luther say to Aquinas about merit?",
        "1 2 18||Between Luther and the Council of Trent, who had the better argument on works?",
        "1 2|1|Give me the Catholic Church's position on indulgences and Luther's response.",
        "1 2|1|Give me Luther's response to indulgences and the Catholic Church's position.",
        "16 18||What did both the Council of Trent and Calvin mean by grace?",
        "3 4|1|Would the Catholic Church and Augustine give the same answer on original sin?",
        "1 2 7||Contrast the Westminster Confession and Luther on law and gospel.",
        "1 2 7||Contrast Luther and the Westminster Confession on law and gospel.",
        "1 2 16||Put Luther and Calvin side by side on the Lord's Supper.",
        "1 2 6||Is there anything Luther and Aquinas agree on?",
        "3 4 16||Explain predestination the way Calvin does, then the way Augustine does.",
        "1 2 6||How does Aquinas prove God exists, and would Luther accept that?",
        "1 2 16||Did Luther believe in purgatory, and did Calvin?",
        "1 2 16||What does Luther say about prayer and how is that different from Calvin?",
        "3 4 6||What does Augustine say about evil, and where does Aquinas pick it up?",
        "1 2 16||Outline Calvin's teaching on election, noting where Luther differs.",
        "1 2 3 4||List three things Augustine says about grace and three things Luther says about it.",
        "1 2 16||Tell me Luther's best argument for infant baptism and Calvin's.",
        "3 4 16||Summarise Augustine's City of God. How would Calvin respond?",
        "1 2 16||Summarise what Luther says about marriage, and add what Calvin says.",
        "1 2||Describe Luther's conversion. How does he describe it himself?",
        "1 2 16||What is grace? Use Luther and Calvin.",
        "3 4||What is grace? Answer from Augustine.",
        "1 2 6||What is grace? I want to hear from Aquinas and Luther.",
        "1 2 16||I want both Luther's and Calvin's views on images.",
        "1 2 16||I'm writing about Luther and Calvin. What do they say about law?",
        "6||I'm studying Aquinas. What does he say about virtue?",
        "3 4||Tell me about Augustine. What did he believe about time?",
        "1 2 16||Luther and Calvin both wrote on Romans. What do they say about chapter 9?",
        "3 4 6||Augustine or Aquinas: who says more about angels?",
        "1 2||Luther. What did he say about death?",
        "1 2 3 4 16||Calvin, Luther, Augustine: how do they read Genesis 1?",
        "16||Can you find where Calvin talks about Augustine?",
        "6||Where does Aquinas talk about Augustine's view of lying?",
        "1 2 6||How do Luther's and Aquinas's ideas of faith relate?",
        "1 2 16||Does what Calvin says about providence fit with what Luther says?",
        "16||What would Calvin make of Aquinas's proofs?",
        "1 2||How did Luther respond to Aquinas on transubstantiation?",
        "3 4 16||What does Calvin's commentary say about Romans 5? Does Augustine's reading differ?",
        "1 2 6||Quote Luther on faith. Quote Aquinas on faith.",
        "1 2 3 4||First tell me what Luther says about hope, then what Augustine says.",
        "1 2 16||On the question of images, did Luther and Calvin see eye to eye?",
        "16||Why does Calvin reject the Catholic view of the Mass?",
        "1 2||Why did Luther leave the Catholic Church?",
        "|1|Does the Catholic Church accept Augustine's view of predestination?",
        "|1|What do Catholics make of Luther today?",
        "18||How does the Council of Trent respond to Calvin on justification?",
        "1 2 3 4 16||What do Luther and Augustine have in common with Calvin?",
        "3 4 6||Who explains the Trinity better, Augustine or Aquinas?",
        "1 2 16||Which of Luther or Calvin says more about assurance?",
        "1 2||Luther said we are beggars. What did he mean?",
        "16||Calvin called the heart an idol factory. Where?",
        "3 4||\"Our heart is restless\" - is that Augustine?",
        "6||What about Aquinas?",
        "6||Aquinas",
        "1 2 16||Luther and Calvin",
        "1 2 16||luther vs calvin predestination",
        "1 2 6 16||luther calvin aquinas on free will",
        "3 4||augustine grace",
        "16||calvin institutes prayer",
        "1 2||what luther thinks about calvin",
        "3 4 6||aquinas view on lying vs augustine",
        "1 2|1|catholic vs luther on justification",
        "1 2 16||difference luther calvin communion",
        "1 2|1|What do Catholics and Luther mean by the word faith?",
        "16 18||Where does the Council of Trent part from Calvin?",
        "1 2 18||How far apart are Luther and the Council of Trent on merit?",
        "3 4 18||Did Augustine or the Council of Trent say more about concupiscence?",
        "6 7||What would the Westminster Confession and Aquinas say about the Trinity?",
        "1 2|1|Have Luther and Catholics ever agreed about confession?",
        "16|1|Could the Catholic Church and Calvin have reconciled?",
        "1 2 18||Which came first, Luther's view of the Mass or the Council of Trent's?",
        "16|1|I'd like to compare the Catholic Church with Calvin on saints.",
        "3 4 7||Help me see where the Westminster Confession and Augustine overlap on grace.",
        "7 16||How do Calvin and the Westminster Confession treat the law?",
        "6 18||What did Aquinas and the Council of Trent say about penance?",
        "1 2|1|Tell me about the quarrel between Luther and the Catholic Church.",
        "1 2 6 16||Compare how Luther reads James, what Calvin makes of it, and where Aquinas lands.",
        "1 2 6||What does Luther say on vows, what does Aquinas say, and who is right?",
        "1 2 6 16||Compare why Luther hated relics and where Calvin mocked them with how Aquinas defended them.",
        "3 4 6 16||Compare Augustine's idea of time and how Aquinas uses time with what Calvin says about eternity.",
        "1 2 3 4 16||Show me Luther, Calvin and Augustine on the Psalms.",
        "1 2 3 4 16||Compare what Augustine wrote about marriage and what Luther preached about it with Calvin.",
        "1 2 3 4 6 16||What do Luther, Calvin, Augustine and Aquinas each say about anger?",
        "1 2 6 16||Compare Luther and Calvin, then bring in Aquinas.",
        "1 2 3 4 16||Compare how Luther sings and how Calvin sings to how Augustine sings.",
        "1 2 16||In a paragraph describe Luther's view of angels. How about Calvin?",
        "3 4 6||In everyday words what did Aquinas mean by virtue? And Augustine?",
        "1 2 16||At a high level explain Calvin's view of the church. Compare Luther's.",
        "1 2 3 4||For my sermon explain Luther's view of Easter. Add Augustine's.",
        "6 16||Quickly run through Aquinas's five ways. What did Calvin think of proofs?",
        "3 4 6||Take me through Augustine's view of memory. What of Aquinas's?",
        "1 2 16||Just Luther's view of confession. And Calvin's.",
        "1 2 16||Back to Luther's view of vows. What did Calvin say?",
        "1 2 16||Luther's reading of Galatians. How did Calvin read it?",
        "1 2 16||Luther's reasons for rejecting purgatory. What are Calvin's?",
        "6 16||Calvin's prayer before study. Aquinas's prayer before study.",
        "1 2 16||What did Luther say about work? I also want Calvin's view.",
        "1 2 16||What did Luther say about work? Calvin too, please.",
        "1 2 6||What did Luther say about work? Include Aquinas.",
        "1 2 16||What did Luther say about work? Don't forget Calvin.",
        "1 2 16||What did Luther say about work? Not just Luther, Calvin as well.",
        "1 2||What did Luther say about work? I know what Calvin thinks.",
        "1 2||What did Luther say about work? Leave Calvin for another time.",
        "1 2||What did Luther say about work? No Calvin, please.",
        "1 2||What did Luther say about work, but not Calvin?",
        "1 2||What did Luther, not Calvin, say about work?",
        "1 2||What did Luther say about work? Please exclude anything by Calvin.",
        "1 2||What did Luther say about work? I don't need Calvin.",
        "1 2||What did Luther say about work? Do it without Calvin.",
        "1 2||Calvin was a lawyer first. What did Luther study?",
        "16||Luther died in 1546. What did Calvin say about death?",
        "3 4||I read that Luther liked beer. What does Augustine say about wine?",
        "3 4||Someone at work quoted Aquinas. What does Augustine say about work?",
        "16||The sermon was on Luther. What does Calvin say about sermons?",
        "1 2||We're reading Calvin this month. What does Luther say about reading Scripture?",
        "1 2||Augustine's mother prayed for him. What does Luther say about prayer for children?",
        "1 2||My pastor prefers Calvin's commentary. What does Luther say about Genesis 3?",
        "1 2||What did Luther think Paul meant by law?",
        "16||Why did Calvin write the Institutes?",
        "6||How does Aquinas answer the problem of evil?",
        "3 4||Does Augustine think babies are guilty?",
        "16||What does Calvin say about Luther's temper?",
        "1 2||How did Luther defend himself against the pope?",
        "6||What does Aquinas say about the Catholic Church?",
        "3 4||What did Augustine say to the Donatists?",
        "16||What does Calvin add to Augustine's account of sin?",
        "6||How is Aquinas's view of the soul different from Plato's?",
        "1 2||Does Luther agree with Paul about circumcision?",
        "16||What did Calvin say about the Council of Trent?",
        "1 2||What does Luther say about Augustine and Aquinas?",
        "1 2||Is it true that Luther threw an inkpot at the devil?",
        "16||Where does Calvin discuss Augustine and Luther on the Supper?",
        "18||How did the Council of Trent describe Luther?",
        "1 2||Explain to a child what Luther meant by grace.",
        "16||Please find Calvin on usury.",
        "1 2|1|Were the Catholic Church and Luther both wrong about vows?",
        "1 2 18||Weigh up Luther and the Council of Trent on faith alone.",
        "1 2|1|Give both sides: Luther and the Catholic Church on the papacy.",
        "1 2 3 4||Sketch how Augustine sees the will, and how Luther sharpens it.",
        "1 2 3 4||What did Luther preach on Christmas? What did Augustine preach?",
        "1 2 16||Whose view of the sacraments is stricter, Calvin’s or Luther’s?",
        "1 2 16||From Calvin’s sermons and Luther’s, what is prayer?",
        "1 2 16||Luther’s advice on doubt. Calvin’s too.",
        "1 2 16||Luther’s best lines on fear, and Calvin’s.",
        "3 4 6||I need Aquinas’s five ways explained. Then Augustine’s proof.",
        "1 2 16||Talk me through Calvin’s third use of the law. Is it in Luther?",
        "3 4 6||Augustine’s rule for monks. Did Aquinas keep it?",
        "1 2 16||Why does Calvin sound harsher than Luther on reprobation?",
        "1 2 16||Does Luther’s catechism teach what Calvin’s teaches?",
        "1 2 16||Explain how Luther, unlike Calvin, saw the bread.",
        "1 2 16||Calvin says the law has three uses. Does Luther say that too?",
        "1 2 3 4||What do Augustine’s Confessions and Luther’s letters show about guilt?",
        "1 2 3 4||Where do we see Luther borrow from Augustine?",
        "1 2 6||Can Aquinas’s view of nature live beside Luther’s view of sin?",
        "3 4 16||What do Calvin and, before him, Augustine say about election?",
        "1 2 16||What has Luther got to say about dying well, and has Calvin anything to add?",
        "3 4 6||Read me something by Augustine and something by Aquinas on joy.",
        "1 2 16||Two quotes please: one from Luther, one from Calvin.",
        "1 2 16||Between them, what do Luther and Calvin leave unanswered about hell?",
        "3 4 6||Short answer from Aquinas, long answer from Augustine: what is sin?",
        "16||What does Calvin teach on oaths? Never mind Luther.",
        "16||What does Calvin teach on oaths? Other than Luther, who agrees?",
        "16||What does Calvin teach on oaths? Luther isn’t relevant here.",
        "16||What does Calvin teach on oaths? This isn’t about Luther.",
        "16||Setting Luther aside, what does Calvin teach on oaths?",
        "16||What does Calvin teach on oaths? My professor only ever cites Luther.",
        "16||Everyone talks about Luther. What does Calvin teach on oaths?",
        "16||What does Calvin say about Luther’s marriage?",
        "16||What does Calvin think Augustine got wrong?",
        "1 2||What did Luther write in his letters to his wife?",
        "6||How did Aquinas interpret Augustine on the Trinity?",
        "1 2||Which psalm does Luther call his favourite?",
        "16||What is Calvin’s quarrel with the Council of Trent?",
        "3 4||In which book does Augustine confess stealing pears?",
        "16||How did Calvin’s view of Augustine change?",
        "3 4||Why did Augustine leave the Manichees?",
        "1 2 6||Help me understand why Luther rejected transubstantiation but Aquinas defended it",
        "1 2 6||Help me understand why Luther rejected transubstantiation and Aquinas defended it",
        "1 2 6||Why did Luther reject transubstantiation when Aquinas defended it?",
        "1 2 6||Why did Luther reject transubstantiation while Aquinas defended it?",
        "1 2 6||Why did Luther reject transubstantiation, whereas Aquinas defended it?",
        "6 16||Why does Calvin deny it if Aquinas affirms it?",
        "1 2 3 4||Why did Luther reject the Mass though Augustine accepted it?",
        "1 2 3 4||Why did Luther reject the Mass even though Augustine accepted it?",
        "1 2 6||Luther rejected transubstantiation but Aquinas defended it. Why?",
        "6||Luther rejected transubstantiation, but what did Aquinas say?",
        "1 2|1|Explain why Luther keeps two sacraments and the Catholic Church keeps seven",
        "1 2|1|Explain why Luther keeps two sacraments but the Catholic Church keeps seven",
        "1 2|1|Why does the Catholic Church have seven sacraments but Luther two?",
        "6 16||My pastor loves Calvin but I want to know what Aquinas says about grace",
        "6 16||My pastor loves Calvin and I want to know what Aquinas says about grace",
        "6 16||My pastor loves Calvin so I want to know what Aquinas says about grace",
        "1 2 16||I grew up on Luther but I'd like to see what Calvin says about baptism",
        "16||I grew up on Luther but what does Calvin say about baptism?",
        "1 2 16||I know Luther, tell me what Calvin says about baptism",
        "3 4 6||I usually read Augustine but now I'd like Aquinas's view of grace",
        "1 2 16||We are studying Luther and I need to know what Calvin taught about prayer",
        "1 2 16||We're studying Calvin in small group and I want to know how Luther reads Romans 9",
        "3 4 16||My friend is reading Calvin and asked me what Augustine says about sin",
        "1 2||I've read Luther on grace but not what Calvin says",
        "1 2 3 4||Everyone quotes Luther on this but what did Augustine actually teach?",
        "3 4||Calvin is famous for predestination but did Augustine teach it first?",
        "3 4 16||Calvin gets the credit for predestination but Augustine taught it first, right?",
        "1 2 16||Does Luther agree with Calvin but not Aquinas on grace?",
        "16||What does Calvin say about grace but not about Augustine?",
        "1 2 6||What does Luther teach about faith that Aquinas doesn't?",
        "1 2 3 4||What did Luther see in Paul that Augustine missed?",
        "3 4||What does Augustine say about nothing but grace?",
        "1 2 6||Luther thought reason was a whore but how did Aquinas view reason?",
        "1 2 16||What does Luther say about grace, but also Calvin?",
        "1 2 16||What does Luther say about grace but more importantly Calvin?",
        "3 4 16||Is Calvin's doctrine of election in Augustine?",
        "1 2 3 4||Is Luther's view of the Supper found in Augustine?",
        "3 4 16||Can I find Calvin's idea of election in Augustine?",
        "3 4 16||Is predestination in Augustine or did Calvin invent it?",
        "3 4 16||Did Augustine really teach that or did Calvin make it up?",
        "16||What did Calvin say about Augustine but in simple words?",
        "1 2||Why did Luther admire Augustine but attack Aquinas?",
        "16||Why did Calvin quote Augustine but criticise the Catholic Church?",
        "1 2||How could Luther praise Augustine while attacking Aquinas?",
        "1 2 16||Give me Luther on grace plus Calvin",
        "1 2 16||Give me Luther's view of grace plus Calvin's",
        "1 2 16||What do Luther plus Calvin say about grace?",
        "1 2 16||What does Luther say about grace, as well as Calvin?",
        "1 2 16||What does Luther, as well as Calvin, say about grace?",
        "1 2 16||What does Luther along with Calvin say about grace?",
        "1 2 16||Show me Luther on prayer followed by Calvin on prayer",
        "1 2 16||Show me Luther on prayer, followed by Calvin",
        "1 2 16||Did Luther reject the Mass as Calvin did?",
        "1 2 16||Did Luther see the Supper the way Calvin did?",
        "1 2 16||Did Luther go further than Calvin did on images?",
        "6 16||What does Calvin say about the sacraments that Aquinas would reject?",
        "1 2||What did Luther say about the books that Augustine wrote?",
        "1 2||What did Luther think of the doctrine that Aquinas taught?",
        "1 2 16||Who wrote more on prayer, because I like Luther and Calvin?",
        "1 2 3 4||What did Luther say about the Pope and Augustine say about Peter?",
        "1 2 16||What does Luther say about baptism, and Calvin about the Supper?",
        "1 2 6||How did Luther view reason and Aquinas view faith?",
        "3 4 16||Did Calvin believe in free will or did Augustine reject it as well?",
        "1 2|1|What does Luther teach that the Catholic Church doesn't?",
        "16|1|What does the Catholic Church teach that Calvin doesn't?",
        "18||What does the Council of Trent teach that Luther denied?",
        "1 2 3 4||What did Luther say about the Pelagians when Augustine had already refuted them?",
        "3 4|1|Do the Catholics believe in purgatory because Augustine did?",
        "16||What does Calvin say in the Institutes about Augustine when he discusses grace?",
        "3 4 16||If I like Augustine will I like Calvin?",
        "6||If Luther was right, was Aquinas wrong?",
        "16||Since Luther denied free will, did Calvin?",
        "1 2||did luther believe in purgatory",
        "16||what is calvin's take on the sabbath",
        "3 4||i'm reading augustine's confessions, what does he say about friendship",
        "6||where does aquinas talk about angels",
        "16||what would calvin tell someone who doubts their salvation",
        "1 2 16||Luther and Calvin on images in church",
        "7||does the westminster confession teach limited atonement",
        "1 2 16||Who was harsher on the Anabaptists, Luther or Calvin?",
        "1 2||What did Luther think Paul meant by faith?",
        "3 4 16||Where did Calvin get his view of predestination, Augustine?",
        "6||Give me Aquinas’s five ways in plain English",
        "18||What does the Council of Trent say against Luther?",
        "16|1|What do Catholics and Calvin agree on?",
        "1 2||Not Calvin, but what did Luther say on usury?",
        "3 4||Is there anything from Augustine on lying?",
        "1 2 16||what luther said about marriage and what calvin said about marriage",
        "1 2||How did Luther change his mind about the Jews?",
        "7 16||Would Calvin have signed the Westminster Confession?",
        "16||What did Calvin’s followers get wrong about Calvin?",
        "6||Why does Aquinas cite Augustine so often?",
        "6||How does Aquinas use Augustine on grace?",
        "3 4 6||According to both Augustine and Aquinas, what is evil?",
        "1 2||Find something by Luther about prayer",
        "1 2 16||Quote Calvin on prayer and then Luther on prayer.",
        "1 2||Did Luther like Augustine?",
        "1 2||I disagree with Calvin on baptism. What does Luther say?",
        "1 2 6||Luther says faith alone saves. Does Aquinas agree?",
        "3 4 16||Calvin taught double predestination. Did Augustine?",
        "1 2 16||Summarise Luther on the law, then tell me what Calvin adds.",
        "3 4||What about Augustine?",
        "6||And how would Aquinas answer that?",
        "3 4 6||Between Aquinas and Augustine, who has more to say about angels?",
        "6 16||Is grace resistible? Ask Calvin and Aquinas.",
        "1 2 16|1|What do the Catholic Church, Luther and Calvin say about Mary?",
        "16||How do Calvin’s Institutes treat prayer?",
        "18||Did the Council of Trent get Luther wrong?",
        "1 2|1|Why did Luther and the Catholic Church split?",
        "16||Can I read Calvin on Job?",
        "6||If Augustine is right about original sin, what does Aquinas do with it?",
        "1 2 16||How Luther differs from Calvin about the Lord’s Supper in one paragraph please",
        "3 4 16||Explain Calvin’s view of prayer the way Augustine would.",
        "1 2 3 4||Was it Luther or Augustine who said love God and do what you will?",
        "16||Thanks! Now the same for Calvin.",
        "1 2||Did Luther ever change his view after reading Augustine?",
        "1 2 16||Where would Luther and I disagree, and where would Calvin side with me?",
        "1 2 16||Luther kept images. Calvin threw them out. Who was right?",
        "1 2 16||Luther kept images, Calvin threw them out, who was right?",
        "1 2 16||Luther kept images and Calvin threw them out. Why?",
        "1 2 6||Aquinas needs reason, Luther distrusts it: explain",
        "1 2 16||Explain to me how come Luther keeps the crucifix yet Calvin bans it",
        "1 2 16||Why is Calvin so strict on images compared to Luther?",
        "3 4 6||Why is Aquinas longer than Augustine on angels?",
        "1 2 16||Is it Luther or is it Calvin who calls the pope antichrist?",
        "1 2 16||One paragraph on Luther's view of vocation, one on Calvin's",
        "1 2 6 16||Two sentences each from Luther, Calvin and Aquinas on hope",
        "3 4 16||Pick a passage from Augustine and one from Calvin about pride",
        "3 4 6||Start with Augustine on pride and end with Aquinas",
        "3 4 16||Take me from Augustine to Calvin on original sin",
        "1 2 3 4 6||From Augustine through Aquinas to Luther, how did the idea of merit change?",
        "1 2 3 4||How did the idea of merit change between Augustine and Luther?",
        "1 2 3 4||What changed about merit after Augustine, once Luther came along?",
        "1 2 6||How do I reconcile Luther on works with Aquinas on works?",
        "1 2 18||How can both Luther and the Council of Trent claim Augustine?",
        "1 2 6||Would Aquinas and Luther have got along on the Eucharist?",
        "1 2 6||If Luther met Aquinas what would they argue about?",
        "1 2 6||Put Luther and Aquinas in a room to talk about free will",
        "1 2 16||Which of them prays more, Luther, or Calvin?",
        "1 2 16||Calvin or Luther on usury?",
        "1 2 16||Usury: Luther? Calvin?",
        "1 2 6 16||Usury in Aquinas, Luther and Calvin",
        "6 16||Usury according to Aquinas and in Calvin",
        "6 16||Why Aquinas allows no usury while Calvin allows a little",
        "16||Did Calvin borrow his view of the law from Luther?",
        "1 2 16||What did Calvin learn from Luther?",
        "3 4 16||Can Calvin's teaching on election be traced to Augustine?",
        "1 2 3 4||Does Luther's view of grace come from Augustine?",
        "1 2 3 4||Does Luther's view of the law go back to Augustine?",
        "1 2 3 4||How much does Luther's view of grace depend on Augustine?",
        "3 4 16||Can Calvin's teaching on election be traced to Augustine's teaching?",
        "1 2 3 4||Does Luther's view of grace come from Augustine's?",
        "1 2 16||Does Calvin's view of prayer come from Luther's Large Catechism?",
        "16||Can Calvin’s letters be traced to Luther’s house?",
        "16||Can Calvin's visit to Basel be traced to Luther's trial?",
        "1 2||What is Luther's view of the works taken from Augustine?",
        "1 2||What does Luther's catechism say about teaching that comes from Augustine?",
        "16||What would Calvin have thought of Luther's hymns?",
        "7||How did the Westminster Assembly use Calvin?",
        "1 2 7 16||Is the Westminster Confession closer to Calvin than Luther is?",
        "1 2 16||Does Luther's Large Catechism say more on prayer than Calvin's?",
        "1 2|1|Can you find where Luther agrees with the Catholic Church about Mary?",
        "|1|Do Catholics today accept anything Luther said?",
        "1 2 7||Is Luther quoted in the Westminster Confession?",
        "1 2 16||What are Luther's best pages on prayer? And Calvin's best?",
        "1 2 16||I want Luther on prayer. Calvin too.",
        "1 2||I want Luther on prayer. Not Calvin.",
        "1 2||Only Luther please, no Calvin: what is faith?",
        "1 2||Luther only: what is faith?",
        "16||Forget Luther for now. What is faith to Calvin?",
        "16||Rather than quoting Luther, quote Calvin on faith",
        "3 4||Using only Augustine, explain evil",
        "3 4 6||Use Augustine and Aquinas to explain evil",
        "1 2||With Luther's help, explain Romans 3",
        "1 2 16||Read Romans 3 with Luther and then with Calvin",
        "1 2 16||Let Luther and Calvin each answer: why pray?",
        "1 2 16||Pray like Luther, or like Calvin?",
        "1 2 16||My son asked if Luther hated Calvin. Did he?",
        "1 2 16||Which came first, Luther's catechism or Calvin's?",
        "1 2 6||Summarise what Luther wrote against the Mass and whether Aquinas has an answer",
        "16||Luther calls James an epistle of straw, does Calvin defend James?",
        "16||I read that Augustine disliked Greek. Does Calvin mention it?",
        "3 4||Tell me how Augustine prays",
        "1 2 16||Could you walk me through Calvin on assurance, then Luther?",
        "1 2 16||Could you walk me through Calvin on assurance, with Luther as a foil?",
        "16||Do Calvin and I agree if I think grace can be lost?",
        "1 2 7||Do Luther and the Westminster Confession both keep Sunday?",
        "7 18||Where do the Westminster Confession and the Council of Trent flatly contradict each other?",
        "1 2 18||Is the Council of Trent fair to Luther?",
        "1 2 18||Is Luther fair to the Council of Trent?",
        "1 2 6||What do you get if you cross Luther with Aquinas on faith and love?",
        "6||What does Aquinas add to Augustine on the Trinity?",
        "3 4 6||What does Aquinas take from Augustine on the Trinity?",
        "3 4 16||How much of Calvin is just Augustine?",
        "3 4 16||How much Augustine is in Calvin?",
        "1 2 3 4 16||Is there more Augustine in Luther or in Calvin?",
        "1 2||Luther, in a nutshell, on good works",
        "1 2 16||In a nutshell: Luther on good works and Calvin on good works",
        "1 2 16||Good works in Luther vs good works in Calvin",
        "1 2 16||Luther's best argument for infant baptism and Calvin's best argument",
        "16||Calvin's Geneva, was it a theocracy?",
        "1 2||What would Luther say to Calvin?",
        "1 2 16||How do Luther's and Calvin's catechisms explain the Lord's Prayer?",
        "1 2 16||How do Luther's and Calvin's catechisms explain \"hallowed be thy name\"?",
        "1 2 7||Compare the Lord's Prayer in Luther's catechism with the Westminster one",
        "1 2 6||Compare Aquinas, who trusts reason, with Luther, who doesn't",
        "3 4 16||When Calvin says \"sacrament\", does he mean what Augustine meant?",
        "1 2 16||When Luther and Calvin say \"church\", do they mean the same thing?",
        "1 2 16||By faith alone: Luther. By grace alone: Calvin. Did they differ?",
        "1 2 3 4||Did Augustine or anyone before Luther teach faith alone?",
        "1 2 18||Which of Luther's ninety-five theses did the Council of Trent reject?",
        "6 16||Why should I trust Calvin over Aquinas on free will?",
        "16||Why should I trust Calvin rather than Aquinas on free will?",
        "6 16||I'm torn between Calvin and Aquinas on free will",
        "6 16||Convince me of Calvin's view, then of Aquinas's",
        "1 2 6||Argue like Luther against Aquinas",
        "3 4||Write a prayer in the style of Augustine",
        "1 2||Luther. Romans 7. Go.",
        "1 2 3 4 16||luther calvin augustine on romans 7",
        "1 2 6 16||luther vs calvin vs aquinas free will",
        "6 16||does aquinas or does calvin say faith comes first",
        "1 2 3 4 6||was luther more like augustine or more like aquinas on sin",
        "1 2 6||why did aquinas say one thing about grace and luther another",
        "1 2||What is Luther's advice for someone afraid of dying?",
        "16||Does Calvin allow Christians to go to war?",
        "3 4||How would Augustine explain a miracle?",
        "18||Has the Council of Trent anything on indulgences?",
        "3 4 6||How did Aquinas and Augustine picture heaven?",
        "1 2 16||What makes Calvin's idea of worship stricter than Luther's?",
        "1 2||Luther said to sin boldly. What did he mean?",
        "1 2 16||Calvin seems cold to me. Is Luther warmer on prayer?",
        "3 4 16||Do I need to read Augustine before Calvin?",
        "3 4 6||Should I begin with Augustine or with Aquinas?",
        "6||I liked Augustine on time. Who else, maybe Aquinas, writes on it?",
        "1 2 6||Tell me one thing Luther got right and one thing Aquinas got right",
        "16|1|Name three places where Calvin differs from the Catholic Church",
        "16||If Calvin denies free will how can he preach repentance?",
        "1 2 6||Both Luther and Aquinas quote Paul on love. How do they read him?",
        "1 2 7||Is the Westminster Confession stricter than Luther on the Sabbath?",
        "18||Does the Council of Trent condemn what Calvin says about assurance?",
        "16|1|Which one would tell me to fast, Calvin or the Catholic Church?",
        "16||Explain election like I'm twelve, using Calvin",
        "6 16||Explain election the way Calvin would to Aquinas",
        "1 2 16||Did Luther write hymns, and what did Calvin think about singing them?",
        "1 2||What did Luther write to his wife?",
        "16|1|My wife is Catholic and I follow Calvin. What do we share on baptism?",
        "16|1|My wife is Catholic and I follow Calvin, so what do we share on baptism?",
        "1 2 16|1|Lord's Supper: is Calvin nearer Luther or the Catholic Church?",
        "3 4 16||Can Augustine be blamed for what Calvin taught on election?",
        "1 2 16||What's the oldest prayer that Luther and Calvin share?",
        "6||Would Aquinas pass Luther's test for a true theologian?",
        "1 2 6||Are Luther's reasons the same as Aquinas's for loving the poor?",
        "1 2 6||Aquinas on law, in ten lines, and Luther on law, in ten lines",
        "1 2 16||Quiz me on Luther and Calvin",
        "1 2 6||Help me prepare a debate: Luther for, Aquinas against, topic good works",
        "16||What questions would Calvin put to Luther about the Supper?",
        "1 2 3 4||Where did Luther learn about grace, was it Augustine?",
        "1 2||I heard Luther threw an inkwell at the devil, is it in his works?",
        "16||What does Calvin say in answer to the Council of Trent?",
        "1 2||Take Luther's side against Calvin on the Supper",
        "6 16||Tell me why Calvin might be wrong and Aquinas right about free will",
        "1 2|1|Give the Catholic view and Luther's view of confession",
        "1 2|1|Give Luther's view of confession and the Catholic one",
        "1 2 16||Who first said the church is always reforming? Calvin? Luther?",
        "1 2 3 4||Augustine wrote that our hearts are restless; does Luther say anything like it?",
        "1 2 16||Is it true Calvin had Servetus burned, and did Luther approve?",
        "6||Leave the reformers aside, what does Aquinas say on grace?",
        "3 4||What would change if I read Romans with Augustine instead of Luther?",
        "16||Did Calvin ever admit Luther was right?",
        "6 16||Aquinas: can God lie? Same question to Calvin.",
        "1 2 16||So Luther yes and Calvin no on images?",
    ]

    @Test(arguments: EntityRecogniserTests.asked)
    func nobodyTheReaderAsksForIsLeftOutAndNobodyElseLetIn(line: String) {
        let parts = line.components(separatedBy: "|")
        func ids(_ text: String) -> Set<Int> { Set(text.split(separator: " ").compactMap { Int($0) }) }
        // However the reader's phone types the apostrophe.
        for (typed, other) in [("’", "'"), ("'", "’")] {
            let question = parts[2].replacingOccurrences(of: typed, with: other)
            let found = Self.shelf.recognise(question)
            #expect(Set(found.sourceIds) == ids(parts[0]), "\(question)")
            #expect(Set(found.traditionIds) == ids(parts[1]), "\(question)")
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
         [1, 2, 3, 4, 6], []),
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

    /// The two editions of the Westminster Confession, 978 and 1698, and the
    /// other works of the Assembly.
    static let westminster: [EntityRecogniser.SourceRow] = [
        .init(id: 967, title: "The Westminster Shorter Catechism", author: nil),
        .init(id: 968, title: "The Westminster Larger Catechism", author: nil),
        .init(id: 978, title: "The Westminster Confession of Faith", author: nil),
        .init(id: 1629, title: "The Directory for the Public Worship of God", author: "Westminster Assembly"),
        .init(id: 1698, title: "The Westminster Confession with Proofs", author: nil),
        .init(id: 16, title: "Institutes of the Christian Religion", author: "John Calvin"),
    ]

    @Test(arguments: [
        ("What does the Westminster Confession with Proofs say about justification?", [1698]),
        ("What does the 1647 Westminster Confession say about baptism?", [1698]),
        ("What does the Westminster Confession of 1647 say about baptism?", [1698]),
        ("What proofs does the Westminster Confession give for the Trinity?", [1698]),
        ("What does the 1690 Westminster Confession say?", [978]),
        ("Compare the 1647 Westminster Confession with the 1690 Westminster Confession", [978, 1698]),
    ] as [(String, Set<Int>)])
    func theEditionOfTheConfessionAQuestionAsksForAnswersIt(question: String, sources: Set<Int>) {
        let library = EntityRecogniser(sources: Self.westminster, traditions: [])
        let found = library.recognise(question)
        #expect(Set(found.sourceIds) == sources)
        #expect(found.labels.count == sources.count)
        #expect(library.comparesEditions(found) == (sources.count == 2))
        // What named the edition is not searched for inside it.
        let terms = QueryShaping.scopedTerms(question, named: found)
        #expect(!terms.contains("proofs") && !terms.contains("1647"))
    }

    @Test func theFirstEditionOfTheConfessionAnswersAQuestionThatAsksForNeither() {
        let library = EntityRecogniser(sources: Self.westminster, traditions: [])
        for question in [
            "What does the Westminster Confession say about baptism?",
            "What does the 1646 Westminster Confession say about baptism?",
            "What does the Westminster Confession without the proofs say about baptism?",
        ] {
            let found = library.recognise(question)
            #expect(found.sourceIds.contains(978))
            #expect(!found.sourceIds.contains(1698))
        }
        // With one of them on the device nothing changes.
        let older = EntityRecogniser(sources: Self.westminster.filter { $0.id != 1698 }, traditions: [])
        #expect(Set(older.recognise("What does the 1647 Westminster Confession say about baptism?").sourceIds)
            == [978, 1629])
    }

    @Test func aSectionOfTheConfessionIsTheSameInEitherEdition() {
        for title in ["The Westminster Confession of Faith", "The Westminster Confession with Proofs"] {
            #expect(EntityRecogniser.confessionSection(
                sourceTitle: title, title: "33.1. Of the last Judgement") == "33.1")
            #expect(EntityRecogniser.confessionSection(sourceTitle: title, title: "Preface") == nil)
            #expect(EntityRecogniser.confessionSection(sourceTitle: title, title: nil) == nil)
        }
        #expect(EntityRecogniser.confessionSection(
            sourceTitle: "The Belgic Confession", title: "33.1. Of the last Judgement") == nil)
    }

    /// The Flutter test asks the same of the whole library
    /// (`entity_recogniser_test.dart`).
    @Test func aRequestForExcerptsDoesNotNameTheExcerpts() {
        let shelf = EntityRecogniser(
            sources: [
                .init(id: 1, title: "Excerpts (Eclogues)", author: "Clement of Alexandria"),
                .init(id: 2, title: "The Instructor", author: "Clement of Alexandria"),
                .init(id: 3, title: "First Epistle", author: "Clement of Rome"),
                .init(id: 4, title: "Second Epistle", author: "Clement of Rome"),
                .init(id: 5, title: "The Canonical Epistle", author: "Peter of Alexandria"),
                .init(id: 6, title: "Catholic Epistle", author: "Alexander of Alexandria"),
            ],
            traditions: []
        )
        let roman = shelf.recognise("Can you give excerpts from Clement of Rome about baptism?")
        #expect(roman.sourceIds.contains(3))
        #expect(!roman.sourceIds.contains(1))
        for question in [
            "Did the church at Alexandria accept prophetic books?",
            "Show excerpts from the prophetic Scriptures about baptism",
            "Show me excerpts from the bishops of Alexandria",
            "Find excerpts from Peter of Alexandria on repentance",
            "Excerpts from the letter of Clement to the Corinthians",
        ] {
            #expect(!shelf.recognise(question).sourceIds.contains(1), "\(question)")
        }
        for question in [
            "What do Clement's Eclogues say of fire?",
            "Summarise the Excerpts (Eclogues) of Clement of Alexandria",
        ] {
            #expect(shelf.recognise(question).sourceIds.contains(1), "\(question)")
        }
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

    /// With a title that is a question itself, and a second John, as in the
    /// library, so that "John" names nobody.
    static let titles = EntityRecogniser(
        sources: [
            .init(id: 1, title: "Who is the Rich Man That Shall Be Saved?", author: "Clement of Alexandria"),
            .init(id: 2, title: "First Epistle", author: "Clement of Rome"),
            .init(id: 3, title: "No One Can Harm the Man Who Does Not Injure Himself", author: "John Chrysostom"),
            .init(id: 4, title: "Concerning Free Will", author: "Methodius"),
            .init(id: 5, title: "Institutes of the Christian Religion", author: "John Calvin"),
        ],
        traditions: []
    )

    @Test(arguments: [
        // On the subject of a title that is a question.
        "Who was the rich young ruler?",
        "What does the parable of the rich man and Lazarus mean?",
        "What must a rich man do to be saved?",
        "How shall a man be saved?",
        // In the words any question is put in.
        "What does John not say about grace?",
        "What does John say about grace?",
        "Who can harm the church?",
        "What does it mean to be a man?",
    ])
    func aTitleIsNotNamedByAnotherQuestionLikeIt(question: String) {
        #expect(Self.titles.recognise(question).sourceIds.isEmpty)
    }

    @Test(arguments: [
        "1||Who is the Rich Man That Shall Be Saved?",
        "1||Summarise Clement's Rich Man",
        "1||Did Clement think a rich man can be saved?",
        "4||Concerning Free Will",
    ])
    func aTitleIsNamedByMostOfItsWordsOrSomeAndItsAuthor(named: String) throws {
        let parts = named.components(separatedBy: "||")
        #expect(try Self.titles.recognise(parts[1]).sourceIds == [#require(Int(parts[0]))])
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
        "Who was the first king in the Bible?",
        "Who was the last king? Bible names are hard.",
        "Is the Bible for the young, literal or not?",
        "What did Calvin preach in Geneva? Bible study matters.",
        "What is the American standard of preaching?",
        "What does Webster's dictionary say about grace?",
        "What does the New King James Version say about grace?",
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
        #expect(library.recognise("grace in the King James Bible").nameWords == ["king", "james", "bible"])
    }

    @Test(arguments: [
        ("Is Noah in Webster's Bible?", ["Noah"]),
        ("Where is Noah in Noah Webster's Bible?", ["Noah", "Noah"]),
        ("Is Noah in the Geneva Bible?", ["Noah"]),
        ("Does the King James Bible name a king?", ["King", "name", "king"]),
        ("Is faith in Young's Literal Translation?", ["faith"]),
    ])
    func subjectOfAQuestionThatNamesABibleIsStillSearchedFor(question: String, words: [String]) {
        let library = EntityRecogniser(sources: Self.bibles, traditions: [])
        for typed in [question, question.replacingOccurrences(of: "'", with: "\u{2019}")] {
            #expect(QueryShaping.scopedTerms(typed, named: library.recognise(typed)) == words)
        }
    }

    @Test func translatorWithOtherWorksIsStillTheirAuthor() {
        let library = EntityRecogniser(sources: Self.bibles + [
            .init(id: 5, title: "Synopsis", author: "John Nelson Darby"),
            .init(id: 6, title: "Sermons", author: "Daniel Webster"),
        ], traditions: [])
        #expect(Set(library.recognise("What did Darby say?").sourceIds) == [5, 1802])
        // His Bible, and not the rest of his works.
        #expect(library.recognise("What does Darby's Bible say?").sourceIds == [1802])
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
