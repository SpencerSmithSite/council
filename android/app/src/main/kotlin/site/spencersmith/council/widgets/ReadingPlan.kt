package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * A reading plan as the widgets need it: what `ReadingPlan`
 * (lib/src/services/reading_plans.dart) stores under `reading_plans`, and
 * the same rules for which day it is and what that day's portion is.
 */
class ReadingPlan(
    val id: String,
    val name: String,
    val sourceId: Int,
    val title: String,
    private val first: Int,
    private val count: Int,
    val days: Int,
    readDays: Set<Int>,
    /** When a portion was last marked read, and which. */
    private val lastDone: Long?,
    val lastDay: Int?,
    /** The start of the first day when the plan goes by the date. */
    private val dayOne: Long?,
    /** The calendar it follows ("mcheyne"), or null for a stretch of the work. */
    val schedule: String?,
) {
    val readDays: Set<Int> = readDays.filterTo(mutableSetOf()) { it in 0 until days }

    val done: Int get() = readDays.size
    val isFinished: Boolean get() = readDays.size >= days
    val byDate: Boolean get() = dayOne != null
    val fraction: Double get() = if (days == 0) 0.0 else (done.toDouble() / days).coerceIn(0.0, 1.0)
    val nextUnread: Int? get() = (0 until days).firstOrNull { it !in readDays }

    fun isRead(day: Int) = day in readDays

    /**
     * Changes whenever which day comes next may have. "Mark today read"
     * carries the revision it was drawn with, so a button left on the Home
     * screen after the plan was begun again in the app marks nothing.
     */
    val revision: String get() = "${readDays.size}-${lastDay ?: -1}-${lastDone ?: 0}-${dayOne ?: 0}"

    /** Sections ([start] to before [end]) spread evenly over the days. */
    fun portion(day: Int): IntRange {
        val d = day.coerceIn(0, days - 1)
        return first + d * count / days until first + (d + 1) * count / days
    }

    private fun dateDay(date: LocalDate, zone: ZoneId): Int? =
        dayOne?.let { ChronoUnit.DAYS.between(localDate(it, zone), date).toInt() }

    /** The day Home shows on [date], or null once every day is read. */
    fun dayOn(date: LocalDate, zone: ZoneId): Int? {
        val d = dateDay(date, zone)
        return if (d != null && d < days) maxOf(d, 0) else nextUnread
    }

    fun readOn(date: LocalDate, zone: ZoneId): Boolean = lastDone != null && localDate(lastDone, zone) == date

    /** The day a reminder on [date] is for, or null when there is nothing left to read that day. */
    fun reminderDay(date: LocalDate, zone: ZoneId): Int? {
        val day = dayOn(date, zone)
        return if (day == null || isRead(day) || !byDate && readOn(date, zone)) null else day
    }

    companion object {
        private fun localDate(milliseconds: Long, zone: ZoneId): LocalDate =
            Instant.ofEpochMilli(milliseconds).atZone(zone).toLocalDate()

        /** The plans as stored, oldest first; malformed entries are skipped. */
        fun decode(stored: String?): List<ReadingPlan> {
            val raw = array(stored) ?: return emptyList()
            return (0 until raw.length()).mapNotNull { (raw.opt(it) as? JSONObject)?.let(::parse) }
        }

        /**
         * [stored] with day [day] of plan [id] marked read at [now], or null
         * when nothing should be written: the plan is gone, is not as it was
         * at [revision], or has no such day. Only that plan's progress is
         * touched, so whatever else the app stored stays as it wrote it.
         */
        fun marking(stored: String?, id: String, day: Int, revision: String, now: Instant): String? {
            val raw = array(stored) ?: return null
            for (index in 0 until raw.length()) {
                val json = raw.opt(index) as? JSONObject ?: continue
                val plan = parse(json) ?: continue
                if (plan.id != id) continue
                if (plan.revision != revision || day !in 0 until plan.days) return null
                val read = plan.readDays + day
                json.put("read", JSONArray(read.sorted()))
                // What an app from before days could be read out of order
                // takes `done` to mean: the days read without a gap.
                json.put("done", (0 until plan.days).firstOrNull { it !in read } ?: plan.days)
                json.put("lastDone", now.toEpochMilli())
                json.put("lastDay", day)
                return raw.toString()
            }
            return null
        }

        private fun array(stored: String?): JSONArray? = try {
            stored?.let(::JSONArray)
        } catch (_: JSONException) {
            null
        }

        private fun JSONObject.int(name: String): Int? =
            when (val value = opt(name)) {
                is Int -> value
                is Long -> value.toInt().takeIf { it.toLong() == value }
                else -> null
            }

        private fun JSONObject.long(name: String): Long? = (opt(name) as? Number)
            ?.takeIf { it is Int || it is Long }?.toLong()

        private fun parse(raw: JSONObject): ReadingPlan? {
            val id = raw.opt("id") as? String ?: return null
            val name = raw.opt("name") as? String ?: return null
            val sourceId = raw.int("sourceId") ?: return null
            val title = raw.opt("title") as? String ?: return null
            val first = raw.int("first") ?: return null
            val count = raw.int("count") ?: return null
            val days = raw.int("days") ?: return null
            val done = raw.int("done") ?: return null
            raw.long("started") ?: return null
            val schedule = raw.opt("schedule") as? String
            if (first < 0 || days < 1 || done < 0) return null
            if (schedule == null && (count < 1 || days > count)) return null
            val read = raw.opt("read") as? JSONArray
            return ReadingPlan(
                id = id, name = name, sourceId = sourceId, title = title, first = first, count = count, days = days,
                // Plans written before days could be read out of order have
                // only the count: the first `done` days.
                readDays = read?.let { list -> (0 until list.length()).mapNotNullTo(mutableSetOf()) { list.opt(it) as? Int } }
                    ?: (0 until minOf(done, days)).toSet(),
                lastDone = raw.long("lastDone"),
                lastDay = raw.int("lastDay")?.takeIf { it in 0 until days },
                dayOne = raw.long("dayOne"),
                schedule = schedule,
            )
        }
    }
}

