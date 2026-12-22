import Foundation

/// One catechism question for Home, from assets/daily_catechism.json (built
/// from the corpus by tools/build_daily_catechism.py).
public struct CatechismQuestion: Sendable, Hashable {
    /// "Q. 1", or the part a question belongs to ("The First Commandment")
    /// where the catechism doesn't number them.
    public let label: String
    public let question: String
    public let answer: String
    /// The catechism and the content unit holding the question, to open it.
    public let sourceID: Int
    public let unitID: Int
    /// The catechism's full title, as the library shows it.
    public let catechismTitle: String

    public init(label: String, question: String, answer: String, sourceID: Int, unitID: Int,
                catechismTitle: String) {
        self.label = label
        self.question = question
        self.answer = answer
        self.sourceID = sourceID
        self.unitID = unitID
        self.catechismTitle = catechismTitle
    }
}

/// The catechisms Home can ask from, and the question for a date: entry
/// (days since 1 January 2000) mod count, counted in the reader's calendar,
/// the same rule the Flutter app's `DailyCatechisms` uses, so both show the
/// same question on the same day. Unlike the verse, which follows the day of
/// the year, the count runs on across New Year, so a long catechism is asked
/// through to its end.
public struct DailyCatechisms: Sendable, Decodable {
    public struct Catechism: Sendable, Decodable, Hashable, Identifiable {
        public let id: String
        public let title: String
        /// The name in the chooser: "Westminster Shorter".
        public let shortTitle: String
        let sourceId: Int
        let questions: [Entry]

        public var count: Int { questions.count }
    }

    struct Entry: Sendable, Decodable, Hashable {
        let label: String
        let question: String
        let answer: String
        let unitId: Int
    }

    /// The preference holding the chosen catechism's id, or `off`. Absent
    /// means the default.
    public static let key = "daily_catechism"
    /// Hides the question from Home.
    public static let off = "off"

    let `default`: String
    public let catechisms: [Catechism]

    public init(data: Data) throws {
        self = try JSONDecoder().decode(DailyCatechisms.self, from: data)
    }

    /// The catechism a stored choice names: the default when nothing (or a
    /// catechism no longer offered) is stored, none when it is `off`.
    public func catechism(for choice: String?) -> Catechism? {
        if choice == Self.off { return nil }
        return catechisms.first { $0.id == choice }
            ?? catechisms.first { $0.id == self.default }
            ?? catechisms.first
    }

    /// The question for `date` from the chosen catechism.
    public func question(for date: Date, choice: String?, calendar: Calendar = .current) -> CatechismQuestion? {
        guard let catechism = catechism(for: choice), !catechism.questions.isEmpty,
              let day = Self.dayNumber(of: date, calendar: calendar)
        else { return nil }
        let entry = catechism.questions[day % catechism.questions.count]
        return CatechismQuestion(label: entry.label, question: entry.question, answer: entry.answer,
                                 sourceID: catechism.sourceId, unitID: entry.unitId,
                                 catechismTitle: catechism.title)
    }

    /// Whole days from 1 January 2000 to `date`'s day in `calendar`: 0 on
    /// that day. Counted between calendar days, so a clock change doesn't
    /// move it.
    public static func dayNumber(of date: Date, calendar: Calendar = .current) -> Int? {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let epoch = utc.date(from: DateComponents(year: 2000, month: 1, day: 1)),
              let today = utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
        else { return nil }
        return utc.dateComponents([.day], from: epoch, to: today).day.map { max(0, $0) }
    }
}
