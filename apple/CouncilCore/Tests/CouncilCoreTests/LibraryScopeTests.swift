// Covers Search/LibraryScope.swift and the `within:` paths through
// Search/Retrieval.swift: keeping Search and Ask inside one author or work.
// The same cases as Flutter's test/library_scope_test.dart.
//
// The fixture gives two authors something to say about the same subject, so a
// scope that leaks shows up as the other author's passage.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

private let shelf: [ShelfSource] = [
    ShelfSource(id: 20, title: "Summa Theologica", author: "Thomas Aquinas", dateComposed: nil,
                tradition: "Catholic", branch: "Other", units: 2),
    ShelfSource(id: 30, title: "A Gathering of Fragments", author: "Miscellaneous", dateComposed: nil,
                tradition: "Other", branch: "Other", units: 1),
    ShelfSource(id: 10, title: "Institutes of the Christian Religion", author: "John Calvin", dateComposed: nil,
                tradition: "Reformed", branch: "Other", units: 1),
    ShelfSource(id: 11, title: "Commentary on Romans", author: " John Calvin ", dateComposed: nil,
                tradition: "Reformed", branch: "Other", units: 1),
]

private func fixture() throws -> DatabaseQueue {
    let database = try DatabaseQueue()
    try database.write { db in
        try db.execute(sql: """
            CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT, branch_id INTEGER, sort_order INTEGER);
            CREATE TABLE source_types (id INTEGER PRIMARY KEY, name TEXT);
            CREATE TABLE sources (id INTEGER PRIMARY KEY, title TEXT, author TEXT, date_composed TEXT,
                source_url TEXT, license TEXT, tradition_id INTEGER, source_type_id INTEGER);
            CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER, sequence INTEGER,
                title TEXT, unit_number INTEGER, unit_type TEXT, content TEXT);
            CREATE VIRTUAL TABLE content_fts USING fts5(content, title, content=content_units, content_rowid=id);
            CREATE TABLE tags (id INTEGER PRIMARY KEY, slug TEXT, name TEXT);
            CREATE TABLE content_tags (content_unit_id INTEGER, tag_id INTEGER);
            CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, content_unit_id INTEGER, sequence INTEGER,
                char_start INTEGER, char_end INTEGER);
            INSERT INTO traditions (id, name) VALUES (1, 'Reformed'), (2, 'Catholic');
            INSERT INTO tags (id, slug, name) VALUES (1, 'grace', 'Grace');
            INSERT INTO sources (id, title, author, tradition_id) VALUES
                (10, 'Institutes of the Christian Religion', 'John Calvin', 1),
                (11, 'Commentary on Romans', 'John Calvin', 1),
                (20, 'Summa Theologica', 'Thomas Aquinas', 2),
                (30, 'A Gathering of Fragments', 'Miscellaneous', NULL);
            """)
        let units: [(Int, Int, String, String, [Int])] = [
            (100, 10, "Of faith", "Grace is the free favour of God.", [1]),
            (101, 11, "Romans 3", "Justified freely by his grace.", []),
            (200, 20, "Of grace", "Grace perfects nature, grace grace.", [1]),
            (201, 20, "Of habits", "Infused habits of charity.", []),
            (300, 30, "Fragment", "Grace and peace.", []),
        ]
        for (id, source, title, content, tags) in units {
            try db.execute(sql: """
                INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                """, arguments: [id, source, id, title, content])
            try db.execute(sql: "INSERT INTO content_fts (rowid, content, title) VALUES (?, ?, ?)",
                           arguments: [id, content, title])
            for tag in tags {
                try db.execute(sql: "INSERT INTO content_tags (content_unit_id, tag_id) VALUES (?, ?)",
                               arguments: [id, tag])
            }
        }
    }
    return database
}

@Suite struct LibraryScopeTests {
    @Test func listsAuthorsByNameWithoutPlaceholders() {
        let authors = LibraryScope.authors(in: shelf)
        #expect(authors.map(\.name) == ["John Calvin", "Thomas Aquinas"])
        #expect(authors.first?.sourceIds == [10, 11])
        #expect(authors.first?.workCount == 2)
    }

