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
}
