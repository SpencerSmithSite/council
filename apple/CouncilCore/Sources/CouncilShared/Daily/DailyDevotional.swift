import Foundation

/// The books Home can read a devotional from.
public enum DevotionalBook: String, Sendable, CaseIterable, Identifiable {
    /// *Morning and Evening*: a reading for each morning and each evening.
    case morningEvening = "morning-evening"
    /// *Faith's Checkbook*: a promise for each day.
    case checkbook

    public var id: String { rawValue }

    /// The name in the menus.
    public var shortTitle: String {
        switch self {
        case .morningEvening: "Morning and Evening"
        case .checkbook: "Faith\u{2019}s Checkbook"
        }
    }
}

/// Today's reading for Home, from assets/daily_devotional.json (built from
/// the corpus by tools/build_daily_devotional.py).
public struct DevotionalReading: Sendable, Hashable {
    public let book: DevotionalBook
    /// Morning or evening, for *Morning and Evening*; nil for the Checkbook.
    public let evening: Bool?
    /// The Checkbook's title for the day ("The Bible's First Promise").
    public let title: String?
    /// The Scripture the reading is on, without quotation marks.
    public let text: String
    public let reference: String
    /// The reading's opening sentences.
    public let excerpt: String
    /// The work and the content unit holding the reading, to open it. The
    /// work is in the Charles Spurgeon pack, so it may not be installed.
    public let sourceID: Int
    public let unitID: Int
    /// The work's full title, as the library shows it.
    public let sourceTitle: String
    /// For the Checkbook, whose sections each hold several days: the day's
    /// title as the reader shows it, to bring it into view.
    public let find: String?

    public init(book: DevotionalBook, evening: Bool?, title: String?, text: String, reference: String,
                excerpt: String, sourceID: Int, unitID: Int, sourceTitle: String, find: String?) {
        self.book = book
        self.evening = evening
        self.title = title
        self.text = text
        self.reference = reference
        self.excerpt = excerpt
        self.sourceID = sourceID
        self.unitID = unitID
        self.sourceTitle = sourceTitle
        self.find = find
    }
}

/// Spurgeon's readings by date: each book's entry for the reader's calendar
/// day, the same rule as the Flutter app's `DailyDevotionals`. Unlike the
/// catechism, which runs on through its questions, these are dated: 29
/// February is read only in leap years, as in the books.
public struct DailyDevotionals: Sendable {
    /// The preference holding the chosen book's id, or `off`. Absent means
    /// the default, *Morning and Evening*.
    public static let key = "daily_devotional"
    /// Hides the devotional from Home.
    public static let off = "off"
    /// The hour from which Home offers the evening reading: 5 PM. Before 5
    /// AM it is still the evening before, as Home's greeting says.
    public static let eveningHour = 17
    public static let morningHour = 5

    /// The pack holding both books.
    public let pack: String
    private let sources: [DevotionalBook: (id: Int, title: String)]
    private let morningEvening: [String: (morning: Entry, evening: Entry)]
    private let checkbook: [String: Entry]

    struct Entry: Sendable, Decodable {
        let title: String?
        let find: String?
        let text: String
        let reference: String
        let excerpt: String
        let unitId: Int
    }

    private struct Document: Decodable {
        struct Book<Day: Decodable>: Decodable {
            let sourceId: Int
            let title: String
            let days: [Day]
        }
        struct MorningEveningDay: Decodable {
            let date: String
            let morning: Entry
            let evening: Entry
        }
        struct CheckbookDay: Decodable {
            let date: String
            let title: String?
            let find: String?
            let text: String
            let reference: String
            let excerpt: String
            let unitId: Int
        }
        let pack: String
        let morningEvening: Book<MorningEveningDay>
        let checkbook: Book<CheckbookDay>
    }

    public init(data: Data) throws {
        let doc = try JSONDecoder().decode(Document.self, from: data)
        pack = doc.pack
        sources = [
            .morningEvening: (doc.morningEvening.sourceId, doc.morningEvening.title),
            .checkbook: (doc.checkbook.sourceId, doc.checkbook.title),
        ]
        morningEvening = Dictionary(doc.morningEvening.days.map { ($0.date, ($0.morning, $0.evening)) },
                                    uniquingKeysWith: { first, _ in first })
        checkbook = Dictionary(doc.checkbook.days.map {
            ($0.date, Entry(title: $0.title, find: $0.find, text: $0.text, reference: $0.reference,
                            excerpt: $0.excerpt, unitId: $0.unitId))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The source id of each book, to ask the library whether it holds them.
    public var sourceIDs: [Int] { sources.values.map(\.id) }

    /// The book a stored choice names: the default when nothing (or a book
    /// no longer offered) is stored, none when it is `off`.
    public static func book(for choice: String?) -> DevotionalBook? {
        if choice == off { return nil }
        return choice.flatMap(DevotionalBook.init(rawValue:)) ?? .morningEvening
    }

    /// Whether `date` falls in the evening reading's hours.
    public static func isEvening(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= eveningHour || hour < morningHour
    }

    /// The month and day a reading at `date` belongs to ("12-13"): before
    /// 5 AM, the day before's.
    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        var day = date
        if calendar.component(.hour, from: date) < morningHour,
           let before = calendar.date(byAdding: .day, value: -1, to: date) {
            day = before
        }
        let parts = calendar.dateComponents([.month, .day], from: day)
        return String(format: "%02d-%02d", parts.month ?? 1, parts.day ?? 1)
    }

    /// The next moment the reading changes after `date`: 5 AM or 5 PM.
    public static func nextChange(after date: Date, calendar: Calendar = .current) -> Date {
        [morningHour, eveningHour].compactMap {
            calendar.nextDate(after: date, matching: DateComponents(hour: $0, minute: 0, second: 0),
                              matchingPolicy: .nextTime)
        }.min() ?? date.addingTimeInterval(3600)
    }

    /// The reading for `date` from the chosen book. `evening` overrides the
    /// time of day for *Morning and Evening*, when the reader turns to the
    /// other reading.
    public func reading(for date: Date, choice: String?, evening: Bool? = nil,
                        calendar: Calendar = .current) -> DevotionalReading? {
        guard let book = Self.book(for: choice), let source = sources[book] else { return nil }
        let key = Self.dateKey(for: date, calendar: calendar)
        let entry: Entry
        var isEveningReading: Bool?
        switch book {
        case .morningEvening:
            guard let day = morningEvening[key] else { return nil }
            let showEvening = evening ?? Self.isEvening(date, calendar: calendar)
            isEveningReading = showEvening
            entry = showEvening ? day.evening : day.morning
        case .checkbook:
            guard let day = checkbook[key] else { return nil }
            entry = day
        }
        return DevotionalReading(book: book, evening: isEveningReading, title: entry.title, text: entry.text,
                                 reference: entry.reference, excerpt: entry.excerpt, sourceID: source.id,
                                 unitID: entry.unitId, sourceTitle: source.title, find: entry.find)
    }
}
