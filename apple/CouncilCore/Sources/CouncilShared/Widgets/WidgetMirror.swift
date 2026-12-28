import Foundation

/// What the widgets need that only the app can work out, written by the app
/// into the shared preferences (`AppGroup.defaults`) whenever it changes:
/// the accent and the daily choices from Settings, the section titles of
/// each plan's work (which name a day's portion; the corpus itself stays in
/// the app's container), and the work last open.
///
/// The plans and the reading log live in the shared preferences themselves,
/// so the widget reads them as they are and can mark a day read in place.
public struct WidgetMirror: Codable, Sendable, Hashable {
    /// `QuietAccent`'s raw value: "slate" and the rest.
    public var accent: String?
    /// `DailyCatechisms.key`'s value in the app.
    public var catechismChoice: String?
    /// `DailyDevotionals.key`'s value in the app.
    public var devotionalChoice: String?
    /// Each plan's work's section titles, by source id, "" for a section
    /// with none, and the sections' content unit ids, to open one.
    public var sectionTitles: [Int: [String]]
    public var sectionIDs: [Int: [Int]]
    public var continueReading: ContinueReading?
    /// Works the app holds, of those the widgets may open (the catechisms,
    /// Spurgeon's devotionals, the quotes' works), so a tap goes to the
    /// reader only where there is something to read.
    public var installedSources: Set<Int>
    /// The plans' works that aren't installed, to tell one of those from one
    /// the widgets haven't been told of yet. Nil in a mirror written before
    /// this was kept.
    public var missingSources: Set<Int>?

    public init(accent: String? = nil, catechismChoice: String? = nil, devotionalChoice: String? = nil,
                sectionTitles: [Int: [String]] = [:], sectionIDs: [Int: [Int]] = [:], continueReading: ContinueReading? = nil,
                installedSources: Set<Int> = [], missingSources: Set<Int>? = nil) {
        self.accent = accent
        self.catechismChoice = catechismChoice
        self.devotionalChoice = devotionalChoice
        self.sectionTitles = sectionTitles
        self.sectionIDs = sectionIDs
        self.continueReading = continueReading
        self.installedSources = installedSources
        self.missingSources = missingSources
    }

    /// The work last open, and where.
    public struct ContinueReading: Codable, Sendable, Hashable {
        public let sourceID: Int
        public let title: String
        public let author: String?
        /// The section open ("First part", "Romans 8").
        public let section: String?
        /// The section's place in the work, from 0, and how many it has.
        public let index: Int
        public let count: Int

        public init(sourceID: Int, title: String, author: String?, section: String?, index: Int, count: Int) {
            self.sourceID = sourceID
            self.title = title
            self.author = author
            self.section = section
            self.index = index
            self.count = count
        }

        /// How far through the work, 0 to 1: the open section counted as
        /// read up to its start.
        public var fraction: Double {
            count > 0 ? min(1, max(0, Double(index) / Double(count))) : 0
        }

        /// "38%".
        public var percent: String { "\(Int((fraction * 100).rounded()))%" }
    }

    /// A plan's section titles as the plan model takes them.
    public func titles(of sourceID: Int) -> [String?]? {
        sectionTitles[sourceID].map { $0.map { $0.isEmpty ? nil : $0 } }
    }

    /// The sections of each plan's work, as the reminders take them. A work
    /// whose titles and ids don't match up is left out.
    public var sections: [Int: [SectionHeader]] {
        var out: [Int: [SectionHeader]] = [:]
        for (source, titles) in sectionTitles {
            guard let ids = sectionIDs[source], ids.count == titles.count else { continue }
            out[source] = zip(ids, titles).map {
                SectionHeader(id: $0, title: $1.isEmpty ? nil : $1, unitNumber: nil)
            }
        }
        return out
    }

    static let key = "widget_mirror"

    /// The mirror as last written, or an empty one.
    public static func load(from defaults: UserDefaults = AppGroup.defaults) -> WidgetMirror {
        guard let data = defaults.data(forKey: key),
              let mirror = try? JSONDecoder().decode(WidgetMirror.self, from: data)
        else { return WidgetMirror() }
        return mirror
    }

    /// Writes the mirror; returns whether it changed.
    @discardableResult
    public func save(to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard self != Self.load(from: defaults), let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }
}

/// The small things the widgets themselves write, beside the plans.
public enum WidgetFlags {
    static let catechismShownKey = "widget_catechism_shown"
    static let readAloudKey = "widget_read_aloud"

    /// Whether the catechism widget shows today's answer: it was turned on
    /// today. Tomorrow's question comes hidden again, by itself, since the
    /// day stored is no longer today's.
    public static func catechismAnswerShown(on date: Date = .now, calendar: Calendar = .current,
                                            defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard defaults.object(forKey: catechismShownKey) != nil else { return false }
        return defaults.integer(forKey: catechismShownKey) == CalendarDay.number(of: date, calendar: calendar)
    }

    public static func setCatechismAnswerShown(_ shown: Bool, on date: Date = .now, calendar: Calendar = .current,
                                               defaults: UserDefaults = AppGroup.defaults) {
        if shown {
            defaults.set(CalendarDay.number(of: date, calendar: calendar), forKey: catechismShownKey)
        } else {
            defaults.removeObject(forKey: catechismShownKey)
        }
    }

    /// What read-aloud is doing, for the Control Center control: written by
    /// the app as it starts, pauses and stops.
    public struct ReadAloud: Codable, Sendable, Hashable {
        public var playing: Bool
        /// The passage being read ("John 10"), or the work's title.
        public var title: String?

        public init(playing: Bool, title: String?) {
            self.playing = playing
            self.title = title
        }
    }

    public static func readAloud(defaults: UserDefaults = AppGroup.defaults) -> ReadAloud {
        guard let data = defaults.data(forKey: readAloudKey),
              let state = try? JSONDecoder().decode(ReadAloud.self, from: data)
        else { return ReadAloud(playing: false, title: nil) }
        return state
    }

    /// Returns whether it changed.
    @discardableResult
    public static func setReadAloud(_ state: ReadAloud, defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard state != readAloud(defaults: defaults), let data = try? JSONEncoder().encode(state) else { return false }
        defaults.set(data, forKey: readAloudKey)
        return true
    }
}
