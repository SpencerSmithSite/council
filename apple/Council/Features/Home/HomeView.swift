import CouncilCore
import SwiftUI

/// Home: the day, a verse set large, where the reader left off, today's
/// reading from any plan, a catechism question, Spurgeon's reading for the
/// day, and what they have been reading lately. The native counterpart of
/// lib/src/screens/home_screen.dart, and the Quiet design's front page.
///
/// Content only: the Home tab supplies the NavigationStack, the Settings gear
/// and the reading destinations, so the verse and the rows push
/// `ReadingRoute`s onto it.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var recent: [RecentReading] = []
    @State private var verse: DailyVerse?
    /// Moves at midnight (and on each appearance), so the date and the verse
    /// change without a relaunch.
    @State private var today = Date.now
    /// The screen's width, which the verse's glow is sized from.
    @State private var width: CGFloat = 0
    /// How far through its work the Continue reading section is.
    @State private var progress: ReadingProgress?
    /// Each recent work's author, by source id, for the Recently rows.
    @State private var authors: [Int: String] = [:]
    @State private var showingSettings = false
    /// The chosen catechism's id, `off`, or nil for the default.
    @AppStorage(DailyCatechisms.key) private var catechismChoice: String?
    @State private var question: CatechismQuestion?
    /// Whether the question's catechism is in the library, so it can open.
    @State private var catechismInstalled = false
    /// Whether today's answer is showing: each question comes first on its
    /// own, to answer from memory.
    @State private var answerShown = false
    /// Where the page is scrolled, to bring the catechism into view when
    /// the Lock Screen's catechism asks for its answer.
    @State private var scroll = ScrollPosition()
    /// The answer was asked for before the question had loaded (a cold
    /// launch from the Lock Screen): scroll to it once it has.
    @State private var revealPending = false
    /// The reading plans, and their works' sections (by source id) to name
    /// and open each day's portion. A plan whose work isn't installed has none.
    @State private var plans: [ReadingPlan] = []
    @State private var planSections: [Int: [SectionHeader]]?
    /// The plans' works are being looked for, so one not found yet isn't
    /// said to be missing.
    @State private var planSectionsLoading = true
    @State private var showingPlanPicker = false
    /// The plan whose every day is showing, from its menu.
    @State private var daysPlanID: String?
    @State private var showingReminder = false
    /// The plan whose Stop This Plan… was chosen, to ask about. Stopping
    /// throws away its place, and the item sits by the menu's button, where
    /// a second quick tap lands. Asked here rather than from the menu: there
    /// the menu's plain button style reached the dialog, and the Mac drew
    /// Stop Plan red on red.
    @State private var planToStop: ReadingPlan?

    private static let catechismID = "catechism"

    /// Brings the catechism, its answer showing, into the middle of the
    /// page, once there is a question to show.
    private func scrollToRevealedAnswer() {
        guard revealPending, question != nil else { return }
        revealPending = false
        Task {
            // A frame for the answer to lay out before measuring where to go.
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation { scroll.scrollTo(id: Self.catechismID, anchor: .center) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                if let verse {
                    NavigationLink(value: ReadingRoute.source(id: verse.sourceID, title: "The Holy Bible",
                                                              unitID: verse.unitID)) {
                        VerseOfTheDay(verse: verse, screenWidth: width, centred: Self.centred)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, QuietSpace.section)
                    .accessibilityHint("Opens the chapter")
                }

                if showsContinueReading {
                    QuietLabel("Continue reading")
                        .padding(.bottom, QuietSpace.m)
                        .padding(.top, QuietSpace.section + QuietSpace.s)
                    continueReading
                }

                ForEach(plans) { plan in
                    HStack(alignment: .firstTextBaseline) {
                        QuietLabel(verbatim: plan.name)
                        Spacer(minLength: QuietSpace.m)
                        PlanMenu(plan: plan, showDays: { daysPlanID = plan.id },
                                 beginAnother: { showingPlanPicker = true },
                                 setReminder: { showingReminder = true },
                                 stop: { planToStop = plan })
                    }
                    .padding(.bottom, QuietSpace.m)
                    .padding(.top, QuietSpace.section)
                    PlanToday(plan: plan, sections: planSections?[plan.sourceID],
                              loading: planSectionsLoading, today: today)
                }
                if plans.isEmpty, model.library != nil {
                    Button {
                        showingPlanPicker = true
                    } label: {
                        HStack(spacing: QuietSpace.xs) {
                            Text("Begin a reading plan")
                            Image(systemName: "chevron.right")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        .font(.quietSecondary)
                        .foregroundStyle(palette.accent)
                        .padding(.vertical, QuietSpace.s)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, QuietSpace.l)
                }

                if let question, let catechisms = DailyCatechisms.bundled,
                   let catechism = catechisms.catechism(for: catechismChoice) {
                    HStack(alignment: .firstTextBaseline) {
                        QuietLabel("Catechism")
                        Spacer(minLength: QuietSpace.m)
                        CatechismMenu(catechisms: catechisms, current: catechism, choice: $catechismChoice)
                    }
                    .padding(.bottom, QuietSpace.m)
                    .padding(.top, QuietSpace.section)
                    CatechismOfTheDay(question: question, opens: catechismInstalled, revealed: $answerShown)
                        .id(Self.catechismID)
                }

                DailyDevotionalSection()

                if reading.count > 1 {
                    QuietLabel("Recently")
                        .padding(.bottom, QuietSpace.m)
                        .padding(.top, QuietSpace.section)
                    VStack(spacing: 0) {
                        ForEach(reading.dropFirst().prefix(4)) { entry in
                            Divider().overlay(palette.separator)
                            NavigationLink(value: ReadingRoute.source(id: entry.sourceID, title: entry.title)) {
                                RecentRow(entry: entry, author: entry.author ?? authors[entry.sourceID])
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, QuietSpace.xl)
            .padding(.top, QuietSpace.l)
            .padding(.bottom, QuietSpace.xxl)
            // One column, centred in the page: in the window when the
            // sidebar is hidden, and beside the sidebar (not under it) when
            // it shows, because the scroll view's width is the detail
            // column's.
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            #if os(macOS)
            .background(alignment: .topLeading) { SidebarGlow(width: width) }
            #endif
        }
        .scrollPosition($scroll)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The date and greeting are the page's heading: on the Mac the
        // toolbar keeps only its glass controls, as on every section.
        .quietNavigationTitle("Home")
        #if os(iOS)
        // The mockup's front page has no bar on a phone: the date and
        // greeting are the heading, and Settings sits beside them. Pushed
        // screens keep theirs, and an iPad keeps its bar for the sidebar
        // button.
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .navigationBar)
        .settingsSheet(isPresented: $showingSettings)
        #endif
        .councilScreenBackground()
        .navigationDestination(item: $daysPlanID) { ReadingPlanDaysView(planID: $0) }
        .sheet(isPresented: $showingPlanPicker) {
            ReadingPlanPicker { plan in
                model.changePlans { $0.add(plan) }
            }
            .councilSheet()
        }
        .sheet(isPresented: $showingReminder) {
            ReadingReminderSheet()
                .councilSheet()
        }
        .confirmationDialog("Stop this reading plan?",
                            isPresented: Binding { planToStop != nil } set: { if !$0 { planToStop = nil } },
                            titleVisibility: .visible, presenting: planToStop) { plan in
            Button("Stop Plan", role: .destructive) {
                model.changePlans { $0.remove(plan.id) }
            }
        } message: { plan in
            Text(plan.done == 0 || plan.isFinished
                 ? "\(plan.name) will be removed from Home."
                 : "Your place in \(plan.name), day \(plan.done + 1) of \(plan.days), will be lost.")
        }
        .task(id: PlansKey(revision: model.readingPlansRevision, content: model.contentRevision,
                           libraryReady: model.library != nil)) {
            planSectionsLoading = true
            plans = model.readingPlans.plans()
            await loadPlanSections()
        }
        .task(id: DetailsKey(revision: model.recentReadingRevision, plans: model.readingPlansRevision,
                             content: model.contentRevision, libraryReady: model.library != nil)) {
            let entries = model.recentReading.entries()
            if let library = model.library {
                recent = await RecentReadingStore.held(entries) { id in
                    (try? await library.source(id: id)) != nil
                }
            } else {
                recent = entries
            }
            await loadDetails()
        }
        .task {
            today = .now
            verse = Self.verses?.verse(for: today)
        }
        // The Lock Screen's catechism was tapped for its answer. The
        // catechism sits below the fold on a phone: showing the answer
        // without scrolling to it left Home's top on screen, the answer
        // out of sight.
        .onChange(of: model.revealCatechismAnswer, initial: true) { _, reveal in
            guard reveal else { return }
            model.revealCatechismAnswer = false
            answerShown = true
            revealPending = true
            scrollToRevealedAnswer()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .now
            verse = Self.verses?.verse(for: today)
        }
        .task(id: CatechismKey(day: today, choice: catechismChoice, revision: model.contentRevision,
                               libraryReady: model.library != nil)) {
            let next = DailyCatechisms.bundled?.question(for: today, choice: catechismChoice)
            // A new day's question comes on its own; the first to load
            // after launch keeps an answer the Lock Screen asked for.
            if question != nil, next != question { answerShown = false }
            question = next
            scrollToRevealedAnswer()
            if let question, let library = model.library {
                catechismInstalled = (try? await library.source(id: question.sourceID)) != nil
            } else {
                catechismInstalled = false
            }
        }
    }

    /// Whether the front page is set centred, as a title page: on the Mac,
    /// where the column sits in a wide window and a left-set heading and a
    /// short verse left its right half empty, so the page looked off-centre
    /// beside the sidebar. A phone's column is the screen, so it stays set
    /// left there.
    static var centred: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The date in small spaced capitals and the greeting in the display
    /// serif. On iPhone and iPad, Settings beside them (the Mac keeps it at
    /// the foot of the sidebar).
    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: Self.centred ? .center : .leading, spacing: QuietSpace.xs) {
                Text(today, format: .dateTime.weekday(.wide).day().month(.wide))
                    .textCase(.uppercase)
                    .font(.councilStyle(.caption).weight(.medium))
                    .tracking(1.6)
                    .foregroundStyle(palette.secondaryLabel)
                Text(Self.greeting(for: today))
                    .font(.councilDisplay(size: 44))
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: Self.centred ? .center : .leading)
            #if os(iOS)
            Spacer(minLength: QuietSpace.m)
            // Liquid Glass, as the Settings button in every other tab's bar
            // is. A gear, as there: Council has no accounts, so no person.
            Button("Settings", systemImage: "gearshape") {
                showingSettings = true
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(palette.text)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .padding(.top, 10)
            #endif
        }
    }

    /// What Continue reading and Recently list: the works read lately, less
    /// any an unfinished plan is reading through, whose place shows with the
    /// plan (two rows of the same Bible a chapter apart only confused).
    private var reading: [RecentReading] { Self.reading(recent, besides: plans) }

    private static func reading(_ recent: [RecentReading], besides plans: [ReadingPlan]) -> [RecentReading] {
        let planned = Set(plans.filter { !$0.isFinished }.map(\.sourceID))
        return recent.filter { !planned.contains($0.sourceID) }
    }

    /// Whether Continue reading has a row: not when the only work read is
    /// one a plan is reading through (the plan shows its place).
    private var showsContinueReading: Bool {
        if !reading.isEmpty { return true }
        guard let verse else { return false }
        return !plans.contains { $0.sourceID == verse.sourceID && !$0.isFinished }
    }

    @ViewBuilder
    private var continueReading: some View {
        if let first = reading.first {
            NavigationLink(value: ReadingRoute.source(id: first.sourceID, title: first.title)) {
                ContinueReading(title: first.section ?? first.title,
                                detail: first.section == nil || progress?.grouped == true ? nil : first.title,
                                progress: progress)
            }
            .buttonStyle(.plain)
        } else if let verse, !plans.contains(where: { $0.sourceID == verse.sourceID && !$0.isFinished }) {
            // Nothing read yet: the Bible from the beginning.
            NavigationLink(value: ReadingRoute.source(id: verse.sourceID, title: "The Holy Bible")) {
                ContinueReading(title: "Genesis 1", detail: "The Holy Bible", progress: nil)
            }
            .buttonStyle(.plain)
        }
    }

    /// The Continue reading work's place in it, and the authors of the works
    /// in Recently, from the library.
    private func loadDetails() async {
        guard let library = model.library else { return }
        let reading = Self.reading(recent, besides: model.readingPlans.plans())
        if let first = reading.first, let sections = try? await library.sections(ofSource: first.sourceID) {
            progress = ReadingProgress(titles: sections.map(\.title), index: first.index)
        } else {
            progress = nil
        }
        // History records the author now; entries written before it did
        // are looked up.
        var found: [Int: String] = [:]
        for entry in reading.dropFirst().prefix(4) where entry.author == nil {
            if let author = try? await library.source(id: entry.sourceID)?.author, !author.isEmpty {
                found[entry.sourceID] = author
            }
        }
        authors = found
    }

    /// Each plan's work's sections, from the library.
    private func loadPlanSections() async {
        guard let library = model.library else { return }
        var found: [Int: [SectionHeader]] = [:]
        for plan in plans where found[plan.sourceID] == nil {
            if let sections = try? await library.sections(ofSource: plan.sourceID), !sections.isEmpty {
                found[plan.sourceID] = sections
            }
        }
        guard !Task.isCancelled else { return }
        planSections = found
        planSectionsLoading = false
    }

    /// What the plans are shown for: a change to them, a pack change (a
    /// plan's work installed or removed), or the library opening.
    private struct PlansKey: Equatable {
        let revision: Int
        let content: Int
        let libraryReady: Bool
    }

    /// assets/daily_verses.json, read once.
    fileprivate static let verses: DailyVerses? = {
        guard let url = Bundle.main.url(forResource: "daily_verses", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyVerses(data: data)
    }()

    /// What the catechism question is chosen for: the day, the reader's
    /// choice, and whether its pack is installed (packs change the library).
    private struct CatechismKey: Equatable {
        let day: Date
        let choice: String?
        let revision: Int
        let libraryReady: Bool
    }

    /// What the recent list and its details are loaded for: a change in what
    /// was read or in the plans (whose works Continue reading leaves out), or
    /// the library opening after Home first appeared.
    private struct DetailsKey: Equatable {
        let revision: Int
        let plans: Int
        /// A collection removed or updated, or works withdrawn at launch.
        let content: Int
        let libraryReady: Bool
    }

    static func greeting(for date: Date) -> LocalizedStringKey {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}

/// The day's verse, set large in italic Instrument Serif over a faint glow of
/// the accent, with its reference beneath.
private struct VerseOfTheDay: View {
    @Environment(\.councilPalette) private var palette
    #if os(iOS)
    @Environment(\.self) private var environment
    #endif
    let verse: DailyVerse
    /// The Home screen's width. The glow grows with it past a phone's, so a
    /// Mac window or an iPad isn't a small light in a wide page.
    let screenWidth: CGFloat
    /// Set centred, with the reference between two rules (the Mac).
    let centred: Bool

    var body: some View {
        VStack(alignment: centred ? .center : .leading, spacing: QuietSpace.l) {
            Text(verse.text)
                .font(.custom("InstrumentSerif-Italic", size: size * Font.councilScale, relativeTo: .title))
                .lineSpacing(2)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(centred ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                // A narrow column, as in the mockup: the verse is a few
                // short lines set large, not a paragraph.
                .frame(maxWidth: (centred ? 420 : 320) * glowScale.squareRoot(),
                       alignment: centred ? .center : .leading)
            HStack(spacing: QuietSpace.m) {
                rule
                Text(verse.reference)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
                if centred { rule }
            }
            .padding(.top, QuietSpace.s)
        }
        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
        #if os(iOS)
        .background(alignment: .topLeading) {
            let tint = homeGlowTint(palette, in: environment)
            let opacity = palette.brightness == .dark ? 0.18 : 0.40
            RadialGradient(
                colors: [tint.opacity(opacity), tint.opacity(opacity * 0.4), tint.opacity(0)],
                center: .center, startRadius: 0, endRadius: glowDiameter / 2
            )
            .frame(width: glowDiameter, height: glowDiameter)
            .offset(x: -150 * glowScale, y: -190 * glowScale)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #endif
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var rule: some View {
        Rectangle()
            .fill(palette.accent)
            .frame(width: 24, height: 1)
            .accessibilityHidden(true)
    }

    /// Longer verses step down a size so a phone shows them whole.
    private var size: CGFloat {
        verse.text.count > 160 ? 28 : verse.text.count > 90 ? 32 : 38
    }

    /// 560pt on a phone (any screen up to 746pt wide), wide enough to reach
    /// down past Continue reading, then three quarters of the screen's width,
    /// up to 1200pt.
    private var glowDiameter: CGFloat { max(560, min(screenWidth * 0.75, 1200)) }
    private var glowScale: CGFloat { glowDiameter / 560 }
}

private func homeGlowTint(_ palette: CouncilPalette, in environment: EnvironmentValues) -> Color {
    guard palette.brightness == .light else { return palette.accent }

    // Centre the accent's RGB range at a pastel lightness and boost its
    // chroma without clipping saturated accents or adding hue to neutrals.
    // Keep this in step with Flutter's _lightHomeGlowTint.
    let accent = palette.accent.resolve(in: environment)
    let lowest = min(accent.red, accent.green, accent.blue)
    let highest = max(accent.red, accent.green, accent.blue)
    let midpoint = (highest + lowest) / 2
    let chromaScale = 0.46 / max(highest - lowest, 0.36)
    func tint(_ channel: Float) -> Double {
        0.76 + Double((channel - midpoint) * chromaScale)
    }
    return Color(red: tint(accent.red), green: tint(accent.green), blue: tint(accent.blue))
}

#if os(macOS)
/// The Mac's glow: a light rising from the sidebar's edge level with the
/// verse and fading across the page to the right, rather than a circle
/// behind the verse. It scrolls with the page.
private struct SidebarGlow: View {
    @Environment(\.councilPalette) private var palette
    @Environment(\.self) private var environment
    /// The page's width.
    let width: CGFloat

    var body: some View {
        let tint = homeGlowTint(palette, in: environment)
        let opacity = palette.brightness == .dark ? 0.26 : 0.46
        RadialGradient(
            stops: [
                .init(color: tint.opacity(opacity), location: 0),
                .init(color: tint.opacity(opacity * 0.45), location: 0.35),
                .init(color: tint.opacity(0), location: 1),
            ],
            center: .center, startRadius: 0, endRadius: diameter / 2
        )
        .frame(width: diameter, height: diameter)
        // Centred on the page's leading edge, level with the verse, so only
        // its right half shows.
        .offset(x: -diameter / 2, y: 240 - diameter / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Reaching about nine tenths of the way across the page.
    private var diameter: CGFloat { min(max(width * 1.8, 1000), 3600) }
}
#endif

extension ReadingSchedule {
    /// assets/reading_mcheyne.json, read once.
    static let mcheyne: ReadingSchedule? = {
        guard let url = Bundle.main.url(forResource: "reading_mcheyne", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? ReadingSchedule(data: data)
    }()

    /// The calendar a plan follows, if it follows one this app has.
    static func forPlan(_ plan: ReadingPlan) -> ReadingSchedule? {
        plan.schedule == "mcheyne" ? mcheyne : nil
    }
}

extension DailyCatechisms {
    /// assets/daily_catechism.json, read once, for Home and Settings.
    static let bundled: DailyCatechisms? = {
        guard let url = Bundle.main.url(forResource: "daily_catechism", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyCatechisms(data: data)
    }()
}

/// The day's catechism question in the display serif, its answer one tap
/// away: "Show answer" beneath it at first, so it can be answered from
/// memory, then the answer in the reading face and the question's number
/// after an accent rule, as the verse has its reference. Once shown, the
/// answer opens the catechism at the question when its pack is installed;
/// otherwise the whole answer shows, as there is nowhere to read on. Page
/// content, not a card: no glass, no fill.
private struct CatechismOfTheDay: View {
    @Environment(\.councilPalette) private var palette
    let question: CatechismQuestion
    /// Whether the catechism is in the library, to open at the question.
    let opens: Bool
    @Binding var revealed: Bool

    var body: some View {
        if !revealed {
            Button {
                withAnimation(.smooth(duration: 0.3)) { revealed = true }
            } label: {
                VStack(alignment: .leading, spacing: QuietSpace.m) {
                    questionText
                    Text("Show answer")
                        .font(.quietSecondary)
                        .foregroundStyle(palette.accent)
                        .padding(.top, QuietSpace.xs)
                }
                .padding(.vertical, QuietSpace.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(question.question))
            .accessibilityHint("Shows the answer")
            .accessibilityAddTraits(.isButton)
        } else if opens {
            NavigationLink(value: ReadingRoute.source(id: question.sourceID, title: question.catechismTitle,
                                                      unitID: question.unitID)) {
                answered(clamped: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the catechism")
        } else {
            answered(clamped: false)
        }
    }

    private var questionText: some View {
        Text(question.question)
            .font(.councilDisplay(size: 28, relativeTo: .title2))
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The question and its answer; a long answer cut short when the
    /// catechism opens, where the rest is.
    private func answered(clamped: Bool) -> some View {
        VStack(alignment: .leading, spacing: QuietSpace.m) {
            questionText
            Text(question.answer)
                .font(.councilReading())
                .lineSpacing(4)
                .foregroundStyle(palette.text)
                .lineLimit(clamped ? 8 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            HStack(spacing: QuietSpace.m) {
                Rectangle()
                    .fill(palette.accent)
                    .frame(width: 24, height: 1)
                    .accessibilityHidden(true)
                Text(question.label)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
            }
            .padding(.top, QuietSpace.xs)
        }
        .padding(.vertical, QuietSpace.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Which catechism Home asks from, or none: the catechism's short name with
/// the system's up-and-down chevrons, opening a menu (glass, as every menu
/// is). Hiding it here is undone in Settings.
private struct CatechismMenu: View {
    @Environment(\.councilPalette) private var palette
    let catechisms: DailyCatechisms
    let current: DailyCatechisms.Catechism
    @Binding var choice: String?

    var body: some View {
        Menu {
            Picker("Catechism", selection: Binding(get: { current.id }, set: { choice = $0 })) {
                ForEach(catechisms.catechisms) { catechism in
                    Text(catechism.shortTitle).tag(catechism.id)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Hide from Home", systemImage: "eye.slash") {
                choice = DailyCatechisms.off
            }
        } label: {
            HStack(spacing: QuietSpace.xs) {
                Text(current.shortTitle)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.quietMeta)
            .foregroundStyle(palette.secondaryLabel)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .fixedSize()
        .accessibilityLabel("Catechism: \(current.shortTitle)")
    }
}

/// A plan's reading for today: the portion in the display serif ("Genesis
/// 1–3"), which day of the plan it is, a hairline of the plan's progress,
/// and "Mark as Read" ("Done for today" in its place once today's reading is
/// marked; self-paced, what then shows is the next, to read ahead), with
/// "Every Day" beside it for the list of days. Going by the date, the days
/// missed show as "3 days behind", which opens the list. Tapping the portion
/// opens the work at its first section. A plan whose work isn't installed
/// says so; a finished one says when. Page content, as the catechism
/// question is: no card, no fill.
private struct PlanToday: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    let plan: ReadingPlan
    /// The work's sections, or nil when it isn't installed.
    let sections: [SectionHeader]?
    /// Whether it isn't known yet that the work is missing.
    let loading: Bool
    let today: Date

    var body: some View {
        if let day = plan.day(on: today) {
            let portion = plan.portion(day)
            let behind = plan.behind(on: today)
            let readings: [PlanReading] = plan.schedule == nil ? [] : sections.map {
                plan.readings(day, titles: $0.map(\.title), schedule: ReadingSchedule.forPlan(plan))
            } ?? []
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                if let sections, !readings.isEmpty {
                    calendarDay(readings, day: day, sections: sections)
                } else if plan.schedule == nil, let sections, sections.indices.contains(portion.lowerBound) {
                    NavigationLink(value: ReadingRoute.source(id: plan.sourceID, title: plan.title,
                                                              unitID: sections[portion.lowerBound].id)) {
                        summary(portion, day: day, titles: sections.map(\.title))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens today's reading")
                } else {
                    summary(portion, day: day, titles: nil)
                }
                if behind > 0 {
                    NavigationLink(value: ReadingRoute.planDays(id: plan.id)) {
                        Text(behind == 1 ? "1 day behind" : "\(behind) days behind")
                            .font(.quietSecondary)
                            .foregroundStyle(palette.accent)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows every day of the plan")
                }
                HStack {
                    // Once today's reading is marked, Home says so rather
                    // than inviting another mark. Self-paced, what shows is
                    // then the next day's, to read ahead (the reader still
                    // offers Mark as Read at its end).
                    if plan.byDate ? plan.isRead(day) : plan.read(on: today) {
                        Label("Done for today", systemImage: "checkmark")
                            .foregroundStyle(palette.secondaryLabel)
                            .transition(.opacity)
                    } else {
                        Button("Mark as Read") {
                            withAnimation(.smooth(duration: 0.3)) {
                                model.changePlans { $0.markRead(plan.id, day: day) }
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.accent)
                        .contentShape(.rect)
                    }
                    Spacer(minLength: QuietSpace.m)
                    NavigationLink(value: ReadingRoute.planDays(id: plan.id)) {
                        HStack(spacing: QuietSpace.xs) {
                            Text("Every Day")
                            Image(systemName: "chevron.right")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(palette.secondaryLabel)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .font(.quietSecondary)
                .padding(.vertical, QuietSpace.s)
            }
        } else {
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                Text("Read through")
                    .font(.councilDisplay(size: 28, relativeTo: .title2))
                    .foregroundStyle(palette.text)
                Group {
                    if let last = plan.lastDone {
                        Text("All \(plan.days) days, finished \(last.formatted(.dateTime.day().month(.wide)))")
                    } else {
                        Text("All \(plan.days) days")
                    }
                }
                .font(.quietSecondary)
                .foregroundStyle(palette.secondaryLabel)
            }
            .padding(.vertical, QuietSpace.xs)
            .accessibilityElement(children: .combine)
        }
    }

    /// A calendar plan's day: a few readings from across the Bible, each its
    /// own line that opens where it starts, then the hairline.
    private func calendarDay(_ readings: [PlanReading], day: Int, sections: [SectionHeader]) -> some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs) {
            ForEach(Array(readings.enumerated()), id: \.offset) { index, reading in
                NavigationLink(value: ReadingRoute.source(id: plan.sourceID, title: plan.title,
                                                          unitID: sections[reading.sections.lowerBound].id)) {
                    HStack(alignment: .lastTextBaseline, spacing: QuietSpace.m) {
                        Text(reading.label ?? "")
                            .font(.councilDisplay(size: 22, relativeTo: .title3))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if index == 0 {
                            Text("Day \(day + 1) of \(plan.days)")
                                .font(.quietSecondary)
                                .monospacedDigit()
                                .foregroundStyle(palette.secondaryLabel)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens this reading")
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.separator)
                    Capsule().fill(palette.accent)
                        .frame(width: proxy.size.width * plan.fraction)
                }
            }
            .frame(height: 2)
            .padding(.top, QuietSpace.s)
            .accessibilityHidden(true)
        }
        .padding(.vertical, QuietSpace.xs)
    }

    /// The portion's name and the day, any note under it, and the hairline.
    private func summary(_ portion: Range<Int>, day: Int, titles: [String?]?) -> some View {
        let name = titles.map { PortionTitle(titles: $0, portion: portion) }
        return VStack(alignment: .leading, spacing: QuietSpace.m) {
            HStack(alignment: .lastTextBaseline, spacing: QuietSpace.m) {
                Text(name?.title ?? plan.title)
                    .font(.councilDisplay(size: 28, relativeTo: .title2))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("Day \(day + 1) of \(plan.days)")
                    .font(.quietSecondary)
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryLabel)
            }
            if titles == nil, !loading {
                note("Install this work again to carry on.")
            } else if let name, name.more > 0 {
                note(name.more == 1 ? "and the next section" : "and \(name.more) more sections")
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.separator)
                    Capsule().fill(palette.accent)
                        .frame(width: proxy.size.width * plan.fraction)
                }
            }
            .frame(height: 2)
            .accessibilityHidden(true)
        }
        .padding(.vertical, QuietSpace.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.quietSecondary)
            .foregroundStyle(palette.secondaryLabel)
            .padding(.top, -QuietSpace.s)
    }
}

/// A plan's menu, at its label's right (glass, as every menu is): every day
/// of it, going by the date or at the reader's own pace, taking back the
/// last mark, starting over, the daily reminder, beginning another plan, or
/// stopping.
private struct PlanMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @AppStorage(ReadingReminderSettings.enabledKey) private var reminding = false
    @AppStorage(ReadingReminderSettings.minutesKey) private var minutes = ReadingReminderSettings.defaultMinutes
    let plan: ReadingPlan
    let showDays: () -> Void
    let beginAnother: () -> Void
    let setReminder: () -> Void
    /// Asks before stopping (`HomeView.planToStop`).
    let stop: () -> Void

    var body: some View {
        Menu {
            // A button, not a link: a link in a menu doesn't push.
            Button("Every Day", systemImage: "list.bullet", action: showDays)
            Toggle(isOn: Binding(get: { plan.byDate },
                                 set: { on in model.changePlans { $0.goByDate(plan.id, on) } })) {
                Label("Go by the Date", systemImage: "calendar")
            }
            Divider()
            if let last = plan.lastDay {
                Button("Mark Day \(last + 1) Unread", systemImage: "arrow.uturn.backward") {
                    model.changePlans { $0.markUnread(plan.id) }
                }
            }
            if plan.done > 0 {
                Button("Start Over", systemImage: "arrow.counterclockwise") {
                    model.changePlans { $0.restart(plan.id) }
                }
            }
            // Every plan shares the one reminder, so each menu reaches it.
            Button(reminding ? "Reading Plan Reminder at \(reminderTime)…" : "Reading Plan Reminder…",
                   systemImage: "bell") { setReminder() }
            Button("Begin Another Plan", systemImage: "plus") { beginAnother() }
            Divider()
            // No icon: a menu draws it in the app's accent, not the
            // destructive red of the title.
            Button("Stop This Plan…", role: .destructive) { stop() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.quietMeta)
                .foregroundStyle(palette.secondaryLabel)
                .frame(minWidth: 28, minHeight: 20)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .fixedSize()
        .accessibilityLabel("Plan Options")
    }

    /// "7:00" or "7:00 AM", as the reader's locale writes a time.
    private var reminderTime: String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// The daily reading-plan reminder, from a plan's menu on Home: the same
/// rows as Settings ▸ Home, in a small sheet of their own.
private struct ReadingReminderSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ReadingReminderRows()
                }
                .councilListRow()
            }
            .formStyle(.grouped)
            .navigationTitle("Reading Plan Reminder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .councilScreenBackground(grouped: true)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 420, minHeight: 240, idealHeight: 260)
        #endif
    }
}

/// Every day of a reading plan, each with its portion and a check box, so a
/// day can be ticked or unticked in any order; and whether the plan goes by
/// the date. Pushed from the plan on Home. Flutter's `ReadingPlanDaysScreen`
/// (lib/src/widgets/reading_plan_days.dart) is the same page.
struct ReadingPlanDaysView: View {
    let planID: String

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @State private var plan: ReadingPlan?
    /// The work's sections, to name and open each day; nil until loaded or
    /// when the work isn't installed.
    @State private var sections: [SectionHeader]?
    @State private var scrolled = false

    var body: some View {
        content
            .quietNavigationTitle("\(plan?.name ?? "")")
            .councilScreenBackground()
            .quietMeasure()
            .task(id: model.readingPlansRevision) {
                plan = model.readingPlans.plans().first { $0.id == planID }
            }
            .task(id: SectionsKey(source: plan?.sourceID, content: model.contentRevision,
                                  libraryReady: model.library != nil)) {
                guard let plan, let library = model.library else { return }
                let found = try? await library.sections(ofSource: plan.sourceID)
                sections = found?.isEmpty == false ? found : nil
            }
    }

    /// What the sections are read for: the plan being found, a pack change, or
    /// the library opening.
    private struct SectionsKey: Equatable {
        let source: Int?
        let content: Int
        let libraryReady: Bool
    }

    @ViewBuilder
    private var content: some View {
        if let plan {
            let now = Date.now
            let today = plan.dateDay(now)
            ScrollViewReader { proxy in
                List {
                    QuietPageHeader("\(plan.name)", subtitle: Text(progress(plan, now: now))).listRow()
                    Section {
                        Toggle(isOn: Binding(get: { plan.byDate },
                                             set: { on in model.changePlans { $0.goByDate(planID, on) } })) {
                            VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                                Text("Go by the Date")
                                    .foregroundStyle(palette.text)
                                Text(plan.byDate
                                     ? "Each day's reading has its date. Missed days wait here to catch up on."
                                     : "Home shows the first day not yet read, so a missed day waits for you.")
                                    .font(.quietMeta)
                                    .foregroundStyle(palette.secondaryLabel)
                            }
                        }
                        .tint(palette.accent)
                        #if os(iOS)
                        Text(progress(plan, now: now))
                            .font(.quietMeta)
                            .foregroundStyle(palette.secondaryLabel)
                        #endif
                    }
                    .quietListRow()
                    Section {
                        ForEach(0..<plan.days, id: \.self) { day in
                            row(plan, day: day, isToday: today == day)
                                .id(day)
                                .quietListRow()
                        }
                    }
                }
                .onAppear {
                    // Opens with today's day (or the next to read) near the top.
                    guard !scrolled, let focus = plan.day(on: now) else { return }
                    scrolled = true
                    proxy.scrollTo(max(focus - 1, 0), anchor: .top)
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// "120 of 365 days read · 3 days behind".
    private func progress(_ plan: ReadingPlan, now: Date) -> String {
        let read = String(localized: "\(plan.done) of \(plan.days) days read")
        let behind = plan.behind(on: now)
        guard behind > 0 else { return read }
        return read + " · " + (behind == 1 ? String(localized: "1 day behind")
                                            : String(localized: "\(behind) days behind"))
    }

    private func row(_ plan: ReadingPlan, day: Int, isToday: Bool) -> some View {
        let titles = sections?.map(\.title)
        let readings = titles.map { plan.readings(day, titles: $0, schedule: ReadingSchedule.forPlan(plan)) } ?? []
        let portion = readings.first?.sections ?? plan.portion(day)
        let title: String
        if let titles, let first = readings.first {
            if plan.schedule != nil {
                title = readings.compactMap(\.label).joined(separator: " · ")
            } else {
                let name = PortionTitle(titles: titles, portion: first.sections)
                title = name.more == 0 ? name.title : String(localized: "\(name.title) and \(name.more) more")
            }
        } else {
            title = String(localized: "Day \(day + 1)")
        }
        let read = plan.isRead(day)
        var detail = String(localized: "Day \(day + 1)")
        if let date = plan.date(of: day) {
            detail += " · " + date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide))
        }
        return HStack(spacing: QuietSpace.m) {
            Button {
                withAnimation(.smooth(duration: 0.2)) {
                    model.changePlans { $0.setRead(planID, day: day, !read) }
                }
            } label: {
                Image(systemName: read ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(read ? palette.accent : palette.secondaryLabel)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Day \(day + 1), \(title)"))
            .accessibilityValue(read ? Text("Read") : Text("Not read"))
            .accessibilityHint(read ? Text("Marks it unread") : Text("Marks it read"))

            let label = VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                Text(title)
                    .font(.quietRowTitle)
                    .foregroundStyle(read ? palette.secondaryLabel : palette.text)
                    // A calendar day lists four readings: let them wrap.
                    .lineLimit(plan.schedule == nil ? 1 : 2)
                HStack(spacing: 0) {
                    Text(detail)
                        .foregroundStyle(palette.secondaryLabel)
                    if isToday {
                        Text(" · ")
                            .foregroundStyle(palette.secondaryLabel)
                        Text("Today")
                            .foregroundStyle(palette.accent)
                    }
                }
                .font(.quietMeta)
                .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)

            if let sections, !readings.isEmpty, sections.indices.contains(portion.lowerBound) {
                NavigationLink(value: ReadingRoute.source(id: plan.sourceID, title: plan.title,
                                                          unitID: sections[portion.lowerBound].id)) {
                    label
                }
                .accessibilityHint("Opens this day's reading")
            } else {
                label
            }
        }
    }
}

/// Which plan to begin: the Bible plans, or any work in the library at a pace
/// the reader picks. Flutter's `showReadingPlanPicker`
/// (lib/src/widgets/reading_plan_picker.dart) is the same sheet.
struct ReadingPlanPicker: View {
    let begin: (ReadingPlan) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var works: [ShelfSource]?
    /// The KJV, its title and sections, for the Bible plans.
    @State private var bible: (source: ShelfSource, titles: [String?])?
    @State private var calendar: ReadingSchedule?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Begin a Reading Plan")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Catechisms, confessions, any work")
                #else
                .searchable(text: $filter, prompt: "Catechisms, confessions, any work")
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
                .navigationDestination(for: ShelfSource.self) { work in
                    ReadingPacePicker(work: work) { days, count in
                        start(name: work.title, work: work, first: 0, count: count, days: days)
                    }
                }
                .councilScreenBackground(grouped: true)
        }
        .task(id: LibraryKey(content: model.contentRevision, ready: model.library != nil)) { await load() }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 520, idealHeight: 620)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if failed {
            ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text("The library couldn't be read just now."))
        } else if let works {
            let shown = works.filter(matches)
            List {
                if filter.isEmpty, let bible {
                    Section {
                        ForEach(ReadingPlanPreset.bible) { preset in
                            if let range = preset.range(in: bible.titles) {
                                Button {
                                    start(name: preset.name, work: bible.source, first: range.first,
                                          count: range.count, days: preset.days)
                                } label: {
                                    row(title: preset.name,
                                        detail: ReadingPace.describe(range.count, preset.days),
                                        isWork: false)
                                }
                                .buttonStyle(.plain)
                                .quietListRow()
                            }
                        }
                        if let calendar {
                            Button {
                                start(name: calendar.name, work: bible.source, first: 0, count: 0,
                                      days: calendar.days.count, schedule: calendar.id)
                            } label: {
                                row(title: calendar.name, detail: calendar.detail, isWork: false)
                            }
                            .buttonStyle(.plain)
                            .quietListRow()
                        }
                    } header: {
                        QuietLabel("The Bible")
                    } footer: {
                        Text("A portion a day, kept on Home. Miss a day and it waits for you.")
                            .font(.quietMeta)
                            .foregroundStyle(palette.secondaryLabel)
                    }
                }
                if !shown.isEmpty {
                    Section {
                        ForEach(shown) { work in
                            NavigationLink(value: work) {
                                row(title: work.title, detail: work.author, isWork: true)
                            }
                            .quietListRow()
                        }
                    } header: {
                        QuietLabel("Any work, a little a day")
                    }
                }
            }
            .overlay {
                if !filter.isEmpty, shown.isEmpty {
                    ContentUnavailableView.search(text: filter)
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(title: String, detail: String?, isWork: Bool) -> some View {
        HStack(spacing: QuietSpace.m) {
            VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                Text(title)
                    .font(isWork ? Font.quietRowTitle : Font.body)
                    .foregroundStyle(palette.text)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private func matches(_ work: ShelfSource) -> Bool {
        let text = filter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return work.title.localizedCaseInsensitiveContains(text)
            || (work.author ?? "").localizedCaseInsensitiveContains(text)
    }

    private func start(name: String, work: ShelfSource, first: Int, count: Int, days: Int,
                       schedule: String? = nil) {
        let now = Date.now
        begin(ReadingPlan(id: String(Int((now.timeIntervalSince1970 * 1000).rounded())), name: name,
                          sourceID: work.id, title: work.title, first: first, count: count, days: days,
                          readDays: [], started: now, schedule: schedule))
        dismiss()
    }

    private func load() async {
        guard let library = model.library else { return }
        do {
            let shelf = try await library.shelf()
            works = shelf.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            if let bibleID = HomeView.verses?.verse(for: .now)?.sourceID, let source = shelf.first(where: { $0.id == bibleID }) {
                let titles = try await library.sections(ofSource: bibleID).map(\.title)
                bible = titles.isEmpty ? nil : (source, titles)
                // M'Cheyne's calendar, where the Bible has all its readings.
                calendar = ReadingSchedule.mcheyne.flatMap { $0.fits(titles) ? $0 : nil }
            }
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    /// What the works are listed for: the library opening, or changing.
    private struct LibraryKey: Equatable {
        let content: Int
        let ready: Bool
    }
}

/// How much of a work to read a day: a few a day, or the whole in a month,
/// three months or a year, where each gives every day something to read.
private struct ReadingPacePicker: View {
    let work: ShelfSource
    let choose: (_ days: Int, _ count: Int) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @State private var titles: [String?]?

    var body: some View {
        Group {
            if let titles, !titles.isEmpty {
                let unit = ContentsIndex(titles: titles).groups ? "chapter" : "section"
                List {
                    Section {
                        ForEach(ReadingPace.options(for: titles.count, unit: unit)) { pace in
                            Button {
                                choose(pace.days, titles.count)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                                        Text(pace.label)
                                            .foregroundStyle(palette.text)
                                        Text(pace.detail)
                                            .font(.quietMeta)
                                            .foregroundStyle(palette.secondaryLabel)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .quietListRow()
                        }
                    } header: {
                        QuietLabel(verbatim: titles.count == 1 ? "One \(unit)"
                                   : "\(titles.count) \(unit)s · how much a day?")
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(work.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Pushed in the sheet's stack, so it hands the page over again.
        .councilScreenBackground(grouped: true)
        .task {
            titles = (try? await model.library?.sections(ofSource: work.id).map(\.title)) ?? []
        }
    }
}

/// How far through its work a section is: "8 of 16", the eighth chapter of
/// its book where the work groups its sections into books (a Bible), else
/// the section's place in the whole work.
struct ReadingProgress: Equatable {
    let position: Int
    let count: Int
    /// Whether the count is of a book's chapters rather than the whole work.
    let grouped: Bool

    init?(titles: [String?], index: Int) {
        guard titles.indices.contains(index) else { return nil }
        let contents = ContentsIndex(titles: titles)
        if contents.groups {
            let stem = contents.stem(at: index)
            let members = titles.indices.filter { contents.stem(at: $0) == stem }
            guard let at = members.firstIndex(of: index) else { return nil }
            position = at + 1
            count = members.count
            grouped = true
        } else {
            position = index + 1
            count = titles.count
            grouped = false
        }
    }

    var fraction: Double { count > 0 ? Double(position) / Double(count) : 0 }
}

/// Where the reader left off: the section in the display serif, how far
/// through it they are, and a hairline of progress beneath.
private struct ContinueReading: View {
    @Environment(\.councilPalette) private var palette
    let title: String
    let detail: String?
    let progress: ReadingProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.m) {
            HStack(alignment: .lastTextBaseline, spacing: QuietSpace.m) {
                Text(title)
                    .font(.councilDisplay(size: 34, relativeTo: .title))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if let progress {
                    Text("\(progress.position) of \(progress.count)")
                        .font(.quietSecondary)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryLabel)
                        .accessibilityLabel(progress.grouped
                            ? "Chapter \(progress.position) of \(progress.count)"
                            : "Section \(progress.position) of \(progress.count)")
                }
            }
            if let detail {
                Text(detail)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
                    .padding(.top, -QuietSpace.s)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.separator)
                    Capsule().fill(palette.accent)
                        .frame(width: proxy.size.width * (progress?.fraction ?? 0))
                }
            }
            .frame(height: 2)
            .accessibilityHidden(true)
        }
        .padding(.vertical, QuietSpace.xs)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// One work read lately: its title in the display serif, its author and the
/// section it was left at, and a chevron.
private struct RecentRow: View {
    @Environment(\.councilPalette) private var palette
    let entry: RecentReading
    let author: String?

    var body: some View {
        HStack(spacing: QuietSpace.m) {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                Text(entry.title)
                    .font(.quietSectionTitle)
                    .foregroundStyle(palette.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.councilStyle(.body).weight(.regular))
                .foregroundStyle(palette.secondaryLabel)
                .accessibilityHidden(true)
        }
        .padding(.vertical, QuietSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String? {
        let parts = [author, entry.section].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .readingDestinations()
    }
    .environment(AppModel())
    .councilTheme(.preview())
}
