package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONArray
import org.json.JSONObject
import java.time.DateTimeException
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * One day's reading-plan reminder: what it says, and what a tap on it opens.
 * The rules are `ReadingReminderSchedule` in
 * lib/src/services/reading_reminders.dart, and shared/golden/widgets holds
 * the two to the same words.
 */
data class ReadingReminder(val title: String, val body: String, val opening: Opening?) {
    /** One plan's portion; null when several plans are due and Home opens. */
    data class Opening(val planId: String, val sourceId: Int, val title: String, val section: Int) {
        /** As Dart's `ReminderOpening.toPayload`. */
        fun payload(): String = JSONObject()
            .put("planId", planId).put("sourceId", sourceId).put("title", title).put("section", section).toString()
    }

    companion object {
        /** The reminder for [date], or null when none of the plans it can name is due. */
        fun on(
            date: LocalDate, zone: ZoneId, plans: List<ReadingPlan>,
            titles: Map<Int, List<String?>>, schedule: () -> ReadingSchedule?,
        ): ReadingReminder? {
            val due = plans.mapNotNull { plan ->
                val day = plan.reminderDay(date, zone) ?: return@mapNotNull null
                val named = titles[plan.sourceId]?.let { portion(plan, day, it, schedule) } ?: return@mapNotNull null
                Triple(plan, named.first, named.second)
            }
            val (plan, section, name) = due.firstOrNull() ?: return null
            if (due.size > 1) return ReadingReminder("Today’s reading", list(due.map { it.third }), null)
            return ReadingReminder(plan.name, "Today: $name", Opening(plan.id, plan.sourceId, plan.title, section))
        }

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
         * names the reading that is next.
         */
        fun staysShown(shown: LocalDate, today: LocalDate, zone: ZoneId, plans: List<ReadingPlan>): Boolean =
            plans.any { it.reminderDay(today, zone) != null } &&
                plans.any { it.reminderDay(if (it.byDate) shown else today, zone) != null }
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
            val due = plans.filter { it.reminderDay(date, zone) != null }
            // Until the app has said what is in each work that is due, or that
            // it isn't installed, the day can't be named in full: the reminder
            // stays as the app worded it rather than lose a plan.
            if (due.any { !mirror.knows(it.sourceId) }) {
                kept.put(details)
                continue
            }
            val reminder = ReadingReminder.on(date, zone, due, mirror.sectionTitles) { store.schedule() }
            if (reminder == null) {
                val set = PendingIntent.getBroadcast(context, id, alarm, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
                if (set != null) (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(set)
                continue
            }
            details.put("title", reminder.title).put("body", reminder.body).put("payload", reminder.opening?.payload())
            // The alarm holds this same intent, so its time stands and only
            // what it carries is replaced.
            PendingIntent.getBroadcast(context, id, alarm.putExtra(DETAILS, details.toString()),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            kept.put(details)
        }
        if (pending.length() > 0) stored.edit().putString(SCHEDULED, kept.toString()).commit()

        // Council shows no other notifications, so one with a day for its id
        // is a reminder.
        val shade = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for (shown in shade.activeNotifications) {
            val date = date(shown.id) ?: continue
            if (!ReadingReminder.staysShown(date, now.toLocalDate(), zone, plans)) shade.cancel(shown.tag, shown.id)
        }
    }

    /** The day a reminder is for, which is its id: 20261213. */
    private fun date(id: Int): LocalDate? = try {
        if (id in 20000101..99991231) LocalDate.of(id / 10000, id / 100 % 100, id % 100) else null
    } catch (_: DateTimeException) {
        null
    }
}
