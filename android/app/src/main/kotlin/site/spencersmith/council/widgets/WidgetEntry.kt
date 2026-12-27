package site.spencersmith.council.widgets

/** The widgets, by the names the Apple ones go by. */
enum class WidgetKind { TRACKER, TODAY, DEVOTIONAL, CONTINUE, CHURCH_YEAR, CATECHISM, VERSE, QUOTE }

/**
 * Everything a widget shows at one moment (Swift's `CouncilEntry`). The daily
 * words are read only when a widget asks for them.
 */
class WidgetEntry(
    val accent: WidgetAccent,
    val stats: ReadingStats,
    /** The plan the widget follows, on this day; null with no plan begun. */
    val plan: PlanDay?,
    val mirror: WidgetMirror,
    val answerShown: Boolean,
    val churchDay: ChurchYear.Day,
    verse: () -> DailyVerse?,
    question: () -> CatechismQuestion?,
    devotional: () -> DevotionalReading?,
    quote: () -> DailyQuote?,
) {
    val verse by lazy(LazyThreadSafetyMode.NONE, verse)
    val question by lazy(LazyThreadSafetyMode.NONE, question)
    val devotional by lazy(LazyThreadSafetyMode.NONE, devotional)
    val quote by lazy(LazyThreadSafetyMode.NONE, quote)
}

/** What a tap does. */
sealed interface WidgetTap {
    /** Opens the app at a [WidgetLink]. */
    data class Open(val link: String) : WidgetTap

    /** Marks the plan's day read in place. */
    data class MarkRead(val planId: String, val day: Int, val revision: String) : WidgetTap

    /** Shows or hides the catechism's answer in place. */
    data class ShowAnswer(val shown: Boolean) : WidgetTap
}
