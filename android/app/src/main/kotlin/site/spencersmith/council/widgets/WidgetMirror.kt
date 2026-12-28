package site.spencersmith.council.widgets

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * What the widgets need that only the app can work out, since the library is
 * the app's: written by lib/src/services/reading_widgets.dart under
 * `widget_mirror` whenever it changes. Swift's `WidgetMirror`, less the
 * settings, which the widgets here read for themselves.
 */
class WidgetMirror(
    /** Each plan's work's section titles, by source id, null for one untitled. */
    val sectionTitles: Map<Int, List<String?>> = emptyMap(),
    /** The same sections' content units, to open one. */
    val sectionIds: Map<Int, List<Int>> = emptyMap(),
    val continueReading: ContinueReading? = null,
    /** Works the library holds, of those a widget may open. */
    val installedSources: Set<Int> = emptySet(),
    /** The plans' works that the library doesn't hold. */
    private val missingSources: Set<Int> = emptySet(),
) {
    /** Whether the app has said what is in the work, or that it isn't there. */
    fun knows(sourceId: Int): Boolean = sourceId in sectionTitles || sourceId in missingSources

    /** The work last open, and how far through it the open section is. */
    data class ContinueReading(
        val sourceId: Int,
        val title: String,
        val author: String?,
        val section: String?,
        val index: Int,
        val count: Int,
    ) {
        val fraction: Double get() = if (count > 0) (index.toDouble() / count).coerceIn(0.0, 1.0) else 0.0
        val percent: String get() = "${(fraction * 100).roundToInt()}%"
    }

    companion object {
        fun decode(stored: String?): WidgetMirror {
            if (stored == null) return WidgetMirror()
            return try {
                val raw = JSONObject(stored)
                WidgetMirror(
                    sectionTitles = raw.lists("sectionTitles") { list, i -> list.getString(i).ifEmpty { null } },
                    sectionIds = raw.lists("sectionIds") { list, i -> list.getInt(i) },
                    continueReading = raw.optJSONObject("continueReading")?.let {
                        ContinueReading(it.getInt("sourceId"), it.getString("title"), it.opt("author") as? String,
                            it.opt("section") as? String, it.getInt("index"), it.getInt("count"))
                    },
                    installedSources = raw.ids("installedSources"),
                    missingSources = raw.ids("missingSources"),
                )
            } catch (_: JSONException) {
                WidgetMirror()
            }
        }

        private fun JSONObject.ids(name: String): Set<Int> = optJSONArray(name)
            ?.let { list -> (0 until list.length()).mapTo(mutableSetOf()) { list.getInt(it) } }
            ?: emptySet()

        private fun <T> JSONObject.lists(name: String, read: (JSONArray, Int) -> T): Map<Int, List<T>> {
            val raw = optJSONObject(name) ?: return emptyMap()
            return raw.keys().asSequence().mapNotNull { key ->
                val list = raw.optJSONArray(key) ?: return@mapNotNull null
                key.toIntOrNull()?.let { id -> id to (0 until list.length()).map { read(list, it) } }
            }.toMap()
        }
    }
}
