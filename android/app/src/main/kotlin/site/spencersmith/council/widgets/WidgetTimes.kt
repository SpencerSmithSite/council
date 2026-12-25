package site.spencersmith.council.widgets

import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime

/**
 * When what the widgets show changes by itself: each midnight (the day's
 * verse, question, plan day and church day, and the catechism's answer hidden
 * again) and each of Spurgeon's turns, at 5 AM and 5 PM. Swift's
 * `WidgetTimes`.
 */
object WidgetTimes {
    fun nextChange(after: ZonedDateTime): ZonedDateTime {
        val today = after.toLocalDate()
        return listOf(
            at(today, DailyDevotionals.MORNING_HOUR, after),
            at(today, DailyDevotionals.EVENING_HOUR, after),
            // Where a clock change skips midnight, the day's first moment.
            today.plusDays(1).atStartOfDay(after.zone),
        ).filter { it.isAfter(after) }.min()
    }

    private fun at(date: LocalDate, hour: Int, like: ZonedDateTime) =
        ZonedDateTime.of(date, LocalTime.of(hour, 0), like.zone)
}
