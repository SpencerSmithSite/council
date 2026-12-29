package site.spencersmith.council.widgets

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.util.Log
import android.widget.RemoteViews
import java.time.ZonedDateTime
import java.util.concurrent.Executors
import kotlin.math.roundToInt
import kotlin.math.sqrt
import site.spencersmith.council.MainActivity
import site.spencersmith.council.R

/**
 * Draws the widgets on the Home screen: when the system asks, when the app
 * says something they show has changed, when a tap changes it in place, and
 * at each moment it changes by itself ([WidgetTimes]).
 *
 * Each widget is a picture from [WidgetFaces], by day and by night, laid over
 * the page's colour, with see-through views over the parts that have a tap of
 * their own.
 */
object ReadingWidgets {
    private val worker = Executors.newSingleThreadExecutor()

    /** Hears that a widget changed the plans, while the app is open. */
    @Volatile
    private var listener: (() -> Unit)? = null

    fun listen(listener: () -> Unit) {
        this.listener = listener
    }

    /** Only the one listening is taken away: an old window can close after a new one opens. */
    fun stopListening(listener: () -> Unit) {
        if (this.listener === listener) this.listener = null
    }

    /**
     * A day was marked read on a widget. The reminders are put right here
     * whether or not the app is open, since it may be on its way out, and the
     * app then does them again with the days ahead.
     */
    fun marked(context: Context, store: WidgetStore, now: ZonedDateTime) {
        try {
            PlanReminders.follow(context, store, now)
        } catch (e: Exception) {
            // The day is marked either way.
            Log.e("CouncilWidgets", "The reminders could not follow a day marked read", e)
        }
        listener?.invoke()
    }

    private val providers: Map<WidgetKind, Class<out CouncilWidget>> = mapOf(
        WidgetKind.TRACKER to TrackerWidget::class.java,
        WidgetKind.TODAY to TodayWidget::class.java,
        WidgetKind.DEVOTIONAL to DevotionalWidget::class.java,
        WidgetKind.CONTINUE to ContinueReadingWidget::class.java,
        WidgetKind.CHURCH_YEAR to ChurchYearWidget::class.java,
        WidgetKind.CATECHISM to CatechismWidget::class.java,
        WidgetKind.VERSE to VerseWidget::class.java,
        WidgetKind.QUOTE to QuoteWidget::class.java,
    )

    /** Off the main thread, one at a time, and [then] whatever happens. */
    fun run(work: () -> Unit, then: () -> Unit = {}) = worker.execute {
        try {
            work()
        } catch (e: Exception) {
            Log.e("CouncilWidgets", "A widget could not be drawn", e)
        } finally {
            then()
        }
    }

