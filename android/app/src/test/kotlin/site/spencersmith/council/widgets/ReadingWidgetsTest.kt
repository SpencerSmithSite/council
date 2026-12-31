package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import site.spencersmith.council.R
import java.time.LocalDate
import java.time.ZonedDateTime
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * The widgets on a simulated Home screen, on the oldest Android the app runs
 * on and a current one: what is put there, and what the taps do.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [24, 35], application = android.app.Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ReadingWidgetsTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val manager: AppWidgetManager = AppWidgetManager.getInstance(context)

    /** The file Flutter's shared_preferences keeps. */
    private val app = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val today = CalendarDay.string(CalendarDay.number(LocalDate.now()))

    @Before
    fun aReaderPartWayThroughGenesis() {
        store(plan(read = listOf(0, 1)))
        app.edit().putString("flutter.widget_mirror", JSONObject(mapOf(
            "sectionTitles" to mapOf("970" to (1..10).map { "Genesis $it" }),
            "sectionIds" to mapOf("970" to (100..109).toList()),
            "installedSources" to listOf(970),
        )).toString()).commit()
    }

    private fun plan(id: String = "p", name: String = "Genesis", read: List<Int>) = JSONObject(mapOf(
        "id" to id, "name" to name, "sourceId" to 970, "title" to "The Holy Bible", "first" to 0, "count" to 10, "days" to 5,
        "done" to read.size, "read" to read, "started" to 0,
    ))

    private fun store(vararg plans: JSONObject) {
        app.edit().putString("flutter.reading_plans", JSONArray(plans.toList()).toString()).commit()
    }

    private fun plans() = ReadingPlan.decode(app.getString("flutter.reading_plans", null))

    /** Waits for what the widgets do off the main thread, and what follows. */
    private fun settle() {
        ShadowLooper.idleMainLooper()
        val done = CountDownLatch(1)
        ReadingWidgets.run({ done.countDown() })
        assertTrue(done.await(20, TimeUnit.SECONDS))
        ShadowLooper.idleMainLooper()
    }

    private fun place(provider: Class<out CouncilWidget>, width: Int, height: Int): Int {
        val id = shadowOf(manager).createWidget(provider, R.layout.council_widget)
        manager.updateAppWidgetOptions(id, Bundle().apply {
            putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
        })
        ReadingWidgets.run({ ReadingWidgets.drawAll(context) })
        settle()
        return id
    }

    private fun view(id: Int): ViewGroup = shadowOf(manager).getViewFor(id) as ViewGroup

    private fun spots(id: Int): Map<String, View> {
        val spots = view(id).findViewById<ViewGroup>(R.id.widget_spots)
        return (0 until spots.childCount).map { spots.getChildAt(it).findViewById<View>(R.id.widget_spot) }
            .associateBy { it.contentDescription.toString() }
    }

    /**
     * Presses a widget's own button. The broadcast it sends is checked against
     * the manifest and then handed over here, because Robolectric delivers one
     * to a receiver in the manifest under some builds and not under others.
     * Delivered twice, the second changes nothing.
     */
    private fun press(button: View) {
        assertTrue(button.performClick())
        ShadowLooper.idleMainLooper()
        val sent = shadowOf(RuntimeEnvironment.getApplication()).broadcastIntents.last()
        assertNotNull(context.packageManager.getReceiverInfo(sent.component!!, 0))
        assertEquals(WidgetReceiver::class.java.name, sent.component!!.className)
        WidgetReceiver().onReceive(context, sent)
        settle()
    }

    @Test
    fun `a widget shows its picture for the day, and at night the other`() {
        val id = place(TrackerWidget::class.java, 360, 180)
        assertEquals(View.VISIBLE, view(id).findViewById<ImageView>(R.id.widget_day).visibility)
        assertEquals(View.GONE, view(id).findViewById<ImageView>(R.id.widget_night).visibility)
        assertNotNull(view(id).findViewById<ImageView>(R.id.widget_day).drawable)
        assertTrue(view(id).contentDescription.startsWith("Genesis. Day 3 of 5."))
        RuntimeEnvironment.setQualifiers("+night")
        val night = place(TrackerWidget::class.java, 360, 180)
        assertEquals(View.GONE, view(night).findViewById<ImageView>(R.id.widget_day).visibility)
        assertEquals(View.VISIBLE, view(night).findViewById<ImageView>(R.id.widget_night).visibility)
    }

    @Test
    fun `every widget is drawn and opens the app`() {
        val providers = listOf(TrackerWidget::class.java, TodayWidget::class.java, DevotionalWidget::class.java,
            ContinueReadingWidget::class.java, ChurchYearWidget::class.java, CatechismWidget::class.java,
            VerseWidget::class.java, QuoteWidget::class.java)
        for (provider in providers) {
            val id = place(provider, 360, 180)
            assertNotNull(provider.simpleName, view(id).findViewById<ImageView>(R.id.widget_day).drawable)
            assertTrue(provider.simpleName, view(id).performClick())
            ShadowLooper.idleMainLooper()
            val opened = shadowOf(RuntimeEnvironment.getApplication()).nextStartedActivity
            assertEquals(ReadingWidgets.OPEN, opened.action)
            assertEquals("council", opened.data!!.scheme)
        }
    }

    @Test
    fun `each tap on one widget opens its own place`() {
        val id = place(TodayWidget::class.java, 360, 180)
        spots(id).getValue("Open Genesis 5–6").performClick()
        ShadowLooper.idleMainLooper()
        assertEquals("council://open/reader?source=970&title=The%20Holy%20Bible&unit=104",
            shadowOf(RuntimeEnvironment.getApplication()).nextStartedActivity.dataString)
        view(id).performClick()
        ShadowLooper.idleMainLooper()
        assertEquals("council://open/plan?id=p", shadowOf(RuntimeEnvironment.getApplication()).nextStartedActivity.dataString)
    }

    @Test
    fun `marking today read keeps it, logs it and tells the app`() {
        val id = place(TodayWidget::class.java, 360, 180)
        var told = 0
        val opened: () -> Unit = { told++ }
        ReadingWidgets.listen(opened)
        press(spots(id).getValue("Mark today read"))
        assertEquals(setOf(0, 1, 2), plans().single().readDays)
        assertEquals("""["$today"]""", app.getString("flutter.reading_log", null))
        assertEquals(1, told)
        // An old window closing after a new one opened leaves the new one listening.
        ReadingWidgets.stopListening {}
        ReadingWidgets.marked(context, WidgetStore(context), ZonedDateTime.now())
        assertEquals(2, told)
        ReadingWidgets.stopListening(opened)
        ReadingWidgets.marked(context, WidgetStore(context), ZonedDateTime.now())
        assertEquals(2, told)
        // In place: the button has gone, and the app was not opened.
        assertNull(spots(id)["Mark today read"])
        assertTrue(view(id).contentDescription.contains("tomorrow is Genesis 7–8"))
        assertNull(shadowOf(RuntimeEnvironment.getApplication()).nextStartedActivity)
    }

    @Test
    fun `a button drawn before the plan was begun again marks nothing`() {
        val id = place(TodayWidget::class.java, 360, 180)
        val button = spots(id).getValue("Mark today read")
        store(plan(read = emptyList()))
        press(button)
        assertEquals(emptySet<Int>(), plans().single().readDays)
        assertNull(app.getString("flutter.reading_log", null))
    }

    /** The first plan is finished, so the widget follows the second until the first is begun again. */
    @Test
    fun `a button for a plan the widget no longer follows marks nothing`() {
        val done = plan(read = listOf(0, 1, 2, 3, 4)).put("id", "a")
        store(done, plan(read = listOf(0, 1)))
        val id = place(TodayWidget::class.java, 360, 180)
        val button = spots(id).getValue("Mark today read")
        store(plan(read = emptyList()).put("id", "a"), plan(read = listOf(0, 1)))
        press(button)
        assertEquals(listOf(emptySet(), setOf(0, 1)), plans().map { it.readDays })
        assertNull(app.getString("flutter.reading_log", null))
        // Drawn again, it marks the plan now followed.
        press(spots(id).getValue("Mark today read"))
        assertEquals(listOf(setOf(0), setOf(0, 1)), plans().map { it.readDays })
    }

    @Test
    fun `a button from before another plan was chosen for its widget marks nothing, and another widget's still does`() {
        store(plan(read = listOf(0, 1)), plan(read = emptyList()).put("id", "q"))
        val one = place(TodayWidget::class.java, 360, 180)
        val two = place(TodayWidget::class.java, 360, 180)
        val old = spots(one).getValue("Mark today read")
        val other = spots(two).getValue("Mark today read")
        WidgetStore(context).choosePlan(one, "q")
        press(old)
        assertEquals(listOf(setOf(0, 1), emptySet()), plans().map { it.readDays })
        press(other)
        assertEquals(listOf(setOf(0, 1, 2), emptySet()), plans().map { it.readDays })
    }

    /** Left on the Home screen, it does just what a new button there would. */
    @Test
    fun `at the reader's own pace a button from before midnight marks the portion still next`() {
        val tonight = ZonedDateTime.now().withHour(23).withMinute(59)
        val drawn = plans().single()
        assertEquals(2, drawn.dayOn(tonight.toLocalDate(), tonight.zone))
        val after = tonight.plusMinutes(2)
        assertEquals(2, drawn.dayOn(after.toLocalDate(), after.zone))
        assertTrue(WidgetStore(context).markRead(1, "p", 2, drawn.revision, after))
        assertEquals("[\"${after.toLocalDate()}\"]", app.getString("flutter.reading_log", null))
        // By the date its day has gone by.
        app.edit().remove("flutter.reading_log").commit()
        store(plan(read = listOf(0, 1)).put("dayOne", tonight.toLocalDate().minusDays(2).atStartOfDay(tonight.zone).toInstant().toEpochMilli()))
        assertFalse(WidgetStore(context).markRead(1, "p", 2, plans().single().revision, after))
        assertNull(app.getString("flutter.reading_log", null))
    }

    @Test
    fun `the app's change is refused once a widget has marked a day, and is not lost`() {
        val store = WidgetStore(context)
        val known = app.getString("flutter.reading_plans", null)
        assertTrue(store.markRead(1, "p", 2, plans().single().revision, ZonedDateTime.now()))
        val marked = app.getString("flutter.reading_plans", null)
        // Told what is there now, to work it out from.
        assertEquals(WidgetStore.Replaced(false, marked), store.replace("reading_plans", known, "[]"))
        assertEquals(marked, app.getString("flutter.reading_plans", null))
        assertEquals(WidgetStore.Replaced(true, "[]"), store.replace("reading_plans", marked, "[]"))
        assertEquals("[]", app.getString("flutter.reading_plans", null))
        // The first ever written, over nothing.
        app.edit().remove("flutter.reading_log").commit()
        assertEquals(WidgetStore.Replaced(false, null), store.replace("reading_log", "[]", "[\"2026-12-17\"]"))
        assertTrue(store.replace("reading_log", null, "[\"2026-12-17\"]").replaced)
        assertThrows(IllegalArgumentException::class.java) { store.replace("quiet_accent", null, "sage") }
    }

    /** The app and a widget marking days at once: every day either marks stays. */
    @Test
    fun `days marked on both sides at the same moment are all kept`() {
        val days = 200
        store(plan(read = emptyList()).put("days", days).put("count", days))
        val zone = ZonedDateTime.now()
        val app = thread {
            // Its half from the end, worked out from what it last read.
            for (day in days - 1 downTo days / 2) {
                do {
                    val known = this.app.getString("flutter.reading_plans", null)
                    val plan = ReadingPlan.decode(known).single()
                    val value = ReadingPlan.marking(known, "p", day, plan.revision, zone.toInstant())!!
                } while (!WidgetStore(context).replace("reading_plans", known, value).replaced)
            }
        }
        for (day in 0 until days / 2) {
            while (!WidgetStore(context).markRead(1, "p", day, plans().single().revision, zone)) Unit
        }
        app.join()
        assertEquals((0 until days).toSet(), plans().single().readDays)
    }

    @Test
    fun `what the app stored beside a plan's progress is left as it was`() {
        store(plan(read = listOf(0)).put("later", "kept"), JSONObject(mapOf("not" to "a plan")))
        val drawn = plans().single()
        assertTrue(WidgetStore(context).markRead(1, "p", 1, drawn.revision, ZonedDateTime.now()))
        val raw = JSONArray(app.getString("flutter.reading_plans", null))
        assertEquals("kept", raw.getJSONObject(0).getString("later"))
        assertEquals("a plan", raw.getJSONObject(1).getString("not"))
    }

    @Test
    fun `the catechism's answer hides itself the next day`() {
        val store = WidgetStore(context)
        val now = ZonedDateTime.now()
        assertFalse(store.entry(now, 1).answerShown)
        store.showAnswer(true, now)
        assertTrue(store.entry(now, 1).answerShown)
        assertFalse(store.entry(now.plusDays(1), 1).answerShown)
        store.showAnswer(false, now)
        assertFalse(store.entry(now, 1).answerShown)
    }

    @Test
    fun `a widget follows the plan chosen for it, and otherwise the one under way`() {
        store(plan("a", "Ended", (0..4).toList()), plan("b", "Under way", listOf(0)), plan("c", "Chosen", emptyList()))
        val store = WidgetStore(context)
        fun following() = store.entry(ZonedDateTime.now(), 7).plan!!.plan.name
        assertEquals("Under way", following())
        store.choosePlan(7, "c")
        assertEquals("Chosen", following())
        // The plan was stopped in the app.
        store(plan("a", "Ended", (0..4).toList()), plan("b", "Under way", listOf(0)))
        assertEquals("Under way", following())
        store.choosePlan(7, "b")
        store.forget(intArrayOf(7))
        assertNull(store.chosenPlan(7))
    }

    @Test
    fun `an alarm is set for the next change while a widget is out`() {
        val alarms = shadowOf(context.getSystemService(Context.ALARM_SERVICE) as AlarmManager)
        place(ChurchYearWidget::class.java, 180, 180)
        val alarm = alarms.scheduledAlarms.last()
        val next = WidgetTimes.nextChange(ZonedDateTime.now()).toInstant().toEpochMilli()
        assertEquals(next, alarm.triggerAtMs)
        assertEquals(AlarmManager.RTC, alarm.type)
    }

    @Test
    fun `the plan chooser lists the plans and keeps the choice`() {
        store(plan("a", "Genesis", listOf(0)), plan("b", "The Psalms", emptyList()))
        val intent = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 9)
        val activity = Robolectric.buildActivity(WidgetPlanActivity::class.java, intent).setup().get()
        val list = activity.findViewById<ViewGroup>(android.R.id.content).getChildAt(0) as android.widget.ListView
        assertEquals(listOf("Whichever plan is under way", "Genesis", "The Psalms"), (0 until list.count).map { list.getItemAtPosition(it) })
        assertEquals(0, list.checkedItemPosition)
        shadowOf(list).performItemClick(2)
        assertEquals("b", WidgetStore(context).chosenPlan(9))
        assertTrue(activity.isFinishing)
        assertEquals(android.app.Activity.RESULT_OK, shadowOf(activity).resultCode)
        settle()
    }
}