    @Test func listsWorksByTitleIgnoringALeadingArticle() {
        let works = LibraryScope.works(in: shelf)
        #expect(works.map(\.name) == [
            "Commentary on Romans", "A Gathering of Fragments",
            "Institutes of the Christian Religion", "Summa Theologica",
        ])
        // A placeholder author is no author.
        #expect(works[1].author == nil)
        #expect(works.last?.author == "Thomas Aquinas")
    }

    @Test func anAuthorHasTheWorksTheLibraryRecordsNoAuthorFor() throws {
        func source(_ id: Int, _ title: String, _ author: String?) -> ShelfSource {
            ShelfSource(id: id, title: title, author: author, dateComposed: nil,
                        tradition: "Reformed", branch: "Protestant", units: 1)
        }
        let sources = [
            source(1, "The Large Catechism", "Martin Luther"),
            // Retitled since: it is known by its id.
            source(965, "The Small Catechism", nil),
            source(979, "The Scots Confession", ""),
            source(961, "The Belgic Confession", nil),
            // Another work with the title of one of Luther's.
            source(4, "The Smalcald Articles", nil),
            source(978, "The Westminster Confession of Faith", "Miscellaneous"),
        ]
        let authors = LibraryScope.authors(in: sources)
        #expect(authors.map(\.name) == ["John Knox", "Martin Luther"])
        let luther = try #require(LibraryScope.author("Martin Luther", in: sources))
        #expect(luther.sourceIds == [1, 965])
        #expect(luther.refreshed(in: sources) == luther)
        // Listed by itself, the work still says no author.
        #expect(LibraryScope.work(sources[1]).author == nil)
    }

    @Test func idsAreStableAndRefreshingFollowsTheShelf() throws {
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        #expect(calvin.id == "author:John Calvin")
        let fewer = shelf.filter { $0.id != 11 }
        #expect(calvin.refreshed(in: fewer)?.sourceIds == [10])
        #expect(calvin.refreshed(in: [shelf[0]]) == nil)

        let summa = LibraryScope.work(shelf[0])
        #expect(summa.id == "work:20")
        #expect(summa.refreshed(in: fewer) == summa)
        #expect(summa.refreshed(in: [shelf[2]]) == nil)
    }

    @Test func matchesTheFilterAgainstNameAndAuthor() {
        let summa = LibraryScope.work(shelf[0])
        #expect(summa.matches("aquin"))
        #expect(summa.matches("SUMMA"))
        #expect(!summa.matches("calvin"))
        #expect(summa.matches("  "))
    }

    // MARK: Search

    @Test func keepsFullTextSearchInsideTheAuthor() async throws {
        let retrieval = Retrieval(database: try fixture())
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        let rows = try await retrieval.search("grace", limit: 40, within: calvin)
        #expect(Set(rows.map(\.id)) == [100, 101])
        let everything = try await retrieval.search("grace", limit: 40)
        #expect(Set(everything.map(\.id)) == [100, 101, 200, 300])
    }

    @Test func keepsTheLikeFallbackInsideTheWork() async throws {
        // FTS has no terms for a lone stopword, so this goes straight to LIKE.
        let retrieval = Retrieval(database: try fixture())
        let summa = LibraryScope.work(shelf[0])
        let romans = LibraryScope.work(shelf[3])
        let all = try await retrieval.search("of", limit: 40)
        #expect(Set(all.map(\.id)).isSuperset(of: [100, 201]))
        #expect(try await retrieval.search("of", limit: 40, within: summa).map(\.id) == [201])
        #expect(try await retrieval.search("of", limit: 40, within: romans).isEmpty)
    }

    @Test func anEmptyScopeFindsNothingRatherThanEverything() async throws {
        let retrieval = Retrieval(database: try fixture())
        let nothing = LibraryScope(kind: .author, name: "Nobody", sourceIds: [])
        #expect(try await retrieval.search("grace", within: nothing).isEmpty)
        #expect(try await retrieval.searchForRAG("what is grace?", limit: 6, within: nothing).isEmpty)
    }

    // MARK: Ask, when the question names someone

    private func authors(_ question: String, _ retrieval: Retrieval) async throws -> Set<String> {
        Set(try await retrieval.searchForRAG(question, limit: 6).compactMap(\.sourceAuthor))
    }

    @Test func aQuestionNamingAnAuthorIsAnsweredFromThemAlone() async throws {
        let retrieval = Retrieval(database: try fixture())
        // Calvin's unit 100 carries the tag too, and used to come in by it.
        #expect(try await authors("what does Thomas Aquinas say about grace?", retrieval) == ["Thomas Aquinas"])
        #expect(try await authors("what does Calvin say about grace?", retrieval) == ["John Calvin"])
        #expect(try await authors("what do Catholics teach about grace?", retrieval) == ["Thomas Aquinas"])
    }

    /// Ranks the units it is given, those the scope allows.
    private struct Meaning: SemanticRanker {
        let ranking: [Int]
        func rankedUnits(for query: String, limit: Int, allowedUnitIds: Set<Int>?) async throws -> [Int] {
            ranking.filter { allowedUnitIds?.contains($0) ?? true }
        }
    }

    @Test func nobodyElseAnswersWhenTheNamedAuthorSaysNothingOfIt() async throws {
        let database = try fixture()
        // No semantic search on this device.
        let lexical = Retrieval(database: database)
        #expect(try await authors("Aquinas electricity", lexical).isEmpty)
        #expect(try await lexical.authorsAnswering("Aquinas electricity") == ["Thomas Aquinas"])
        // Semantic search, but nothing of his was given a vector.
        let unembedded = Retrieval(database: database, semantic: Meaning(ranking: [100, 101]))
        #expect(try await authors("Aquinas electricity", unembedded).isEmpty)
        #expect(try await authors("what does Aquinas say about faith?", unembedded).isEmpty)
        // And with one, the nearest of his.
        let embedded = Retrieval(database: database, semantic: Meaning(ranking: [100, 201]))
        #expect(try await authors("Aquinas electricity", embedded) == ["Thomas Aquinas"])
    }

    @Test func nothingElseAnswersWhenTheNamedBibleSaysNothingOfIt() async throws {
        let database = try fixture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, title, author) VALUES
                    (50, 'The Holy Bible: Darby Translation', 'John Nelson Darby'),
                    (51, 'The Holy Bible: Young''s Literal Translation', 'Robert Young'),
                    (52, 'The Holy Bible: Geneva Bible (1599)', 'Geneva Bible'),
                    (53, 'The Septuagint (Brenton''s English Translation)', 'Lancelot C. L. Brenton');
                """)
            // The Geneva is known by name, with no text on the device.
            for (id, source, title, content) in [
                (500, 50, "1 Corinthians 1", "To the assembly of God in Corinth."),
                (510, 51, "1 Corinthians 1", "To the assembly of God in Corinth."),
                (530, 53, "Genesis 1", "In the beginning God made the heaven and the earth."),
                (102, 10, "Of the church", "The church, grace and all."),
            ] {
                try db.execute(sql: """
                    INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [id, source, id, title, content])
                try db.execute(sql: "INSERT INTO content_fts (rowid, content, title) VALUES (?, ?, ?)",
                               arguments: [id, content, title])
            }
        }
        func found(_ question: String, _ retrieval: Retrieval) async throws -> Set<Int> {
            Set(try await retrieval.searchForRAG(question, limit: 6).map(\.id))
        }

        let lexical = Retrieval(database: database)
        let darby = "What does the Darby Translation say about favour?"
        #expect(try await found(darby, lexical).isEmpty)
        #expect(try await lexical.biblesAnswering(darby) == ["the Darby Translation"])
        #expect(try await lexical.authorsAnswering(darby).isEmpty)
        let young = "What does Young's Literal Translation say about favour?"
        #expect(try await found(young, lexical).isEmpty)
        #expect(try await lexical.biblesAnswering(young) == ["Young's Literal Translation"])
        // A Bible whose title doesn't say so.
        let greek = "What does the Septuagint say in its English translation about favour?"
        #expect(try await found(greek, lexical).isEmpty)
        #expect(try await lexical.biblesAnswering(greek) == ["the Septuagint (Brenton's English Translation)"])
        // What it does say is still found, and what is nearest in meaning.
        #expect(try await found("What does the Darby Translation say about Corinth?", lexical) == [500])
        let embedded = Retrieval(database: database, semantic: Meaning(ranking: [102, 500]))
        #expect(try await found(darby, embedded) == [500])

        // One that isn't here can't be asked, and no Bible is named here.
        let geneva = "What does the Geneva Bible say about favour?"
        #expect(try await found(geneva, lexical).contains(100))
        #expect(try await lexical.biblesAnswering(geneva).isEmpty)
        #expect(try await lexical.biblesAnswering("what do Catholics say?").isEmpty)
    }

    @Test func aTraditionWithNothingToSayStillGivesWay() async throws {
        let retrieval = Retrieval(database: try fixture())
        #expect(try await authors("what do Catholics say about favour?", retrieval) == ["John Calvin"])
        #expect(try await retrieval.authorsAnswering("what do Catholics say?").isEmpty)
    }

    @Test func bothSidesOfAComparisonAnswerAndNotWhomItIsAbout() async throws {
        let database = try fixture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, title, author) VALUES (42, 'The City of God', 'Augustine of Hippo');
                INSERT INTO content_units (id, source_id, sequence, title, content) VALUES
                    (420, 42, 420, 'Augustine', 'Augustine on grace.'),
                    (102, 10, 102, 'Of Augustine', 'Augustine is wholly ours on grace.'),
                    (202, 20, 202, 'Of authorities', 'As Augustine says of grace.');
                INSERT INTO content_fts (rowid, content, title) VALUES
                    (420, 'Augustine on grace.', 'Augustine'),
                    (102, 'Augustine is wholly ours on grace.', 'Of Augustine'),
                    (202, 'As Augustine says of grace.', 'Of authorities');
                """)
        }
        let retrieval = Retrieval(database: database)
        for question in [
            "Compare Calvin and Aquinas on Augustine",
            "Compare what Calvin says about Augustine with what Aquinas says about him",
            "How do Calvin and Aquinas compare on Augustine?",
            "Compare Calvin and Aquinas on what Augustine taught about grace",
            "According to Calvin, what is grace? And what does Aquinas say?",
            "How does Calvin's view of Augustine differ from Aquinas's?",
            "Can you summarize Calvin's view of grace? What about Aquinas?",
            "Describe Calvin's position on grace. What about Aquinas?",
            "Compare what Calvin says about Augustine and how Augustine reads Paul with what Aquinas says about him.",
            "In simple terms explain Calvin's view of grace. What about Aquinas?",
            "Calvin's view of free will. What does Aquinas teach on grace?",
            "Don't just quote Calvin; include Aquinas on grace.",
            "Don't only ask Calvin about grace. Ask Aquinas too.",
        ] {
            #expect(try await authors(question, retrieval) == ["John Calvin", "Thomas Aquinas"], "\(question)")
        }
        for question in [
            "What does Calvin say about grace? Please don't include Augustine's view.",
            "Augustine's theology changed the West. What does Calvin say about grace?",
            "The pastor cited Augustine's view. What does Calvin say about grace?",
            "What does Calvin say about grace? Let's leave Augustine's view out.",
            "Don't quote Augustine; include Calvin on grace.",
        ] {
            #expect(try await authors(question, retrieval) == ["John Calvin"], "\(question)")
        }
        #expect(try await authors("Compare Calvin on grace with Augustine", retrieval)
            == ["John Calvin", "Augustine of Hippo"])
        let three = "Compare what Calvin says about grace, what Augustine says about grace, "
            + "and how Aquinas views grace."
        #expect(try await authors(three, retrieval)
            == ["John Calvin", "Augustine of Hippo", "Thomas Aquinas"])
        let mixed = "Compare what Calvin says about grace and how Augustine views it "
            + "with what Aquinas says about grace."
        #expect(try await authors(mixed, retrieval)
            == ["John Calvin", "Augustine of Hippo", "Thomas Aquinas"])
    }

    @Test func theSubjectBringsInNobodyElse() async throws {
        let database = try fixture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, title, author, tradition_id) VALUES (41, 'On Infused Habits', 'Francis Turretin', 1);
                INSERT INTO content_units (id, source_id, sequence, title, content)
                    VALUES (410, 41, 410, 'Habits', 'Of infused habits and grace.');
                INSERT INTO content_fts (rowid, content, title) VALUES (410, 'Of infused habits and grace.', 'Habits');
                """)
        }
        let retrieval = Retrieval(database: database)
        #expect(try await authors("what does Aquinas say about infused habits?", retrieval) == ["Thomas Aquinas"])
        #expect(try await authors("compare Aquinas with Turretin on infused habits", retrieval)
            == ["Thomas Aquinas", "Francis Turretin"])
    }

    /// The King James beside the two authors, with a slug to find it by.
    private func fixtureWithScripture() throws -> DatabaseQueue {
        let database = try fixture()
        try database.write { db in
            try db.execute(sql: """
                ALTER TABLE sources ADD COLUMN slug TEXT;
                INSERT INTO sources (id, slug, title) VALUES (970, ?, 'The Holy Bible: King James Version');
                """, arguments: [ScripturePassage.kjvSourceSlug])
            try db.execute(sql: """
                INSERT INTO content_units (id, source_id, sequence, title, content)
                    VALUES (900, 970, 1, 'Romans 3', '27. Where is boasting then?' || char(10) || '28. Therefore we conclude.');
                INSERT INTO content_fts (rowid, content, title)
                    VALUES (900, '27. Where is boasting then? 28. Therefore we conclude.', 'Romans 3');
                """)
        }
        return database
    }

    @Test func aVerseAskedOfANamedAuthorNeverTakesTheirPlace() async throws {
        let retrieval = Retrieval(database: try fixtureWithScripture())
        // At a limit of one the verse used to be the whole answer.
        let rows = try await retrieval.searchForRAG("What did Aquinas say about Romans 3:28 and grace?", limit: 1)
        #expect(rows.map(\.id) == [900, 200])
        #expect(rows.first?.content == "28. Therefore we conclude.")
        #expect(rows.map(\.isAskedAbout) == [true, false])
        #expect(ChatPrompt.citations(retrieved: rows, pinned: nil).map(\.askedAbout) == [true, false])

        // It is no answer when they have none.
        #expect(try await retrieval.searchForRAG("Aquinas electricity Romans 3:28", limit: 3).isEmpty)

        // Asked of nobody, it leads as before.
        let open = try await retrieval.searchForRAG("Romans 3:28 and grace", limit: 1)
        #expect(open.map(\.id) == [900])
        #expect(open.first?.isAskedAbout == false)
    }

    @Test func aNamedBibleGivesThePassageAndTheAnswer() async throws {
        let database = try fixtureWithScripture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, slug, title, author) VALUES
                    (1803, 'the-holy-bible-webster-s-revision', 'The Holy Bible: Webster''s Revision', 'Noah Webster');
                """)
            let units = [
                (901, 1803, "Romans 3", "28. Therefore we conclude, that a man."),
                (902, 1803, "Genesis 6", "8. But Noah found grace."),
                (903, 970, "Genesis 6", "8. But Noah found grace. Noah was just."),
            ]
            for (id, source, title, content) in units {
                try db.execute(sql: """
                    INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [id, source, id, title, content])
                try db.execute(sql: "INSERT INTO content_fts (rowid, content, title) VALUES (?, ?, ?)",
                               arguments: [id, content, title])
            }
        }
        let retrieval = Retrieval(database: database)
        func ids(_ question: String) async throws -> [Int] {
            try await retrieval.searchForRAG(question, limit: 5).map(\.id)
        }
        let one = try await ids("What does Webster's Bible say in Romans 3:28?")
        #expect(one.first == 901)
        #expect(!one.contains(900))
        #expect(try await Array(ids("Compare Romans 3:28 in the King James and Webster's Bible").prefix(2)) == [900, 901])
        #expect(try await ids("Is Noah in Webster's Bible?") == [902])
        #expect(try await ids("Is Noah in Webster\u{2019}s Bible?") == [902])
        let asked = try await retrieval.searchForRAG(
            "What did Aquinas say about grace and Romans 3:28 in Webster's Bible?", limit: 1)
        #expect(asked.map(\.id) == [901, 200])
        #expect(asked.first?.isAskedAbout == true)
    }

    @Test func aSectionOfTheWestminsterConfessionIsGivenOnce() async throws {
        let database = try fixture()
        try await database.write { db in
            for (id, title, end) in [
                (978, "The Westminster Confession of Faith", ""),
                (1698, "The Westminster Confession with Proofs", "\n\nRom. 8:30; Rom. 3:24."),
            ] {
                try db.execute(sql: "INSERT INTO sources (id, title, tradition_id) VALUES (?, ?, 1)",
                               arguments: [id, title])
                for (unit, section, content) in [
                    (id * 10 + 1, "11.1. Of Justification", "God freely justifieth, by pardoning their sins."),
                    (id * 10 + 5, "11.5. Of Justification", "God doth continue pardoning the sins of the justified."),
                ] {
                    try db.execute(sql: """
                        INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                        """, arguments: [unit, id, unit, section, content + end])
                    try db.execute(sql: "INSERT INTO content_fts (rowid, content, title) VALUES (?, ?, ?)",
                                   arguments: [unit, content + end, section])
                }
            }
        }
        let retrieval = Retrieval(database: database)
        func ids(_ question: String) async throws -> [Int] {
            try await retrieval.searchForRAG(question, limit: 6).map(\.id).sorted()
        }
        #expect(try await ids("pardoning sins").map { $0 % 10 }.sorted() == [1, 5])
        #expect(try await ids("What does the Westminster Confession with Proofs say about pardoning sins?")
            == [16981, 16985])
        #expect(try await ids("Compare the 1647 Westminster Confession with the 1690 one on pardoning sins")
            == [9781, 9785, 16981, 16985])
    }

    @Test func aNamedBibleWithoutThePassageSaysSo() async throws {
        let database = try fixtureWithScripture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, slug, title, author) VALUES
                    (1803, 'the-holy-bible-webster-s-revision', 'The Holy Bible: Webster''s Revision', 'Noah Webster');
                """)
            for (id, source, title, content) in [
                (901, 1803, "Romans 3", "28. Therefore we conclude, that a man."),
                (902, 1803, "Genesis 7", "1. And John. 16. John 3."),
                (903, 970, "John 3", "16. For God so loved the world."),
            ] {
                try db.execute(sql: """
                    INSERT INTO content_units (id, source_id, sequence, title, content) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [id, source, id, title, content])
                try db.execute(sql: "INSERT INTO content_fts (rowid, content, title) VALUES (?, ?, ?)",
                               arguments: [id, content, title])
            }
        }
        let retrieval = Retrieval(database: database)
        func ids(_ question: String) async throws -> [Int] {
            try await retrieval.searchForRAG(question, limit: 5).map(\.id)
        }
        let question = "What does Webster's Bible say in John 3:16?"
        #expect(try await ids(question).isEmpty)
        let absent = try #require(try await retrieval.passageNotFound(question))
        #expect(absent == .init(passages: ["John 3:16"], bibles: ["Webster's Revision"]))
        #expect(ChatText.passageNotFound(absent.passages, in: absent.bibles)
            == "I couldn't find John 3:16 in Webster's Revision. Try another passage, or another Bible.")

        // One it has is still shown, and the other Bible or an author answers.
        let both = "What does Webster's Bible say in John 3:16 and Romans 3:28?"
        #expect(try await ids(both).first == 901)
        #expect(try await !ids(both).contains(903))
        #expect(try await retrieval.passageNotFound(both) == nil)
        #expect(try await ids("Compare John 3:16 in the King James and Webster's Bible").first == 903)
        #expect(try await ids("What did Aquinas say about grace and John 3:16 in Webster's Bible?") == [200])

        // Words found in another Bible are not shown for it, but in one that is
        // named, or an author, they are.
        let words = "\u{201C}For God so loved the world\u{201D}"
        func held(_ question: String) async throws -> Int? {
            try await AskQuoteCheck.lookup(question, in: retrieval)?.first?.id
        }
        #expect(try await held("John 3:16 in Webster's Bible; \(words)") == nil)
        #expect(try await held("John 3:16 and Romans 3:28 in Webster's Bible; \(words)") == nil)
        #expect(try await held("John 3:16, King James and Webster's Bible; \(words)") == 903)
        #expect(try await held("Is \(words) in John 3:16?") == 903)
        try await database.write { db in
            try db.execute(sql: "UPDATE content_units SET content = 'Grace. For God so loved the world.' WHERE id = 200")
            try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES ('rebuild')")
        }
        #expect(try await held("What did Aquinas say about \(words) in John 3:16 in Webster's Bible?") == 200)

        // The King James answers for a Bible that isn't on the device.
        try await database.write { try $0.execute(sql: "DELETE FROM content_units WHERE source_id = 1803") }
        #expect(try await ids(question).first == 903)
        #expect(try await retrieval.passageNotFound(question) == nil)
    }

    @Test func aVerseAskedAboutKeepsItsPlaceWhenAQuotationIsLookedUp() async throws {
        let retrieval = Retrieval(database: try fixtureWithScripture())
        var rows = try await retrieval.searchForRAG("What did Aquinas say about Romans 3:28 and grace?", limit: 1)
        try #require(rows.count == 2)
        rows[1].content = "Another part."
        let lookup = try await retrieval.search("\"Grace perfects nature, grace grace\"", limit: 40)
        let plan = AskQuoteCheck.plan(question: "Did Aquinas say \"Grace perfects nature, grace grace\" about Romans 3:28?",
                                      retrieved: rows, lookup: lookup, limit: 1)
        #expect(Set(plan.retrieved.map(\.id)) == [900, 200])
        #expect(plan.retrieved.first { $0.id == 900 }?.isAskedAbout == true)
    }

    @Test func theWholeLibraryAnswersWhenNoneOfTheirsIsOnTheDevice() async throws {
        let database = try fixture()
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sources (id, title, author, tradition_id) VALUES (40, 'Letters', 'Ignatius Loyola', 2)
                """)
        }
        #expect(try await Retrieval(database: database).authorsAnswering("what does Loyola say about grace?").isEmpty)
        let found = try await authors("what does Loyola say about grace?", Retrieval(database: database))
        #expect(found.isSuperset(of: ["John Calvin", "Thomas Aquinas"]))
    }

    /// Before the nearest are cut to a number, not after: the best of a small
    /// work stay findable however many of the rest of the library are nearer.
    @Test func meaningIsRankedInsideTheScope() throws {
        let database = try DatabaseQueue()
        let chunks: [(id: Int, nearness: UInt8)] = (1...50).map { ($0, 127) } + [(98, 60), (99, 90)]
        try database.write { db in
            try db.execute(sql: """
                CREATE TABLE chunk_embeddings (chunk_id INTEGER PRIMARY KEY, vector BLOB);
                CREATE TABLE content_chunks (id INTEGER PRIMARY KEY, content_unit_id INTEGER,
                    char_start INTEGER, char_end INTEGER);
                """)
            for (id, nearness) in chunks {
                var vector = Data(count: VectorIndex.dims)
                vector[0] = nearness
                try db.execute(sql: "INSERT INTO chunk_embeddings VALUES (?, ?)", arguments: [id, vector])
                try db.execute(sql: "INSERT INTO content_chunks VALUES (?, ?, 0, 1)", arguments: [id, id])
            }
        }
        let index = try database.read { try VectorIndex.load(from: $0) }
        var question = [Float](repeating: 0, count: VectorIndex.dims)
        question[0] = 1
        #expect(index.search(query: question, limit: 10, allowedUnitIds: [98, 99]).map(\.contentUnitId) == [99, 98])
        #expect(index.rankedUnits(query: question, limit: 1, allowedUnitIds: [98]) == [98])
        #expect(index.search(query: question, limit: 10, allowedUnitIds: []).isEmpty)
        #expect(index.search(query: question, limit: 10).count == 10)
    }

    // MARK: Ask

    @Test func answersOnlyFromTheChosenAuthor() async throws {
        let retrieval = Retrieval(database: try fixture())
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        let rows = try await retrieval.searchForRAG("what is grace?", limit: 6, within: calvin)
        #expect(!rows.isEmpty)
        #expect(Set(rows.map(\.sourceAuthor)) == ["John Calvin"])
    }

    @Test func neverFallsBackToTheWholeLibrary() async throws {
        let retrieval = Retrieval(database: try fixture())
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        let rows = try await retrieval.searchForRAG("infused habits of charity", limit: 6, within: calvin)
        #expect(rows.isEmpty)
        // Unscoped, the same question finds Aquinas.
        let open = try await retrieval.searchForRAG("infused habits of charity", limit: 6)
        #expect(open.map(\.id).contains(201))
    }

    @Test func aQuestionNamingAnotherAuthorStaysInsideTheScope() async throws {
        let retrieval = Retrieval(database: try fixture())
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        let rag = try await retrieval.retrieve("what did Thomas Aquinas say about grace?", limit: 6, within: calvin)
        #expect(rag.within == calvin)
        #expect(Set(rag.rows.compactMap(\.sourceId)).isSubset(of: [10, 11]))
    }

    @Test func aWorkNamedInsideTheScopeNarrowsIt() throws {
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        let narrowed = Retrieval.narrow(RecognisedEntities(sourceIds: [20, 10], traditionIds: [1]), to: calvin)
        #expect(narrowed.sourceIds == [10])
        #expect(narrowed.traditionIds.isEmpty)
        #expect(narrowed.labels == ["John Calvin"])

        let outside = Retrieval.narrow(RecognisedEntities(sourceIds: [20]), to: calvin)
        #expect(outside.sourceIds == [10, 11])
    }

    @Test func tagMatchesAreKeptInsideTheScope() async throws {
        let retrieval = Retrieval(database: try fixture())
        let calvin = try #require(LibraryScope.author("John Calvin", in: shelf))
        #expect(try await retrieval.searchByTags(["grace"], limit: 10,
                                                 within: RecognisedEntities(sourceIds: calvin.sourceIds)).map(\.id)
            == [100])
        #expect(try await retrieval.searchByTags(["grace"], limit: 10).map(\.id) == [100, 200])
    }

    @Test func theNoResultsReplyNamesTheScope() {
        #expect(ChatText.noResults(within: "John Calvin")
            == "I couldn't find anything in John Calvin for that. Try different wording, or ask the whole library.")
        #expect(ChatText.noResults(by: ["Thomas Aquinas"])
            == "I couldn't find anything by Thomas Aquinas for that. Try different wording, "
            + "or ask again without the name to search the whole library.")
        #expect(ChatText.noResults(by: ["Calvin", "Luther"], in: ["the Geneva Bible"])
            == "I couldn't find anything by Calvin or Luther or in the Geneva Bible for that. "
            + "Try different wording, or ask again without the name to search the whole library.")
        #expect(ChatText.noResults(by: [], in: ["the Darby Translation"])
            == "I couldn't find anything in the Darby Translation for that. Try different wording, "
            + "or ask again without the name to search the whole library.")
    }
}
