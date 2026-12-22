import Foundation

/// What the reading tracker says about the log on a given day: the run of
/// days read, the longest run, this week's dots and the season's grid.
///
/// Pure arithmetic on `CalendarDay` numbers, so the tests can pin every edge:
/// today not yet read, a missed day, the turn of a week, a year or a month.
public struct ReadingStats: Sendable, Hashable {
    public let log: ReadingLog
    /// Today, as a `CalendarDay` number.
    public let today: Int

    public init(log: ReadingLog, today: Int) {
        self.log = log
        self.today = today
    }

    public init(log: ReadingLog, on date: Date, calendar: Calendar = .current) {
        self.init(log: log, today: CalendarDay.number(of: date, calendar: calendar))
    }

    public var readToday: Bool { log.contains(today) }

    /// The days read in a row up to today. A run whose last day is
    /// yesterday still counts: today isn't over, so it can still be kept.
    public var currentRun: Int {
        var day = readToday ? today : today - 1
        var run = 0
        while log.contains(day) {
            run += 1
            day -= 1
        }
        return run
    }

    /// The most days read in a row, ever (up to today).
    public var longestRun: Int {
        var longest = 0
        var run = 0
        var previous: Int?
        for day in log.days.sorted() where day <= today {
            run = previous == day - 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = day
        }
        return longest
    }

    /// One dot of the week's row.
    public enum Dot: Sendable, Hashable {
        /// A day read (today included, once read).
        case read
        /// Today, not read yet: an open ring in the accent.
        case today
        /// A day gone by without reading.
        case missed
        /// A day still to come: a faint ring.
        case future
    }

    /// Sunday first: the week holding today, a dot a day.
    public var week: [Dot] {
        let sunday = today - CalendarDay.weekday(of: today)
        return (sunday..<(sunday + 7)).map(dot)
    }

    /// How many days of this week are read, for the circular ring.
    public var readThisWeek: Int { week.count(where: { $0 == .read }) }

    private func dot(_ day: Int) -> Dot {
        if log.contains(day), day <= today { return .read }
        if day == today { return .today }
        return day < today ? .missed : .future
    }

    // MARK: - The season

    /// How many weeks the season grid shows: about four months, a column a
    /// week, which the large widget holds at a readable cell size.
    public static let seasonWeeks = 18

    /// The season grid: `seasonWeeks` columns, Sunday at the top of each,
    /// the last holding today.
    public var season: SeasonGrid {
        let lastSunday = today - CalendarDay.weekday(of: today)
        let firstSunday = lastSunday - (Self.seasonWeeks - 1) * 7
        var columns: [[SeasonGrid.Cell]] = []
        var months: [SeasonGrid.MonthLabel] = []
        var previousMonth: Int?
        for week in 0..<Self.seasonWeeks {
            let sunday = firstSunday + week * 7
            columns.append((sunday..<(sunday + 7)).map { day in
                if day > today { return .future }
                if day == today { return .today(read: log.contains(day)) }
                return log.contains(day) ? .read : .unread
            })
            // A month is named over the first week it begins in, the way a
            // wall calendar heads its columns; the first column carries
            // none, so a label never sits over a month only half shown.
            let (_, month, _) = CalendarDay.components(of: sunday + 6)
            if let previousMonth, month != previousMonth {
                months.append(.init(column: week, month: month))
            }
            previousMonth = month
        }
        return SeasonGrid(columns: columns, months: months, firstDay: firstSunday)
    }

    /// "You read on 99 of the last 123 days": the days in the grid up to
    /// today, or since the first day logged when that is later, so a new
    /// reader isn't told they missed the months before they began.
    public var seasonCount: (read: Int, of: Int) {
        let firstShown = today - CalendarDay.weekday(of: today) - (Self.seasonWeeks - 1) * 7
        let start = max(firstShown, log.days.min() ?? today)
        let span = start <= today ? start...today : today...today
        return (span.count(where: { log.contains($0) }), span.count)
    }

    /// The season's count as a sentence, for a reader on their first day too.
    public var seasonSentence: String {
        let count = seasonCount
        if log.days.isEmpty || count.read == 0 && count.of == 1 { return "Your reading starts here." }
        if count.of == 1 { return "You read today." }
        return "You read on \(count.read) of the last \(count.of) days."
    }
}

/// The large tracker's grid: a column a week, Sunday at the top.
public struct SeasonGrid: Sendable, Hashable {
    public enum Cell: Sendable, Hashable {
        case read
        case unread
        /// Today, ringed; filled once read.
        case today(read: Bool)
        /// After today, in this week: left empty.
        case future
    }

    public struct MonthLabel: Sendable, Hashable {
        /// The column the month's name sits over.
        public let column: Int
        /// 1 for January.
        public let month: Int
    }

    public let columns: [[Cell]]
    public let months: [MonthLabel]
    /// The `CalendarDay` of the top-left cell.
    public let firstDay: Int
}