/** A reading calendar, from assets/reading_mcheyne.json (Dart's `ReadingSchedule`). */
class ReadingSchedule(val id: String, private val days: List<List<ScheduledReading>>) {
    fun day(day: Int): List<ScheduledReading> = days.getOrElse(day) { emptyList() }

    companion object {
        fun parse(text: String): ReadingSchedule {
            val raw = JSONObject(text)
            val days = raw.getJSONArray("days")
            return ReadingSchedule(raw.getString("id"), (0 until days.length()).map { d ->
                val day = days.getJSONArray(d)
                (0 until day.length()).map { ScheduledReading.parse(day.getString(it)) }
            })
        }
    }
}

/** One reading in a calendar: "Genesis 9-10", "Luke 1:1-38", "Exodus 11:1-12:21". */
class ScheduledReading(
    private val book: String,
    private val firstChapter: Int,
    private val lastChapter: Int,
    private val firstVerse: Int?,
    private val lastVerse: Int?,
) {
    val label: String
        get() = when {
            firstVerse != null && lastVerse != null ->
                if (firstChapter == lastChapter) "$book $firstChapter:$firstVerse–$lastVerse"
                else "$book $firstChapter:$firstVerse–$lastChapter:$lastVerse"
            lastChapter > firstChapter -> "$book $firstChapter–$lastChapter"
            else -> "$book $firstChapter"
        }

    /** The first section it opens, or null when the work lacks its chapters. */
    fun startIn(titles: List<String?>): Int? {
        val start = titles.indexOf("$book $firstChapter")
        if (start < 0) return null
        val end = start + lastChapter - firstChapter
        return start.takeIf { titles.getOrNull(end) == "$book $lastChapter" }
    }

    companion object {
        private val PATTERN = Regex("""(.+?)\s+(\d+)(?::(\d+))?(?:[-–](?:(\d+):)?(\d+))?""")

        /** The app reads the same file and its tests hold every line to parse. */
        fun parse(text: String): ScheduledReading {
            val parts = requireNotNull(PATTERN.matchEntire(text.trim())) { "Unreadable reading $text" }.groupValues
            val chapter = parts[2].toInt()
            val verse = parts[3].toIntOrNull()
            val end = parts[5].toIntOrNull()
            return if (verse != null) ScheduledReading(parts[1], chapter, parts[4].toIntOrNull() ?: chapter, verse, end)
            else ScheduledReading(parts[1], chapter, end ?: chapter, null, null)
        }
    }
}

