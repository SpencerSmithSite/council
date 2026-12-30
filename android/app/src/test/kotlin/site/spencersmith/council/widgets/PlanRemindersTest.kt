package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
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
    private fun remind(day: Int, body: String = "Today: Genesis 5–6", payload: String? = named("p" to "Genesis 5–6")) = JSONObject(mapOf(
        "id" to 20261200 + day, "title" to "Genesis", "body" to body, "payload" to payload,
        "scheduledDateTime" to "2026-12-${day}T07:00:00", "timeZoneName" to "UTC", "icon" to "ic_stat_reading",
    )).also {
        val at = LocalDate.of(2026, 12, day).atTime(LocalTime.of(7, 0)).atZone(zone).toInstant().toEpochMilli()
        val alarm = PendingIntent.getBroadcast(context, it.getInt("id"), intent().putExtra(PlanReminders.DETAILS, it.toString()),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarm)
    }

    /** As the app writes it (`ReadingReminder.payload`): the plans, and a single one's portion. */
    private fun named(vararg plans: Pair<String, String>): String = ReadingReminder("", "",
        plans.singleOrNull()?.let { ReadingReminder.Opening(it.first, 970, "The Holy Bible", 4) },
        ReadingReminder.Names(plans.map { (id, name) -> ReadingReminder.Part(id, if (id == "p") 2 else 0, 4, name) })).payload

    /** The three days' reminders, set again by the app. */
    private fun remindAgain(body: String, payload: String?) {
        stored.edit().putString(PlanReminders.SCHEDULED, JSONArray((17..19).map { remind(it, body, payload) }).toString()).commit()
    }

    private fun record(): ReminderRecord = ReminderRecord.decode(app.getString("flutter.reading_reminders_named", null))

    private fun record(change: (ReminderRecord) -> ReminderRecord) {
        app.edit().putString("flutter.reading_reminders_named", change(record()).encode()).commit()
    }

    /** A reminder already showing, of [plans] where the app wrote that down: each one's day and what that is called. */
    private fun show(id: Int, body: String, vararg plans: Triple<String, Int, String>) {
        shade.notify(id, Notification.Builder(context).setSmallIcon(android.R.drawable.ic_menu_agenda)
            .setContentTitle("Today’s reading").setContentText(body).build())
        if (plans.isNotEmpty()) record { it.copy(shown = it.shown + (id to names(*plans))) }
    }

    private fun names(vararg plans: Triple<String, Int, String>) =
        ReadingReminder.Names(plans.map { (id, day, name) -> ReadingReminder.Part(id, day, 0, name) })

    /** What each reminder showing says, by its day. */
    private fun showing(): Map<Int, String> =
        shade.activeNotifications.associate { it.id % 100 to it.notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString() }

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
        store.choosePlan(1, id)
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
        show(20261216, "Today: Genesis 5–6")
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
        remindAgain("Genesis 5–6 and Genesis 21–22", named("p" to "Genesis 5–6", "q" to "Genesis 21–22"))
        show(20261217, "Genesis 5–6 and Genesis 21–22", Triple("p", 2, "Genesis 5–6"), Triple("q", 0, "Genesis 21–22"))
        mark("p", 2)
        val set = set()
        assertEquals(setOf(17, 18, 19), set.keys)
        assertEquals("Today: Genesis 21–22", set.getValue(17).getString("body"))
        assertEquals("Genesis 7–8 and Genesis 21–22", set.getValue(18).getString("body"))
        assertEquals("Today’s reading", set.getValue(18).getString("title"))
        // Several plans' reminder opens Home, so it carries no portion of its own.
        assertEquals("""{"plans":[{"planId":"p","day":3,"section":6,"name":"Genesis 7–8"},{"planId":"q","day":0,"section":20,"name":"Genesis 21–22"}]}""",
            set.getValue(18).getString("payload"))
        assertEquals(listOf("p", "q"), record().set.getValue(20261218).parts.map { it.planId })
        assertEquals(listOf("q"), record().set.getValue(20261217).parts.map { it.planId })
        assertEquals("q", JSONObject(set.getValue(17).getString("payload")).getString("planId"))
        // So does the one already showing.
        assertEquals(mapOf(17 to "Today: Genesis 21–22"), showing())
    }

    /** It is put up again as the plugin would, without another sound. */
    @Test
    fun `a shown reminder that loses a plan opens the other one's portion, quietly`() {
        // The test's app has no screen of its own to open.
        val home = ComponentName(context, "Home")
        shadowOf(context.packageManager).run {
            addActivityIfNotPresent(home)
            addIntentFilterForActivity(home, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
        }
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20), plan("r", emptyList(), first = 30))
        show(20261217, "Genesis 5–6 and Genesis 21–22", Triple("p", 2, "Genesis 5–6"), Triple("q", 0, "Genesis 21–22"))
        mark("p", 2)
        val shown = shade.activeNotifications.single().notification
        assertEquals("Plan q", shown.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals(listOf("q"), record().shown.getValue(20261217).parts.map { it.planId })
        // Android bundles these with one another as it did, by no key of ours.
        assertNull(shown.group)
        assertEquals(Notification.FLAG_ONLY_ALERT_ONCE, shown.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        val tapped = shadowOf(shown.contentIntent).savedIntent
        assertEquals("SELECT_NOTIFICATION", tapped.action)
        assertEquals(20261217, tapped.getIntExtra("notificationId", 0))
        val opening = JSONObject(tapped.getStringExtra("payload")!!)
        assertEquals("q", opening.getString("planId"))
        assertEquals(20, opening.getInt("section"))
        // Marked in its turn, it goes.
        mark("q", 0)
        assertEquals(emptyMap<Int, String>(), showing())
    }

    /** At the reader's own pace the next day may be waiting tomorrow, but not under this one's words. */
    @Test
    fun `a reminder shown yesterday goes once what it named is read, though more is due today`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20))
        show(20261216, "Genesis 3–4 and Genesis 21–22", Triple("p", 1, "Genesis 3–4"), Triple("q", 0, "Genesis 21–22"))
        mark("q", 0)
        assertEquals(emptyMap<Int, String>(), showing())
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

    /** The portion just read is no longer what the days ahead are for. */
    @Test
    fun `without the work's titles the next day goes by its number`() {
        app.edit().remove("flutter.widget_mirror").commit()
        mark("p", 2)
        assertEquals(setOf(18, 19), set().keys)
        val next = set().getValue(18)
        assertEquals("Today: day 4 of 5", next.getString("body"))
        assertEquals(6, JSONObject(next.getString("payload")).getInt("section"))
        // Named again once the titles come.
        mirror()
        ReadingWidgets.marked(context, WidgetStore(context), now)
        assertEquals("Today: Genesis 7–8", set().getValue(18).getString("body"))
    }

    @Test
    fun `a plan the app hasn't told the widgets of the work of yet keeps the name it gave`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        val chapter = "Chapter I. Of the Holy Scripture"
        remindAgain("Genesis 5–6 and $chapter", named("p" to "Genesis 5–6", "q" to chapter))
        mark("p", 2)
        // What was read goes, and the other plan stays.
        assertEquals("Today: $chapter", set().getValue(17).getString("body"))
        assertEquals("q", JSONObject(set().getValue(17).getString("payload")).getString("planId"))
        assertEquals("Genesis 7–8 and $chapter", set().getValue(18).getString("body"))
        assertEquals(listOf("Today: $chapter", "Genesis 7–8 and $chapter", "Genesis 7–8 and $chapter"), kept().map { it.getString("body") })
        // Then that one is marked, still without its titles.
        mark("q", 0)
        assertEquals(setOf(18, 19), set().keys)
        assertEquals("Genesis 7–8 and day 2 of Plan q", set().getValue(18).getString("body"))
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
        remindAgain(body, named("q" to "Chapter I. Of the Holy Scripture"))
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

    /** The other plan's work isn't installed, or the reader began it since. */
    @Test
    fun `a shown reminder goes with its own reading, whatever else is due`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        val chapter = "Chapter I. Of the Holy Scripture"
        show(20261217, "Today: Genesis 5–6", Triple("p", 2, "Genesis 5–6"))
        show(20261216, "Genesis 5–6 and $chapter", Triple("p", 2, "Genesis 5–6"), Triple("q", 0, chapter))
        mark("p", 2)
        // The other's reading keeps the name it was given.
        assertEquals(mapOf(16 to "Today: $chapter"), showing())
    }

    /** The app writes down what it sets, and nobody is told when one comes. */
    @Test
    fun `a reminder that has come since the app was open is known by what the app set`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        val chapter = "Chapter I. Of the Holy Scripture"
        show(20261216, "Genesis 5–6 and $chapter")
        record { ReminderRecord(set = mapOf(20261216 to names(Triple("p", 2, "Genesis 5–6"), Triple("q", 0, chapter)))) }
        mark("p", 2)
        assertEquals(mapOf(16 to "Today: $chapter"), showing())
        assertEquals(setOf(20261216), record().shown.keys)
        // The reminders ahead are the ones still set.
        assertEquals(setOf(20261218, 20261219), record().set.keys)
        mark("q", 0)
        assertEquals(emptyMap<Int, String>(), showing())
        assertEquals(emptySet<Int>(), record().shown.keys)
    }

    /** This evening's, set after the morning's came, isn't what the morning's named. */
    @Test
    fun `one showing and one waiting for the same day each keep their own plans`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20))
        remindAgain("Genesis 5–6 and Genesis 21–22", named("p" to "Genesis 5–6", "q" to "Genesis 21–22"))
        show(20261217, "Today: Genesis 5–6", Triple("p", 2, "Genesis 5–6"))
        record { it.copy(set = mapOf(20261217 to names(Triple("p", 2, "Genesis 5–6"), Triple("q", 0, "Genesis 21–22")))) }
        mark("p", 2)
        assertEquals(emptyMap<Int, String>(), showing())
        assertEquals("Today: Genesis 21–22", set().getValue(17).getString("body"))
    }

    /** Set before the app wrote down which plans each names. */
    @Test
    fun `a shown reminder from an older version goes with the last plan it can have named`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        show(20261217, "Today: Genesis 5–6")
        mark("p", 2)
        assertEquals(0, shade.activeNotifications.size)
    }

    @Test
    fun `a shown reminder from an older version for two plans keeps the one still to read`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20), plan("r", emptyList(), source = 5))
        show(20261217, "Genesis 5–6 and Genesis 21–22")
        mark("p", 2)
        assertEquals(mapOf(17 to "Today: Genesis 21–22"), showing())
    }

    /** Its titles may only not have been written down yet. */
    @Test
    fun `an older version's reminder keeps a plan whose work the widgets don't know`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 5))
        val body = "Genesis 5–6 and Chapter I. Of the Holy Scripture"
        remindAgain(body, null)
        show(20261217, body)
        mark("p", 2)
        assertEquals("Today: day 1 of 5", set().getValue(17).getString("body"))
        assertEquals("Genesis 7–8 and day 1 of Plan q", set().getValue(18).getString("body"))
        assertEquals(mapOf(17 to "Today: day 1 of 5"), showing())
    }

    /**
     * A guess at what it named isn't taken for what it did: it is told for
     * certain once the app has said what is in the works.
     */
    @Test
    fun `an older version's reminder loses a plan it never named once the works are known`() {
        fun works(vararg titles: Pair<String, List<String>>) = app.edit()
            .putString("flutter.widget_mirror", JSONObject(mapOf("sectionTitles" to mapOf(*titles))).toString()).commit()
        val genesis = "970" to (1..50).map { "Genesis $it" }
        val psalms = "971" to (1..50).map { "Psalms $it" }
        for (first in listOf(emptyArray(), arrayOf(genesis))) {
            shade.cancelAll()
            app.edit().remove("flutter.reading_reminders_named").commit()
            plans(plan("p", listOf(0, 1)), plan("q", emptyList(), source = 971), plan("r", emptyList(), source = 5))
            works(*first)
            remindAgain("Genesis 5–6 and Psalms 1–2", null)
            show(20261216, "Genesis 5–6 and Psalms 1–2")
            mark("p", 2)
            // Either of the two it doesn't know may have been in it.
            assertEquals("day 1 of Plan q and day 1 of Plan r", set().getValue(17).getString("body"))
            assertEquals("day 1 of Plan q and day 1 of Plan r", showing()[16])
            works(genesis, psalms)
            ReadingWidgets.marked(context, WidgetStore(context), now)
            assertEquals("Today: Psalms 1–2", set().getValue(17).getString("body"))
            assertEquals("Genesis 7–8 and Psalms 1–2", set().getValue(18).getString("body"))
            assertEquals(mapOf(16 to "Today: Psalms 1–2"), showing())
            assertNull(record().shown.getValue(20261216).words)
            assertNull(record().set.getValue(20261218).words)
        }
    }

    /** The app finds the day's first reading itself, so a tap isn't lost on Home. */
    @Test
    fun `a day of a calendar the widget can only number still says which day to open`() {
        app.edit().remove("flutter.widget_mirror").commit()
        plans(plan("p", listOf(0, 1)).put("schedule", "mcheyne").put("days", 365).put("count", 0))
        remindAgain("Today: Genesis 3, Matthew 3, Ezra 3 and Acts 3", named("p" to "Genesis 3, Matthew 3, Ezra 3 and Acts 3"))
        mark("p", 2)
        assertEquals("Today: day 4 of 365", set().getValue(18).getString("body"))
        assertEquals("""{"plans":[{"planId":"p","day":3}],"planId":"p","sourceId":970,"title":"The Holy Bible"}""",
            set().getValue(18).getString("payload"))
    }

    /** "Genesis 1" is in "Genesis 12", and isn't what it names. */
    @Test
    fun `an older version's reminder isn't taken to name a chapter that begins like its own`() {
        fun short(id: String, read: List<Int>, first: Int) = plan(id, read, first).put("days", 10)
        plans(short("p", listOf(0), 0), short("q", emptyList(), 0), short("r", emptyList(), 11))
        show(20261217, "Genesis 2 and Genesis 12")
        mark("p", 1)
        assertEquals(mapOf(17 to "Today: Genesis 12"), showing())
    }

    @Test
    fun `an older version's reminder for two plans drops what was read, beside a third not installed`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20), plan("r", emptyList(), source = 5))
        remindAgain("Genesis 5–6 and Genesis 21–22", null)
        mark("p", 2)
        assertEquals("Today: Genesis 21–22", set().getValue(17).getString("body"))
        assertEquals("Genesis 7–8 and Genesis 21–22", set().getValue(18).getString("body"))
        // Before the app has said anything of any work, no plan is dropped.
        app.edit().remove("flutter.widget_mirror").commit()
        remindAgain("Genesis 7–8 and Genesis 21–22", null)
        mark("q", 0)
        assertEquals("Today: day 1 of 5", set().getValue(17).getString("body"))
        assertEquals("day 4 of Plan p, day 2 of Plan q and day 1 of Plan r", set().getValue(18).getString("body"))
    }

    /** One plan's portion, as the version before this wrote it. */
    @Test
    fun `a reminder an older version set for one plan is reworded for it`() {
        plans(plan("p", listOf(0, 1)), plan("q", emptyList(), first = 20))
        remindAgain("Today: Genesis 5–6", """{"planId":"p","sourceId":970,"title":"The Holy Bible","section":4}""")
        mark("p", 2)
        assertEquals(setOf(18, 19), set().keys)
        assertEquals("Today: Genesis 7–8", set().getValue(18).getString("body"))
    }

    @Test
    fun `a notification that isn't a reminder is left alone, and none set is fine`() {
        stored.edit().clear().commit()
        for (day in 17..19) alarms.cancel(PendingIntent.getBroadcast(context, 20261200 + day, intent(), PendingIntent.FLAG_IMMUTABLE))
        show(7, "Something else")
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
        for ((name, type) in mapOf("id" to Integer::class.java, "title" to String::class.java, "body" to String::class.java,
            "payload" to String::class.java)) {
            assertEquals(name, type, details.getField(name).type)
        }
    }
}
