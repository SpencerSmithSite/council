package site.spencersmith.council.widgets

import android.graphics.RectF
import android.text.StaticLayout
import java.time.Month
import java.time.format.TextStyle as MonthStyle
import java.util.Locale

/** A part of a widget with a tap of its own, in the picture's pixels. */
class WidgetSpot(val bounds: RectF, val description: String, val tap: WidgetTap)

/**
 * Draws a widget's face at a size, and says what TalkBack reads for it and
 * where its taps go. The Apple widgets' views (apple/CouncilCore/Sources/
 * CouncilWidgetUI) in Android's drawing calls: the same words, faces, sizes
 * and colours, so a change to one belongs in the other.
 *
 * @param width the widget's size in pixels
 * @param corner the radius the widget's corners are cut to
 */
class WidgetFaces(
    private val on: WidgetCanvas,
    private val width: Float,
    private val height: Float,
    private val corner: Float,
) {
    private val palette = on.palette
    private val fonts = on.fonts
    private fun dp(value: Float) = on.dp(value)

    /** 16dp, as on Apple devices; less where a launcher's cells are small. */
    private val inset = dp(if (width < dp(140f) || height < dp(130f)) 12f else 16f)
    private val left = inset
    private val top = inset
    private val inner = width - 2 * inset
    private val bottom = height - inset

    /** Wide enough for the faces the Apple widgets draw at medium and large. */
    private val wide = width >= dp(WIDE)

    var description = ""
        private set

    /** What a tap anywhere else opens. */
    var link = WidgetLink.HOME
        private set
    val spots = mutableListOf<WidgetSpot>()

    fun draw(kind: WidgetKind, entry: WidgetEntry): WidgetFaces {
        when (kind) {
            WidgetKind.TRACKER -> when {
                !wide -> streak(entry.stats)
                height >= dp(TALL) -> season(entry.stats, entry.plan)
                else -> planTracker(entry.plan, entry.stats)
            }
            WidgetKind.TODAY -> today(entry.plan)
            WidgetKind.DEVOTIONAL -> devotional(entry.devotional)
            WidgetKind.CONTINUE -> continueReading(entry.mirror.continueReading)
            WidgetKind.CHURCH_YEAR -> churchYear(entry.churchDay)
            WidgetKind.CATECHISM -> catechism(entry)
            WidgetKind.VERSE -> verse(entry.verse)
            WidgetKind.QUOTE -> quote(entry.quote, entry.mirror)
        }
        return this
    }

    // Type

    private fun system(size: Float, colour: Int = palette.secondary) = TextStyle(fonts.system, size, colour)
    private fun medium(size: Float, colour: Int = palette.secondary) = TextStyle(fonts.systemMedium, size, colour)
    private fun display(size: Float) = TextStyle(fonts.display, size, palette.text)
    private fun italic(size: Float) = TextStyle(fonts.displayItalic, size, palette.text)
    private fun reading(size: Float, colour: Int = palette.text) = TextStyle(fonts.reading, size, colour)
    private val label = TextStyle(fonts.systemMedium, 11f, palette.secondary, 1.4f)

    /** "STREAK": spaced capitals. Returns its height. */
    private fun label(text: String, x: Float = left, y: Float = top, width: Float = inner) =
        on.line(text.uppercase(Locale.ROOT), label, x, y, width)

    private fun labelWidth(text: String) = on.widthOf(text.uppercase(Locale.ROOT), label)

    /**
     * A label with something quieter at the right of its line, which is left
     * out where there isn't room for both, unless it [stays].
     */
    private fun heading(text: String, aside: String?, style: TextStyle, x: Float = left, stays: Boolean = true): Float {
        var room = left + inner - x
        if (aside != null && (stays || labelWidth(text) + dp(8f) + on.widthOf(aside, style) <= room)) {
            val asideWidth = minOf(on.widthOf(aside, style), room * 0.5f)
            room -= asideWidth + dp(8f)
            // On one baseline.
            on.line(aside, style, left + inner - asideWidth, top + on.ascentOf(label) - on.ascentOf(style), asideWidth + 1)
        }
        return label(text, x = x, width = room)
    }

    /** Draws [layout], if there was room for it, and says where it ends. */
    private fun put(layout: StaticLayout?, y: Float, x: Float = left): Float {
        if (layout == null) return y
        on.draw(layout, x, y)
        return y + layout.height
    }

    /** A reference after the accent's short rule: "— Ecclesiastes 3:1". */
    private fun reference(text: String, x: Float, y: Float, width: Float, size: Float = 12f): Float {
        val style = system(size, palette.accent)
        val rule = dp(18f)
        on.rect(x, y + on.heightOf(style) / 2, rule, maxOf(1f, dp(1f)), palette.accent)
        return on.line(text, style, x + rule + dp(8f), y, width - rule - dp(8f))
    }

    private fun opens(tap: String) {
        link = tap
    }

    private fun says(vararg parts: String?) {
        description = parts.filterNot { it.isNullOrEmpty() }.joinToString(" ") { part ->
            if (part!!.last() in ".?!:;,") part else "$part."
        }
    }

    // The tracker

    /** The run of days read and a dot for each day this week. */
    private fun streak(stats: ReadingStats) {
        val y = top + label("Streak") + dp(2f)
        val dots = dotsHeight(13f)
        run(stats.currentRun, 54f, left, y, inner, bottom - dots - y)
        week(stats, left, bottom - dots, 13f, inner)
        says("Reading streak", daysInARow(stats.currentRun), readThisWeek(stats))
    }

    /** "12 days", the number in the display serif, both on one baseline. */
    private fun run(run: Int, size: Float, x: Float, y: Float, width: Float, room: Float) {
        val caption = if (run == 1) "day" else "days"
        val small = system(13f)
        val number = display(size)
        val scale = minOf(1f,
            (width - on.widthOf(caption, small) - dp(6f)) / on.widthOf("$run", number),
            room / on.heightOf(number)).coerceAtLeast(0.4f)
        val fitted = display(size * scale)
        val numberWidth = on.widthOf("$run", fitted)
        on.line("$run", fitted, x, y, numberWidth + 1)
        on.line(caption, small, x + numberWidth + dp(6f), y + on.ascentOf(fitted) - on.ascentOf(small), width)
    }

    private fun daysInARow(run: Int) = if (run == 1) "1 day in a row" else "$run days in a row"

    private fun readThisWeek(stats: ReadingStats) =
        if (stats.readThisWeek == 1) "Read on 1 day this week" else "Read on ${stats.readThisWeek} days this week"

    private fun dotsHeight(diameter: Float) = on.heightOf(medium(9f)) + dp(5f) + dp(diameter)

    private fun dotsWidth(diameter: Float) = dp(diameter * 7 + 7f * 6)

    /** A dot a day, Sunday first, with the day's initial above. */
    private fun week(stats: ReadingStats, x: Float, y: Float, diameter: Float, room: Float) {
        val scale = minOf(1f, room / dotsWidth(diameter))
        val size = dp(diameter) * scale
        val initial = medium(9f)
        val dotTop = y + on.heightOf(initial) + dp(5f) + (dp(diameter) - size)
        stats.week.forEachIndexed { index, dot ->
            val dotLeft = x + index * (size + dp(7f) * scale)
            val letter = "SMTWTFS"[index].toString()
            val letterWidth = on.widthOf(letter, initial)
            on.line(letter, initial, dotLeft + (size - letterWidth) / 2, y, letterWidth + 1)
            when (dot) {
                ReadingStats.Dot.READ -> on.disc(dotLeft, dotTop, size, palette.accent)
                ReadingStats.Dot.TODAY -> on.ring(dotLeft, dotTop, size, palette.accent, dp(1.25f))
                else -> on.ring(dotLeft, dotTop, size, palette.emptyDot, dp(1f))
            }
        }
    }

    /** Where the reader is in a plan, with this week beside it. */
    private fun planTracker(plan: PlanDay?, stats: ReadingStats) {
        val weekWidth = maxOf(dotsWidth(11f), on.widthOf("THIS WEEK", label))
        // In a narrow space the plan has it to itself.
        val besides = inner - weekWidth - dp(33f)
        val showsWeek = besides >= dp(110f)
        val room = if (showsWeek) besides else inner
        opens(plan?.let { WidgetLink.plan(it.plan.id) } ?: WidgetLink.HOME)
        val barTop = bottom - dp(3f)
        val day = plan?.day
        when {
            plan == null -> noPlan(room)
            day == null -> readThrough(plan.plan.name, plan.plan, room, 32f).also { on.progress(1.0, left, barTop, room) }
            else -> {
                val name = label(plan.plan.name, width = room)
                spots += WidgetSpot(RectF(0f, 0f, left + room, top + name + dp(4f)), "${plan.plan.name}, every day",
                    WidgetTap.Open(WidgetLink.planDays(plan.plan.id)))
                val toGo = if (plan.daysToGo == 1) "1 day to go" else "${plan.daysToGo} days to go"
                val caption = system(13f)
                val y = put(on.fit("Day ${day + 1}", display(40f), room, 1, barTop - dp(6f) - on.heightOf(caption) - top - name, 0.5f),
                    top + name + dp(2f))
                on.line("of ${plan.plan.days} · $toGo", caption, left, y, room, 0.8f)
                on.progress(plan.plan.fraction, left, barTop, room)
                says(plan.plan.name, plan.dayLabel, toGo)
            }
        }
        if (!showsWeek) return
        val x = left + inner - weekWidth
        on.rect(x - dp(17f), top, maxOf(1f, dp(1f)), bottom - top, palette.separator)
        val y = top + label("This week", x = x, width = weekWidth + 1) + dp(2f)
        val dots = dotsHeight(11f)
        run(stats.currentRun, 36f, x, y, weekWidth, bottom - dots - y)
        week(stats, x, bottom - dots, 11f, weekWidth)
        says(description, daysInARow(stats.currentRun), readThisWeek(stats))
    }

    /** What the plan widgets show with no plan begun. */
    private fun noPlan(room: Float) {
        var y = top + label("Reading plan", width = room) + dp(4f)
        y = put(on.fit("No plan yet", display(28f), room, 1, minScale = 0.7f), y) + dp(4f)
        put(on.fit("Begin one on Home in Council.", system(13f), room, 2, bottom - y), y)
        says("Reading plan", "No plan yet", "Begin one on Home in Council")
    }

    private fun readThrough(title: String, plan: ReadingPlan, room: Float, size: Float) {
        val y = put(on.fit("Read through", display(size), room, 1, minScale = 0.6f), top + label(title, width = room) + dp(4f))
        on.line("All ${plan.days} days", system(13f), left, y + dp(4f), room)
        says(plan.name, "Read through", "All ${plan.days} days")
    }

    /** Eighteen weeks of read and not read, in a sentence and a grid. */
    private fun season(stats: ReadingStats, plan: PlanDay?) {
        val run = stats.currentRun
        opens(plan?.let { WidgetLink.planDays(it.plan.id) } ?: WidgetLink.HOME)
        var y = top + heading("Your reading", daysInARow(run), system(12f, palette.accent)) + dp(4f)

        // From the foot up: the runs and the plan, over a rule.
        val figure = display(28f)
        val caption = system(11f)
        val figuresTop = bottom - on.heightOf(figure) - on.heightOf(caption)
        val figures = listOfNotNull(
            "$run" to if (run == 1) "day in a row" else "days in a row",
            "${stats.longestRun}" to "longest run",
            plan?.let { "${it.plan.done}" to "of ${it.plan.days} days" },
        )
        figures.forEachIndexed { index, (number, words) ->
            val x = left + index * inner / figures.size
            on.line(number, figure, x, figuresTop, inner / figures.size)
            on.line(words, caption, x, figuresTop + on.heightOf(figure), inner / figures.size - dp(4f), 0.8f)
        }
        val ruleTop = figuresTop - dp(10f)
        on.rect(left, ruleTop, inner, maxOf(1f, dp(1f)), palette.separator)

        y = put(on.fit(stats.seasonSentence, display(24f), inner, 2, minScale = 0.7f), y) + dp(12f)
        val month = medium(9f)
        val legend = on.heightOf(caption) + dp(10f)
        val gap = dp(3f)
        val room = ruleTop - dp(8f) - y - on.heightOf(month) - dp(4f)
        val grid = stats.season
        fun cell(height: Float) = minOf((inner - gap * (grid.columns.size - 1)) / grid.columns.size, (height - gap * 6) / 7)
        // The key gives way before the squares grow too small to tell apart.
        val showsLegend = cell(room - legend) >= dp(8f)
        val cell = cell(if (showsLegend) room - legend else room)
        // Room left over on a tall widget goes above the grid and below it.
        y += maxOf(0f, room - (if (showsLegend) legend else 0f) - 7 * cell - 6 * gap) * 0.4f
        for (month_ in grid.months) {
            val name = Month.of(month_.month).getDisplayName(MonthStyle.SHORT, Locale.getDefault())
            on.line(name, month, left + month_.column * (cell + gap), y, on.widthOf(name, month) + 1)
        }
        y += on.heightOf(month) + dp(4f)
        grid.columns.forEachIndexed { column, week ->
            week.forEachIndexed { row, day -> square(day, left + column * (cell + gap), y + row * (cell + gap), cell) }
        }
        if (showsLegend) legend(y + 7 * cell + 6 * gap + dp(10f), caption)
        says("Your reading", stats.seasonSentence.removeSuffix("."),
            if (stats.readToday) "Today read" else "Today not yet read",
            daysInARow(run), "Longest run ${stats.longestRun}",
            plan?.let { "${it.plan.name}, ${it.plan.done} of ${it.plan.days} days" })
    }

    private fun square(day: ReadingStats.Cell, x: Float, y: Float, size: Float) {
        val radius = size * 0.24f
        when (day) {
            ReadingStats.Cell.READ, ReadingStats.Cell.TODAY_READ -> on.rect(x, y, size, size, palette.accent, radius)
            ReadingStats.Cell.UNREAD -> on.rect(x, y, size, size, palette.track, radius)
            ReadingStats.Cell.TODAY -> on.outline(x, y, size, size, palette.accent, dp(1.25f), radius)
            ReadingStats.Cell.FUTURE -> Unit
        }
    }

    private fun legend(y: Float, style: TextStyle) {
        var x = left
        val size = dp(8f)
        val swatch = y + (on.heightOf(style) - size) / 2
        for ((name, cell) in listOf("Read" to ReadingStats.Cell.READ, "Not read" to ReadingStats.Cell.UNREAD,
            "Today" to ReadingStats.Cell.TODAY)) {
            square(cell, x, swatch, size)
            val words = on.widthOf(name, style)
            on.line(name, style, x + size + dp(5f), y, words + 1)
            x += size + dp(5f) + words + dp(14f)
        }
    }

    // Today

    /** The day's portions from a plan, and marking them read. */
    private fun today(plan: PlanDay?) {
        val home = plan?.let { WidgetLink.plan(it.plan.id) } ?: WidgetLink.HOME
        opens(home)
        when {
            plan == null -> noPlan(inner)
            plan.day == null -> readThrough("Today · ${plan.plan.name}", plan.plan, inner, 28f)
            wide -> portions(plan)
            else -> firstPortion(plan)
        }
    }

    private fun openReading(plan: PlanDay, reading: PlanDay.Reading) =
        WidgetLink.reader(plan.plan.sourceId, plan.plan.title, reading.unitId)

    private fun portions(plan: PlanDay) {
        var y = top + heading("Today · ${plan.plan.name}", plan.dayLabel, system(12f)) + dp(8f)
        val button = medium(13f, palette.onAccent)
        val footHeight = on.heightOf(button) + dp(14f)
        val footTop = bottom - footHeight
        val shown = plan.readings.take(4)
        val rows = (shown.size + 1) / 2
        // The rows share the room there is, as far apart as is comfortable
        // to tap.
        val pitch = if (rows == 0) 0f else ((footTop - dp(4f) - y) / rows).coerceAtMost(dp(40f))
        val column = if (shown.size > 1) (inner - dp(12f)) / 2 else inner
        val name = TextStyle(fonts.readingMedium, 15f, palette.text)
        shown.forEachIndexed { index, reading ->
            val x = left + (index % 2) * (column + dp(12f))
            val rowTop = y + (index / 2) * pitch
            val bullet = dp(5f)
            on.fit(reading.label, name, column - bullet - dp(8f), 1, pitch, 0.75f)?.let {
                on.draw(it, x + bullet + dp(8f), rowTop + (pitch - it.height) / 2)
            }
            on.disc(x, rowTop + (pitch - bullet) / 2, bullet, palette.emptyDot)
            spots += WidgetSpot(RectF(x, rowTop, x + column, rowTop + pitch), "Open ${reading.label}",
                WidgetTap.Open(openReading(plan, reading)))
        }
        y = footTop
        val day = plan.dayToMark
        if (plan.doneToday) {
            val tick = dp(16f)
            on.checkDisc(left, y + (footHeight - tick) / 2, tick)
            val words = plan.next?.let { "Read today · tomorrow is $it" } ?: "Read today"
            on.fit(words, system(13f, palette.accent), inner - tick - dp(8f), 1, minScale = 0.75f)?.let {
                on.draw(it, left + tick + dp(8f), y + (footHeight - it.height) / 2)
            }
            says("Today", plan.plan.name, plan.dayLabel, words)
        } else if (day != null) {
            val words = "Mark today read"
            val tick = dp(12f)
            val wordsWidth = on.widthOf(words, button)
            val buttonWidth = dp(12f) + tick + dp(6f) + wordsWidth + dp(14f)
            on.rect(left, y, buttonWidth, footHeight, palette.accent, footHeight / 2)
            on.check(left + dp(12f), y + (footHeight - tick) / 2, tick, palette.onAccent, dp(1.75f))
            on.line(words, button, left + dp(18f) + tick, y + dp(7f), wordsWidth + 1)
            spots += WidgetSpot(RectF(left, y - dp(4f), left + buttonWidth, y + footHeight + dp(4f)), words,
                WidgetTap.MarkRead(plan.plan.id, day, plan.plan.revision))
            says("Today", plan.plan.name, plan.dayLabel)
        }
    }

    private fun firstPortion(plan: PlanDay) {
        val first = plan.readings.firstOrNull()
        first?.let { opens(openReading(plan, it)) }
        val foot = system(12f, if (plan.doneToday) palette.accent else palette.secondary)
        val footTop = bottom - on.heightOf(foot)
        var y = top + label("Today") + dp(4f)
        val more = plan.readings.size - 1
        val moreStyle = system(13f)
        val moreRoom = if (more > 0) on.heightOf(moreStyle) else 0f
        first?.let {
            y = put(on.fit(it.label, display(26f), inner, 3, footTop - dp(4f) - moreRoom - y, 0.6f), y)
        }
        if (more > 0) on.line("+$more more", moreStyle, left, y, inner)
        if (plan.doneToday) {
            val tick = dp(13f)
            on.checkDisc(left, footTop + (on.heightOf(foot) - tick) / 2, tick)
            on.line("Read today", foot, left + tick + dp(6f), footTop, inner - tick - dp(6f))
        } else {
            plan.dayLabel?.let { on.line(it, foot, left, footTop, inner, 0.8f) }
        }
        says("Today", plan.readings.joinToString { it.label }, if (plan.doneToday) "Read today" else plan.dayLabel)
    }

    /** Spurgeon's text for the hour, with a line of his reading under it. */
    private fun devotional(reading: DevotionalReading?) {
        opens(WidgetLink.DEVOTIONAL)
        if (reading == null) {
            val y = top + label("Morning and Evening") + dp(4f)
            put(on.fit("Open Council to bring Spurgeon’s readings here.", reading(13f, palette.secondary), inner, 3, bottom - y), y)
            says("Morning and Evening")
            return
        }
        on.glow(left, top, inner, bottom - top, corner)
        val name = when (reading.evening) {
            true -> "Evening"
            false -> "Morning"
            null -> reading.title ?: "Faith’s Checkbook"
        }
        val symbol = dp(13f)
        val symbolTop = top + (on.heightOf(label) - symbol) / 2
        if (reading.evening == true) on.moon(left, symbolTop, symbol, palette.secondary)
        else on.sun(left, symbolTop, symbol, palette.secondary)
        var y = top + heading(name, "Spurgeon", system(11f), left + symbol + dp(5f), stays = false) + dp(6f)

        val x = left + quotationMark(y)
        val room = left + inner - x
        val referenceHeight = on.heightOf(system(12f)) + dp(8f)
        // Whole, with the reading's line beneath, where there is room; a
        // longer text gives up that line rather than its own end.
        val excerpt = on.fit(reading.excerpt, reading(12f, palette.secondary), room, 2)
        val excerptHeight = (excerpt?.height ?: 0) + dp(8f)
        val whole = on.fit(reading.text, italic(24f), room, 12)
            ?.takeIf { it.getEllipsisCount(it.lineCount - 1) == 0 && it.height <= bottom - y - referenceHeight - excerptHeight }
        y = put(whole ?: on.fit(reading.text, italic(22f), room, 5, bottom - y - referenceHeight, 0.6f), y, x) + dp(8f)
        y += reference(reading.reference, x, y, room) + dp(8f)
        if (whole != null) put(excerpt, y, x)
        says("$name, Spurgeon", reading.text, reading.reference)
    }

    /** The accent's opening quotation mark, hung before a verse; its width. */
    private fun quotationMark(y: Float): Float {
        val style = TextStyle(fonts.displayItalic, 26f, palette.accent)
        val width = on.widthOf("\u201C", style)
        on.line("\u201C", style, left, y - dp(2f), width + 1)
        return width + dp(4f)
    }

    /** The work last open, its author, the part, and how far through. */
    private fun continueReading(reading: WidgetMirror.ContinueReading?) {
        val symbol = dp(14f)
        var y = top + label("Continue", width = inner - symbol - dp(4f)) + dp(8f)
        on.book(left + inner - symbol, top + (on.heightOf(label) - symbol) / 2, symbol, palette.accent)
        val title = TextStyle(fonts.readingMedium, 16f, palette.text)
        val small = system(11f)
        if (reading == null) {
            y = put(on.fit("Nothing open yet", title, inner, 2, minScale = 0.75f), y)
            on.fit("Open a work in Council and it waits here.", small, inner, 3, bottom - y - dp(4f))
                ?.let { on.draw(it, left, bottom - it.height) }
            says("Continue reading", "Nothing open yet")
            return
        }
        opens(WidgetLink.reader(reading.sourceId, reading.title, null))
        val barTop = bottom - dp(3f)
        val placeTop = barTop - dp(6f) - on.heightOf(small)
        val authorRoom = if (reading.author == null) 0f else on.heightOf(small) + dp(2f)
        y = put(on.fit(reading.title, title, inner, 3, placeTop - dp(4f) - authorRoom - y, 0.75f), y)
        reading.author?.let { on.line(it, small, left, y + dp(2f), inner) }
        val place = listOfNotNull(reading.section, reading.percent).joinToString(" · ")
        on.line(place, small, left, placeTop, inner, 0.8f)
        on.progress(reading.fraction, left, barTop, inner)
        says("Continue reading", reading.title, reading.author, reading.section, reading.percent)
    }

    /** The season, a countdown, the day, and in Advent the wreath's candles. */
    private fun churchYear(day: ChurchYear.Day) {
        val dot = dp(7f)
        on.disc(left, top + (on.heightOf(label) - dot) / 2, dot, palette.season(day.season.colour))
        var y = top + label(day.season.title, x = left + dot + dp(6f), width = inner - dot - dp(6f)) + dp(6f)
        val candle = dp(22f)
        val line = on.fit(day.dayLine, system(12f), inner, 2, minScale = 0.8f)
        fun countdown(foot: Float) = on.fit(day.countdown, display(30f), inner, 2, foot - y - dp(7f) - (line?.height ?: 0), 0.6f, 1.05f)
            ?.takeIf { it.getEllipsisCount(it.lineCount - 1) == 0 }
        // The wreath gives way on a widget too short for it.
        val withWreath = day.candlesLit?.let { countdown(bottom - candle - dp(4f)) }
        val withLine = withWreath ?: countdown(bottom)
        y = put(withLine ?: on.fit(day.countdown, display(30f), inner, 2, bottom - y, 0.5f), y) + dp(7f)
        if (withLine != null) put(line, y)
        day.candlesLit?.takeIf { withWreath != null }?.let { lit ->
            for (index in 0 until 4) {
                val x = left + index * dp(14f)
                val colour = palette.season(if (index == 2) ChurchYear.Colour.ROSE else ChurchYear.Colour.VIOLET)
                if (index < lit) on.rect(x, bottom - candle, dp(8f), candle, colour, dp(3f))
                else on.outline(x, bottom - candle, dp(8f), candle, palette.emptyDot, dp(1f), dp(3f))
            }
        }
        says(day.season.title, day.countdown, day.dayLine,
            day.candlesLit?.let { if (it == 1) "1 Advent candle lit" else "$it Advent candles lit" })
    }

    // Words

    /** Today's question, its answer a tap away. */
    private fun catechism(entry: WidgetEntry) {
        val question = entry.question
        if (question == null) {
            var y = top + label("Catechism") + dp(4f)
            y = put(on.fit("Turned off on Home", display(22f), inner, 2, minScale = 0.7f), y) + dp(4f)
            put(on.fit("Choose a catechism in Council’s settings.", system(12f), inner, 3, bottom - y), y)
            says("Catechism", "Turned off on Home")
            return
        }
        val shown = entry.answerShown
        opens(if (shown) WidgetLink.CATECHISM_ANSWER else WidgetLink.HOME)
        var y = top + heading(if (wide) question.catechismTitle else "Catechism", question.label, medium(11f, palette.accent)) + dp(6f)
        val room = answerButton(shown) - dp(4f)
        if (!shown) {
            val size = if (wide) 28f else 26f
            put(on.fit(question.question, display(size), inner, if (wide) 3 else 5, room - y, 0.5f), y)
        } else {
            if (wide) y = put(on.fit(question.question, display(22f), inner, 1, minScale = 0.6f), y) + dp(4f)
            put(on.fit(question.answer, reading(13f), inner, 12, room - y, if (wide) 0.75f else 0.6f), y)
            if (wide && question.sourceId in entry.mirror.installedSources) openInReader(question)
        }
        says(question.catechismTitle, question.label, question.question, if (shown) question.answer else null)
    }

    /** "Show answer" in a soft capsule, or "Hide answer"; where it begins. */
    private fun answerButton(shown: Boolean): Float {
        val words = if (shown) "Hide answer" else "Show answer"
        val style = if (shown) system(12f) else medium(13f, palette.accent)
        val wordsWidth = on.widthOf(words, style)
        val wordsHeight = on.heightOf(style)
        val bounds: RectF
        if (shown) {
            // At the right on a wide widget, the reader's link before it.
            val x = if (wide) left + inner - wordsWidth else left
            bounds = RectF(x, bottom - wordsHeight, x + wordsWidth, bottom)
            on.line(words, style, x, bounds.top, wordsWidth + 1)
        } else {
            val side = minOf(dp(14f), maxOf(0f, (inner - wordsWidth) / 2))
            bounds = RectF(left, bottom - wordsHeight - dp(14f), left + wordsWidth + 2 * side, bottom)
            on.rect(bounds.left, bounds.top, bounds.width(), bounds.height(), palette.control, bounds.height() / 2)
            on.line(words, style, left + side, bounds.top + dp(7f), wordsWidth + 1)
        }
        val touch = RectF(bounds).apply { inset(-dp(8f), -dp(8f)) }
        spots += WidgetSpot(touch, words, WidgetTap.ShowAnswer(!shown))
        return bounds.top
    }

    private fun openInReader(question: CatechismQuestion) {
        val words = "Open in the reader"
        val style = system(12f)
        val y = bottom - on.heightOf(style)
        val room = minOf(on.widthOf(words, style) + dp(27f), inner - on.widthOf("Hide answer", style) - dp(16f))
        reference(words, left, y, room)
        spots += WidgetSpot(RectF(left, y - dp(8f), left + room, height), words,
            WidgetTap.Open(WidgetLink.reader(question.sourceId, question.catechismTitle, question.unitId)))
    }

    /** The verse of the day over a faint glow of the accent, as on Home. */
    private fun verse(verse: DailyVerse?) {
        if (verse == null) return
        opens(WidgetLink.reader(verse.sourceId, "The Holy Bible", verse.unitId))
        on.glow(left, top, inner, bottom - top, corner)
        val referenceTop = bottom - on.heightOf(system(11f))
        put(on.fit(verse.text, italic(if (wide) 24f else 18f), inner, 8, referenceTop - dp(10f) - top, 0.5f, 1.1f), top)
        reference(verse.reference, left, referenceTop, inner, 11f)
        says("Verse of the day", verse.text, verse.reference)
    }

    /** A line from a work in the library, who wrote it, and their tradition. */
    private fun quote(quote: DailyQuote?, mirror: WidgetMirror) {
        if (quote == null) return
        if (quote.sourceId in mirror.installedSources) opens(WidgetLink.reader(quote.sourceId, quote.sourceTitle, quote.unitId))
        on.glow(left, top, inner, bottom - top, corner)
        var room = inner
        val style = medium(10f)
        quote.tradition?.takeIf { labelWidth("From the library") + dp(24f) + on.widthOf(it, style) <= inner }?.let {
            val words = on.widthOf(it, style)
            val chip = words + dp(16f)
            val chipHeight = on.heightOf(style) + dp(4f)
            val y = top + (on.heightOf(label) - chipHeight) / 2
            on.outline(left + inner - chip, y, chip, chipHeight, palette.separator, dp(1f), chipHeight / 2)
            on.line(it, style, left + inner - chip + dp(8f), y + dp(2f), words + 1)
            room -= chip + dp(8f)
        }
        val y = top + label("From the library", width = room) + dp(8f)
        val x = left + quotationMark(y)
        val referenceHeight = on.heightOf(system(12f)) + dp(8f)
        val below = put(on.fit(quote.text, italic(21f), left + inner - x, 6, bottom - y - referenceHeight, 0.6f), y, x)
        reference(quote.attribution, x, below + dp(8f), left + inner - x)
        says("From the library", quote.text, quote.attribution, quote.tradition)
    }

    companion object {
        /** The width, in dp, from which a widget is drawn as Apple's medium. */
        const val WIDE = 240f

        /** The height from which the tracker shows the season. */
        const val TALL = 260f
    }
}
