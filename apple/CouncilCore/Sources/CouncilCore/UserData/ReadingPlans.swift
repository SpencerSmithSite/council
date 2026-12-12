import Foundation

/// A reading plan: a stretch of one work's sections, read a portion a day
/// (Flutter's `ReadingPlan`, lib/src/services/reading_plans.dart).
///
/// The Bible in a year is the KJV's 1,189 chapters over 365 days; a
/// confession is its chapters a few a day; any work in the library can be
/// read the same way. The plan is self-paced: a day's portion moves on when
/// the reader marks it read, not when the calendar turns, so a missed day
/// waits rather than piling up.
public struct ReadingPlan: Sendable, Hashable, Identifiable {
    /// Unique among the plans: the time it was begun, in milliseconds.
    public let id: String
    /// What Home calls it: "The Bible in a year", or the work's title.
    public let name: String
    public let sourceID: Int
    /// The work's title, to open it in the reader.
    public let title: String
    /// The first section in the plan (an index in the work's running order)
    /// and how many sections it runs to.
    public let first: Int
    public let count: Int
    /// How many days the sections are spread over. Never more than `count`,
    /// so no day is empty.
    public let days: Int
    /// How many days' portions have been marked read.
    public var done: Int
    public let started: Date
    /// When the last portion was marked read, to tell whether today's is.
    public var lastDone: Date?

    public init(id: String, name: String, sourceID: Int, title: String, first: Int, count: Int, days: Int,
                done: Int = 0, started: Date = .now, lastDone: Date? = nil) {
        self.id = id
        self.name = name
        self.sourceID = sourceID
        self.title = title
        self.first = first
        self.count = count
        self.days = days
        self.done = done
        self.started = started
        self.lastDone = lastDone
    }

    public var isFinished: Bool { done >= days }

    /// The portion for day `day` (0 for the first), as a range of section
    /// indices: sections spread evenly, so 1,189 chapters over 365 days are
    /// three or four a day, never one and then seven. Integer division, the
    /// same in both apps.
    public func portion(_ day: Int) -> Range<Int> {
        let d = min(max(day, 0), days - 1)
        return (first + d * count / days)..<(first + (d + 1) * count / days)
    }

    /// The portion to read next, or nil once the plan is finished.
    public var current: Range<Int>? { isFinished ? nil : portion(done) }

    /// Whether a portion was marked read on `now`'s calendar day.
    public func read(on now: Date, calendar: Calendar = .current) -> Bool {
        guard let lastDone else { return false }
        return calendar.isDate(lastDone, inSameDayAs: now)
    }

    /// How far through the plan the reader is, 0 to 1.
    public var fraction: Double { days == 0 ? 0 : min(1, Double(done) / Double(days)) }

    var json: [String: Any] {
        var out: [String: Any] = [
            "id": id, "name": name, "sourceId": sourceID, "title": title,
            "first": first, "count": count, "days": days, "done": done,
            "started": Self.milliseconds(started),
        ]
        if let lastDone { out["lastDone"] = Self.milliseconds(lastDone) }
        return out
    }

    init?(json raw: Any) {
        guard let raw = raw as? [String: Any],
              let id = raw["id"] as? String, let name = raw["name"] as? String,
              let sourceID = raw["sourceId"] as? Int, let title = raw["title"] as? String,
              let first = raw["first"] as? Int, let count = raw["count"] as? Int,
              let days = raw["days"] as? Int, let done = raw["done"] as? Int,
              let started = raw["started"] as? Int,
              first >= 0, count >= 1, days >= 1, days <= count, done >= 0
        else { return nil }
        self.init(id: id, name: name, sourceID: sourceID, title: title, first: first, count: count,
                  days: days, done: min(done, days), started: Date(timeIntervalSince1970: Double(started) / 1000),
                  lastDone: (raw["lastDone"] as? Int).map { Date(timeIntervalSince1970: Double($0) / 1000) })
    }

    private static func milliseconds(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }
}

/// The reader's plans, oldest first.
///
/// Stored under `reading_plans` as a JSON array in a string, exactly as the
/// Flutter app's `ReadingPlanStore` writes it. Malformed entries are skipped
/// rather than failing the list.
public struct ReadingPlanStore: Sendable {
    public static let key = "reading_plans"

    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func plans() -> [ReadingPlan] {
        Self.decode(defaults.string(forKey: Self.key))
    }

    /// Adds `plan` at the end.
    public func add(_ plan: ReadingPlan) {
        save(plans().filter { $0.id != plan.id } + [plan])
    }

    public func remove(_ id: String) {
        save(plans().filter { $0.id != id })
    }

    /// Marks the plan's next portion read, at `now`.
    public func markRead(_ id: String, at now: Date = .now) {
        update(id) { plan in
            guard !plan.isFinished else { return }
            plan.done += 1
            plan.lastDone = now
        }
    }

    /// Takes back the last portion marked read: a tap that was meant for
    /// something else. Today no longer counts as read.
    public func markUnread(_ id: String) {
        update(id) { plan in
            guard plan.done > 0 else { return }
            plan.done -= 1
            plan.lastDone = nil
        }
    }

    /// Begins the plan again from its first day.
    public func restart(_ id: String) {
        update(id) { plan in
            plan.done = 0
            plan.lastDone = nil
        }
    }

