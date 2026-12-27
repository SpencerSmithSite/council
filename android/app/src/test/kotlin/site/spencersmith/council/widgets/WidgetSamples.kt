package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneOffset

/**
 * What the pictures show: the Apple widgets' samples (WidgetSamples.swift),
 * Thursday 17 December 2026, a reader on day 351 of M'Cheyne's calendar with
 * twelve days read in a row.
 */
object WidgetSamples {
    /** The repository, from `android/app`, where Gradle runs the tests. */
    val repo: File = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "pubspec.yaml").exists() }

    fun asset(name: String): String = File(repo, "assets/$name").readText()

    private val date = LocalDate.of(2026, 12, 17)
    private val today = CalendarDay.number(date)

    private val log: Set<Int> = ((today - 122) until today).toSet() -
        setOf(13, 14, 19, 22, 23, 24, 26, 29, 33, 37, 38, 44, 46, 47, 48, 50, 53, 75, 79, 80, 84, 95, 101).map { today - it }.toSet()

    /** The King James's sections, as the golden file lists its books. */
    val kingJames: List<String> by lazy {
        val books = JSONObject(File(repo, "shared/golden/widgets/widgets.json").readText()).getJSONArray("books")
        (0 until books.length()).flatMap { i ->
            val book = books.getJSONArray(i)
            (1..book.getInt(1)).map { "${book.getString(0)} $it" }
        }
    }

    fun plan(done: Int, days: Int = 365, lastDone: LocalDate? = null): ReadingPlan = ReadingPlan.decode(JSONArray(listOf(JSONObject(mapOf(
        "id" to "1", "name" to "M’Cheyne", "sourceId" to 970, "title" to "The Holy Bible", "first" to 0, "count" to 0,
        "days" to days, "done" to done, "read" to (0 until done).toList(), "started" to 0, "schedule" to "mcheyne",
        "lastDay" to done - 1,
        "lastDone" to (lastDone ?: LocalDate.of(2026, 12, 16)).atTime(7, 0).toInstant(ZoneOffset.UTC).toEpochMilli(),
    )))).toString()).single()

    fun entry(
        evening: Boolean = false,
        answered: Boolean = false,
        accent: WidgetAccent = WidgetAccent.SLATE,
        plan: ReadingPlan? = if (evening) plan(351, lastDone = date) else plan(350),
        log: Set<Int> = this.log,
        empty: Boolean = false,
    ): WidgetEntry {
        val time = LocalDateTime.of(date, java.time.LocalTime.of(if (evening) 20 else 9, 41))
        return WidgetEntry(
            accent = accent,
            stats = ReadingStats(if (empty) emptySet() else if (evening) log + today else log, today),
            plan = if (empty) null else plan?.let {
                PlanDay(it, kingJames, kingJames.indices.map { i -> 24000 + i }, ReadingSchedule.parse(asset("reading_mcheyne.json")), date, ZoneOffset.UTC)
            },
            mirror = if (empty) WidgetMirror() else WidgetMirror(
                continueReading = WidgetMirror.ContinueReading(1220, "The Pilgrim’s Progress", "John Bunyan", "First part", 19, 50),
                installedSources = setOf(967, 589),
            ),
            answerShown = answered,
            churchDay = ChurchYear.day(today),
            verse = { DailyVerses(asset("daily_verses.json")).forDate(date) },
            question = { DailyCatechisms(asset("daily_catechism.json")).forDate(date, if (empty) "off" else null) },
            devotional = { if (empty) null else DailyDevotionals(asset("daily_devotional.json")).forTime(time, null) },
            quote = { DailyQuotes(asset("daily_quotes.json")).forDate(date) },
        )
    }
}
