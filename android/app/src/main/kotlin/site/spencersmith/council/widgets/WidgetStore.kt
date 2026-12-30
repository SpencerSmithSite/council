package site.spencersmith.council.widgets

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Typeface
import android.util.Log
import java.time.Instant
import java.time.ZonedDateTime

/**
 * What the widgets read and write: the app's own preferences, which Flutter's
 * shared_preferences keeps in one file under a `flutter.` prefix, and the
 * daily lists and fonts bundled with the app, so the verse, the question and
 * Spurgeon move on each day whether or not the app has been opened.
 *
 * The widgets run in the app's process, so both sides see one copy of the
 * preferences; the Dart side keeps a cache of its own, and reads it again
 * when told of a change ([ReadingWidgets.listen]). What both sides change, the
 * plans, the log and what the reminders name, is written only here, under one
 * lock: a widget by [markRead] and [changeReminders], the app by [replace].
 */
class WidgetStore(context: Context) {
    private val context = context.applicationContext
    private val app = preferences(context, "FlutterSharedPreferences")

    /** The widgets' own notes, which the app doesn't read. */
    private val own = preferences(context, "widgets")

    private fun preferences(context: Context, name: String): SharedPreferences =
        context.applicationContext.getSharedPreferences(name, Context.MODE_PRIVATE)

    private fun string(key: String): String? = app.all["$PREFIX$key"] as? String

    fun plans(): List<ReadingPlan> = ReadingPlan.decode(string(PLANS))

    /** What only the app can work out, as it last said. */
    fun mirror(): WidgetMirror = WidgetMirror.decode(string(MIRROR))

    fun schedule(): ReadingSchedule? = lists.schedule(context)

    /** The entry for [now], following the plan chosen for [widgetId]. */
    fun entry(now: ZonedDateTime, widgetId: Int): WidgetEntry {
        val date = now.toLocalDate()
        val today = CalendarDay.number(date)
        val mirror = mirror()
        val plan = follow(plans(), chosenPlan(widgetId))?.let {
            PlanDay(it, mirror.sectionTitles[it.sourceId], mirror.sectionIds[it.sourceId],
                if (it.schedule == null) null else lists.schedule(context), date, now.zone)
        }
        // A widget the reader put up shows Spurgeon even with Home's
        // devotional turned off.
        val devotionalChoice = string("daily_devotional").takeIf { it != DailyDevotionals.OFF }
        return WidgetEntry(
            accent = WidgetAccent.of(string("quiet_accent")),
            stats = ReadingStats(ReadingLog.decode(string(LOG)), today),
            plan = plan,
            mirror = mirror,
            answerShown = own.getInt(ANSWER_SHOWN, Int.MIN_VALUE) == today,
            churchDay = ChurchYear.day(today),
            verse = { lists.verses(context)?.forDate(date) },
            question = { lists.catechisms(context)?.forDate(date, string("daily_catechism")) },
            devotional = { lists.devotionals(context)?.forTime(now.toLocalDateTime(), devotionalChoice) },
            quote = { lists.quotes(context)?.forDate(date) },
        )
    }

    val fonts: WidgetFonts get() = lists.fonts(context)

    /**
     * Marks the day read and logs today, for a button on [widgetId], if that
     * widget would draw the same button now: it still follows [planId], the plan
     * is as the button was drawn from, and [day] is still the one to read. So a
     * button left from before another plan was chosen, begun again or finished
     * marks nothing, nor, by the date, one from before midnight. At the
     * reader's own pace the same portion is still next after midnight, and in a
     * plan begun again before any of it was read, so there it still marks.
     */
    fun markRead(widgetId: Int, planId: String, day: Int, revision: String, now: ZonedDateTime): Boolean = synchronized(LOCK) {
        val stored = string(PLANS)
        val plan = follow(ReadingPlan.decode(stored), chosenPlan(widgetId))?.takeIf { it.id == planId }
        if (plan?.dayOn(now.toLocalDate(), now.zone) != day) return false
        val marked = ReadingPlan.marking(stored, planId, day, revision, Instant.from(now)) ?: return false
        val log = ReadingLog.decode(string(LOG)) + CalendarDay.number(now.toLocalDate())
        app.edit().putString("$PREFIX$PLANS", marked).putString("$PREFIX$LOG", ReadingLog.encode(log)).commit()
    }

