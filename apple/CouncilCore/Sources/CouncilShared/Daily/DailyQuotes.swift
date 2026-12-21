import Foundation

/// A line from a work in the library, for the quote-of-the-day widget, from
/// assets/daily_quotes.json (built from the corpus by
/// tools/build_daily_quotes.py, so every line is the library's own text).
public struct DailyQuote: Sendable, Hashable {
    /// The line, exactly as the work has it.
    public let text: String
    /// "Augustine".
    public let author: String
    /// "Confessions I.1".
    public let citation: String
    /// The source's tradition, as the library names it: "Early Church".
    public let tradition: String?
    public let sourceID: Int
    public let unitID: Int
    /// The work's full title, to open it.
    public let sourceTitle: String

    public init(text: String, author: String, citation: String, tradition: String?, sourceID: Int, unitID: Int,
                sourceTitle: String) {
        self.text = text
        self.author = author
        self.citation = citation
        self.tradition = tradition
        self.sourceID = sourceID
        self.unitID = unitID
        self.sourceTitle = sourceTitle
    }

    /// "Augustine, Confessions"; a confession or catechism by its name
    /// alone.
    public var attribution: String { author.isEmpty ? citation : "\(author), \(citation)" }
}

/// The quote for a date: entry (days since 1 January 2000) mod count, the
/// catechism's rule, so the list runs on across New Year.
public struct DailyQuotes: Sendable, Decodable {
    struct Entry: Sendable, Decodable {
        let text: String
        let author: String
        let citation: String
        let tradition: String?
        let sourceId: Int
        let sourceTitle: String
        let unitId: Int
    }

    let quotes: [Entry]

    public var count: Int { quotes.count }

    /// The works the quotes come from, to ask the library whether it holds
    /// them.
    public var sourceIDs: Set<Int> { Set(quotes.map(\.sourceId)) }

    public init(data: Data) throws {
        self = try JSONDecoder().decode(DailyQuotes.self, from: data)
    }

    public func quote(for date: Date, calendar: Calendar = .current) -> DailyQuote? {
        guard !quotes.isEmpty, let day = DailyCatechisms.dayNumber(of: date, calendar: calendar) else { return nil }
        let entry = quotes[day % quotes.count]
        return DailyQuote(text: entry.text, author: entry.author, citation: entry.citation,
                          tradition: entry.tradition, sourceID: entry.sourceId, unitID: entry.unitId,
                          sourceTitle: entry.sourceTitle)
    }

    /// assets/daily_quotes.json in `bundle`, or nil where it isn't bundled.
    public static func bundled(in bundle: Bundle = .main) -> DailyQuotes? {
        guard let url = bundle.url(forResource: "daily_quotes", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyQuotes(data: data)
    }
}
