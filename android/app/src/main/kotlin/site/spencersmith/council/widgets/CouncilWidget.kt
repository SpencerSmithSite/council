package site.spencersmith.council.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import java.time.ZonedDateTime

/** One of the widgets the launcher lists; AndroidManifest.xml names each. */
abstract class CouncilWidget(private val kind: WidgetKind) : AppWidgetProvider() {
    /** Placed, or the phone or the app started again: which also sets the alarm. */
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val pending = goAsync()
        ReadingWidgets.run({
            ReadingWidgets.draw(context, kind, ids)
            ReadingWidgets.schedule(context, placed = true)
        }) { pending?.finish() }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        val pending = goAsync()
        ReadingWidgets.run({ ReadingWidgets.draw(context, kind, intArrayOf(id)) }) { pending?.finish() }
    }

    override fun onDeleted(context: Context, ids: IntArray) = WidgetStore(context).forget(ids)
}

class TrackerWidget : CouncilWidget(WidgetKind.TRACKER)
class TodayWidget : CouncilWidget(WidgetKind.TODAY)
class DevotionalWidget : CouncilWidget(WidgetKind.DEVOTIONAL)
class ContinueReadingWidget : CouncilWidget(WidgetKind.CONTINUE)
class ChurchYearWidget : CouncilWidget(WidgetKind.CHURCH_YEAR)
class CatechismWidget : CouncilWidget(WidgetKind.CATECHISM)
class VerseWidget : CouncilWidget(WidgetKind.VERSE)
class QuoteWidget : CouncilWidget(WidgetKind.QUOTE)

/**
 * The widgets' own buttons, the moments they change by themselves, and the
 * clock or time zone being changed. Not exported: only Council and the
 * system reach it.
 */
class WidgetReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        ReadingWidgets.run({
            val now = ZonedDateTime.now()
            when (intent.action) {
                MARK -> {
                    val store = WidgetStore(context)
                    val marked = store.markRead(
                        widgetId = intent.getIntExtra(WIDGET, AppWidgetManager.INVALID_APPWIDGET_ID),
                        planId = intent.getStringExtra(PLAN).orEmpty(),
                        day = intent.getIntExtra(DAY, -1),
                        revision = intent.getStringExtra(REVISION).orEmpty(),
                        now = now,
                    )
                    if (marked) ReadingWidgets.marked(context, store, now)
                }
                ANSWER -> WidgetStore(context).showAnswer(intent.getBooleanExtra(SHOWN, false), now)
            }
            ReadingWidgets.drawAll(context)
        }) { pending?.finish() }
    }

    companion object {
        const val TURN = "site.spencersmith.council.widgets.TURN"
        private const val MARK = "site.spencersmith.council.widgets.MARK"
        private const val ANSWER = "site.spencersmith.council.widgets.ANSWER"
        private const val WIDGET = "widget"
        private const val PLAN = "plan"
        private const val DAY = "day"
        private const val REVISION = "revision"
        private const val SHOWN = "shown"

        fun intent(context: Context, action: String): Intent =
            Intent(context, WidgetReceiver::class.java).setAction(action)

        /** [tap] on the widget [widgetId]. */
        fun intent(context: Context, widgetId: Int, tap: WidgetTap): Intent = when (tap) {
            is WidgetTap.MarkRead -> intent(context, MARK).putExtra(WIDGET, widgetId)
                .putExtra(PLAN, tap.planId).putExtra(DAY, tap.day).putExtra(REVISION, tap.revision)
            is WidgetTap.ShowAnswer -> intent(context, ANSWER).putExtra(SHOWN, tap.shown)
            is WidgetTap.Open -> error("Opening the app is not done in place")
        }
    }
}