    /**
     * The app's change to the plans, the log or what the reminders name: writes [value] only if what is
     * stored is still [expected], which the app worked it out from. Refused, the
     * app is told what is stored and works it out afresh from that, so neither
     * side writes over a day the other has just marked.
     */
    fun replace(key: String, expected: String?, value: String): Replaced = synchronized(LOCK) {
        require(key == PLANS || key == LOG || key == REMINDERS) { "$key is not shared with the widgets" }
        val stored = string(key)
        if (stored != expected) return Replaced(false, stored)
        // In memory at once, for this side to read; on disk before the app is
        // put away. This is the main thread, so it doesn't wait for that.
        app.edit().putString("$PREFIX$key", value).apply()
        Replaced(true, value)
    }

    /** A widget's change to what the reminders name ([ReminderRecord]), given what is stored. */
    fun changeReminders(change: (String?) -> String): Boolean = synchronized(LOCK) {
        app.edit().putString("$PREFIX$REMINDERS", change(string(REMINDERS))).commit()
    }

    /** Whether [replace] wrote, and what is stored either way. */
    data class Replaced(val replaced: Boolean, val stored: String?)

    /** Kept with its day, so tomorrow's question comes with its answer hidden. */
    fun showAnswer(shown: Boolean, now: ZonedDateTime) {
        own.edit().apply {
            if (shown) putInt(ANSWER_SHOWN, CalendarDay.number(now.toLocalDate())) else remove(ANSWER_SHOWN)
        }.apply()
    }

    fun chosenPlan(widgetId: Int): String? = own.getString("$CHOSEN$widgetId", null)

    /** Null to follow whichever plan is under way. */
    fun choosePlan(widgetId: Int, planId: String?) = own.edit().putString("$CHOSEN$widgetId", planId).apply()

    fun forget(widgetIds: IntArray) = own.edit().apply { widgetIds.forEach { remove("$CHOSEN$it") } }.apply()

    companion object {
        private const val PREFIX = "flutter."
        private const val PLANS = "reading_plans"
        private const val LOG = "reading_log"
        private const val REMINDERS = "reading_reminders_named"
        private const val MIRROR = "widget_mirror"
        private const val ANSWER_SHOWN = "catechism_answer_shown"
        private const val CHOSEN = "plan_"
        private val LOCK = Any()

        /** The plan chosen for the widget, else the first not finished, else the first. */
        fun follow(plans: List<ReadingPlan>, chosen: String?): ReadingPlan? =
            plans.firstOrNull { it.id == chosen } ?: plans.firstOrNull { !it.isFinished } ?: plans.firstOrNull()

        private val lists = Lists()
    }

    /** Read once each and kept: two of the lists are half a megabyte. */
    private class Lists {
        private val read = mutableMapOf<String, Any?>()

        @Suppress("UNCHECKED_CAST")
        private fun <T> once(name: String, load: () -> T): T? = synchronized(read) {
            read.getOrPut(name) {
                runCatching(load).onFailure { Log.w("CouncilWidgets", "$name could not be read", it) }.getOrNull()
            } as T?
        }

        private fun text(context: Context, name: String) =
            context.assets.open("$ASSETS/$name").bufferedReader().use { it.readText() }

        fun verses(context: Context) = once("verses") { DailyVerses(text(context, "daily_verses.json")) }
        fun catechisms(context: Context) = once("catechisms") { DailyCatechisms(text(context, "daily_catechism.json")) }
        fun devotionals(context: Context) = once("devotionals") { DailyDevotionals(text(context, "daily_devotional.json")) }
        fun quotes(context: Context) = once("quotes") { DailyQuotes(text(context, "daily_quotes.json")) }
        fun schedule(context: Context) = once("schedule") { ReadingSchedule.parse(text(context, "reading_mcheyne.json")) }

        fun fonts(context: Context) = once("fonts") {
            WidgetFonts { Typeface.createFromAsset(context.assets, "$ASSETS/fonts/$it") }
        } ?: WidgetFonts { Typeface.SERIF }
    }
}

/** Where `flutter build` puts pubspec.yaml's assets. */
private const val ASSETS = "flutter_assets/assets"
