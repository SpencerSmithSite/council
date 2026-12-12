import Foundation
import Testing
@testable import CouncilCore

/// Home's data: the recent-reading list (shared with Flutter under
/// `recent_reading`) and the verse of the day.
@Suite struct HomeDataTests {
    let suite = ScratchDefaults()

    @Test func recentReadingPutsTheNewestFirstOncePerWork() {
        let store = RecentReadingStore(defaults: suite.defaults)
        store.note(RecentReading(sourceID: 1, title: "Bible", section: "Genesis 1", index: 0))
        store.note(RecentReading(sourceID: 2, title: "Confessions", section: nil, index: 3))
        store.note(RecentReading(sourceID: 1, title: "Bible", section: "Romans 8", index: 1050))
        let entries = store.entries()
        #expect(entries.map(\.sourceID) == [1, 2])
        #expect(entries.first?.section == "Romans 8")
        #expect(entries.last?.section == nil)
    }

    @Test func recentReadingKeepsAtMostTheLimit() {
        let store = RecentReadingStore(defaults: suite.defaults)
        for id in 0..<20 {
            store.note(RecentReading(sourceID: id, title: "\(id)", section: nil, index: 0))
        }
        #expect(store.entries().count == RecentReadingStore.limit)
        #expect(store.entries().first?.sourceID == 19)
    }

    @Test func recentReadingKeepsTheAuthor() {
        let store = RecentReadingStore(defaults: suite.defaults)
        store.note(RecentReading(sourceID: 3, title: "Institutes", author: "John Calvin",
                                 section: "Book III", index: 40))
        store.note(RecentReading(sourceID: 4, title: "Catechism", author: "", section: nil, index: 0))
        let entries = store.entries()
        #expect(entries.last?.author == "John Calvin")
        // An empty author is no author, and isn't written.
        #expect(entries.first?.author == nil)
        #expect(suite.defaults.string(forKey: RecentReadingStore.key)?.contains("\"author\":\"\"") == false)
    }

    @Test func recentReadingReadsEntriesWrittenBeforeAuthors() {
        suite.defaults.set(#"[{"sourceId":970,"title":"The Holy Bible","index":0,"at":0}]"#,
                           forKey: "recent_reading")
        let entries = RecentReadingStore(defaults: suite.defaults).entries()
        #expect(entries.count == 1)
        #expect(entries.first?.author == nil)
    }

    @Test func recentReadingReadsWhatFlutterWrites() {
        // lib/src/services/recent_reading.dart: a JSON array in a string.
        suite.defaults.set(
            #"[{"sourceId":970,"title":"The Holy Bible","section":"Psalms 23","index":500,"at":1765238400000},"junk",{"sourceId":"x"}]"#,
            forKey: "recent_reading")
        let entries = RecentReadingStore(defaults: suite.defaults).entries()
        #expect(entries.count == 1)
        #expect(entries.first?.title == "The Holy Bible")
        #expect(entries.first?.at == Date(timeIntervalSince1970: 1_765_238_400))
    }

    @Test func dailyVerseFollowsTheDayOfTheYear() throws {
        let json = #"{"sourceId":970,"verses":[{"reference":"A 1:1","text":"one","unitId":10},{"reference":"B 2:2","text":"two","unitId":20}]}"#
        let verses = try DailyVerses(data: Data(json.utf8))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let jan1 = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let jan2 = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 2)))
        let jan3 = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 3)))
        #expect(verses.verse(for: jan1, calendar: calendar)?.reference == "A 1:1")
        #expect(verses.verse(for: jan2, calendar: calendar)?.unitID == 20)
        #expect(verses.verse(for: jan3, calendar: calendar)?.sourceID == 970)
        #expect(verses.verse(for: jan3, calendar: calendar)?.text == "one")
    }

    @Test func theBundledVersesDecode() throws {
        let data = try Data(contentsOf: Repo.root.appendingPathComponent("assets/daily_verses.json"))
        let verses = try DailyVerses(data: data)
        #expect(verses.verse(for: .now) != nil)
    }

    @Test func catechismQuestionsRunOnFromTheEpoch() throws {
        let json = #"""
        {"default":"b","catechisms":[
          {"id":"a","title":"A","shortTitle":"A","sourceId":1,"questions":[{"label":"Q. 1","question":"a?","answer":"a.","unitId":10}]},
          {"id":"b","title":"The B","shortTitle":"B","sourceId":2,"questions":[
            {"label":"Q. 1","question":"one?","answer":"One.","unitId":20},
            {"label":"Q. 2","question":"two?","answer":"Two.","unitId":21},
            {"label":"Q. 3","question":"three?","answer":"Three.","unitId":22}]}]}
        """#
        let catechisms = try DailyCatechisms(data: Data(json.utf8))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour)))
        }
        #expect(DailyCatechisms.dayNumber(of: try day(2000, 1, 1), calendar: calendar) == 0)
        #expect(DailyCatechisms.dayNumber(of: try day(2000, 1, 2, hour: 0), calendar: calendar) == 1)
        // Late in the evening in Chicago, already the 12th in UTC: still the 11th.
        #expect(DailyCatechisms.dayNumber(of: try day(2026, 12, 11, hour: 23), calendar: calendar) == 9841)
        // A clock change doesn't move the count (8 March 2026 in Chicago).
        #expect(DailyCatechisms.dayNumber(of: try day(2026, 3, 9, hour: 0), calendar: calendar)
            == DailyCatechisms.dayNumber(of: try day(2026, 3, 8, hour: 0), calendar: calendar)! + 1)

        // Nothing stored: the default, entry day mod count.
        let first = catechisms.question(for: try day(2000, 1, 1), choice: nil, calendar: calendar)
        #expect(first?.question == "one?")
        #expect(first?.sourceID == 2)
        #expect(first?.catechismTitle == "The B")
        #expect(catechisms.question(for: try day(2000, 1, 2), choice: nil, calendar: calendar)?.unitID == 21)
        #expect(catechisms.question(for: try day(2000, 1, 4), choice: nil, calendar: calendar)?.label == "Q. 1")
        #expect(catechisms.question(for: try day(2000, 1, 4), choice: "a", calendar: calendar)?.answer == "a.")
        // A catechism no longer offered falls back; off hides it.
        #expect(catechisms.catechism(for: "retired")?.id == "b")
        #expect(catechisms.question(for: .now, choice: DailyCatechisms.off) == nil)
    }

    @Test func theBundledCatechismsDecodeWhole() throws {
        let data = try Data(contentsOf: Repo.root.appendingPathComponent("assets/daily_catechism.json"))
        let catechisms = try DailyCatechisms(data: data)
        #expect(catechisms.catechism(for: nil)?.id == "westminster-shorter")
        #expect(catechisms.catechism(for: nil)?.count == 107)
        for catechism in catechisms.catechisms {
            #expect(catechism.count > 0)
            #expect(catechisms.question(for: .now, choice: catechism.id) != nil)
        }
    }
}
