import CouncilCore
import SwiftUI

/// Home: the day, a verse set large, where the reader left off, and what they
/// have been reading lately. The native counterpart of
/// lib/src/screens/home_screen.dart, and the Quiet design's front page.
///
/// Content only: the Home tab supplies the NavigationStack, the Settings gear
/// and the reading destinations, so the verse and the rows push
/// `ReadingRoute`s onto it.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                if let verse {
                    NavigationLink(value: ReadingRoute.source(id: verse.sourceID, title: "The Holy Bible",
                                                              unitID: verse.unitID)) {
                        VerseOfTheDay(verse: verse, screenWidth: width)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 48)
                    .accessibilityHint("Opens the chapter")
                }

                QuietLabel("Continue reading")
                    .padding(.bottom, 14)
                    .padding(.top, 56)
                continueReading

                if recent.count > 1 {
                    QuietLabel("Recently")
                        .padding(.bottom, 14)
                        .padding(.top, 52)
                    VStack(spacing: 0) {
                        ForEach(recent.dropFirst().prefix(4)) { entry in
                            Divider().overlay(palette.separator)
                            NavigationLink(value: ReadingRoute.source(id: entry.sourceID, title: entry.title)) {
                                RecentRow(entry: entry, author: entry.author ?? authors[entry.sourceID])
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            #if os(macOS)
            .background(alignment: .topLeading) { SidebarGlow(width: width) }
            #endif
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("Home")
        #if os(iOS)
        // The mockup's front page has no bar on a phone: the date and
        // greeting are the heading, and Settings sits beside them. Pushed
        // screens keep theirs, and an iPad keeps its bar for the sidebar
        // button.
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .navigationBar)
        .settingsSheet(isPresented: $showingSettings)
        #endif
        .councilScreenBackground()
        .task(id: DetailsKey(revision: model.recentReadingRevision, libraryReady: model.library != nil)) {
            recent = model.recentReading.entries()
            await loadDetails()
        }
        .task {
            today = .now
            verse = Self.verses?.verse(for: today)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .now
            verse = Self.verses?.verse(for: today)
        }
    }

    /// The date in small spaced capitals, the greeting in the display serif,
    /// and Settings beside them.
    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(today, format: .dateTime.weekday(.wide).day().month(.wide))
                    .textCase(.uppercase)
                    .font(.caption.weight(.medium))
                    .tracking(1.6)
                    .foregroundStyle(palette.secondaryLabel)
                Text(Self.greeting(for: today))
                    .font(.councilDisplay(size: 44))
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 12)
            // Liquid Glass, as the Settings button in every other tab's bar is.
            Button("Settings", systemImage: "person") {
                #if os(macOS)
                openSettings()
                #else
                showingSettings = true
                #endif
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(palette.text)
            #if os(macOS)
            // The Mac's glass button style fills with the app's tint; this
            // is the plain glass of the window's toolbar buttons instead.
            .buttonStyle(.plain)
            .frame(width: 34, height: 34)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .padding(.top, 12)
            #else
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .padding(.top, 10)
            #endif
        }
    }

    @ViewBuilder
    private var continueReading: some View {
        if let first = recent.first {
            NavigationLink(value: ReadingRoute.source(id: first.sourceID, title: first.title)) {
                ContinueReading(title: first.section ?? first.title,
                                detail: first.section == nil || progress?.grouped == true ? nil : first.title,
                                progress: progress)
            }
            .buttonStyle(.plain)
        } else if let verse {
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
        if let first = recent.first, let sections = try? await library.sections(ofSource: first.sourceID) {
            progress = ReadingProgress(titles: sections.map(\.title), index: first.index)
        } else {
            progress = nil
        }
        // History records the author now; entries written before it did
        // are looked up.
        var found: [Int: String] = [:]
        for entry in recent.dropFirst().prefix(4) where entry.author == nil {
            if let author = try? await library.source(id: entry.sourceID)?.author, !author.isEmpty {
                found[entry.sourceID] = author
            }
        }
        authors = found
    }

    /// assets/daily_verses.json, read once.
    private static let verses: DailyVerses? = {
        guard let url = Bundle.main.url(forResource: "daily_verses", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyVerses(data: data)
    }()

    /// What the recent list and its details are loaded for: a change in what
    /// was read, or the library opening after Home first appeared.
    private struct DetailsKey: Equatable {
        let revision: Int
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
    let verse: DailyVerse
    /// The Home screen's width. The glow grows with it past a phone's, so a
    /// Mac window or an iPad isn't a small light in a wide page.
    let screenWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verse.text)
                .font(.custom("InstrumentSerif-Italic", size: size, relativeTo: .title))
                .lineSpacing(2)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                // A narrow column, as in the mockup: the verse is a few
                // short lines set large, not a paragraph.
                .frame(maxWidth: 320 * glowScale.squareRoot(), alignment: .leading)
            HStack(spacing: 12) {
                Rectangle()
                    .fill(palette.accent)
                    .frame(width: 24, height: 1)
                Text(verse.reference)
                    .font(.subheadline)
                    .foregroundStyle(palette.accent)
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(iOS)
        .background(alignment: .topLeading) {
            // The glow: the accent at a whisper, falling off to nothing.
            RadialGradient(
                colors: [palette.accent.opacity(glow), palette.accent.opacity(glow * 0.4), palette.accent.opacity(0)],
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

    /// Longer verses step down a size so a phone shows them whole.
    private var size: CGFloat {
        verse.text.count > 160 ? 28 : verse.text.count > 90 ? 32 : 38
    }

    private var glow: Double { palette.brightness == .dark ? 0.18 : 0.11 }

    /// 560pt on a phone (any screen up to 746pt wide), wide enough to reach
    /// down past Continue reading, then three quarters of the screen's width,
    /// up to 1200pt.
    private var glowDiameter: CGFloat { max(560, min(screenWidth * 0.75, 1200)) }
    private var glowScale: CGFloat { glowDiameter / 560 }
}

#if os(macOS)
/// The Mac's glow: a light rising from the sidebar's edge level with the
/// verse and fading across the page to the right, rather than a circle
/// behind the verse. It scrolls with the page.
private struct SidebarGlow: View {
    @Environment(\.councilPalette) private var palette
    /// The page's width.
    let width: CGFloat

    var body: some View {
        RadialGradient(
            stops: [
                .init(color: palette.accent.opacity(glow), location: 0),
                .init(color: palette.accent.opacity(glow * 0.45), location: 0.35),
                .init(color: palette.accent.opacity(0), location: 1),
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

    private var glow: Double { palette.brightness == .dark ? 0.26 : 0.15 }

    /// Reaching about nine tenths of the way across the page.
    private var diameter: CGFloat { min(max(width * 1.8, 1000), 3600) }
}
#endif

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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text(title)
                    .font(.councilDisplay(size: 34, relativeTo: .title))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if let progress {
                    Text("\(progress.position) of \(progress.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryLabel)
                        .accessibilityLabel(progress.grouped
                            ? "Chapter \(progress.position) of \(progress.count)"
                            : "Section \(progress.position) of \(progress.count)")
                }
            }
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryLabel)
                    .padding(.top, -8)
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
        .padding(.vertical, 4)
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
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.councilDisplay(size: 22, relativeTo: .title3))
                    .foregroundStyle(palette.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.body.weight(.regular))
                .foregroundStyle(palette.secondaryLabel)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 16)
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
