package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.DateTimeException
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * One day's reading-plan reminder: what it says, the plans it names, and what a
 * tap on it opens. The rules are `ReadingReminderSchedule` in
 * lib/src/services/reading_reminders.dart, and shared/golden/widgets holds
 * the two to the same words.
 */
data class ReadingReminder(val title: String, val body: String, val opening: Opening?, val parts: List<Part>) {
    /**
     * One plan in it: which of the plan's days is due, where that starts in the
     * work, and what it is called. The last two are null where only the app can
     * tell, which is never so in a reminder the app sets.
     */
    data class Part(val planId: String, val day: Int, val section: Int?, val name: String?)

    /** One plan's portion; null when several plans are due and Home opens. */
    data class Opening(val planId: String, val sourceId: Int, val title: String, val section: Int)

    /** What the notification carries, as Dart's `ReadingReminder.payload`. */
    val payload: String
        get() = JSONObject().apply {
            opening?.let { put("planId", it.planId).put("sourceId", it.sourceId).put("title", it.title).put("section", it.section) }
            put(PLANS, JSONArray(parts.map {
                JSONObject().put("planId", it.planId).put("day", it.day).put("section", it.section).put("name", it.name)
            }))
        }.toString()

    /** The plans again, to be read back once it is showing; Dart's `ReadingReminder.group`. */
    val group: String get() = JSONArray(parts.map { it.planId }).toString()

    companion object {
        private const val PLANS = "plans"

        /**
         * The plans a reminder carrying [payload] names, or null if it doesn't
         * say. The version before this wrote down only a single plan's portion.
         */
        fun named(payload: String?): List<Part>? = try {
            val raw = JSONObject(payload.orEmpty())
            raw.optJSONArray(PLANS)?.let { list ->
                (0 until list.length()).map { list.getJSONObject(it) }.map {
                    Part(it.getString("planId"), it.getInt("day"), it.opt("section") as? Int, it.opt("name") as? String)
                }
            } ?: (raw.opt("planId") as? String)?.let { listOf(Part(it, -1, null, null)) }
        } catch (_: JSONException) {
            null
        }

        /** The ids in a shown reminder's [group], or null if it doesn't say. */
        fun plansIn(group: String?): Set<String>? = try {
            val list = JSONArray(group.orEmpty())
            (0 until list.length()).mapTo(mutableSetOf()) { list.getString(it) }
        } catch (_: JSONException) {
            null
        }

        /** The app's reminder for [date], or null when none of the plans it can name is due. */
        fun on(
            date: LocalDate, zone: ZoneId, plans: List<ReadingPlan>,
            titles: Map<Int, List<String?>>, schedule: () -> ReadingSchedule?,
        ): ReadingReminder? = of(plans.mapNotNull { plan ->
            plan.reminderDay(date, zone)?.let { part(plan, it, titles, schedule) }?.let { plan to it }
        })

        /**
         * What is left of the reminder the app set for [date], which [named]
         * these plans, once a day has been marked; null when nothing is. Only
         * those plans: another may be due whose work isn't installed, which the
         * app doesn't remind of.
         *
         * The app writes down what is in each work a moment after it sets the
         * reminders, so [titles] may not have one of them yet. Its reading then
         * keeps the name the app gave it, and if the reader has since moved on
         * to another day, that day goes by its number: the reminder neither
         * loses a plan nor names what has been read.
         *
         * A reminder for several plans from the version before this doesn't say
         * which. By the time there are any titles the app has looked for every
         * plan's work, so one without them isn't installed and wasn't named.
         * With none yet, it is taken to name every plan due.
         */
        fun left(
            date: LocalDate, zone: ZoneId, plans: List<ReadingPlan>, named: List<Part>?,
            titles: Map<Int, List<String?>>, schedule: () -> ReadingSchedule?,
        ): ReadingReminder? {
            if (named == null && titles.isNotEmpty()) return on(date, zone, plans, titles, schedule)
            return of(plans.filter { plan -> named == null || named.any { it.planId == plan.id } }.mapNotNull { plan ->
                val day = plan.reminderDay(date, zone) ?: return@mapNotNull null
                plan to (part(plan, day, titles, schedule)
                    ?: named?.firstOrNull { it.planId == plan.id && it.day == day }
                    ?: Part(plan.id, day, if (plan.schedule == null) plan.portion(day).first else null, null))
            })
        }

        private fun of(due: List<Pair<ReadingPlan, Part>>): ReadingReminder? {
            val (plan, part) = due.firstOrNull() ?: return null
            val parts = due.map { it.second }
            if (due.size > 1) {
                return ReadingReminder("Today’s reading",
                    list(due.map { (its, day) -> day.name ?: "day ${day.day + 1} of ${its.name}" }), null, parts)
            }
            return ReadingReminder(plan.name, "Today: ${part.name ?: "day ${part.day + 1} of ${plan.days}"}",
                part.section?.let { Opening(plan.id, plan.sourceId, plan.title, it) }, parts)
        }

        private fun part(plan: ReadingPlan, day: Int, titles: Map<Int, List<String?>>, schedule: () -> ReadingSchedule?): Part? =
            titles[plan.sourceId]?.let { portion(plan, day, it, schedule) }?.let { (section, name) -> Part(plan.id, day, section, name) }

        /** The first section of day [day], and what the day's reading is called. */
        private fun portion(plan: ReadingPlan, day: Int, titles: List<String?>, schedule: () -> ReadingSchedule?): Pair<Int, String>? {
            if (plan.schedule == null) {
                val portion = plan.portion(day)
                if (portion.last >= titles.size) return null
                val title = PortionTitle.of(titles, portion)
                return portion.first to when (title.more) {
                    0 -> title.title
                    1 -> "${title.title} and the next section"
                    else -> "${title.title} and ${title.more} more sections"
                }
            }
            val calendar = schedule()?.takeIf { it.id == plan.schedule } ?: return null
            val readings = calendar.day(day).mapNotNull { r -> r.startIn(titles)?.let { it to r.label } }
            return readings.firstOrNull()?.let { it.first to list(readings.map { r -> r.second }) }
        }

        /** "Genesis 4–6 and Psalms 12"; "A, B and C". */
        private fun list(names: List<String>): String =
            if (names.size < 2) names.firstOrNull().orEmpty()
            else "${names.dropLast(1).joinToString(", ")} and ${names.last()}"

        /**
         * Whether the reminder shown for [shown] stays: until the day it named
         * is read. By the date, a day caught up on takes its own reminder away
         * while today's waits; at the reader's own pace an earlier one still
         * names the reading that is next. Only the plans it [named] count,
         * where that is known: another still to be read is no reason to keep it.
         */
        fun staysShown(shown: LocalDate, today: LocalDate, zone: ZoneId, plans: List<ReadingPlan>, named: Set<String>? = null): Boolean {
            val its = plans.filter { named == null || it.id in named }
            return its.any { it.reminderDay(today, zone) != null } &&
                its.any { it.reminderDay(if (it.byDate) shown else today, zone) != null }
        }
    }
}

