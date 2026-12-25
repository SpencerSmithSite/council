package site.spencersmith.council.widgets

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils

/** How a run of text is set; [size] is in dp, before the reader's font size. */
class TextStyle(val face: Typeface, val size: Float, val colour: Int, val spacing: Float = 0f)

/**
 * The strokes the widgets' faces are made of, in pixels on [canvas], with
 * [dp] and [sp] to convert the design's measures.
 */
class WidgetCanvas(
    private val canvas: Canvas,
    val palette: WidgetPalette,
    val fonts: WidgetFonts,
    private val density: Float,
    private val fontScale: Float,
) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)

    fun dp(value: Float) = value * density

    /** Text follows the system's font size, which the caller has capped. */
    fun sp(value: Float) = value * density * fontScale

    // Text

    private fun textPaint(style: TextStyle, scale: Float) = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        typeface = style.face
        textSize = sp(style.size) * scale
        color = style.colour
        letterSpacing = style.spacing / style.size
    }

    private fun layout(text: CharSequence, paint: TextPaint, width: Float, lines: Int, leading: Float): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, maxOf(1, width.toInt()))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setIncludePad(false)
            .setLineSpacing(0f, leading)
            .setMaxLines(lines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()

    /**
     * [text] laid out in [width] at its own size, or as much smaller as it
     * takes to fit [lines] lines and [height], down to [minScale]; cut short
     * with an ellipsis if even that is too large. Null where [height] has
     * no room for one line.
     */
    fun fit(
        text: String,
        style: TextStyle,
        width: Float,
        lines: Int,
        height: Float = Float.MAX_VALUE,
        minScale: Float = 1f,
        leading: Float = 1f,
    ): StaticLayout? {
        var scale = 1f
        while (true) {
            val whole = layout(text, textPaint(style, scale), width, Int.MAX_VALUE, leading)
            if (whole.lineCount <= lines && whole.height <= height && !splitsAWord(whole, text)) return whole
            if (scale <= minScale) break
            scale = maxOf(minScale, scale - 0.05f)
        }
        val paint = textPaint(style, minScale)
        var allowed = lines
        while (allowed > 0) {
            val cut = layout(text, paint, width, allowed, leading)
            if (cut.height <= height) return cut
            allowed = minOf(allowed, cut.lineCount) - 1
        }
        return null
    }

    /** Whether a line ends inside a word too long for it. */
    private fun splitsAWord(layout: StaticLayout, text: String) = (0 until layout.lineCount - 1).any { line ->
        val end = layout.getLineEnd(line)
        end in 1 until text.length && text[end - 1].isLetterOrDigit() && text[end].isLetterOrDigit()
    }

    fun draw(layout: StaticLayout, x: Float, y: Float) {
        canvas.save()
        canvas.translate(x, y)
        layout.draw(canvas)
        canvas.restore()
    }

    /** One line, cut or shrunk to [width]; returns its height, 0 if none. */
    fun line(text: String, style: TextStyle, x: Float, y: Float, width: Float, minScale: Float = 1f): Float {
        val layout = fit(text, style, width, 1, minScale = minScale) ?: return 0f
        draw(layout, x, y)
        return layout.height.toFloat()
    }

    fun widthOf(text: String, style: TextStyle) = Math.ceil(textPaint(style, 1f).measureText(text).toDouble()).toFloat()

    fun heightOf(style: TextStyle) = textPaint(style, 1f).fontMetricsInt.let { it.descent - it.ascent }.toFloat()

    fun ascentOf(style: TextStyle) = -textPaint(style, 1f).fontMetricsInt.ascent.toFloat()

    // Shapes

    fun fill(colour: Int): Paint = paint.apply {
        shader = null
        style = Paint.Style.FILL
        color = colour
    }

    private fun stroke(colour: Int, width: Float): Paint = paint.apply {
        shader = null
        style = Paint.Style.STROKE
        strokeWidth = width
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        color = colour
    }

    fun rect(x: Float, y: Float, width: Float, height: Float, colour: Int, radius: Float = 0f) =
        canvas.drawRoundRect(RectF(x, y, x + width, y + height), radius, radius, fill(colour))

    /** An outline drawn inside the rectangle, as SwiftUI's strokeBorder. */
    fun outline(x: Float, y: Float, width: Float, height: Float, colour: Int, line: Float, radius: Float) {
        val inset = line / 2
        canvas.drawRoundRect(RectF(x + inset, y + inset, x + width - inset, y + height - inset),
            maxOf(0f, radius - inset), maxOf(0f, radius - inset), stroke(colour, line))
    }

    fun disc(x: Float, y: Float, diameter: Float, colour: Int) =
        canvas.drawCircle(x + diameter / 2, y + diameter / 2, diameter / 2, fill(colour))

    fun ring(x: Float, y: Float, diameter: Float, colour: Int, line: Float) =
        canvas.drawCircle(x + diameter / 2, y + diameter / 2, (diameter - line) / 2, stroke(colour, line))

    /** A thin bar of progress on its track. */
    fun progress(fraction: Double, x: Float, y: Float, width: Float) {
        val height = dp(3f)
        rect(x, y, width, height, palette.track, height / 2)
        // Nothing read shows an empty track, not a dot of progress.
        if (fraction > 0) rect(x, y, maxOf(height, width * fraction.toFloat()), height, palette.accent, height / 2)
    }

    /** Home's faint glow of the accent behind a verse. */
    fun glow(x: Float, y: Float, width: Float, height: Float, corner: Float) {
        val radius = maxOf(width, height) * 0.75f
        fun tint(alpha: Float) = (palette.accent and 0xFFFFFF) or ((alpha * 255).toInt() shl 24)
        val colours = if (palette.dark) intArrayOf(tint(0.22f), tint(0.08f), tint(0f))
            else intArrayOf(tint(0.16f), tint(0.06f), tint(0f))
        paint.style = Paint.Style.FILL
        paint.color = 0xFF000000.toInt()
        paint.shader = RadialGradient(x + width * 0.15f, y + height * 0.1f, radius, colours,
            floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP)
        // To the widget's own rounded edge, which it must not spill over.
        canvas.drawRoundRect(RectF(0f, 0f, x * 2 + width, y * 2 + height), corner, corner, paint)
        paint.shader = null
    }

    // Symbols, each in a square of [size]

    fun check(x: Float, y: Float, size: Float, colour: Int, line: Float) = canvas.drawPath(Path().apply {
        moveTo(x + size * 0.18f, y + size * 0.54f)
        lineTo(x + size * 0.41f, y + size * 0.76f)
        lineTo(x + size * 0.82f, y + size * 0.26f)
    }, stroke(colour, line))

    /** A tick on a filled disc: today's reading done. */
    fun checkDisc(x: Float, y: Float, size: Float) {
        disc(x, y, size, palette.accent)
        check(x + size * 0.22f, y + size * 0.22f, size * 0.56f, palette.onAccent, size * 0.1f)
    }

    fun sun(x: Float, y: Float, size: Float, colour: Int) {
        val centreX = x + size / 2
        val centreY = y + size / 2
        val pen = stroke(colour, size * 0.1f)
        canvas.drawCircle(centreX, centreY, size * 0.2f, pen)
        for (ray in 0 until 8) {
            val angle = ray * Math.PI / 4
            val (dx, dy) = Math.cos(angle).toFloat() to Math.sin(angle).toFloat()
            canvas.drawLine(centreX + dx * size * 0.35f, centreY + dy * size * 0.35f,
                centreX + dx * size * 0.45f, centreY + dy * size * 0.45f, pen)
        }
    }

    fun moon(x: Float, y: Float, size: Float, colour: Int) = canvas.drawPath(Path().apply {
        // The outer edge, then back along the bite taken out of it.
        arcTo(RectF(x + size * 0.1f, y + size * 0.1f, x + size * 0.9f, y + size * 0.9f), -80f, -230f, true)
        arcTo(RectF(x + size * 0.36f, y - size * 0.06f, x + size * 1.02f, y + size * 0.6f), 90f, 114f, false)
        close()
    }, stroke(colour, size * 0.1f))

    fun book(x: Float, y: Float, size: Float, colour: Int) {
        val pen = fill(colour)
        for (side in intArrayOf(-1, 1)) {
            val spine = x + size / 2 + side * size * 0.03f
            val edge = x + size / 2 + side * size * 0.5f
            canvas.drawPath(Path().apply {
                moveTo(spine, y + size * 0.24f)
                quadTo(spine + side * size * 0.2f, y + size * 0.08f, edge, y + size * 0.16f)
                lineTo(edge, y + size * 0.78f)
                quadTo(spine + side * size * 0.2f, y + size * 0.72f, spine, y + size * 0.88f)
                close()
            }, pen)
        }
    }
}
