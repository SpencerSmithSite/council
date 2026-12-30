package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * The widgets' rules against `shared/golden/widgets/widgets.json`, which the
 * Apple app's (CouncilSharedTests/WidgetGoldenTests.swift) and what Dart
 * shares of them (test/widgets_golden_test.dart) are held to as well.
 *
 * After an intended change, regenerate it with
 *
 *     cd android && ./gradlew :app:testDebugUnitTest --tests '*WidgetGoldenTest*' -PupdateGoldens
 */
class WidgetGoldenTest {
    private val file = File(WidgetSamples.repo, "shared/golden/widgets/widgets.json")
    private val golden = JSONObject(file.readText())
    private val update = System.getProperty("council.updateGoldens") == "true"

    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    private fun JSONArray.strings() = (0 until length()).map { getString(it) }
    private fun JSONObject.text(name: String) = opt(name) as? String
    private fun JSONObject.moment(): ZonedDateTime =
        LocalDateTime.parse(getString("now")).atZone(ZoneId.of(optString("zone", "UTC")))

    /** What this app says for each case of [name], beside the case. */
    private fun answers(name: String): List<Pair<JSONObject, Any?>> = golden.getJSONArray(name).objects().map { case ->
        case to when (name) {
            "logs" -> log(case)
            "plans" -> plan(case)
            "marks" -> mark(case)
            "words" -> words(case)
            "times" -> times(case)
            "reminders" -> reminder(case)
            else -> link(case)
        }
    }

    private fun churchYear(): List<List<Any?>> {
        val years = golden.getJSONArray("churchYears")
        return (0 until years.length()).flatMap { i ->
            val first = LocalDate.of(years.getInt(i), 1, 1)
            (0 until first.lengthOfYear()).map { offset ->
                val date = first.plusDays(offset.toLong())
                val day = ChurchYear.day(CalendarDay.number(date))
                listOf(date.toString(), day.season.title, day.countdown, day.dayLine, day.season.colour.name.lowercase(), day.candlesLit)
            }
        }
    }

    private fun log(case: JSONObject): Map<String, Any?> {
        val stats = ReadingStats(ReadingLog.decode(case.getJSONArray("log").toString()),
            CalendarDay.number(LocalDate.parse(case.getString("today"))))
        val season = stats.season
        return mapOf(
            "run" to stats.currentRun, "longest" to stats.longestRun, "readThisWeek" to stats.readThisWeek,
            "week" to stats.week.joinToString("") { it.name.take(1) },
            // A letter a day: Read, Unread, today (T, or t once read), and a
            // point for one still to come.
            "season" to season.columns.map { week ->
                week.joinToString("") {
                    when (it) {
                        ReadingStats.Cell.READ -> "R"
                        ReadingStats.Cell.UNREAD -> "U"
                        ReadingStats.Cell.TODAY -> "T"
                        ReadingStats.Cell.TODAY_READ -> "t"
                        ReadingStats.Cell.FUTURE -> "."
                    }
                }
            },
            "months" to season.months.map { listOf(it.column, it.month) },
            "firstDay" to CalendarDay.string(season.firstDay),
            "count" to stats.seasonCount.toList(), "sentence" to stats.seasonSentence,
        )
    }

    private val schedule = ReadingSchedule.parse(WidgetSamples.asset("reading_mcheyne.json"))

    private fun plan(case: JSONObject): Map<String, Any?> {
        val titles = case.optJSONArray("titles")?.strings()?.map { it.ifEmpty { null } } ?: WidgetSamples.kingJames
        val now = case.moment()
        val plan = ReadingPlan.decode(JSONArray(listOf(case.getJSONObject("plan"))).toString()).single()
        val day = PlanDay(plan, titles, titles.indices.map { 1000 + it }, schedule, now.toLocalDate(), now.zone)
        return mapOf(
            "day" to day.day, "label" to day.dayLabel, "daysToGo" to day.daysToGo, "doneToday" to day.doneToday,
            "dayToMark" to day.dayToMark, "next" to day.next, "done" to plan.done, "revision" to plan.revision,
            "readings" to day.readings.map { listOf(it.label, it.section, it.unitId) },
        )
    }

    /** As `WidgetStore.markRead` does it; null where nothing is marked. */
    private fun mark(case: JSONObject): Map<String, Any?>? {
        val now = case.moment()
        val stored = JSONArray(listOf(case.getJSONObject("plan"))).toString()
        val drawn = ReadingPlan.decode(stored).single()
        val (id, day) = case.getString("planId") to case.getInt("day")
        val current = ReadingPlan.decode(stored).firstOrNull { it.id == id }
        if (current?.dayOn(now.toLocalDate(), now.zone) != day) return null
        val marked = ReadingPlan.marking(stored, id, day, case.text("revision") ?: drawn.revision, now.toInstant()) ?: return null
        val plan = JSONArray(marked).getJSONObject(0)
        val log = ReadingLog.decode(case.getJSONArray("log").toString()) + CalendarDay.number(now.toLocalDate())
        return mapOf("read" to plan.getJSONArray("read"), "done" to plan.get("done"), "lastDay" to plan.get("lastDay"),
            "lastDone" to plan.get("lastDone"), "log" to JSONArray(ReadingLog.encode(log)))
    }

    private val verses = DailyVerses(WidgetSamples.asset("daily_verses.json"))
    private val catechisms = DailyCatechisms(WidgetSamples.asset("daily_catechism.json"))
    private val devotionals = DailyDevotionals(WidgetSamples.asset("daily_devotional.json"))
    private val quotes = DailyQuotes(WidgetSamples.asset("daily_quotes.json"))

