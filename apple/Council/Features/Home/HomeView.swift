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

    @State private var recent: [RecentReading] = []
    @State private var verse: DailyVerse?
    /// Moves at midnight (and on each appearance), so the date and the verse
    /// change without a relaunch.
    @State private var today = Date.now
    /// The screen's width, which the verse's glow is sized from.
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(today, format: .dateTime.weekday(.wide).day().month(.wide))
                    .textCase(.uppercase)
                    .font(.caption.weight(.medium))
                    .tracking(1.6)
                    .foregroundStyle(palette.secondaryLabel)
                Text(Self.greeting(for: today))
                    .font(.councilDisplay(size: 40))
                    .foregroundStyle(palette.text)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)

                if let verse {
                    NavigationLink(value: ReadingRoute.source(id: verse.sourceID, title: "The Holy Bible",
                                                              unitID: verse.unitID)) {
                        VerseOfTheDay(verse: verse, screenWidth: width)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 36)
                    .accessibilityHint("Opens the chapter")
                }

                QuietLabel("Continue reading")
                    .padding(.bottom, 12)
                    .padding(.top, 40)
                continueCard

                if recent.count > 1 {
                    QuietLabel("Recently")
                        .padding(.bottom, 12)
                        .padding(.top, 36)
                    VStack(spacing: 0) {
                        ForEach(Array(recent.dropFirst().prefix(4).enumerated()), id: \.element.id) { offset, entry in
                            if offset > 0 { Divider().overlay(palette.separator) }
                            NavigationLink(value: ReadingRoute.source(id: entry.sourceID, title: entry.title)) {
                                RecentRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("Home")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .councilScreenBackground()
        .task(id: model.recentReadingRevision) {
            recent = model.recentReading.entries()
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

    @ViewBuilder
    private var continueCard: some View {
        if let first = recent.first {
            NavigationLink(value: ReadingRoute.source(id: first.sourceID, title: first.title)) {
                ContinueCard(title: first.section ?? first.title,
                             detail: first.section == nil ? nil : first.title)
            }
            .buttonStyle(.plain)
        } else if let verse {
            // Nothing read yet: the Bible from the beginning.
            NavigationLink(value: ReadingRoute.source(id: verse.sourceID, title: "The Holy Bible")) {
                ContinueCard(title: "Genesis 1", detail: "The Holy Bible")
            }
            .buttonStyle(.plain)
        }
    }

    /// assets/daily_verses.json, read once.
    private static let verses: DailyVerses? = {
        guard let url = Bundle.main.url(forResource: "daily_verses", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyVerses(data: data)
    }()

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
            Text(verse.reference)
                .textCase(.uppercase)
                .font(.caption.weight(.semibold))
                .tracking(1.6)
                .foregroundStyle(palette.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            // The glow: the accent at a whisper, falling off to nothing.
            RadialGradient(
                colors: [palette.accent.opacity(glow), palette.accent.opacity(glow * 0.4), palette.accent.opacity(0)],
                center: .center, startRadius: 0, endRadius: glowDiameter / 2
            )
            .frame(width: glowDiameter, height: glowDiameter)
            .offset(x: -140 * glowScale, y: -150 * glowScale)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    /// Longer verses step down a size so a phone shows them whole.
    private var size: CGFloat {
        verse.text.count > 160 ? 26 : verse.text.count > 90 ? 30 : 34
    }

    private var glow: Double { palette.brightness == .dark ? 0.18 : 0.11 }

    /// 460pt on a phone (any screen up to 613pt wide), then three quarters of
    /// the screen's width, up to 1200pt.
    private var glowDiameter: CGFloat { max(460, min(screenWidth * 0.75, 1200)) }
    private var glowScale: CGFloat { glowDiameter / 460 }
}

/// Where the reader left off: a cell with the section in the reading face, the
/// work beneath, and a chevron.
private struct ContinueCard: View {
    @Environment(\.councilPalette) private var palette
    let title: String
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.custom("Literata-Medium", size: 20, relativeTo: .title3))
                    .foregroundStyle(palette.text)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryLabel)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.accent)
        }
        .padding(.vertical, 18)
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .background(palette.surface, in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(palette.separator, lineWidth: 0.5)
        }
        .contentShape(.rect(cornerRadius: 16))
    }
}

/// One work read lately: its title and the section it was left at.
private struct RecentRow: View {
    @Environment(\.councilPalette) private var palette
    let entry: RecentReading

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title)
                .font(.custom("Literata-Regular", size: 17, relativeTo: .body))
                .foregroundStyle(palette.text)
            if let section = entry.section {
                Text(section)
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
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
