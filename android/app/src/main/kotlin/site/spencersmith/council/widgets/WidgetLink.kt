package site.spencersmith.council.widgets

import java.net.URLEncoder

/**
 * Where a tap opens the app: the `council://open/...` links the Apple
 * widgets carry (Swift's `WidgetLink`), read by lib/src/services/widget_link.dart.
 */
object WidgetLink {
    private const val BASE = "council://open"

    const val HOME = "$BASE/home"
    const val CATECHISM_ANSWER = "$BASE/catechism-answer"
    const val DEVOTIONAL = "$BASE/devotional"

    fun plan(id: String) = "$BASE/plan?id=${encode(id)}"

    fun planDays(id: String) = "$BASE/plan-days?id=${encode(id)}"

    /** A work at [unitId]'s section, or where the reader last left it. */
    fun reader(sourceId: Int, title: String, unitId: Int?) =
        "$BASE/reader?source=$sourceId&title=${encode(title)}" + (unitId?.let { "&unit=$it" } ?: "")

    private fun encode(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")
}
