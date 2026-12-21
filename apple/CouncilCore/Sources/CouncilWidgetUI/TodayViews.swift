import CouncilShared
import SwiftUI
import WidgetKit

// Today: the day's reading from a plan, Spurgeon for the hour, the work
// last open, and the church year.

/// Today's reading. Medium: the day's portions, each a link to the reader,
/// and "Mark today read", which the widget extension makes a button that
/// runs in place (`mark`). Small: the first portion and a count of the rest.
public struct TodayReadingView<Mark: View>: View {
    let plan: PlanDay?
    let small: Bool
    let palette: WidgetPalette
    let mark: Mark

    public init(plan: PlanDay?, small: Bool, palette: WidgetPalette, @ViewBuilder mark: () -> Mark) {
        self.plan = plan
        self.small = small
        self.palette = palette
        self.mark = mark()
    }

    public var body: some View {
        if let plan, plan.day != nil {
            if small { smallBody(plan) } else { mediumBody(plan) }
        } else if let plan {
            VStack(alignment: .leading, spacing: 4) {
                WidgetLabel("Today · \(plan.plan.name)", colour: palette.secondary)
                Text("Read through")
                    .font(WidgetFonts.display(28))
                    .foregroundStyle(palette.text)
                Text("All \(plan.plan.days) days")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoPlanView(palette: palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func mediumBody(_ plan: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                WidgetLabel("Today · \(plan.plan.name)", colour: palette.secondary)
                Spacer(minLength: 8)
                if let label = plan.dayLabel {
                    Text(label)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            portions(plan)
                .padding(.top, 12)
            Spacer(minLength: 6)
            if plan.doneToday {
                done(plan)
            } else {
                mark
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func portions(_ plan: PlanDay) -> some View {
        let shown = Array(plan.readings.prefix(4))
        let rows = stride(from: 0, to: shown.count, by: 2).map { Array(shown[$0..<min($0 + 2, shown.count)]) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    ForEach(row, id: \.self) { reading in
                        portion(reading, plan: plan)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if row.count == 1 && shown.count > 1 { Spacer().frame(maxWidth: .infinity) }
                }
            }
        }
    }

    private func portion(_ reading: PlanDay.Reading, plan: PlanDay) -> some View {
        WidgetTap(.reader(sourceID: plan.plan.sourceID, title: plan.plan.title, unitID: reading.unitID)) {
            HStack(spacing: 8) {
                Circle().fill(palette.emptyDot).frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(reading.label)
                    .font(WidgetFonts.readingMedium(15))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private func done(_ plan: PlanDay) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(palette.accent)
                .widgetAccentable()
            Text(plan.next.map { "Read today · tomorrow is \($0)" } ?? "Read today")
                .font(.system(size: 13))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .widgetAccentable()
        }
        .accessibilityElement(children: .combine)
    }

    private func smallBody(_ plan: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetLabel("Today", colour: palette.secondary)
            if let first = plan.readings.first {
                Text(first.label)
                    .font(WidgetFonts.display(26))
                    .foregroundStyle(palette.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 4)
            }
            if plan.readings.count > 1 {
                Text("+\(plan.readings.count - 1) more")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 4)
            if plan.doneToday {
                Label("Read today", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.accent)
                    .widgetAccentable()
            } else if let label = plan.dayLabel {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// "✓ Mark today read" in the accent's filled capsule: the face of the
/// widget's button.
public struct MarkTodayLabel: View {
    let palette: WidgetPalette

    public init(palette: WidgetPalette) {
        self.palette = palette
    }

    public var body: some View {
        Label("Mark today read", systemImage: "checkmark")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.quiet ? (palette.dark ? Color(hex: 0x101419) : .white) : palette.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(palette.quiet ? palette.accent : palette.control))
            .widgetAccentable()
    }
}

/// Lock Screen · Today's portions: "Today · Day 351", then the readings.
public struct TodayRectangularView: View {
    let plan: PlanDay?

    public init(plan: PlanDay?) {
        self.plan = plan
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let plan, let day = plan.day {
                Text(plan.doneToday ? "Read today · Day \(day + 1)" : "Today · Day \(day + 1)")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                let labels = plan.readings.map(\.shortLabel)
                Text(labels.prefix(2).joined(separator: " · "))
                    .font(.system(size: 13))
                if labels.count > 2 {
                    Text(labels.dropFirst(2).prefix(2).joined(separator: " · "))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            } else if let plan {
                Text(plan.plan.name).font(.system(size: 13, weight: .semibold))
                Text("Read through").font(.system(size: 13))
            } else {
                Text("Today").font(.system(size: 13, weight: .semibold))
                Text("No reading plan").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Morning and Evening: Spurgeon's text for the hour, set as a verse, with
/// one line of his reading under it.
public struct DevotionalView: View {
    let reading: DevotionalReading?
    let palette: WidgetPalette

    public init(reading: DevotionalReading?, palette: WidgetPalette) {
        self.reading = reading
        self.palette = palette
    }

    public var body: some View {
        if let reading {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: reading.evening == true ? "moon" : "sun.max")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondary)
                    WidgetLabel(heading(reading), colour: palette.secondary)
                    Spacer(minLength: 8)
                    Text("Spurgeon")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                }
                HStack(alignment: .top, spacing: 4) {
                    QuotationMark(palette: palette, size: 26)
                        .offset(y: -2)
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .vertical) {
                            verse(reading, excerpt: true)
                            verse(reading, excerpt: false)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { VerseGlow(palette: palette) }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WidgetLabel("Morning and Evening", colour: palette.secondary)
                Text("Open Council to bring Spurgeon’s readings here.")
                    .font(WidgetFonts.reading(13))
                    .foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func heading(_ reading: DevotionalReading) -> String {
        switch reading.evening {
        case .some(true): "Evening"
        case .some(false): "Morning"
        case nil: reading.title ?? "Faith’s Checkbook"
        }
    }

    private func verse(_ reading: DevotionalReading, excerpt: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(reading.text)
                .font(WidgetFonts.displayItalic(excerpt ? 24 : 22))
                .foregroundStyle(palette.text)
                // With the reading's line beneath, the text is measured whole,
                // so a longer one gives up that line rather than its own end;
                // alone, it has five lines and shrinks to fit them.
                .lineLimit(excerpt ? nil : 5)
                .minimumScaleFactor(excerpt ? 1 : 0.6)
                .fixedSize(horizontal: false, vertical: excerpt)
            Reference(text: reading.reference, palette: palette)
            if excerpt {
                Text(reading.excerpt)
                    .font(WidgetFonts.reading(12))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Lock Screen · Morning and Evening.
public struct DevotionalRectangularView: View {
    let reading: DevotionalReading?

    public init(reading: DevotionalReading?) {
        self.reading = reading
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reading {
                Text("\(reading.evening == true ? "Evening" : reading.evening == false ? "Morning" : "Today") · Spurgeon")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text(reading.text)
                    .font(WidgetFonts.displayItalic(16))
                    .lineLimit(2)
            } else {
                Text("Spurgeon").font(.system(size: 13, weight: .semibold))
                Text("Open Council").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Continue reading: the work last open, its author, the part and how far
/// through, and a bar.
public struct ContinueReadingView: View {
    let reading: WidgetMirror.ContinueReading?
    let palette: WidgetPalette

    public init(reading: WidgetMirror.ContinueReading?, palette: WidgetPalette) {
        self.reading = reading
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                WidgetLabel("Continue", colour: palette.secondary)
                Spacer(minLength: 4)
                Image(systemName: "book.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.accent)
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
            if let reading {
                Text(reading.title)
                    .font(WidgetFonts.readingMedium(16))
                    .foregroundStyle(palette.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 8)
                if let author = reading.author {
                    Text(author)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
                Spacer(minLength: 4)
                Text([reading.section, reading.percent].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ProgressBar(fraction: reading.fraction, palette: palette)
                    .padding(.top, 6)
            } else {
                Text("Nothing open yet")
                    .font(WidgetFonts.readingMedium(16))
                    .foregroundStyle(palette.text)
                    .padding(.top, 8)
                Spacer(minLength: 4)
                Text("Open a work in Council and it waits here.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Church year: the season, a countdown, the day, and in Advent the wreath's
/// four candles, the third rose.
public struct ChurchYearView: View {
    let day: LiturgicalCalendar.Day
    let palette: WidgetPalette

    public init(day: LiturgicalCalendar.Day, palette: WidgetPalette) {
        self.day = day
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(seasonColour(day.season.colour))
                    .frame(width: 7, height: 7)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                WidgetLabel(day.season.name, colour: palette.secondary)
            }
            Text(day.countdown)
                .font(WidgetFonts.display(30))
                .foregroundStyle(palette.text)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .lineHeight(.multiple(factor: 1.05))
                .padding(.top, 6)
            Text(day.dayLine)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.top, 7)
            Spacer(minLength: 4)
            if let lit = day.candlesLit {
                candles(lit: lit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func candles(lit: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { index in
                let colour = seasonColour(index == 2 ? .rose : .violet)
                let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
                Group {
                    if index < lit {
                        shape.fill(colour).widgetAccentable()
                    } else {
                        shape.strokeBorder(palette.emptyDot, lineWidth: 1)
                    }
                }
                .frame(width: 8, height: 22)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lit == 1 ? "1 Advent candle lit" : "\(lit) Advent candles lit")
    }

    /// The season's colour in full colour; the tint elsewhere. White
    /// seasons take gold, which reads on a white page.
    private func seasonColour(_ colour: LiturgicalCalendar.Colour) -> Color {
        guard palette.quiet else { return palette.accent }
        switch colour {
        case .violet: return Color(hex: palette.dark ? 0x9C86C9 : 0x5E4B8B)
        case .rose: return Color(hex: palette.dark ? 0xE3A3B8 : 0xC27A93)
        case .white: return Color(hex: palette.dark ? 0xE0C47E : 0xB08A2E)
        case .green: return Color(hex: palette.dark ? 0x8FBF98 : 0x4C7A55)
        case .red: return Color(hex: palette.dark ? 0xE08A80 : 0xA8433A)
        }
    }
}

/// Inline · the season: "Advent · 8 days", in the system's type.
public struct ChurchYearInlineView: View {
    let day: LiturgicalCalendar.Day

    public init(day: LiturgicalCalendar.Day) {
        self.day = day
    }

    public var body: some View {
        Text(day.inline)
    }
}