    /** Every widget on the Home screen, and the time to do it again. */
    fun drawAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val placed = providers.mapValues { (_, provider) ->
            manager.getAppWidgetIds(ComponentName(context, provider)) ?: IntArray(0)
        }
        for ((kind, ids) in placed) draw(context, kind, ids)
        schedule(context, placed.values.any { it.isNotEmpty() })
    }

    fun draw(context: Context, kind: WidgetKind, ids: IntArray) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val now = ZonedDateTime.now()
        val store = WidgetStore(context)
        for (id in ids) {
            // One that can't be drawn doesn't take the rest with it.
            try {
                manager.updateAppWidget(id, views(context, kind, id, store.entry(now, id), sizes(context, manager, id), store.fonts))
            } catch (e: Exception) {
                Log.e("CouncilWidgets", "$kind could not be drawn", e)
            }
        }
    }

    /**
     * The next time the widgets change by themselves. Within ten minutes of
     * it, the least Android allows, and only once the phone is awake: nobody
     * sees a widget turn to evening on a dark screen.
     */
    fun schedule(context: Context, placed: Boolean) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val turn = PendingIntent.getBroadcast(context, 0, WidgetReceiver.intent(context, WidgetReceiver.TURN),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        if (!placed) {
            alarms.cancel(turn)
            return
        }
        val at = WidgetTimes.nextChange(ZonedDateTime.now()).toInstant().toEpochMilli()
        alarms.setWindow(AlarmManager.RTC, at, 10 * 60 * 1000L, turn)
    }

    // Sizes

    /** A widget's sizes in dp: upright, and on its side when that differs. */
    data class Sizes(val portrait: SizeDp, val landscape: SizeDp)

    data class SizeDp(val width: Int, val height: Int)

    private fun sizes(context: Context, manager: AppWidgetManager, id: Int): Sizes {
        val options = manager.getAppWidgetOptions(id)
        val info = manager.getAppWidgetInfo(id)
        val density = context.resources.displayMetrics.density
        fun option(name: String, least: Int?) = options.getInt(name).takeIf { it > 0 }
            ?: least?.let { (it / density).roundToInt() }?.takeIf { it > 0 } ?: 160
        // The launcher's least width and greatest height are the upright
        // phone's, the others its side's.
        return Sizes(
            portrait = SizeDp(option(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, info?.minWidth),
                option(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, info?.minHeight)),
            landscape = SizeDp(option(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, info?.minWidth),
                option(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, info?.minHeight)),
        )
    }

    // Views

    fun views(context: Context, kind: WidgetKind, id: Int, entry: WidgetEntry, sizes: Sizes, fonts: WidgetFonts): RemoteViews {
        val both = if (sizes.portrait == sizes.landscape) listOf(sizes.portrait) else listOf(sizes.portrait, sizes.landscape)
        val density = scaleFor(context, both)
        val drawn = both.map { views(context, kind, id, entry, it, density, fonts) }
        return if (drawn.size == 1) drawn[0] else RemoteViews(drawn[1], drawn[0])
    }

    /**
     * Pixels to a dp: the screen's own, or fewer for a widget so large that
     * its pictures would pass what Android lets one widget hold (one and a
     * half screens' worth), beyond which it refuses to show it at all.
     */
    private fun scaleFor(context: Context, sizes: List<SizeDp>): Float {
        val screen = context.resources.displayMetrics
        val allowed = 1.2f * screen.widthPixels * screen.heightPixels
        // By day and by night.
        val wanted = 2f * sizes.sumOf { it.width * it.height } * screen.density * screen.density
        return if (wanted <= allowed) screen.density else screen.density * sqrt(allowed / wanted)
    }

    private fun views(context: Context, kind: WidgetKind, id: Int, entry: WidgetEntry, size: SizeDp, density: Float, fonts: WidgetFonts): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.council_widget)
        val (day, face) = paint(context, kind, entry, size, density, fonts, dark = false)
        val (night, _) = paint(context, kind, entry, size, density, fonts, dark = true)
        views.setImageViewBitmap(R.id.widget_day, day)
        views.setImageViewBitmap(R.id.widget_night, night)
        views.setContentDescription(android.R.id.background, face.description)
        views.setOnClickPendingIntent(android.R.id.background, open(context, face.link))
        views.removeAllViews(R.id.widget_spots)
        val toScreen = context.resources.displayMetrics.density / density
        for ((index, spot) in face.spots.withIndex()) {
            val over = RemoteViews(context.packageName, R.layout.council_widget_spot)
            // The view fills the widget and its padding leaves the spot.
            fun px(value: Float) = (value * toScreen).roundToInt().coerceAtLeast(0)
            over.setViewPadding(R.id.widget_spot_place, px(spot.bounds.left), px(spot.bounds.top),
                px(day.width - spot.bounds.right), px(day.height - spot.bounds.bottom))
            over.setContentDescription(R.id.widget_spot, spot.description)
            over.setOnClickPendingIntent(R.id.widget_spot, when (val tap = spot.tap) {
                is WidgetTap.Open -> open(context, tap.link)
                else -> inPlace(context, id, index, tap)
            })
            views.addView(R.id.widget_spots, over)
        }
        return views
    }

    fun paint(context: Context, kind: WidgetKind, entry: WidgetEntry, size: SizeDp, density: Float, fonts: WidgetFonts, dark: Boolean): Pair<Bitmap, WidgetFaces> {
        val width = (size.width * density).roundToInt().coerceAtLeast(1)
        val height = (size.height * density).roundToInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        // Larger text is followed up to a point: a widget can't scroll.
        val fontScale = context.resources.configuration.fontScale.coerceIn(0.85f, 1.3f)
        val canvas = WidgetCanvas(Canvas(bitmap), WidgetPalette(entry.accent, dark), fonts, density, fontScale)
        val corner = context.resources.getDimension(R.dimen.widget_corner) / context.resources.displayMetrics.density * density
        return bitmap to WidgetFaces(canvas, width.toFloat(), height.toFloat(), corner).draw(kind, entry)
    }

    // Taps

    /** Opens the app at [link]. The address is what tells two taps apart. */
    private fun open(context: Context, link: String): PendingIntent = PendingIntent.getActivity(
        context, 0,
        Intent(context, MainActivity::class.java)
            .setAction(OPEN)
            .setData(Uri.parse(link))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * Does [tap] without opening the app. The address says what it does, so
     * that a button still showing an older plan keeps its own [tap], which is
     * then refused, and isn't given the newer one's.
     */
    private fun inPlace(context: Context, id: Int, index: Int, tap: WidgetTap): PendingIntent = PendingIntent.getBroadcast(
        context, 0,
        WidgetReceiver.intent(context, id, tap).setData(Uri.parse("council-widget://$id/$index/${Uri.encode(tap.toString())}")),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /** The action of an intent carrying a [WidgetLink] as its data. */
    const val OPEN = "site.spencersmith.council.OPEN"
}