/**
 * Brings the reminders into line with a day marked read on a widget. The app
 * does this for itself whenever it is open (`ReadingReminders.reschedule`),
 * but a widget works while it is closed, and the reader would be told that
 * evening, and the mornings after, to read what they have read.
 *
 * It only puts right the reminders the app has already set: takes away one
 * with nothing left to say, and rewords the others. The app sets more the next
 * time it opens. They are kept by the flutter_local_notifications plugin, as
 * JSON in a preference and again in each alarm's intent. PlanRemindersTest
 * holds the names used here to the plugin's own.
 */
object PlanReminders {
    /** The plugin's preference file, and the one key in it. */
    const val SCHEDULED = "scheduled_notifications"

    /** The extra its alarm carries the notification in. */
    const val DETAILS = "notificationDetails"

    fun follow(context: Context, store: WidgetStore, now: ZonedDateTime) {
        val plans = store.plans()
        val mirror = store.mirror()
        val zone = now.zone
        val stored = context.getSharedPreferences(SCHEDULED, Context.MODE_PRIVATE)
        val pending = stored.getString(SCHEDULED, null)?.let(::JSONArray) ?: JSONArray()
        val kept = JSONArray()
        for (index in 0 until pending.length()) {
            val details = pending.getJSONObject(index)
            val id = details.getInt("id")
            val date = date(id)
            if (date == null) {
                kept.put(details)
                continue
            }
            val alarm = Intent(context, ScheduledNotificationReceiver::class.java)
            val named = ReadingReminder.named(details.opt("payload") as? String)
            val reminder = ReadingReminder.left(date, zone, plans, named, mirror.sectionTitles) { store.schedule() }
            if (reminder == null) {
                val set = PendingIntent.getBroadcast(context, id, alarm, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
                if (set != null) (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(set)
                continue
            }
            details.put("title", reminder.title).put("body", reminder.body).put("payload", reminder.payload)
                .put("groupKey", reminder.group)
            // The alarm holds this same intent, so its time stands and only
            // what it carries is replaced.
            PendingIntent.getBroadcast(context, id, alarm.putExtra(DETAILS, details.toString()),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            kept.put(details)
        }
        if (pending.length() > 0) stored.edit().putString(SCHEDULED, kept.toString()).commit()

        // Council shows no other notifications, so one with a day for its id
        // is a reminder. One that doesn't say which plans it names is from the
        // version before, and named none whose work isn't installed.
        val installed = plans.filter { it.sourceId in mirror.sectionTitles }.map { it.id }.toSet()
            .takeIf { mirror.sectionTitles.isNotEmpty() }
        val shade = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for (shown in shade.activeNotifications) {
            val date = date(shown.id) ?: continue
            val named = ReadingReminder.plansIn(shown.notification.group) ?: installed
            if (!ReadingReminder.staysShown(date, now.toLocalDate(), zone, plans, named)) shade.cancel(shown.tag, shown.id)
        }
    }

    /** The day a reminder is for, which is its id: 20261213. */
    private fun date(id: Int): LocalDate? = try {
        if (id in 20000101..99991231) LocalDate.of(id / 10000, id / 100 % 100, id % 100) else null
    } catch (_: DateTimeException) {
        null
    }
}
