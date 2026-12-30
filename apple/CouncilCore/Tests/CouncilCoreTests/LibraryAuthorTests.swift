import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/authors: who has a page and what is on it,
// as lib/src/services/search/library_author.dart has it. The Flutter side
// writes and checks the same file in test/library_author_golden_test.dart; the
// README beside the fixture documents it.

private struct GoldenShelfRow: Decodable, Sendable {
    let id: Int
    let title: String
    let author: String?
    let tradition: String

    var source: ShelfSource {
        ShelfSource(id: id, title: title, author: author, dateComposed: nil,
                    tradition: tradition, branch: "Other", units: 1)
    }
}

private struct GoldenAuthors: Decodable, Sendable {
    struct PageName: Decodable, Sendable {
        let author: String?
        let result: String?
    }

    struct Writer: Decodable, Sendable {
        let id: Int?
        let title: String
        let author: String?
        let result: String?
    }

    struct Names: Decodable, Sendable {
        let id: String
        let shelf: [GoldenShelfRow]
        let result: [String]
    }

    struct Matching: Decodable, Sendable {
        let query: String
        let names: [String]?
        let result: [String]
    }

    struct Page: Decodable, Sendable {
        struct Elsewhere: Decodable, Sendable, Equatable {
            let pack: String?
            let titles: [String]
        }

        struct Result: Decodable, Sendable, Equatable {
            let name: String
            let dates: String?
            let description: String?
            let traditions: [String]
            let workCount: Int
            let shelf: [Int]
            let scope: [Int]?
            let elsewhere: [Elsewhere]
        }

        let id: String
        let author: String
        let shelf: [GoldenShelfRow]
        let result: Result?
    }

    let pageNames: [PageName]
    let writers: [Writer]
    let names: [Names]
    let matching: [Matching]
    let authors: [Page]
}

@Suite struct LibraryAuthorTests {
    // swiftlint:disable force_try
    private static let golden = try! JSONDecoder().decode(
        GoldenAuthors.self, from: Data(contentsOf: Repo.golden("authors/authors.json")))
    private static let catalogue = try! PackCatalogue.load(from: Repo.golden("authors/catalogue.json"))
    /// The catalogue the app ships, whatever the next corpus build puts in it.
    private static let shipped = try! PackCatalogue.load(from: Repo.asset(PackCatalogue.bundledFileName))
    // swiftlint:enable force_try

    @Test func whoHasAPage() {
        #expect(!Self.golden.pageNames.isEmpty)
        for golden in Self.golden.pageNames {
            #expect(LibraryAuthor.pageName(golden.author) == golden.result, "\(golden.author ?? "null")")
        }
    }

    @Test func whoseWorkItIs() {
        #expect(!Self.golden.writers.isEmpty)
        for golden in Self.golden.writers {
            #expect(LibraryScope.writer(of: golden.id, creditedTo: golden.author) == golden.result,
                    "\(golden.title), \(golden.author ?? "null")")
        }
    }

    @Test func everyoneByName() {
        #expect(!Self.golden.names.isEmpty)
        for golden in Self.golden.names {
            #expect(LibraryAuthor.names(shelf: golden.shelf.map(\.source), catalogue: Self.catalogue)
                == golden.result, "\(golden.id)")
        }
    }

    @Test func theNameBeingTyped() {
        #expect(!Self.golden.matching.isEmpty)
        let everyone = LibraryAuthor.names(shelf: [], catalogue: Self.catalogue)
        for golden in Self.golden.matching {
            #expect(LibraryAuthor.matching(golden.query, golden.names ?? everyone) == golden.result,
                    "\"\(golden.query)\"")
        }
    }

    @Test func theirPages() {
        #expect(Self.golden.authors.contains { $0.result == nil }, "some have none")
        for golden in Self.golden.authors {
            let page = LibraryAuthor(golden.author, shelf: golden.shelf.map(\.source),
                                     catalogue: Self.catalogue)
            let result = page.map { page in
                GoldenAuthors.Page.Result(
                    name: page.name, dates: page.dates, description: page.description,
                    traditions: page.traditions, workCount: page.workCount,
                    shelf: page.shelf.map(\.id), scope: page.scope?.sourceIds,
                    elsewhere: page.elsewhere.map { .init(pack: $0.packID, titles: $0.titles) })
            }
            #expect(result == golden.result, "\(golden.id)")
        }
    }

    @Test func theShippedCatalogueGivesEveryAuthorEveryWork() throws {
        let names = LibraryAuthor.names(shelf: [], catalogue: Self.shipped)
        #expect(!names.isEmpty)
        for name in names {
            let page = try #require(LibraryAuthor(name, shelf: [], catalogue: Self.shipped))
            let credited = Set(Self.shipped.fragments.values.flatMap(\.works)
                .filter { LibraryScope.writer(of: $0.id, creditedTo: $0.author) == name }.map(\.title))
            #expect(page.elsewhere.flatMap(\.titles).sorted() == credited.sorted(), "\(name)")
            for group in page.elsewhere {
                let pack = try #require(group.packID, "\(name)")
                let held = Set(Self.shipped.works(in: pack)
                    .filter { LibraryScope.writer(of: $0.id, creditedTo: $0.author) == name }.map(\.title))
                #expect(held.isSuperset(of: group.titles), "\(name)")
            }
        }
    }

    @Test func theShippedWorksWithNoAuthorRecordedAreOnAPage() throws {
        let works = Self.shipped.fragments.values.flatMap(\.works)
        let unrecorded = Set(works.filter { ($0.author ?? "").isEmpty }.compactMap(\.id))
        #expect(unrecorded.isSuperset(of: LibraryScope.uncredited.keys))
        // A work new to the library with none recorded needs a decision: a
        // line in the table, or a case under `writers` saying it is on no page.
        #expect(Set(Self.golden.writers.filter { $0.author == nil }.compactMap(\.id)).isSuperset(of: unrecorded))
        let credited = Set(works.compactMap(\.author))
        #expect(credited.isSuperset(of: LibraryScope.uncredited.values))
        let assembly = try #require(LibraryAuthor("Westminster Assembly", shelf: [], catalogue: Self.shipped))
        #expect(Set(assembly.elsewhere.flatMap(\.titles)).isSuperset(of: [
            "The Directory for the Public Worship of God", "The Westminster Confession of Faith",
            "The Westminster Larger Catechism", "The Westminster Shorter Catechism",
        ]))
    }

    @Test func theShippedWorksHaveIdsOfTheirOwn() {
        let works = Self.shipped.fragments.values.flatMap(\.works)
        #expect(works.allSatisfy { $0.id != nil })
        #expect(Set(works.map(\.id)).count == works.count)
    }

    @Test func theShippedDatesAreTheSources() {
        #expect(Self.shipped.authorDates["Vincent of Lérins"] == "d. c. 450")
        #expect(Self.shipped.authorDates["John Calvin"] == nil)
        #expect(Set(LibraryAuthor.names(shelf: [], catalogue: Self.shipped))
            .isSuperset(of: Self.shipped.authorDates.keys))
    }

    @Test func theShippedNotesAreOnAuthorsWithPages() throws {
        let notes = Self.shipped.authorDescriptions
        let names = LibraryAuthor.names(shelf: [], catalogue: Self.shipped)
        #expect(Set(names) == Set(notes.keys))
        let page = try #require(LibraryAuthor("Mathetes", shelf: [], catalogue: Self.shipped))
        #expect(page.description?.hasPrefix("Nobody knows who wrote the Epistle to Diognetus.") == true)
    }
}
