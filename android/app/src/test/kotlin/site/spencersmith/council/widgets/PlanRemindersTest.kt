package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * The reminders the app set, after a widget marks a day read with the app
 * closed: kept as the flutter_local_notifications plugin keeps them.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [24, 35], application = android.app.Application::class)
class PlanRemindersTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val zone = ZoneId.systemDefault()
    private val now: ZonedDateTime = ZonedDateTime.of(2026, 12, 17, 6, 0, 0, 0, zone)
    private val app = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val stored = context.getSharedPreferences(PlanReminders.SCHEDULED, Context.MODE_PRIVATE)
    private val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    private val shade = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun intent() = Intent(context, ScheduledNotificationReceiver::class.java)

    /** 7:00 on [day] December, as the plugin sets it. */
    private fun remind(day: Int, body: String = "Today: Genesis 5–6", payload: String? = named("p")) = JSONObject(mapOf(
        "id" to 20261200 + day, "title" to "Genesis", "body" to body, "payload" to payload,
        "scheduledDateTime" to "2026-12-${day}T07:00:00", "timeZoneName" to "UTC", "icon" to "ic_stat_reading",
    )).also {
        val at = LocalDate.of(2026, 12, day).atTime(LocalTime.of(7, 0)).atZone(zone).toInstant().toEpochMilli()
        val alarm = PendingIntent.getBroadcast(context, it.getInt("id"), intent().putExtra(PlanReminders.DETAILS, it.toString()),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarm)
    }

    /** As the app writes it: one plan's portion, or several plans' ids. */
    private fun named(vararg plans: String): String = plans.singleOrNull()
        ?.let { ReadingReminder.Opening(it, 970, "The Holy Bible", 4).payload() }
        ?: JSONObject().put("plans", JSONArray(plans.toList())).toString()

    /** The three days' reminders, set again by the app. */
    private fun remindAgain(body: String, payload: String?) {
        stored.edit().putString(PlanReminders.SCHEDULED, JSONArray((17..19).map { remind(it, body, payload) }).toString()).commit()
    }

    private fun show(id: Int) = shade.notify(id, Notification.Builder(context).setSmallIcon(android.R.drawable.ic_menu_agenda).build())

    /** Each alarm still set: its day, and the notification it carries. */
    private fun set(): Map<Int, JSONObject> = shadowOf(alarms).scheduledAlarms.associate { alarm ->
        val sent = shadowOf(alarm.operation).savedIntent
        val details = JSONObject(sent.getStringExtra(PlanReminders.DETAILS)!!)
        ZonedDateTime.ofInstant(java.time.Instant.ofEpochMilli(alarm.triggerAtMs), zone).dayOfMonth to details
    }

    private fun kept(): List<JSONObject> = JSONArray(stored.getString(PlanReminders.SCHEDULED, "[]")).let { list ->
        (0 until list.length()).map { list.getJSONObject(it) }
    }

    private fun plan(id: String, read: List<Int>, first: Int = 0, dayOne: LocalDate? = null, source: Int = 970) = JSONObject(mapOf(
        "id" to id, "name" to "Plan $id", "sourceId" to source, "title" to "The Holy Bible", "first" to first, "count" to 10,
        "days" to 5, "done" to 0, "read" to read, "started" to 0,
    )).apply { dayOne?.let { put("dayOne", it.atStartOfDay(zone).toInstant().toEpochMilli()) } }

    private fun plans(vararg plans: JSONObject) {
        app.edit().putString("flutter.reading_plans", JSONArray(plans.toList()).toString()).commit()
    }

    private fun mark(id: String, day: Int) {
        val store = WidgetStore(context)
        assertEquals(true, store.markRead(1, id, day, store.plans().first { it.id == id }.revision, now))
        ReadingWidgets.marked(context, store, now)
    }

    private fun mirror() {
        app.edit().putString("flutter.widget_mirror", JSONObject(mapOf(
            "sectionTitles" to mapOf("970" to (1..50).map { "Genesis $it" }))).toString()).commit()
    }

    @Before
    fun aPlanAndThreeRemindersAhead() {
        plans(plan("p", listOf(0, 1)))
        mirror()
        stored.edit().putString(PlanReminders.SCHEDULED, JSONArray((17..19).map { remind(it) }).toString()).commit()
    }

    @Test
    fun `today's goes once today is read, and the ones ahead name what is next`() {
        show(20261216)
        mark("p", 2)
        val set = set()
        assertEquals(setOf(18, 19), set.keys)
        for (details in set.values) {
            assertEquals("Plan p", details.getString("title"))
            assertEquals("Today: Genesis 7–8", details.getString("body"))
            // The rest is the plugin's, and stays.
            assertEquals("ic_stat_reading", details.getString("icon"))
            val opening = JSONObject(details.getString("payload"))
            assertEquals("p", opening.getString("planId"))
            assertEquals(6, opening.getInt("section"))
        }
        assertEquals(listOf(20261218, 20261219), kept().map { it.getInt("id") })
        assertEquals("Today: Genesis 7–8", kept().first().getString("body"))
        // And the one already shown.
        assertEquals(0, shade.activeNotifications.size)
    }

    @Test
    fun `with another plan still to read today's stays, and names only that`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20))
        remindAgain("Genesis 5–6 and Genesis 21–22", named("p", "q"))
        show(20261217)
        mark("p", 2)
        val set = set()
        assertEquals(setOf(17, 18, 19), set.keys)
        assertEquals("Today: Genesis 21–22", set.getValue(17).getString("body"))
        assertEquals("Genesis 7–8 and Genesis 21–22", set.getValue(18).getString("body"))
        assertEquals("Today’s reading", set.getValue(18).getString("title"))
        // Several plans' reminder opens Home, so it carries no portion, only their ids.
        assertEquals("""{"plans":["p","q"]}""", set.getValue(18).getString("payload"))
        assertEquals("q", JSONObject(set.getValue(17).getString("payload")).getString("planId"))
        assertEquals(1, shade.activeNotifications.size)
    }

    @Test
    fun `the last day of the last plan leaves none`() {
        plans(plan("p", listOf(0, 1, 2, 3)))
        mark("p", 4)
        assertEquals(emptySet<Int>(), set().keys)
        assertEquals(0, kept().size)
    }

    @Test
    fun `by the date the days ahead keep their own words`() {
        plans(plan("p", emptyList(), dayOne = LocalDate.of(2026, 12, 17)))
        mark("p", 0)
        val set = set()
        assertEquals("Today: Genesis 3–4", set.getValue(18).getString("body"))
        assertEquals("Today: Genesis 5–6", set.getValue(19).getString("body"))
        assertNull(set[17])
    }

    @Test
    fun `without the work's titles the words are left as the app wrote them`() {
        app.edit().remove("flutter.widget_mirror").commit()
        mark("p", 2)
        assertEquals(setOf(18, 19), set().keys)
        assertEquals("Today: Genesis 5–6", set().getValue(18).getString("body"))
    }

    @Test
    fun `a plan the app hasn't named the work of yet isn't dropped from a reminder`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        val both = "Genesis 5–6 and Chapter I. Of the Holy Scripture"
        remindAgain(both, named("p", "q"))
        mark("p", 2)
        assertEquals(setOf(17, 18, 19), set().keys)
        assertEquals(setOf(both), set().values.map { it.getString("body") }.toSet())
        assertEquals(setOf(both), kept().map { it.getString("body") }.toSet())
    }

    @Test
    fun `a plan whose work isn't installed is left out, as the app leaves it out`() {
        // The reminders the app set name only the plan it could.
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        mark("p", 2)
        // Nothing the app could remind of is left today.
        assertEquals(setOf(18, 19), set().keys)
        assertEquals("Today: Genesis 7–8", set().getValue(18).getString("body"))
    }

    /** The app sets the reminders first and writes down what each work holds after. */
    @Test
    fun `a plan whose work has just been installed keeps its reminder`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        // As an older app wrote it, or this one a moment before the work came.
        val old = JSONObject(app.getString("flutter.widget_mirror", null)!!).put("missingSources", JSONArray(listOf(5)))
        app.edit().putString("flutter.widget_mirror", old.toString()).commit()
        val body = "Today: Chapter I. Of the Holy Scripture"
        remindAgain(body, named("q"))
        mark("p", 2)
        assertEquals(setOf(17, 18, 19), set().keys)
        assertEquals(setOf(body), set().values.map { it.getString("body") }.toSet())
        assertEquals(3, kept().size)
    }

    @Test
    fun `a reminder that doesn't say which plans it names is taken to name every one due`() {
        for (payload in listOf(null, "", "{}", "not JSON")) {
            plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20))
            remindAgain("Genesis 5–6 and Genesis 21–22", payload)
            mark("p", 2)
            assertEquals("Today: Genesis 21–22", set().getValue(17).getString("body"))
            assertEquals("Genesis 7–8 and Genesis 21–22", set().getValue(18).getString("body"))
        }
    }

    @Test
    fun `a notification that isn't a reminder is left alone, and none set is fine`() {
        stored.edit().clear().commit()
        for (day in 17..19) alarms.cancel(PendingIntent.getBroadcast(context, 20261200 + day, intent(), PendingIntent.FLAG_IMMUTABLE))
        show(7)
        mark("p", 2)
        assertEquals(1, shade.activeNotifications.size)
        assertEquals(0, kept().size)
    }

    /** An update of the plugin that renames any of these must fail here. */
    @Test
    fun `the plugin keeps its notifications where this looks for them`() {
        fun constant(name: String) = FlutterLocalNotificationsPlugin::class.java.getDeclaredField(name).apply { isAccessible = true }.get(null)
        assertEquals(constant("SCHEDULED_NOTIFICATIONS"), PlanReminders.SCHEDULED)
        assertEquals(constant("NOTIFICATION_DETAILS"), PlanReminders.DETAILS)
        val details = Class.forName("com.dexterous.flutterlocalnotifications.models.NotificationDetails")
        for ((name, type) in mapOf("id" to Integer::class.java, "title" to String::class.java, "body" to String::class.java, "payload" to String::class.java)) {
            assertEquals(name, type, details.getField(name).type)
        }
    }
}
