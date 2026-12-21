import Foundation

/// One verse for Home, from assets/daily_verses.json (built from the bundled
/// King James Version by tools/build_daily_verses.py).
public struct DailyVerse: Sendable, Hashable {
    public let reference: String
    public let text: String
    /// The KJV source and the chapter's content unit, to open the passage.
    public let sourceID: Int
    public let unitID: Int

    public init(reference: String, text: String, sourceID: Int, unitID: Int) {
        self.reference = reference
        self.text = text
        self.sourceID = sourceID
        self.unitID = unitID
    }
}

/// The verse for a date: entry (day of year - 1) mod count, the same rule the
/// Flutter app's `DailyVerses` uses, so both show the same verse on the same
/// day.
public struct DailyVerses: Sendable, Decodable {
    struct Entry: Sendable, Decodable {
        let reference: String
        let text: String
        let unitId: Int
    }

    let sourceId: Int
    let verses: [Entry]

    public init(data: Data) throws {
        self = try JSONDecoder().decode(DailyVerses.self, from: data)
    }

    /// The verse for `date`, by its day of the year in `calendar`.
    public func verse(for date: Date, calendar: Calendar = .current) -> DailyVerse? {
        guard !verses.isEmpty, let day = calendar.ordinality(of: .day, in: .year, for: date) else {
            return nil
        }
        let entry = verses[(day - 1) % verses.count]
        return DailyVerse(reference: entry.reference, text: entry.text, sourceID: sourceId, unitID: entry.unitId)
    }
}
