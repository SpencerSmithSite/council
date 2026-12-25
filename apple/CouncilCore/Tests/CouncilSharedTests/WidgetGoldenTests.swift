import Foundation
import Testing
@testable import CouncilShared

// The Swift side of shared/golden/widgets/widgets.json: the rules the Home
// screen widgets are drawn from. The Android widgets' WidgetGoldenTest.kt
// writes the file and checks itself against it; both apps' widgets then say
// the same of the same reading data.
//
// Each case is read, worked out here, and compared with its "expect" as JSON
// with the keys sorted, so equal answers are equal text.

private struct WidgetGolden: @unchecked Sendable {
    static let shared = WidgetGolden()

    let repo: URL
    let file: [String: Any]
    /// The King James Version's section titles, "Genesis 1" to "Revelation 22".
    let kingJames: [String?]
    let mcheyne: ReadingSchedule

    init() {
        // <repo>/apple/CouncilCore/Tests/CouncilSharedTests/WidgetGoldenTests.swift
        repo = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let data = try! Data(contentsOf: repo.appending(path: "shared/golden/widgets/widgets.json"))
        file = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        kingJames = (file["books"] as! [[Any]]).flatMap { book in
            (1...(book[1] as! Int)).map { "\(book[0] as! String) \($0)" }
        }
        mcheyne = try! ReadingSchedule(data: Data(contentsOf: repo.appending(path: "assets/reading_mcheyne.json")))
    }

    func cases(_ name: String) -> [[String: Any]] { file[name] as! [[String: Any]] }

    func asset(_ name: String) throws -> Data {
        try Data(contentsOf: repo.appending(path: "assets/\(name)"))
    }
}

/// "2026-12-17T09:41" in the calendar's own zone.
private func moment(_ text: String, in calendar: Calendar) -> Date {
    let parts = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
    return date(parts[0], parts[1], parts[2], parts[3], parts[4], in: calendar)
}

private func text(_ json: Any?) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: [json ?? NSNull()], options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
}

private func orNull(_ value: (some Any)?) -> Any { value.map { $0 as Any } ?? NSNull() }

@Suite struct WidgetGoldenTests {
    private let golden = WidgetGolden.shared

    private func check(_ name: String, _ answer: ([String: Any]) throws -> Any?) throws {
        let cases = golden.cases(name)
        #expect(!cases.isEmpty)
        for item in cases {
            let expected = try text(item["expect"])
            let answered = try text(answer(item))
            #expect(answered == expected, "\(name): \(item["id"] ?? item["now"] ?? expected)")
        }
    }

    private func plan(_ item: [String: Any], in defaults: UserDefaults) throws -> ReadingPlan {
        let data = try JSONSerialization.data(withJSONObject: [item["plan"]!])
        defaults.set(String(decoding: data, as: UTF8.self), forKey: ReadingPlanStore.key)
        return try #require(ReadingPlanStore(defaults: defaults).plans().first)
    }

