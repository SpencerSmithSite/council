import Foundation

/// The seasons of the church year in the Western reckoning (Roman Catholic,
/// Anglican, Lutheran, Reformed and Methodist calendars agree on these), for
/// the church-year widget: what season a day is in, how far to the feast it
/// leads to, and which week of the season it is.
///
/// Christmas and Epiphany are fixed; Lent, Easter and Pentecost follow
/// Easter, found by the Gregorian computus; Advent begins on the fourth
/// Sunday before Christmas. The Orthodox Pascha, by the Julian computus, is
/// here too for a later Eastern calendar, but the widget follows the Western
/// one for now.
public enum LiturgicalCalendar {
    public enum Season: String, Sendable, CaseIterable {
        case advent, christmas, epiphany, lent, holyWeek, easter, pentecost, ordinary

        /// "Advent", "Holy Week", "After Pentecost".
        public var name: String {
            switch self {
            case .advent: "Advent"
            case .christmas: "Christmastide"
            case .epiphany: "Epiphany"
            case .lent: "Lent"
            case .holyWeek: "Holy Week"
            case .easter: "Eastertide"
            case .pentecost: "Pentecost"
            case .ordinary: "After Pentecost"
            }
        }

        /// The season's colour, as the churches that keep colours vest it.
        public var colour: Colour {
            switch self {
            case .advent, .lent: .violet
            case .christmas, .easter: .white
            case .epiphany, .ordinary: .green
            case .holyWeek, .pentecost: .red
            }
        }
    }

    public enum Colour: String, Sendable {
        case violet, rose, white, green, red
    }

    /// A day of the church year, as the widget tells it.
    public struct Day: Sendable, Hashable {
        public let season: Season
        /// The feast the season leads to and how many days off it is:
        /// ("Christmas", 8). Zero on the day itself.
        public let feast: String
        public let daysToFeast: Int
        /// The week of the season, from 1; 0 for the days of Lent before
        /// its first Sunday.
        public let week: Int
        /// The day's own name, where it has one ("Christmas Day",
        /// "Ash Wednesday", "Palm Sunday").
        public let name: String?
        /// 0 for Sunday.
        public let weekday: Int
        /// In Advent, how many of the wreath's four candles are lit: one a
        /// week. Nil outside Advent.
        public let candlesLit: Int?

        /// "8 days to Christmas", "1 day to Easter", or the feast's own name
        /// on its day.
        public var countdown: String {
            switch daysToFeast {
            case 0: feast
            case 1: "1 day to \(feast)"
            default: "\(daysToFeast) days to \(feast)"
            }
        }

        /// "Thursday, third week"; "Ash Wednesday"; "Saturday after Ash
        /// Wednesday"; "Thursday, Holy Week".
        public var dayLine: String {
            if let name { return name }
            let dayName = LiturgicalCalendar.weekdayNames[weekday]
            switch season {
            case .holyWeek: return "\(dayName), Holy Week"
            case .lent where week == 0: return "\(dayName) after Ash Wednesday"
            default: return "\(dayName), \(LiturgicalCalendar.ordinal(week)) week"
            }
        }

        /// The Lock Screen's line: "Advent · 8 days", or the day's name.
        public var inline: String {
            if daysToFeast == 0 { return feast }
            return "\(season.name) · \(daysToFeast == 1 ? "1 day" : "\(daysToFeast) days")"
        }
    }

    /// The church-year day `date` falls on in `calendar`.
    public static func day(for date: Date, calendar: Calendar = .current) -> Day {
        let today = CalendarDay.number(of: date, calendar: calendar)
        return day(today)
    }

