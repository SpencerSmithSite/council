import CouncilShared
import SwiftUI
import WidgetKit

// The reading tracker: one widget in three sizes (small: the streak; medium:
// a plan with this week beside it; large: the season), and its Lock Screen
// faces (the week's ring, the streak in a line, a plan's ring).

/// Small · Streak: the run in the serif and a dot for each day this week.
public struct StreakView: View {
    let stats: ReadingStats
    let palette: WidgetPalette

    public init(stats: ReadingStats, palette: WidgetPalette) {
        self.stats = stats
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetLabel("Streak", colour: palette.secondary)
            RunNumber(run: stats.currentRun, size: 54, palette: palette)
                .padding(.top, 2)
            Spacer(minLength: 4)
            WeekDots(dots: stats.week, palette: palette, diameter: 13, spacing: 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// "12 days": the number in the display serif, taking the tint.
struct RunNumber: View {
    let run: Int
    let size: CGFloat
    let palette: WidgetPalette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(run)")
                .font(WidgetFonts.display(size))
                .foregroundStyle(palette.text)
                .monospacedDigit()
                .widgetAccentable()
            Text(run == 1 ? "day" : "days")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(run == 1 ? "1 day in a row" : "\(run) days in a row")
    }
}

/// Medium · Plan: where the reader is in a plan, with this week beside it.
public struct PlanTrackerView: View {
    let plan: PlanDay?
    let stats: ReadingStats
    let palette: WidgetPalette

    public init(plan: PlanDay?, stats: ReadingStats, palette: WidgetPalette) {
        self.plan = plan
        self.stats = stats
        self.palette = palette
    }

    public var body: some View {
        HStack(spacing: 0) {
            planSide
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(palette.separator)
                .frame(width: 1)
                .padding(.horizontal, 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                WidgetLabel("This week", colour: palette.secondary)
                RunNumber(run: stats.currentRun, size: 36, palette: palette)
                    .padding(.top, 2)
                Spacer(minLength: 4)
                WeekDots(dots: stats.week, palette: palette, diameter: 11, spacing: 7)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var planSide: some View {
        if let plan, let day = plan.day {
            VStack(alignment: .leading, spacing: 0) {
                WidgetTap(.planDays(id: plan.plan.id)) {
                    WidgetLabel(plan.plan.name, colour: palette.secondary)
                }
                Text("Day \(day + 1)")
                    .font(WidgetFonts.display(40))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 2)
                Text(plan.daysToGo == 1 ? "of \(plan.plan.days) · 1 day to go"
                                        : "of \(plan.plan.days) · \(plan.daysToGo) days to go")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                ProgressBar(fraction: plan.plan.fraction, palette: palette)
            }
        } else if let plan {
            VStack(alignment: .leading, spacing: 4) {
                WidgetLabel(plan.plan.name, colour: palette.secondary)
                Text("Read through")
                    .font(WidgetFonts.display(32))
                    .foregroundStyle(palette.text)
                Text("All \(plan.plan.days) days")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 6)
                ProgressBar(fraction: 1, palette: palette)
            }
        } else {
            NoPlanView(palette: palette)
        }
    }
}

/// What the plan widgets show with no plan begun.
struct NoPlanView: View {
    let palette: WidgetPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetLabel("Reading plan", colour: palette.secondary)
            Text("No plan yet")
                .font(WidgetFonts.display(28))
                .foregroundStyle(palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("Begin one on Home in Council.")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondary)
                .lineLimit(2)
        }
    }
}

/// Large · Season: eighteen weeks of read and not read, in a sentence and a
/// grid, with the runs and the plan beneath.
public struct SeasonView: View {
    let stats: ReadingStats
    let plan: PlanDay?
    let palette: WidgetPalette
    let calendar: Calendar

    public init(stats: ReadingStats, plan: PlanDay?, palette: WidgetPalette, calendar: Calendar = .current) {
        self.stats = stats
        self.plan = plan
        self.palette = palette
        self.calendar = calendar
    }

