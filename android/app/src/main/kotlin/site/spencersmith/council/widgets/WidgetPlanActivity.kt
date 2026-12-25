package site.spencersmith.council.widgets

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.widget.ArrayAdapter
import android.widget.ListView
import site.spencersmith.council.R

/**
 * Which reading plan a tracker or Today widget follows. Android 12 and later
 * offer it on a long press (the widget works without it); earlier ones open
 * it as the widget is placed, where it closes itself unless there is more
 * than one plan to choose from.
 */
class WidgetPlanActivity : Activity() {
    private val widgetId by lazy {
        intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Leaving without choosing places no widget, or leaves it as it was.
        setResult(RESULT_CANCELED, result())
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) return finish()
        val store = WidgetStore(this)
        val plans = store.plans()
        if (plans.size <= 1 && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return choose(null)

        setTitle(R.string.widget_plan_title)
        val list = ListView(this).apply {
            choiceMode = ListView.CHOICE_MODE_SINGLE
            adapter = ArrayAdapter(this@WidgetPlanActivity, android.R.layout.simple_list_item_single_choice,
                listOf(getString(R.string.widget_plan_current)) + plans.map { it.name })
            setOnItemClickListener { _, _, position, _ -> choose(plans.getOrNull(position - 1)?.id) }
        }
        setContentView(list)
        val chosen = store.chosenPlan(widgetId)
        list.setItemChecked(plans.indexOfFirst { it.id == chosen } + 1, true)
    }

    private fun choose(planId: String?) {
        WidgetStore(this).choosePlan(widgetId, planId)
        val context = applicationContext
        ReadingWidgets.run({ ReadingWidgets.drawAll(context) })
        setResult(RESULT_OK, result())
        finish()
    }

    private fun result() = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
}