    private func calendar(of item: [String: Any]) -> Calendar { calendar(item["zone"] as? String ?? "UTC") }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    @Test func theChurchYear() throws {
        let days = golden.file["churchYear"] as! [[Any]]
        #expect(days.count > 1000)
        for expected in days {
            let day = LiturgicalCalendar.day(try #require(CalendarDay.parse(expected[0] as! String)))
            let answer: [Any] = [expected[0], day.season.name, day.countdown, day.dayLine,
                                 day.season.colour.rawValue, orNull(day.candlesLit)]
            #expect(try text(answer) == text(expected))
        }
    }

    @Test func theLogOfDaysRead() throws {
        try check("logs") { item in
            let log = ReadingLogStore.decode(try text(item["log"]).unwrapped)
            let stats = ReadingStats(log: log, today: try #require(CalendarDay.parse(item["today"] as! String)))
            let season = stats.season
            return [
                "run": stats.currentRun, "longest": stats.longestRun, "readThisWeek": stats.readThisWeek,
                "week": stats.week.map { dot -> String in
                    switch dot {
                    case .read: "R"
                    case .today: "T"
                    case .missed: "M"
                    case .future: "F"
                    }
                }.joined(),
                "season": season.columns.map { week in
                    week.map { cell -> String in
                        switch cell {
                        case .read: "R"
                        case .unread: "U"
                        case .today(let read): read ? "t" : "T"
                        case .future: "."
                        }
                    }.joined()
                },
                "months": season.months.map { [$0.column, $0.month] },
                "firstDay": CalendarDay.string(season.firstDay),
                "count": [stats.seasonCount.read, stats.seasonCount.of],
                "sentence": stats.seasonSentence,
            ] as [String: Any]
        }
    }

    @Test func aPlanOnADay() throws {
        try check("plans") { item in
            let scratch = ScratchDefaults()
            let calendar = calendar(of: item)
            let plan = try plan(item, in: scratch.defaults)
            let named = item["titles"] as? [String]
            let titles: [String?] = named?.map { $0.isEmpty ? nil : $0 } ?? golden.kingJames
            let day = PlanDay(plan: plan, titles: titles, unitIDs: titles.indices.map { 1000 + $0 },
                              schedule: plan.schedule == nil ? nil : golden.mcheyne,
                              on: moment(item["now"] as! String, in: calendar), calendar: calendar)
            return [
                "day": orNull(day.day), "label": orNull(day.dayLabel), "daysToGo": day.daysToGo,
                "doneToday": day.doneToday, "dayToMark": orNull(day.dayToMark), "next": orNull(day.next),
                "done": plan.done, "revision": plan.revision,
                "readings": day.readings.map { [$0.label, $0.section, orNull($0.unitID)] as [Any] },
            ] as [String: Any]
        }
    }

    /// As `MarkTodayReadIntent` does it; nil where nothing is marked.
    @Test func markingTheDayRead() throws {
        try check("marks") { item in
            let scratch = ScratchDefaults()
            let calendar = calendar(of: item)
            let now = moment(item["now"] as! String, in: calendar)
            let drawn = try plan(item, in: scratch.defaults)
            scratch.defaults.set(try text(item["log"]).unwrapped, forKey: ReadingLogStore.key)
            let store = ReadingPlanStore(defaults: scratch.defaults)
            let id = item["planId"] as! String
            let day = item["day"] as! Int
            guard store.plans().first(where: { $0.id == id })?.day(on: now, calendar: calendar) == day,
                  store.markRead(id, day: day, at: now, revision: item["revision"] as? String ?? drawn.revision)
            else { return nil }
            ReadingLogStore(defaults: scratch.defaults).record(now, calendar: calendar)
            let stored = try #require(scratch.defaults.string(forKey: ReadingPlanStore.key))
            let plans = try JSONSerialization.jsonObject(with: Data(stored.utf8)) as! [[String: Any]]
            let marked = try #require(plans.first)
            let log = try #require(scratch.defaults.string(forKey: ReadingLogStore.key))
            return [
                "read": marked["read"]!, "done": marked["done"]!, "lastDay": marked["lastDay"]!,
                "lastDone": marked["lastDone"]!, "log": try JSONSerialization.jsonObject(with: Data(log.utf8)),
            ] as [String: Any]
        }
    }

    @Test func theDaysWords() throws {
        let verses = try DailyVerses(data: golden.asset("daily_verses.json"))
        let catechisms = try DailyCatechisms(data: golden.asset("daily_catechism.json"))
        let devotionals = try DailyDevotionals(data: golden.asset("daily_devotional.json"))
        let quotes = try DailyQuotes(data: golden.asset("daily_quotes.json"))
        try check("words") { item in
            let calendar = calendar(of: item)
            let now = moment(item["now"] as! String, in: calendar)
            let devotional = devotionals.reading(for: now, choice: item["devotional"] as? String, calendar: calendar)
            return [
                "verse": orNull(verses.verse(for: now, calendar: calendar).map { [$0.reference, $0.unitID] as [Any] }),
                "question": orNull(catechisms.question(for: now, choice: item["catechism"] as? String, calendar: calendar)
                    .map { [$0.catechismTitle, $0.label, $0.unitID] as [Any] }),
                "devotional": orNull(devotional.map { [orNull($0.evening), $0.reference, $0.unitID] as [Any] }),
                "quote": orNull(quotes.quote(for: now, calendar: calendar).map { [$0.attribution, $0.unitID] as [Any] }),
            ] as [String: Any]
        }
    }

    @Test func whenTheWidgetsChange() throws {
        try check("times") { item in
            let calendar = calendar(of: item)
            let changes = WidgetTimes.changes(after: moment(item["now"] as! String, in: calendar), through: 2,
                                              calendar: calendar)
            return changes.map { change in
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: change)
                return String(format: "%04d-%02d-%02dT%02d:%02d", parts.year!, parts.month!, parts.day!, parts.hour!,
                              parts.minute!)
            }
        }
    }

    /// The Android widgets' links, read as this app reads its own widgets'.
    @Test func whereATapGoes() throws {
        for item in golden.cases("links") {
            let id = item["id"] as? String ?? ""
            let link: WidgetLink = switch item["to"] as! String {
            case "home": .home
            case "plan": .plan(id: id)
            case "plan-days": .planDays(id: id)
            case "reader": .reader(sourceID: item["source"] as! Int, title: item["title"] as! String,
                                   unitID: item["unit"] as? Int)
            case "catechism-answer": .catechismAnswer
            default: .devotional
            }
            let url = try #require(URL(string: item["expect"] as! String))
            #expect(WidgetLink(url: url) == link)
        }
    }
}

private extension String {
    /// `text` wraps its value in an array, so that null can be one; this is
    /// the value alone.
    var unwrapped: String { String(dropFirst().dropLast()) }
}
