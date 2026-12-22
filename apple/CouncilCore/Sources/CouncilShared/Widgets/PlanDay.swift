import Foundation

/// A reading plan as the widgets show it on a given day: which day, what to
/// read, whether it is done, and what comes tomorrow. Worked out from the
/// plan the way Home works it out (`PlanToday` in HomeView.swift), so the
/// two always agree.
public struct PlanDay: Sendable, Hashable {
    /// One reading of the day: its name, and the section it opens at.
    public struct Reading: Sendable, Hashable {
        /// "2 Chronicles 19–20".
        public let label: String
        /// "2 Chr 19–20", for the Lock Screen.
        public let shortLabel: String
        /// The section's index in the work, and its content unit, where the
        /// app has told the widget the work's sections.
        public let section: Int
        public let unitID: Int?
    }

    public let plan: ReadingPlan
    /// The day shown, from 0: today's by the date, or the one being read at
    /// the reader's own pace (the day just marked, once today's is done).
    /// Nil when every day is read.
    public let day: Int?
    public let readings: [Reading]
    /// Whether today's reading is marked.
    public let doneToday: Bool
    /// What the next day begins with, for "tomorrow is 2 Chronicles 21".
    public let next: String?
    /// The day to mark read when "Mark today read" is tapped.
    public let dayToMark: Int?

    public init(plan: ReadingPlan, titles: [String?]?, unitIDs: [Int]?, schedule: ReadingSchedule?,
                on date: Date, calendar: Calendar = .current) {
        self.plan = plan
        let showing = plan.day(on: date, calendar: calendar)
        let done: Bool
        if let showing {
            done = plan.byDate ? plan.isRead(showing) : plan.read(on: date, calendar: calendar)
        } else {
            done = plan.read(on: date, calendar: calendar)
        }
        doneToday = done
        // Self-paced, a day marked today moves Home on to the next; the
        // widget keeps naming the day just read, with the next as tomorrow's.
        // Once that was the last day, Home says the plan is finished, and so
        // does the widget.
        let day: Int?
        let following: Int?
        if done, !plan.byDate, showing != nil {
            day = plan.lastDay ?? showing
            following = showing
        } else {
            day = showing
            following = showing.map { $0 + 1 }.flatMap { $0 < plan.days ? $0 : nil }
        }
        self.day = day
        dayToMark = done ? nil : showing
        func readings(of day: Int) -> [Reading] {
            guard let titles else { return [] }
            let found: [(String, Int)]
            if plan.schedule != nil {
                found = plan.readings(day, titles: titles, schedule: schedule).map { reading in
                    (reading.label ?? PortionTitle(titles: titles, portion: reading.sections).title,
                     reading.sections.lowerBound)
                }
            } else {
                let portion = plan.portion(day)
                let name = PortionTitle(titles: titles, portion: portion)
                let label = name.more > 0 ? "\(name.title) +\(name.more)" : name.title
                found = [(label, portion.lowerBound)]
            }
            return found.map { label, section in
                Reading(label: label, shortLabel: BibleBookAbbreviation.shorten(label), section: section,
                        unitID: unitIDs.flatMap { $0.indices.contains(section) ? $0[section] : nil })
            }
        }
        self.readings = day.map(readings(of:)) ?? []
        next = following.flatMap { readings(of: $0).first?.label }
    }

    /// "Day 351 of 365".
    public var dayLabel: String? {
        day.map { "Day \($0 + 1) of \(plan.days)" }
    }

    /// Days after the one shown: "14 days to go".
    public var daysToGo: Int {
        guard let day else { return 0 }
        return max(0, plan.days - day - 1)
    }

    public var isFinished: Bool { day == nil }
}

/// Shorter book names for the Lock Screen's narrow lines: "2 Chr 19–20".
public enum BibleBookAbbreviation {
    static let books: [String: String] = [
        "Genesis": "Gen", "Exodus": "Exod", "Leviticus": "Lev", "Numbers": "Num", "Deuteronomy": "Deut",
        "Joshua": "Josh", "Judges": "Judg", "Ruth": "Ruth", "1 Samuel": "1 Sam", "2 Samuel": "2 Sam",
        "1 Kings": "1 Kgs", "2 Kings": "2 Kgs", "1 Chronicles": "1 Chr", "2 Chronicles": "2 Chr",
        "Ezra": "Ezra", "Nehemiah": "Neh", "Esther": "Esth", "Job": "Job", "Psalms": "Ps", "Psalm": "Ps",
        "Proverbs": "Prov", "Ecclesiastes": "Eccl", "Song of Solomon": "Song", "Isaiah": "Isa",
        "Jeremiah": "Jer", "Lamentations": "Lam", "Ezekiel": "Ezek", "Daniel": "Dan", "Hosea": "Hos",
        "Joel": "Joel", "Amos": "Amos", "Obadiah": "Obad", "Jonah": "Jonah", "Micah": "Mic", "Nahum": "Nah",
        "Habakkuk": "Hab", "Zephaniah": "Zeph", "Haggai": "Hag", "Zechariah": "Zech", "Malachi": "Mal",
        "Matthew": "Matt", "Mark": "Mark", "Luke": "Luke", "John": "John", "Acts": "Acts", "Romans": "Rom",
        "1 Corinthians": "1 Cor", "2 Corinthians": "2 Cor", "Galatians": "Gal", "Ephesians": "Eph",
        "Philippians": "Phil", "Colossians": "Col", "1 Thessalonians": "1 Thess", "2 Thessalonians": "2 Thess",
        "1 Timothy": "1 Tim", "2 Timothy": "2 Tim", "Titus": "Titus", "Philemon": "Phlm", "Hebrews": "Heb",
        "James": "Jas", "1 Peter": "1 Pet", "2 Peter": "2 Pet", "1 John": "1 John", "2 John": "2 John",
        "3 John": "3 John", "Jude": "Jude", "Revelation": "Rev",
    ]

    /// `label` with its book's name shortened where it begins with one
    /// followed by a chapter; anything else as it is.
    public static func shorten(_ label: String) -> String {
        for (name, short) in books where label.hasPrefix(name + " ") {
            let rest = label.dropFirst(name.count + 1)
            guard rest.first?.isNumber == true else { continue }
            return short + " " + rest
        }
        return label
    }
}

extension ReadingSchedule {
    /// A calendar bundled as `reading_<id>.json` (reading_mcheyne.json), in
    /// the app or the widget extension.
    public static func bundled(_ id: String, in bundle: Bundle = .main) -> ReadingSchedule? {
        guard let url = bundle.url(forResource: "reading_\(id)", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? ReadingSchedule(data: data)
    }
}
