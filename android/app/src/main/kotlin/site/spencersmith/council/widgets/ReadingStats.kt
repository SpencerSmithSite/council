package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONException

/**
 * The days the reader read, one entry a day: written when a plan's day is
 * marked read or a chapter is read to its end. Stored under `reading_log` as
 * a JSON array of "yyyy-MM-dd" (Dart's `ReadingLogStore`,
 * lib/src/services/reading_log.dart; Swift's `ReadingLog`).
 */
object ReadingLog {
    fun decode(stored: String?): Set<Int> {
        if (stored == null) return emptySet()
        return try {
            val raw = JSONArray(stored)
            (0 until raw.length()).mapNotNullTo(mutableSetOf()) { (raw.get(it) as? String)?.let(CalendarDay::parse) }
        } catch (_: JSONException) {
            emptySet()
        }
    }

    fun encode(days: Set<Int>): String = JSONArray(days.sorted().map(CalendarDay::string)).toString()
}

/**
 * What the reading tracker says about the log on a day: the run of days
 * read, the longest run, this week's dots and the season's grid. Swift's
 * `ReadingStats`.
 */
class ReadingStats(private val days: Set<Int>, val today: Int) {
    val readToday: Boolean get() = today in days

    /**
     * The days read in a row up to today. A run whose last day is yesterday
     * still counts: today isn't over, so it can still be kept.
     */
    val currentRun: Int
        get() {
            var day = if (readToday) today else today - 1
            var run = 0
            while (day in days) {
                run++
                day--
            }
            return run
        }

    /** The most days read in a row, ever (up to today). */
    val longestRun: Int
        get() {
            var longest = 0
            var run = 0
            var previous: Int? = null
            for (day in days.sorted()) {
                if (day > today) break
                run = if (previous == day - 1) run + 1 else 1
                longest = maxOf(longest, run)
                previous = day
            }
            return longest
        }

    enum class Dot {
        /** A day read (today included, once read). */
        READ,

        /** Today, not read yet: an open ring in the accent. */
        TODAY,

        /** A day gone by without reading. */
        MISSED,

        /** A day still to come. */
        FUTURE,
    }

    /** Sunday first: the week holding today, a dot a day. */
    val week: List<Dot>
        get() {
            val sunday = today - CalendarDay.weekday(today)
            return (sunday until sunday + 7).map { day ->
                when {
                    day in days && day <= today -> Dot.READ
                    day == today -> Dot.TODAY
                    day < today -> Dot.MISSED
                    else -> Dot.FUTURE
                }
            }
        }

    val readThisWeek: Int get() = week.count { it == Dot.READ }

    enum class Cell { READ, UNREAD, TODAY, TODAY_READ, FUTURE }

    /** The month [month] (1 for January) is named over column [column]. */
    data class MonthLabel(val column: Int, val month: Int)

    /** A column a week, Sunday at the top, the last holding today. */
    class Season(val columns: List<List<Cell>>, val months: List<MonthLabel>, val firstDay: Int)

    private val firstSunday: Int get() = today - CalendarDay.weekday(today) - (SEASON_WEEKS - 1) * 7

    val season: Season
        get() {
            val columns = mutableListOf<List<Cell>>()
            val months = mutableListOf<MonthLabel>()
            var previous: Int? = null
            for (week in 0 until SEASON_WEEKS) {
                val sunday = firstSunday + week * 7
                columns += (sunday until sunday + 7).map { day ->
                    when {
                        day > today -> Cell.FUTURE
                        day == today -> if (readToday) Cell.TODAY_READ else Cell.TODAY
                        day in days -> Cell.READ
                        else -> Cell.UNREAD
                    }
                }
                // A month is named over the first week it begins in; the first
                // column carries none, so no label sits over half a month.
                val month = CalendarDay.date(sunday + 6).monthValue
                if (previous != null && month != previous) months += MonthLabel(week, month)
                previous = month
            }
            return Season(columns, months, firstSunday)
        }

    /**
     * How many of the grid's days were read, of those up to today, or since
     * the first day logged when that is later: a new reader isn't told they
     * missed the months before they began.
     */
    val seasonCount: Pair<Int, Int>
        get() {
            val start = maxOf(firstSunday, days.minOrNull() ?: today)
            val span = if (start <= today) start..today else today..today
            return span.count { it in days } to span.count()
        }

    val seasonSentence: String
        get() {
            val (read, of) = seasonCount
            return when {
                days.isEmpty() || (read == 0 && of == 1) -> "Your reading starts here."
                of == 1 -> "You read today."
                else -> "You read on $read of the last $of days."
            }
        }

    companion object {
        /** About four months, a column a week. */
        const val SEASON_WEEKS = 18
    }
}
