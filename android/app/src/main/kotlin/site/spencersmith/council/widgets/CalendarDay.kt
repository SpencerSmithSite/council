package site.spencersmith.council.widgets

import java.time.LocalDate

/**
 * A calendar day as a number: whole days from 1 January 2000, the count
 * `DailyCatechisms.dayNumber` uses in both apps. Days are the Gregorian ones
 * where the reader is, so a clock change never moves a day already logged.
 *
 * Swift's `CalendarDay` (apple/CouncilCore/Sources/CouncilShared/Widgets/
 * ReadingLog.swift). `shared/golden/widgets` holds the two to the same
 * answers, as it does every rule in this folder.
 */
object CalendarDay {
    private val EPOCH = LocalDate.of(2000, 1, 1).toEpochDay()

    fun number(date: LocalDate): Int = (date.toEpochDay() - EPOCH).toInt()

    fun date(number: Int): LocalDate = LocalDate.ofEpochDay(EPOCH + number)

    /** 0 for Sunday through 6 for Saturday. 1 January 2000 was a Saturday. */
    fun weekday(number: Int): Int = Math.floorMod(number + 6, 7)

    /** "2026-12-21", how the log stores a day. */
    fun string(number: Int): String {
        val date = date(number)
        return "%04d-%02d-%02d".format(java.util.Locale.ROOT, date.year, date.monthValue, date.dayOfMonth)
    }

    private val PATTERN = Regex("""(\d+)-(\d+)-(\d+)""")

    /** Null for anything but a day there is: not "yesterday", not 2026-02-29. */
    fun parse(text: String): Int? {
        val (year, month, day) = PATTERN.matchEntire(text)?.destructured ?: return null
        return runCatching { number(LocalDate.of(year.toInt(), month.toInt(), day.toInt())) }.getOrNull()
    }
}