    private fun words(case: JSONObject): Map<String, Any?> {
        val now = case.moment().toLocalDateTime()
        val date = now.toLocalDate()
        return mapOf(
            "verse" to verses.forDate(date)?.let { listOf(it.reference, it.unitId) },
            "question" to catechisms.forDate(date, case.text("catechism"))?.let { listOf(it.catechismTitle, it.label, it.unitId) },
            "devotional" to devotionals.forTime(now, case.text("devotional"))?.let { listOf(it.evening, it.reference, it.unitId) },
            "quote" to quotes.forDate(date)?.let { listOf(it.attribution, it.unitId) },
        )
    }

    /** The changes over the two days ahead. */
    private fun times(case: JSONObject): List<String> {
        val start = case.moment()
        val end = start.toLocalDate().plusDays(2).atStartOfDay(start.zone)
        return generateSequence(WidgetTimes.nextChange(start), WidgetTimes::nextChange)
            .takeWhile { !it.isAfter(end) }.map { it.toLocalDateTime().toString() }.toList()
    }

    /** What a day's reminder says once a widget has marked a day, and whether one shown stays. */
    private fun reminder(case: JSONObject): Map<String, Any?> {
        val zone = ZoneId.of(case.getString("zone"))
        val on = LocalDate.parse(case.getString("on"))
        val plans = ReadingPlan.decode(case.getJSONArray("plans").toString())
        val works = case.optJSONObject("works")
        val titles = mapOf(970 to WidgetSamples.kingJames) + works?.keys()?.asSequence().orEmpty()
            .associate { id -> id.toInt() to works!!.getJSONArray(id).strings().map { it.ifEmpty { null } } }
        val reminder = ReadingReminder.on(on, zone, plans, titles) { schedule }
        return mapOf(
            "title" to reminder?.title, "body" to reminder?.body,
            "opening" to reminder?.opening?.let { listOf(it.planId, it.sourceId, it.section) },
            "plans" to reminder?.names?.parts?.map { listOf(it.planId, it.day, it.section, it.name) },
        ) + (case.text("shown")?.let { mapOf("stays" to
            (ReadingReminder.stillShown(LocalDate.parse(it), on, zone, plans, ReadingReminder.Names.saying(""), titles) { schedule } != null)) } ?: emptyMap())
    }

    private fun link(case: JSONObject): String = when (case.getString("to")) {
        "home" -> WidgetLink.HOME
        "plan" -> WidgetLink.plan(case.getString("id"))
        "plan-days" -> WidgetLink.planDays(case.getString("id"))
        "reader" -> WidgetLink.reader(case.getInt("source"), case.getString("title"), if (case.has("unit")) case.getInt("unit") else null)
        "catechism-answer" -> WidgetLink.CATECHISM_ANSWER
        else -> WidgetLink.DEVOTIONAL
    }

    private val sections = listOf("logs", "plans", "marks", "words", "times", "links", "reminders")

    @Test
    fun `the church year is the golden file's`() {
        if (update) return
        val recorded = golden.getJSONArray("churchYear")
        val year = churchYear()
        assertEquals(year.size, recorded.length())
        year.forEachIndexed { index, day -> assertEquals(json(day), json(recorded.getJSONArray(index))) }
    }

    @Test
    fun `every case is the golden file's`() {
        if (update) return
        for (name in sections) for ((case, answer) in answers(name)) {
            assertEquals("$name: ${case.text("id") ?: case}", json(case.get("expect")), json(answer))
        }
    }

    @Test
    fun `rewrite the golden file when asked`() {
        if (!update) return
        val lines = mutableListOf("""  "comment": ${json(COMMENT)}""")
        lines += """  "books": ${json(golden.get("books"))}"""
        lines += """  "churchYears": ${json(golden.get("churchYears"))}"""
        fun list(name: String, rows: List<Any?>) {
            lines += rows.joinToString(",\n", "  \"$name\": [\n", "\n  ]") { "    ${json(it)}" }
        }
        list("churchYear", churchYear())
        for (name in sections) list(name, answers(name).map { (case, answer) ->
            case.keys().asSequence().associateWith { case.get(it) } + ("expect" to answer)
        })
        file.writeText(lines.joinToString(",\n", "{\n", "\n}\n"))
    }

    /** JSON with its keys in order, so that equal values are equal text. */
    private fun json(value: Any?): String = when (value) {
        null, JSONObject.NULL -> "null"
        is JSONObject -> json(value.keys().asSequence().associateWith { value.get(it) })
        is JSONArray -> json((0 until value.length()).map { value.get(it) })
        is Map<*, *> -> value.entries.sortedBy { ORDER.indexOf(it.key).let { at -> if (at < 0) 1 else 0 }.toString() + it.key }
            .joinToString(", ", "{", "}") { "\"${it.key}\": ${json(it.value)}" }
        is Iterable<*> -> value.joinToString(", ", "[", "]") { json(it) }
        is Number, is Boolean -> value.toString()
        else -> "\"" + value.toString().replace("\\", "\\\\").replace("\"", "\\\"") + "\""
    }

    private companion object {
        /** Keys that open a line, so a case can be found by reading. */
        val ORDER = listOf("id", "to")
        const val COMMENT = "Generated by WidgetGoldenTest.kt (android/app/src/test); see README.md. The widgets' rules: the " +
            "church year day by day, what the reading tracker says of a log, a plan as it stands on a day, what marking " +
            "it read writes, the day's words, when the widgets change by themselves, the links their taps carry, and the reminders left once a day is marked."
    }
}