    /// The church-year day for a `CalendarDay` number.
    public static func day(_ today: Int) -> Day {
        let year = CalendarDay.components(of: today).year
        let weekday = CalendarDay.weekday(of: today)
        // Advent of this calendar year has begun by December's turn at the
        // latest; before it, the days belong to the church year that began
        // the Advent before.
        let advent = adventSunday(year)
        let christmas = CalendarDay.number(year: year, month: 12, day: 25)
        if today >= advent && today < christmas {
            let week = (today - advent) / 7 + 1
            return Day(season: .advent, feast: "Christmas", daysToFeast: christmas - today,
                       week: week, name: today == advent ? "Advent Sunday" : nil,
                       weekday: weekday, candlesLit: min(week, 4))
        }
        if today >= christmas {
            // 25 to 31 December.
            let epiphany = CalendarDay.number(year: year + 1, month: 1, day: 6)
            return christmastide(today, christmas: christmas, epiphany: epiphany, weekday: weekday)
        }
        let lastChristmas = CalendarDay.number(year: year - 1, month: 12, day: 25)
        let epiphany = CalendarDay.number(year: year, month: 1, day: 6)
        if today < epiphany {
            return christmastide(today, christmas: lastChristmas, epiphany: epiphany, weekday: weekday)
        }
        let easter = easterDay(year)
        let ashWednesday = easter - 46
        if today < ashWednesday {
            return Day(season: .epiphany, feast: "Ash Wednesday", daysToFeast: ashWednesday - today,
                       week: (today - epiphany) / 7 + 1, name: today == epiphany ? "The Epiphany" : nil,
                       weekday: weekday, candlesLit: nil)
        }
        let palmSunday = easter - 7
        if today < palmSunday {
            let firstSunday = ashWednesday + 4
            let week = today < firstSunday ? 0 : (today - firstSunday) / 7 + 1
            return Day(season: .lent, feast: "Easter", daysToFeast: easter - today, week: week,
                       name: today == ashWednesday ? "Ash Wednesday" : nil, weekday: weekday, candlesLit: nil)
        }
        if today < easter {
            let names = [0: "Palm Sunday", 4: "Maundy Thursday", 5: "Good Friday", 6: "Holy Saturday"]
            return Day(season: .holyWeek, feast: "Easter", daysToFeast: easter - today, week: 1,
                       name: names[today - palmSunday], weekday: weekday, candlesLit: nil)
        }
        let pentecost = easter + 49
        if today < pentecost {
            let name: String? = switch today - easter {
            case 0: "Easter Day"
            case 39: "Ascension Day"
            default: nil
            }
            return Day(season: .easter, feast: "Pentecost", daysToFeast: pentecost - today,
                       week: (today - easter) / 7 + 1, name: name, weekday: weekday, candlesLit: nil)
        }
        if today == pentecost {
            return Day(season: .pentecost, feast: "Pentecost", daysToFeast: 0, week: 1,
                       name: "Pentecost", weekday: weekday, candlesLit: nil)
        }
        // From the day after Pentecost to the eve of Advent.
        return Day(season: .ordinary, feast: "Advent", daysToFeast: advent - today,
                   week: (today - pentecost) / 7 + 1,
                   name: today == pentecost + 7 ? "Trinity Sunday" : nil,
                   weekday: weekday, candlesLit: nil)
    }

    private static func christmastide(_ today: Int, christmas: Int, epiphany: Int, weekday: Int) -> Day {
        Day(season: .christmas, feast: "Epiphany", daysToFeast: epiphany - today,
            week: (today - christmas) / 7 + 1, name: today == christmas ? "Christmas Day" : nil,
            weekday: weekday, candlesLit: nil)
    }

    /// The first Sunday of Advent in `year`: the fourth Sunday before
    /// Christmas Day, so between 27 November and 3 December.
    public static func adventSunday(_ year: Int) -> Int {
        let christmas = CalendarDay.number(year: year, month: 12, day: 25)
        let weekday = CalendarDay.weekday(of: christmas)
        // The Sunday before Christmas (a week before, when it is a Sunday),
        // then three more back.
        let lastSunday = christmas - (weekday == 0 ? 7 : weekday)
        return lastSunday - 21
    }

    /// Western Easter Day in `year`, by the anonymous Gregorian computus
    /// (Meeus/Jones/Butcher), as a `CalendarDay` number.
    public static func easterDay(_ year: Int) -> Int {
        let (month, day) = gregorianEaster(year)
        return CalendarDay.number(year: year, month: month, day: day)
    }

    /// Month and day of Western Easter in `year`.
    public static func gregorianEaster(_ year: Int) -> (month: Int, day: Int) {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return (n / 31, n % 31 + 1)
    }

    /// The Orthodox Pascha in `year` by the Julian computus (Meeus), given
    /// as a Gregorian `CalendarDay` number.
    public static func orthodoxEasterDay(_ year: Int) -> Int {
        let a = year % 4
        let b = year % 7
        let c = year % 19
        let d = (19 * c + 15) % 30
        let e = (2 * a + 4 * b - d + 34) % 7
        let n = d + e + 114
        // The Julian date, then the calendars' difference in that century:
        // 13 days from March 1900 to February 2100.
        let julianDays = CalendarDay.number(year: year, month: n / 31, day: n % 31 + 1)
        let difference = year / 100 - year / 400 - 2
        return julianDays + difference
    }

    static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    private static let ordinals = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
        "eighteenth", "nineteenth", "twentieth", "twenty-first", "twenty-second", "twenty-third",
        "twenty-fourth", "twenty-fifth", "twenty-sixth", "twenty-seventh", "twenty-eighth",
        "twenty-ninth", "thirtieth",
    ]

    /// "third", for the third week.
    static func ordinal(_ n: Int) -> String {
        ordinals.indices.contains(n - 1) ? ordinals[n - 1] : "\(n)th"
    }
}
