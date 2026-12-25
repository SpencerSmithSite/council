package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalDateTime

private fun JSONObject.text(name: String): String? = opt(name) as? String

private fun <T> JSONArray.each(read: (JSONObject) -> T): List<T> = (0 until length()).map { read(getJSONObject(it)) }

/** Home's verse of the day (Dart's `DailyVerse`). */
data class DailyVerse(val reference: String, val text: String, val sourceId: Int, val unitId: Int)

/** assets/daily_verses.json; the verse goes by the day of the year. */
class DailyVerses(json: String) {
    private val verses: List<DailyVerse>

    init {
        val doc = JSONObject(json)
        val source = doc.getInt("sourceId")
        verses = doc.getJSONArray("verses").each {
            DailyVerse(it.getString("reference"), it.getString("text"), source, it.getInt("unitId"))
        }
    }

    fun forDate(date: LocalDate): DailyVerse? =
        if (verses.isEmpty()) null else verses[(date.dayOfYear - 1) % verses.size]
}

/** A catechism's question for the day (Dart's `CatechismQuestion`). */
data class CatechismQuestion(
    val label: String,
    val question: String,
    val answer: String,
    val sourceId: Int,
    val unitId: Int,
    val catechismTitle: String,
)

/** Whole days since 1 January 2000, never negative: `DailyCatechisms.dayNumber`. */
private fun dayNumber(date: LocalDate) = maxOf(0, CalendarDay.number(date))

/** assets/daily_catechism.json; a catechism's questions are asked in turn. */
class DailyCatechisms(json: String) {
    private val defaultId: String
    private val catechisms: List<Pair<String, List<CatechismQuestion>>>

    init {
        val doc = JSONObject(json)
        defaultId = doc.getString("default")
        catechisms = doc.getJSONArray("catechisms").each { c ->
            c.getString("id") to c.getJSONArray("questions").each { q ->
                CatechismQuestion(q.getString("label"), q.getString("question"), q.getString("answer"),
                    c.getInt("sourceId"), q.getInt("unitId"), c.getString("title"))
            }
        }
    }

    /** [choice] is Home's: a catechism's id, "off", or null for the default. */
    fun forDate(date: LocalDate, choice: String?): CatechismQuestion? {
        if (choice == OFF) return null
        val questions = (catechisms.firstOrNull { it.first == choice }
            ?: catechisms.firstOrNull { it.first == defaultId }
            ?: catechisms.firstOrNull())?.second
        return if (questions.isNullOrEmpty()) null else questions[dayNumber(date) % questions.size]
    }

    companion object {
        const val OFF = "off"
    }
}

/**
 * Spurgeon for the hour (Dart's `DevotionalReading`).
 *
 * @property evening null for *Faith's Checkbook*, which has one reading a day
 */
data class DevotionalReading(
    val evening: Boolean?,
    val title: String?,
    val text: String,
    val reference: String,
    val excerpt: String,
    val sourceId: Int,
    val unitId: Int,
)

/** assets/daily_devotional.json: Spurgeon's readings by date. */
class DailyDevotionals(json: String) {
    private val doc = JSONObject(json)
    private val morningEvening = byDate("morningEvening")
    private val checkbook = byDate("checkbook")

    private fun byDate(book: String): Map<String, JSONObject> =
        doc.getJSONObject(book).getJSONArray("days").each { it.getString("date") to it }.toMap()

    /** [choice] is Home's: a book's id, or null for the default. */
    fun forTime(time: LocalDateTime, choice: String?): DevotionalReading? {
        if (choice == OFF) return null
        // Before 5 AM it is still the evening before, as on Home.
        val day = if (time.hour < MORNING_HOUR) time.toLocalDate().minusDays(1) else time.toLocalDate()
        val key = "%02d-%02d".format(java.util.Locale.ROOT, day.monthValue, day.dayOfMonth)
        if (choice == CHECKBOOK) return checkbook[key]?.let { reading(it, "checkbook", null) }
        val evening = time.hour >= EVENING_HOUR || time.hour < MORNING_HOUR
        val entry = morningEvening[key] ?: return null
        return reading(entry.getJSONObject(if (evening) "evening" else "morning"), "morningEvening", evening)
    }

    private fun reading(entry: JSONObject, book: String, evening: Boolean?) = DevotionalReading(
        evening = evening,
        title = entry.text("title"),
        text = entry.getString("text"),
        reference = entry.getString("reference"),
        excerpt = entry.getString("excerpt"),
        sourceId = doc.getJSONObject(book).getInt("sourceId"),
        unitId = entry.getInt("unitId"),
    )

    companion object {
        const val OFF = "off"
        private const val CHECKBOOK = "checkbook"

        /** `DailyDevotionals.eveningHour`: 5 PM, when Home turns (Captain, 2026-12-21). */
        const val EVENING_HOUR = 17
        const val MORNING_HOUR = 5
    }
}

/** A line from a work in the library (Swift's `DailyQuote`). */
data class DailyQuote(
    val text: String,
    val author: String,
    val citation: String,
    val tradition: String?,
    val sourceId: Int,
    val unitId: Int,
    val sourceTitle: String,
) {
    /** "Augustine, Confessions I.1"; a confession by its name alone. */
    val attribution: String get() = if (author.isEmpty()) citation else "$author, $citation"
}

/** assets/daily_quotes.json, which runs on across New Year as the catechism does. */
class DailyQuotes(json: String) {
    private val quotes = JSONObject(json).getJSONArray("quotes").each {
        DailyQuote(it.getString("text"), it.getString("author"), it.getString("citation"), it.text("tradition"),
            it.getInt("sourceId"), it.getInt("unitId"), it.getString("sourceTitle"))
    }

    fun forDate(date: LocalDate): DailyQuote? = if (quotes.isEmpty()) null else quotes[dayNumber(date) % quotes.size]
}