    private func update(_ id: String, _ change: (inout ReadingPlan) -> Void) {
        save(plans().map { plan in
            guard plan.id == id else { return plan }
            var changed = plan
            change(&changed)
            return changed
        })
    }

    private func save(_ plans: [ReadingPlan]) {
        guard let data = try? JSONSerialization.data(withJSONObject: plans.map(\.json)),
              let text = String(data: data, encoding: .utf8)
        else { return }
        defaults.set(text, forKey: Self.key)
    }

    static func decode(_ stored: String?) -> [ReadingPlan] {
        guard let data = stored?.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        return raw.compactMap(ReadingPlan.init(json:))
    }
}

/// A plan ready to begin: what the chooser lists for the Bible.
public struct ReadingPlanPreset: Sendable, Hashable, Identifiable {
    public let name: String
    /// Where the stretch starts and ends, by section title in the KJV
    /// ("Matthew 1"), so a corpus that orders the books differently still
    /// starts in the right place. Nil for the work's first or last section.
    public let from: String?
    public let through: String?
    public let days: Int

    public var id: String { name }

    public init(_ name: String, from: String? = nil, through: String? = nil, days: Int) {
        self.name = name
        self.from = from
        self.through = through
        self.days = days
    }

    /// The Bible plans: the whole Bible in a year, the New Testament in three
    /// months, the Psalms in a month.
    public static let bible = [
        ReadingPlanPreset("The Bible in a year", days: 365),
        ReadingPlanPreset("The New Testament in 90 days", from: "Matthew 1", days: 90),
        ReadingPlanPreset("The Psalms in a month", from: "Psalms 1", through: "Psalms 150", days: 30),
    ]

    /// The stretch this preset covers in a work with these section titles, or
    /// nil when the work lacks a section it names or has too few for its days.
    public func range(in titles: [String?]) -> (first: Int, count: Int)? {
        guard !titles.isEmpty else { return nil }
        let start = from.map { name in titles.firstIndex { $0 == name } ?? -1 } ?? 0
        let end = through.map { name in titles.firstIndex { $0 == name } ?? -1 } ?? titles.count - 1
        guard start >= 0, end >= start else { return nil }
        let count = end - start + 1
        guard count >= days else { return nil }
        return (start, count)
    }
}

/// One way to pace a work: how many days, and how the chooser says it.
public struct ReadingPace: Sendable, Hashable, Identifiable {
    public let days: Int
    public let label: String
    public let detail: String

    public var id: Int { days }

    /// The paces offered for `count` sections: a few a day (one, two, three,
    /// five) and a few lengths (a month, three months, a year), each only
    /// where it gives every day something to read, longest plan first.
    /// `unit` is "chapter" or "section".
    public static func options(for count: Int, unit: String = "section") -> [ReadingPace] {
        var byDays: [Int: ReadingPace] = [:]
        for perDay in [1, 2, 3, 5] where perDay <= count {
            let days = (count + perDay - 1) / perDay
            guard byDays[days] == nil else { continue }
            let noun = perDay == 1 ? unit : "\(unit)s"
            let amount = perDay == 1 ? "One" : "\(perDay)"
            byDays[days] = ReadingPace(days: days, label: "\(amount) \(noun) a day",
                                       detail: days == 1 ? "1 day" : "\(days) days")
        }
        for (days, name) in [(365, "In a year"), (90, "In three months"), (30, "In a month")]
        where days <= count && byDays[days] == nil {
            byDays[days] = ReadingPace(days: days, label: name, detail: describe(count, days, unit: unit))
        }
        return byDays.values.sorted { $0.days > $1.days }
    }

    /// "5 chapters a day", or "3 or 4 chapters a day" where it varies.
    public static func describe(_ count: Int, _ days: Int, unit: String = "chapter") -> String {
        let low = count / days
        let high = (count + days - 1) / days
        if low == high { return "\(low) \(low == 1 ? unit : "\(unit)s") a day" }
        return "\(low) or \(high) \(unit)s a day"
    }
}

/// What a day's portion is called: "Genesis 1–3", "Genesis 50 – Exodus 2",
/// or a section's own title with how many more follow it.
public struct PortionTitle: Sendable, Hashable {
    public let title: String
    /// How many sections follow the first where the range can't be named by
    /// numbers ("Chapter I. Of the Holy Scripture" and two more); 0 otherwise.
    public let more: Int

    public init(titles: [String?], portion: Range<Int>) {
        func name(_ i: Int) -> String {
            let title = titles.indices.contains(i) ? titles[i]?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            guard let title, !title.isEmpty else { return "Section \(i + 1)" }
            return title
        }
        let first = name(portion.lowerBound)
        guard portion.count > 1 else {
            title = first
            more = 0
            return
        }
        let last = name(portion.upperBound - 1)
        if let a = Self.numbered(first), let b = Self.numbered(last) {
            title = a.stem == b.stem ? "\(a.stem) \(a.number)–\(b.number)" : "\(first) – \(last)"
            more = 0
        } else {
            title = first
            more = portion.count - 1
        }
    }

    /// "Genesis 12" -> ("Genesis", "12"); nil for a title not ending in a
    /// number set off by whitespace.
    static func numbered(_ title: String) -> (stem: String, number: String)? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = trimmed.lastIndex(where: \.isWhitespace) else { return nil }
        let number = trimmed[trimmed.index(after: space)...]
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let stem = trimmed[..<space].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return nil }
        return (stem, String(number))
    }
}