    public var body: some View {
        let run = stats.currentRun
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                WidgetLabel("Your reading", colour: palette.secondary)
                Spacer(minLength: 8)
                Text(run == 1 ? "1 day in a row" : "\(run) days in a row")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.accent)
                    .widgetAccentable()
                    .lineLimit(1)
            }
            Text(stats.seasonSentence)
                .font(WidgetFonts.display(24))
                .foregroundStyle(palette.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.top, 4)
            SeasonGridView(grid: stats.season, palette: palette, calendar: calendar)
                .padding(.top, 12)
            legend
                .padding(.top, 10)
            Spacer(minLength: 8)
            Rectangle().fill(palette.separator).frame(height: 1)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 0) {
                stat("\(run)", run == 1 ? "day in a row" : "days in a row")
                stat("\(stats.longestRun)", "longest run")
                if let plan {
                    stat("\(plan.plan.done)", "of \(plan.plan.days) days")
                }
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            key("Read") { RoundedRectangle(cornerRadius: 2).fill(palette.accent).widgetAccentable() }
            key("Not read") { RoundedRectangle(cornerRadius: 2).fill(palette.track) }
            key("Today") { RoundedRectangle(cornerRadius: 2).strokeBorder(palette.accent, lineWidth: 1).widgetAccentable() }
        }
        .accessibilityHidden(true)
    }

    private func key(_ text: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 5) {
            swatch().frame(width: 8, height: 8)
            Text(text).font(.system(size: 11)).foregroundStyle(palette.secondary)
        }
    }

    private func stat(_ number: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(number)
                .font(WidgetFonts.display(28))
                .foregroundStyle(palette.text)
                .monospacedDigit()
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The season's grid: a column a week, Sunday at the top, the months named
/// over the weeks they begin in.
struct SeasonGridView: View {
    let grid: SeasonGrid
    let palette: WidgetPalette
    let calendar: Calendar
    var gap: CGFloat = 3

    var body: some View {
        SeasonGridSizing(columns: grid.columns.count, gap: gap) { GeometryReader { proxy in
            let cell = SeasonGridSizing.cell(width: proxy.size.width, columns: grid.columns.count, gap: gap)
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    ForEach(grid.months, id: \.column) { label in
                        Text(monthNames[(label.month - 1) % 12])
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.secondary)
                            .fixedSize()
                            .offset(x: CGFloat(label.column) * (cell + gap))
                    }
                }
                .frame(height: 11, alignment: .topLeading)
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(grid.columns.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: gap) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                                square(day, size: cell)
                            }
                        }
                    }
                }
            }
        } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    /// The grid's months are the Gregorian calendar's, as the log's days
    /// are, named in the reader's language whatever calendar the system uses.
    private var monthNames: [String] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.locale = calendar.locale ?? .current
        return gregorian.shortMonthSymbols
    }

    /// What VoiceOver reads for the grid: "Read on 23 of the last 122 days.
    /// Today not yet read."
    private var summary: String {
        var read = 0, past = 0
        var today: Bool?
        for day in grid.columns.joined() {
            switch day {
            case .read: read += 1; past += 1
            case .unread: past += 1
            case .today(let done): today = done; past += 1; if done { read += 1 }
            case .future: break
            }
        }
        let days = "Read on \(read) of the last \(past) \(past == 1 ? "day" : "days")."
        guard let today else { return days }
        return days + (today ? " Today read." : " Today not yet read.")
    }

    @ViewBuilder
    private func square(_ day: SeasonGrid.Cell, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        switch day {
        case .read:
            shape.fill(palette.accent).frame(width: size, height: size).widgetAccentable()
        case .unread:
            shape.fill(palette.track).frame(width: size, height: size)
        case .today(let read):
            ZStack {
                if read { shape.fill(palette.accent) }
                shape.strokeBorder(palette.accent, lineWidth: read ? 0 : 1.25)
            }
            .frame(width: size, height: size)
            .widgetAccentable()
        case .future:
            Color.clear.frame(width: size, height: size)
        }
    }
}

/// Gives the season's grid the height its squares need at the width it has:
/// the month row, then seven squares, so what follows it never runs under it
/// on a wider widget (a Pro Max, an iPad).
struct SeasonGridSizing: Layout {
    let columns: Int
    let gap: CGFloat

    static func cell(width: CGFloat, columns: Int, gap: CGFloat) -> CGFloat {
        let columns = CGFloat(max(columns, 1))
        return max(4, (width - gap * (columns - 1)) / columns)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 300, height: 0)).width
        let cell = Self.cell(width: width, columns: columns, gap: gap)
        return CGSize(width: width, height: 11 + 4 + 7 * cell + 6 * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

// MARK: - Lock Screen

/// Circular · Streak: a ring with a segment per day this week, Sunday at the
/// top, filled for each day read, and the run in the middle.
public struct StreakRingView: View {
    let stats: ReadingStats

    public init(stats: ReadingStats) {
        self.stats = stats
    }

    public var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            ForEach(Array(stats.week.enumerated()), id: \.offset) { index, dot in
                let start = Double(index) / 7 + 0.012
                let end = Double(index + 1) / 7 - 0.012
                Circle()
                    .trim(from: start, to: end)
                    .rotation(.degrees(-90))
                    .stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .opacity(dot == .read ? 1 : dot == .today ? 0.55 : 0.25)
                    .padding(3)
                    .widgetAccentable(dot == .read)
            }
            Text("\(stats.currentRun)")
                .font(WidgetFonts.display(24))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stats.currentRun == 1 ? "1 day" : "\(stats.currentRun) days") in a row, \(stats.readThisWeek) read this week")
    }
}

/// Circular · Plan: a ring filling with the plan, "351 of 365".
public struct PlanRingView: View {
    let plan: PlanDay?

    public init(plan: PlanDay?) {
        self.plan = plan
    }

    public var body: some View {
        if let plan {
            Gauge(value: plan.plan.fraction) {
                Text("Plan")
            } currentValueLabel: {
                VStack(spacing: -2) {
                    Text("\((plan.day ?? plan.plan.days - 1) + 1)")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                    Text("of \(plan.plan.days)")
                        .font(.system(size: 8, weight: .medium))
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel("\(plan.dayLabel ?? plan.plan.name)")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "book")
            }
            .accessibilityLabel("No reading plan")
        }
    }
}

/// Inline · Streak: "12 days read", in the system's type.
public struct StreakInlineView: View {
    let stats: ReadingStats

    public init(stats: ReadingStats) {
        self.stats = stats
    }

    public var body: some View {
        let run = stats.currentRun
        Label(run == 1 ? "1 day read" : "\(run) days read", systemImage: "book")
    }
}
