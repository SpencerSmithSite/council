package site.spencersmith.council.widgets

import java.time.LocalDate

/**
 * The seasons of the church year in the Western reckoning, for the
 * church-year widget: Swift's `LiturgicalCalendar`, rule for rule.
 *
 * Christmas and Epiphany are fixed; Lent, Easter and Pentecost follow Easter,
 * found by the Gregorian computus; Advent begins on the fourth Sunday before
 * Christmas.
 */
object ChurchYear {
    enum class Colour { VIOLET, ROSE, WHITE, GREEN, RED }

    enum class Season(val title: String, val colour: Colour) {
        ADVENT("Advent", Colour.VIOLET),
        CHRISTMAS("Christmastide", Colour.WHITE),
        EPIPHANY("Epiphany", Colour.GREEN),
        LENT("Lent", Colour.VIOLET),
        HOLY_WEEK("Holy Week", Colour.RED),
        EASTER("Eastertide", Colour.WHITE),
        PENTECOST("Pentecost", Colour.RED),
        ORDINARY("After Pentecost", Colour.GREEN),
    }

    /**
     * @property feast the feast the season leads to, [daysToFeast] off (0 on
     *   the day itself)
     * @property week the week of the season, from 1; 0 for the days of Lent
     *   before its first Sunday
     * @property name the day's own name, where it has one ("Ash Wednesday")
     * @property candlesLit in Advent, how many of the wreath's four candles
     *   are lit; null outside it
     */
    data class Day(
        val season: Season,
        val feast: String,
        val daysToFeast: Int,
        val week: Int,
        val name: String?,
        val weekday: Int,
        val candlesLit: Int? = null,
    ) {
        /** "8 days to Christmas", or the feast's own name on its day. */
        val countdown: String
            get() = when (daysToFeast) {
                0 -> feast
                1 -> "1 day to $feast"
                else -> "$daysToFeast days to $feast"
            }

        /** "Thursday, third week"; "Ash Wednesday"; "Thursday, Holy Week". */
        val dayLine: String
            get() {
                if (name != null) return name
                val dayName = WEEKDAYS[weekday]
                return when {
                    season == Season.HOLY_WEEK -> "$dayName, Holy Week"
                    season == Season.LENT && week == 0 -> "$dayName after Ash Wednesday"
                    else -> "$dayName, ${ordinal(week)} week"
                }
            }
    }

    /** The church-year day for a [CalendarDay] number. */
    fun day(today: Int): Day {
        val year = CalendarDay.date(today).year
        val weekday = CalendarDay.weekday(today)
        val advent = adventSunday(year)
        val christmas = number(year, 12, 25)
        if (today in advent until christmas) {
            val week = (today - advent) / 7 + 1
            return Day(Season.ADVENT, "Christmas", christmas - today, week,
                if (today == advent) "Advent Sunday" else null, weekday, minOf(week, 4))
        }
        if (today >= christmas) return christmastide(today, christmas, number(year + 1, 1, 6), weekday)
        val epiphany = number(year, 1, 6)
        if (today < epiphany) return christmastide(today, number(year - 1, 12, 25), epiphany, weekday)
        val easter = easterDay(year)
        val ashWednesday = easter - 46
        if (today < ashWednesday) {
            return Day(Season.EPIPHANY, "Ash Wednesday", ashWednesday - today, (today - epiphany) / 7 + 1,
                if (today == epiphany) "The Epiphany" else null, weekday)
        }
        val palmSunday = easter - 7
        if (today < palmSunday) {
            val firstSunday = ashWednesday + 4
            val week = if (today < firstSunday) 0 else (today - firstSunday) / 7 + 1
            return Day(Season.LENT, "Easter", easter - today, week,
                if (today == ashWednesday) "Ash Wednesday" else null, weekday)
        }
        if (today < easter) {
            val name = when (today - palmSunday) {
                0 -> "Palm Sunday"
                4 -> "Maundy Thursday"
                5 -> "Good Friday"
                6 -> "Holy Saturday"
                else -> null
            }
            return Day(Season.HOLY_WEEK, "Easter", easter - today, 1, name, weekday)
        }
        val pentecost = easter + 49
        if (today < pentecost) {
            val name = when (today - easter) {
                0 -> "Easter Day"
                39 -> "Ascension Day"
                else -> null
            }
            return Day(Season.EASTER, "Pentecost", pentecost - today, (today - easter) / 7 + 1, name, weekday)
        }
        if (today == pentecost) return Day(Season.PENTECOST, "Pentecost", 0, 1, "Pentecost", weekday)
        return Day(Season.ORDINARY, "Advent", advent - today, (today - pentecost) / 7 + 1,
            if (today == pentecost + 7) "Trinity Sunday" else null, weekday)
    }

    private fun christmastide(today: Int, christmas: Int, epiphany: Int, weekday: Int) =
        Day(Season.CHRISTMAS, "Epiphany", epiphany - today, (today - christmas) / 7 + 1,
            if (today == christmas) "Christmas Day" else null, weekday)

    /** The fourth Sunday before Christmas: 27 November to 3 December. */
    fun adventSunday(year: Int): Int {
        val christmas = number(year, 12, 25)
        val weekday = CalendarDay.weekday(christmas)
        return christmas - (if (weekday == 0) 7 else weekday) - 21
    }

    /** Western Easter Day, by the Meeus/Jones/Butcher computus. */
    fun easterDay(year: Int): Int {
        val a = year % 19
        val b = year / 100
        val c = year % 100
        val d = b / 4
        val e = b % 4
        val f = (b + 8) / 25
        val g = (b - f + 1) / 3
        val h = (19 * a + b - d - g + 15) % 30
        val i = c / 4
        val k = c % 4
        val l = (32 + 2 * e + 2 * i - h - k) % 7
        val m = (a + 11 * h + 22 * l) / 451
        val n = h + l - 7 * m + 114
        return number(year, n / 31, n % 31 + 1)
    }

    private fun number(year: Int, month: Int, day: Int) = CalendarDay.number(LocalDate.of(year, month, day))

    private val WEEKDAYS = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")

    private val ORDINALS = listOf(
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
        "eighteenth", "nineteenth", "twentieth", "twenty-first", "twenty-second", "twenty-third",
        "twenty-fourth", "twenty-fifth", "twenty-sixth", "twenty-seventh", "twenty-eighth",
        "twenty-ninth", "thirtieth",
    )

    private fun ordinal(n: Int) = ORDINALS.getOrNull(n - 1) ?: "${n}th"
}
