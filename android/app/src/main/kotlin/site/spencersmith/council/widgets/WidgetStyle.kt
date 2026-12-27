package site.spencersmith.council.widgets

import android.graphics.Typeface

/**
 * Quiet's accents (`QuietAccent` in lib/src/theme/quiet.g.dart), one of which
 * the reader chose in Settings. test/widget_colours_test.dart holds these and
 * [WidgetPalette] to Quiet's own values.
 */
enum class WidgetAccent(val light: Int, val dark: Int) {
    SLATE(0xFF3D5A80.toInt(), 0xFFA9C2E6.toInt()),
    SAGE(0xFF4C6B56.toInt(), 0xFFA9C9B3.toInt()),
    PLUM(0xFF6A4C7B.toInt(), 0xFFCDB6DB.toInt()),
    TEAL(0xFF2F6670.toInt(), 0xFF9CCAD1.toInt()),
    GOLD(0xFF7E6420.toInt(), 0xFFE0C47E.toInt()),
    GRAPHITE(0xFF3F444B.toInt(), 0xFFCBD0D8.toInt());

    companion object {
        /** The accent the app stored under `quiet_accent`, slate when unknown. */
        fun of(stored: String?) = entries.firstOrNull { it.name.equals(stored, ignoreCase = true) } ?: SLATE
    }
}

/**
 * The colours a widget is drawn in: Quiet's, by day or by night, as the
 * Apple widgets' `WidgetPalette`. The page itself is not here: it is
 * `@color/widget_page`, which the system changes with the time of day.
 */
class WidgetPalette(accent: WidgetAccent, val dark: Boolean) {
    val text = if (dark) 0xFFE6EAF0.toInt() else 0xFF1A1D22.toInt()
    val secondary = if (dark) 0xFF97A1AE.toInt() else 0xFF646A73.toInt()
    val separator = if (dark) 0xFF252B33.toInt() else 0xFFE1E3E6.toInt()

    /** An empty progress bar, a day not read in the season's grid. */
    val track = if (dark) 0xFF1F252D.toInt() else 0xFFE7E6E1.toInt()

    /** The ring of a day still to come. */
    val emptyDot = if (dark) 0xFF3A424C.toInt() else 0xFFC9CDD2.toInt()
    val accent = if (dark) accent.dark else accent.light
    val onAccent = if (dark) 0xFF101419.toInt() else 0xFFFFFFFF.toInt()

    /** The fill behind "Show answer". */
    val control = if (dark) 0xFF1F252D.toInt() else 0xFFEFEEEA.toInt()

    /** The season's colour. White seasons take gold, which reads on a white page. */
    fun season(colour: ChurchYear.Colour): Int = when (colour) {
        ChurchYear.Colour.VIOLET -> if (dark) 0xFF9C86C9 else 0xFF5E4B8B
        ChurchYear.Colour.ROSE -> if (dark) 0xFFE3A3B8 else 0xFFC27A93
        ChurchYear.Colour.WHITE -> if (dark) 0xFFE0C47E else 0xFFB08A2E
        ChurchYear.Colour.GREEN -> if (dark) 0xFF8FBF98 else 0xFF4C7A55
        ChurchYear.Colour.RED -> if (dark) 0xFFE08A80 else 0xFFA8433A
    }.toInt()
}

/**
 * Quiet's faces, from the app's own Flutter assets, and the system's for
 * labels. A widget's own text views can't use them (the Home screen draws
 * those, and won't load another app's fonts), which is why the widgets are
 * drawn here as pictures.
 */
class WidgetFonts(load: (String) -> Typeface) {
    val display = load("InstrumentSerif-Regular.ttf")
    val displayItalic = load("InstrumentSerif-Italic.ttf")
    val reading = load("Literata-Regular.ttf")
    val readingMedium = load("Literata-Medium.ttf")
    val system: Typeface = Typeface.create("sans-serif", Typeface.NORMAL)
    val systemMedium: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
}