/**
 * What a day's portion is called: "Genesis 1–3", "Genesis 50 – Exodus 2", or
 * a section's own title and how many more follow it (Dart's `PortionTitle`).
 */
data class PortionTitle(val title: String, val more: Int) {
    val label: String get() = if (more > 0) "$title +$more" else title

    companion object {
        private val NUMBERED = Regex("""(.*\S)\s+(\d+)\s*""")

        fun of(titles: List<String?>, portion: IntRange): PortionTitle {
            fun name(index: Int) = titles.getOrNull(index)?.trim()?.takeIf { it.isNotEmpty() } ?: "Section ${index + 1}"
            val first = name(portion.first)
            if (portion.count() <= 1) return PortionTitle(first, 0)
            val last = name(portion.last)
            val a = NUMBERED.matchEntire(first)?.groupValues
            val b = NUMBERED.matchEntire(last)?.groupValues
            return when {
                a == null || b == null -> PortionTitle(first, portion.count() - 1)
                a[1] == b[1] -> PortionTitle("${a[1]} ${a[2]}–${b[2]}", 0)
                else -> PortionTitle("$first – $last", 0)
            }
        }
    }
}

/**
 * A plan as the widgets show it on a day: which day, what to read, whether
 * it is done, and what comes tomorrow. Swift's `PlanDay`.
 *
 * @param titles the work's section titles, or null where the app hasn't
 *   told the widgets them (the work isn't installed)
 */
class PlanDay(
    val plan: ReadingPlan,
    private val titles: List<String?>?,
    private val unitIds: List<Int>?,
    private val calendar: ReadingSchedule?,
    date: LocalDate,
    zone: ZoneId,
) {
    /** One reading of the day, and the content unit it opens at. */
    data class Reading(val label: String, val section: Int, val unitId: Int?)

    /** Whether today's reading is marked. */
    val doneToday: Boolean

    /** The day shown, from 0; null once every day is read. */
    val day: Int?

    /** The day "Mark today read" marks, or null when there is none to mark. */
    val dayToMark: Int?

    val readings: List<Reading>

    /** What the next day begins with. */
    val next: String?

    init {
        val showing = plan.dayOn(date, zone)
        doneToday = if (showing != null && plan.byDate) plan.isRead(showing) else plan.readOn(date, zone)
        val following: Int?
        if (doneToday && !plan.byDate && showing != null) {
            // Self-paced, a day marked today moves Home on to the next; the
            // widget keeps naming the day just read, with the next as
            // tomorrow's.
            day = plan.lastDay ?: showing
            following = showing
        } else {
            day = showing
            following = showing?.let { it + 1 }?.takeIf { it < plan.days }
        }
        dayToMark = if (doneToday) null else showing
        readings = day?.let(::readings) ?: emptyList()
        next = following?.let { readings(it).firstOrNull()?.label }
    }

    val dayLabel: String? get() = day?.let { "Day ${it + 1} of ${plan.days}" }

    val daysToGo: Int get() = day?.let { maxOf(0, plan.days - it - 1) } ?: 0

    private fun readings(day: Int): List<Reading> {
        val titles = titles ?: return emptyList()
        if (plan.schedule == null) {
            val portion = plan.portion(day)
            return listOf(reading(PortionTitle.of(titles, portion).label, portion.first))
        }
        if (calendar == null || calendar.id != plan.schedule) return emptyList()
        return calendar.day(day).mapNotNull { r -> r.startIn(titles)?.let { reading(r.label, it) } }
    }

    private fun reading(label: String, section: Int) = Reading(label, section, unitIds?.getOrNull(section))
}
