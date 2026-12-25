package site.spencersmith.council.widgets

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.io.FileOutputStream

/**
 * Draws every widget with Android's own graphics, on no phone: at each size
 * it can be, by day and by night, for a reader part-way through a plan and
 * for one who has only just installed the app.
 *
 * The pictures are left in `build/widget-pictures` to look at (CI keeps them
 * as an artifact), and the launcher's previews are made from the same faces:
 *
 *     cd android && ./gradlew :app:testDebugUnitTest --tests '*WidgetPicturesTest*' -PupdatePreviews
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WidgetPicturesTest {
    private val fonts = WidgetFonts { Typeface.createFromFile(File(WidgetSamples.repo, "assets/fonts/$it")) }
    private val density = 2f
    private val corner = 20 * density

    private fun paint(kind: WidgetKind, entry: WidgetEntry, width: Int, height: Int, dark: Boolean, fontScale: Float = 1f): Pair<Bitmap, WidgetFaces> {
        val bitmap = Bitmap.createBitmap((width * density).toInt(), (height * density).toInt(), Bitmap.Config.ARGB_8888)
        val face = WidgetFaces(WidgetCanvas(Canvas(bitmap), WidgetPalette(entry.accent, dark), fonts, density, fontScale),
            bitmap.width.toFloat(), bitmap.height.toFloat(), corner).draw(kind, entry)
        return bitmap to face
    }

    /** [picture] on the page the launcher shows it on. */
    private fun onPage(picture: Bitmap, dark: Boolean): Bitmap {
        val page = Bitmap.createBitmap(picture.width, picture.height, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = if (dark) 0xFF101419.toInt() else 0xFFF7F6F3.toInt() }
        Canvas(page).apply {
            drawRoundRect(RectF(0f, 0f, page.width.toFloat(), page.height.toFloat()), corner, corner, paint)
            drawBitmap(picture, 0f, 0f, null)
        }
        return page
    }

    private fun save(bitmap: Bitmap, file: File) {
        file.parentFile!!.mkdirs()
        val (format, quality) = if (file.extension == "webp") Bitmap.CompressFormat.WEBP_LOSSY to 90 else Bitmap.CompressFormat.PNG to 100
        FileOutputStream(file).use { bitmap.compress(format, quality, it) }
    }

    private val sizes = listOf(110 to 110, 172 to 188, 260 to 120, 360 to 188, 360 to 400, 620 to 280)

    private val entries = mapOf(
        "morning" to WidgetSamples.entry(),
        "evening" to WidgetSamples.entry(evening = true, answered = true, accent = WidgetAccent.PLUM),
        "new-reader" to WidgetSamples.entry(empty = true),
    )

    @Test
    fun `every widget draws at every size, and its taps lie inside it`() {
        val folder = File(WidgetSamples.repo, "build/widget-pictures")
        for (kind in WidgetKind.entries) for ((name, entry) in entries) for ((width, height) in sizes) for (dark in listOf(false, true)) {
            val (bitmap, face) = paint(kind, entry, width, height, dark)
            val which = "$kind $name $width x $height"
            // Something is drawn: not every pixel is as it began.
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            assertTrue("$which drew nothing", pixels.any { it != 0 })
            assertTrue("$which says nothing to TalkBack", face.description.isNotEmpty())
            assertTrue(which, face.link.startsWith("council://open/"))
            for (spot in face.spots) {
                assertTrue("$which: ${spot.description} at ${spot.bounds}", spot.bounds.width() > 0 && spot.bounds.height() > 0 &&
                    spot.bounds.left >= 0 && spot.bounds.top >= 0 && spot.bounds.right <= bitmap.width && spot.bounds.bottom <= bitmap.height)
            }
            save(onPage(bitmap, dark), File(folder, "${kind.name.lowercase()}-$name-${width}x$height-${if (dark) "night" else "day"}.png"))
        }
    }

    /** Text the reader has made larger grows, and nothing is drawn past the edge. */
    @Test
    fun `larger text stays inside the widget`() {
        for (kind in WidgetKind.entries) for ((width, height) in sizes) {
            val (bitmap, _) = paint(kind, WidgetSamples.entry(answered = true), width, height, dark = false, fontScale = 1.3f)
            // The glow reaches the edge; ink doesn't.
            val edge = (0 until bitmap.width).flatMap { listOf(bitmap.getPixel(it, 0), bitmap.getPixel(it, bitmap.height - 1)) } +
                (0 until bitmap.height).flatMap { listOf(bitmap.getPixel(0, it), bitmap.getPixel(bitmap.width - 1, it)) }
            assertTrue("$kind $width x $height", edge.all { it ushr 24 < 0x40 })
        }
    }

    @Test
    fun `the taps are the ones the widgets show`() {
        fun spots(kind: WidgetKind, entry: WidgetEntry, width: Int = 360, height: Int = 188) =
            paint(kind, entry, width, height, dark = false).second.spots.map { it.description to it.tap }

        val today = spots(WidgetKind.TODAY, WidgetSamples.entry())
        assertEquals(listOf("Open 2 Chronicles 19–20", "Open Revelation 8", "Open Zechariah 4", "Open John 7", "Mark today read"), today.map { it.first })
        val mark = today.last().second as WidgetTap.MarkRead
        assertEquals("1" to 350, mark.planId to mark.day)
        // Once read, there is nothing left to mark; nor is there on a small
        // widget, which opens the reading instead.
        assertTrue(spots(WidgetKind.TODAY, WidgetSamples.entry(evening = true)).none { it.second is WidgetTap.MarkRead })
        assertTrue(spots(WidgetKind.TODAY, WidgetSamples.entry(), width = 172).isEmpty())

        assertEquals(listOf<Pair<String, WidgetTap>>("Show answer" to WidgetTap.ShowAnswer(true)), spots(WidgetKind.CATECHISM, WidgetSamples.entry()))
        assertEquals(listOf("Hide answer", "Open in the reader"), spots(WidgetKind.CATECHISM, WidgetSamples.entry(answered = true)).map { it.first })
    }

    @Test
    fun `rewrite the launcher's previews when asked`() {
        if (System.getProperty("council.updatePreviews") != "true") return
        val drawables = File(WidgetSamples.repo, "android/app/src/main/res/drawable-nodpi")
        val wide = setOf(WidgetKind.TRACKER, WidgetKind.TODAY, WidgetKind.DEVOTIONAL, WidgetKind.CATECHISM, WidgetKind.QUOTE)
        for (kind in WidgetKind.entries) {
            val entry = WidgetSamples.entry(evening = kind == WidgetKind.DEVOTIONAL)
            val (bitmap, _) = paint(kind, entry, if (kind in wide) 338 else 164, 164, dark = false)
            save(onPage(bitmap, dark = false), File(drawables, "widget_preview_${kind.name.lowercase()}.webp"))
        }
    }
}
