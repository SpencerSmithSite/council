// Ask finds the passage a question paraphrases. The same cases as Flutter's
// test/ask_paraphrase_test.dart.
//
// "What does Augustine mean when he says our heart is restless?" did not bring
// back Confessions I.1 ("our hearts are restless until they rest in You").
// Inside Augustine's works the OR of "Augustine", "heart" and "restless"
// ranked letters addressed to him, which say his name and "heart" often, above
// the one passage that holds the two words together. Two changes: the words
// that named the scope are not searched for inside it, and passages holding
// two of the question's words close together are a ranking of their own,
// fused with the others.

import Foundation
import GRDB
import Testing
@testable import CouncilCore

private let question = "What does Augustine mean when he says our heart is restless?"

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
            INSERT INTO traditions (id, name) VALUES (1, 'Early Church');
            INSERT INTO sources (id, title, author, tradition_id) VALUES
                (1, 'Confessions', 'Augustine of Hippo', 1),
                (2, 'Letters', 'Augustine of Hippo', 1),
                (3, 'On Patience', 'Augustine of Hippo', 1),
                (4, 'Letters', 'Jerome', 1);
            """)
        let units: [(Int, Int, String)] = [
            // A letter to Augustine: his name, "heart" over and over, and
            // "restless" once, far from it.
            (10, 2, "To Augustine, my lord: Augustine, the heart of your friend "
                + "is with you, and the heart that loves you, Augustine, thanks God. "
                + "The sea was restless when the letter left."),
            (11, 2, "Augustine to Jerome. My heart is full; your heart is wise, and "
                + "every heart that reads you is taught. A restless crowd stood "
                + "outside the church."),
            // The line itself.
            (20, 1, "Great are You, O Lord. You move us to delight in praising You; "
                + "for You have made us for Yourself, and our hearts are restless "
                + "until they rest in You."),
            (30, 3, "Patience keeps the heart. The heart that is patient bears all "
                + "things, and the heart is not moved."),
            (40, 4, "Jerome to Augustine: my restless heart greets you."),
        ]
        for (id, source, content) in units {
            try db.execute(sql: """
                INSERT INTO content_units (id, source_id, sequence, title, unit_type, content)
                VALUES (?, ?, ?, ?, 'section', ?)
                """, arguments: [id, source, id, "Unit \(id)", content])
        }
        try db.execute(sql: "INSERT INTO content_fts(content_fts) VALUES('rebuild')")
    }
    return database
}

@Suite struct AskParaphraseTests {
    @Test func theOrOfTheWordsAloneRanksTheLineBelowTheLetters() throws {
        // What Ask searched inside Augustine's works before.
        let database = try fixture()
        let first = try database.read { db in
            try Int.fetchOne(db, sql: """
                SELECT cu.id FROM content_fts fts JOIN content_units cu ON fts.rowid = cu.id
                WHERE content_fts MATCH ? AND cu.source_id IN (1, 2, 3)
                ORDER BY fts.rank, cu.id
                """, arguments: [QueryShaping.ftsMatchQuery(question)])
        }
        #expect(first != 20)
    }

    @Test func askPutsTheParaphrasedLineFirst() async throws {
        let retrieval = try Retrieval(database: fixture())
        let rag = try await retrieval.retrieve(question, limit: 3)
        #expect(rag.rows.first?.id == 20)
        #expect(rag.proximityMatch == #"NEAR("heart"* "restless"*, 4)"#)
        #expect(rag.proximityCall?.ids == [20])
    }

    @Test func alsoWhenTheQuestionAddsAWordTheLineLacks() async throws {
        let retrieval = try Retrieval(database: fixture())
        let rows = try await retrieval.searchForRAG(
            "What did Augustine mean by our hearts being restless?", limit: 3)
        #expect(rows.first?.id == 20)
    }

    @Test func theScopeStillHolds() async throws {
        let retrieval = try Retrieval(database: fixture())
        let rows = try await retrieval.searchForRAG(question, limit: 6)
        #expect(!rows.map(\.id).contains(40))
    }

    // MARK: Expressions

    @Test func theRecogniserReportsTheWordsThatNamedAnAuthor() async throws {
        let named = try await Retrieval(database: fixture()).recogniser().recognise(question)
        #expect(named.labels == ["Augustine of Hippo"])
        #expect(named.nameWords == ["augustine"])
        #expect(QueryShaping.scopedTerms(question, named: named) == ["heart", "restless"])
    }

    @Test func aQuestionThatIsOnlyANameKeepsIt() {
        let named = RecognisedEntities(sourceIds: [1], labels: ["Augustine"], nameWords: ["augustine"])
        #expect(QueryShaping.scopedTerms("Tell me about Augustine", named: named) == ["Augustine"])
    }

    @Test func wordsThatNamedAWorkStayIn() async throws {
        let text = "What do the Confessions of Augustine say about time?"
        let named = try await Retrieval(database: fixture()).recogniser().recognise(text)
        #expect(named.nameWords == ["augustine"])
        #expect(QueryShaping.scopedTerms(text, named: named) == ["Confessions", "time"])
    }

    @Test func proximityPairsEachTermWithTheNextTwo() {
        #expect(QueryShaping.proximityMatchQuery(["heart", "restless"]) == #"NEAR("heart"* "restless"*, 4)"#)
        #expect(QueryShaping.proximityMatchQuery(["hearts", "Restless", "until", "rest", "restless"])
            == #"NEAR("hearts"* "Restless"*, 4) OR NEAR("hearts"* "until"*, 4) OR "#
            + #"NEAR("Restless"* "until"*, 4) OR NEAR("Restless"* "rest"*, 4) OR "#
            + #"NEAR("until"* "rest"*, 4)"#)
    }

    @Test func proximityNeedsTwoDistinctTerms() {
        #expect(QueryShaping.proximityMatchQuery([]) == "")
        #expect(QueryShaping.proximityMatchQuery(["grace"]) == "")
        #expect(QueryShaping.proximityMatchQuery(["Grace", "grace"]) == "")
    }

    @Test func proximityPairsAtMostTheFirstEightTerms() {
        let match = QueryShaping.proximityMatchQuery((0..<12).map { "word\($0)" })
        #expect(match.components(separatedBy: "NEAR(").count - 1 == 13)
        #expect(!match.contains("word8"))
    }

    @Test func itsWindowIsBelowTheSmallestNearWindow() {
        // The Flutter golden test tells the two queries apart by it.
        #expect(QueryShaping.nearMatchQuery("one two") == #"NEAR("one"* "two"*, 8)"#)
        #expect(QueryShaping.proximityWindow < 8)
    }
}
