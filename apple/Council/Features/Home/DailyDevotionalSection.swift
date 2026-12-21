import CouncilCore
import SwiftUI

/// Home's devotional: today's reading from Spurgeon's *Morning and Evening*
/// (the morning's until 5 PM, then the evening's) or *Faith's Checkbook*,
/// chosen from a menu at the label's right or in Settings, or hidden. The
/// native counterpart of lib/src/widgets/daily_devotional_section.dart.
///
/// The Scripture is set in the display serif like the catechism's question,
/// then the reading's opening sentences and its reference after an accent
/// rule. The books are in the Charles Spurgeon pack: with it installed the
/// reading opens in full (the Checkbook at the day, as its sections hold
/// several days); without it the section offers the download in place, a
/// glass button with the size beneath, then its progress. Page content, not
/// a card. Its own view with its own loading, so Home only places it.
struct DailyDevotionalSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    /// The chosen book's id, `off`, or nil for the default.
    @AppStorage(DailyDevotionals.key) private var choice: String?
    /// Now, moved on at 5 AM and 5 PM (and on each appearance), when the
    /// reading changes.
    @State private var now = Date.now
    /// The other reading of *Morning and Evening*, when the reader turned to
    /// it; nil follows the time of day. Forgotten when the reading changes.
    @State private var evening: Bool?
    /// Which of the books' sources the library holds; nil until looked up.
    @State private var installed: Set<Int>?
    @State private var fetching = false
    @State private var problem: String?

    var body: some View {
        if let devotionals = DailyDevotionals.bundled, let book = DailyDevotionals.book(for: choice),
           let reading = devotionals.reading(for: now, choice: choice, evening: evening) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    QuietLabel("Devotional")
                    Spacer(minLength: QuietSpace.m)
                    DevotionalMenu(current: book, choice: $choice)
                }
                .padding(.bottom, QuietSpace.m)
                .padding(.top, QuietSpace.section)

                if installed?.contains(reading.sourceID) == true {
                    NavigationLink(value: route(for: reading)) {
                        DevotionalReadingView(reading: reading, opens: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the whole reading")
                } else {
                    DevotionalReadingView(reading: reading, opens: false)
                }

                HStack(alignment: .firstTextBaseline, spacing: QuietSpace.l) {
                    if installed?.contains(reading.sourceID) == false {
                        downloadOffer(pack: devotionals.pack)
                    }
                    Spacer(minLength: 0)
                    if let isEvening = reading.evening {
                        Button(isEvening ? "Morning reading" : "Evening reading") {
                            withAnimation(.smooth(duration: 0.3)) { evening = !isEvening }
                        }
                        .font(.quietSecondary)
                        .foregroundStyle(palette.secondaryLabel)
                        .buttonStyle(.plain)
                        .padding(.vertical, QuietSpace.s)
                    }
                }
                .padding(.top, QuietSpace.s)
            }
            .task(id: InstalledKey(revision: model.contentRevision, libraryReady: model.library != nil,
                                   packs: model.packLibrary.installed)) {
                await checkInstalled(devotionals)
            }
            .task(id: now) {
                // Sleeps to the next 5 AM or 5 PM, then moves `now` on, which
                // starts this again for the one after.
                let next = DailyDevotionals.nextChange(after: now)
                try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                evening = nil
                now = .now
            }
            .onAppear { now = .now }
        }
    }

    /// Where Read on goes: the work at the reading's section, and for the
    /// Checkbook its day's title marked and brought into view.
    private func route(for reading: DevotionalReading) -> ReadingRoute {
        .source(id: reading.sourceID, title: reading.sourceTitle, unitID: reading.unitID,
                find: reading.find.map { SearchHits(mode: .phrase($0)) })
    }

    private func checkInstalled(_ devotionals: DailyDevotionals) async {
        guard let library = model.library else { return }
        var held = Set<Int>()
        for id in devotionals.sourceIDs where (try? await library.source(id: id)) != nil {
            held.insert(id)
        }
        installed = held
    }

    /// Without the pack: a glass button that downloads Spurgeon's works,
    /// its size beneath once the list of packs is known, and the download's
    /// progress while it runs.
    @ViewBuilder
    private func downloadOffer(pack: String) -> some View {
        let library = model.packLibrary
        if library.isBusy(pack) || fetching {
            // The percentage sits beside the bar rather than after the title:
            // beside Evening reading on an iPhone the title has about 270
            // points, and "· 13%" wrapped onto a line of its own.
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                Text("Downloading Spurgeon\u{2019}s works")
                    .font(.quietSecondary)
                    .foregroundStyle(palette.secondaryLabel)
                if library.isBusy(pack), library.progress(of: pack) > 0 {
                    HStack(spacing: QuietSpace.m) {
                        ProgressView(value: library.progress(of: pack))
                        Text(library.progress(of: pack).formatted(.percent.precision(.fractionLength(0))))
                            .font(.quietMeta)
                            .foregroundStyle(palette.secondaryLabel)
                            .monospacedDigit()
                    }
                } else {
                    ProgressView(value: nil as Double?)
                }
            }
            .tint(palette.accent)
            .frame(maxWidth: 320, alignment: .leading)
            .padding(.vertical, QuietSpace.s)
        } else {
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                Button {
                    Task { await download(pack: pack) }
                } label: {
                    Label("Get the whole reading", systemImage: "arrow.down.circle")
                }
                .font(.quietSecondary.weight(.medium))
                .foregroundStyle(palette.accent)
                .buttonStyle(.glass)
                .disabled(library.removingID != nil || !library.attached)
                Text(problem ?? downloadNote(pack: pack))
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
    }

    /// Under the button: what comes with the reading, and its size once the
    /// list of packs is known. The size was on the button, as in Flutter,
    /// but beside Evening reading on an iPhone that broke the glass capsule
    /// onto two lines.
    private func downloadNote(pack: String) -> String {
        let note = "It comes with Spurgeon\u{2019}s works, for the library"
        let library = model.packLibrary
        guard let collection = library.collection(pack) else { return note + "." }
        let bytes = library.bytesToInstall(collection)
        return bytes > 0 ? "\(note) \u{00b7} \(PackManifest.formatBytes(bytes))" : note + "."
    }

    /// Downloads the pack holding both books, fetching the list of packs
    /// first if Browse hasn't yet.
    private func download(pack: String) async {
        let library = model.packLibrary
        fetching = true
        problem = nil
        if library.collection(pack) == nil { await library.refresh() }
        fetching = false
        guard let collection = library.collection(pack) else {
            problem = library.error == nil
                ? "Spurgeon\u{2019}s works aren\u{2019}t on offer just now."
                : "Couldn\u{2019}t reach the library. Try again later."
            return
        }
        if await library.install(collection) != nil { problem = "The download didn\u{2019}t finish. Try again." }
        if let devotionals = DailyDevotionals.bundled { await checkInstalled(devotionals) }
    }

    /// What the installed check runs again for: packs changing the library,
    /// or the library opening after Home first appeared.
    private struct InstalledKey: Equatable {
        let revision: Int
        let libraryReady: Bool
        let packs: Set<String>
    }
}

extension DailyDevotionals {
    /// assets/daily_devotional.json, read once, for Home and Settings.
    static let bundled: DailyDevotionals? = {
        guard let url = Bundle.main.url(forResource: "daily_devotional", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? DailyDevotionals(data: data)
    }()
}

/// The reading itself: for the Checkbook its title in the display serif and
/// the promise beneath in the reading face's italic; for *Morning and
/// Evening* the text in the display serif. Then the opening sentences and,
/// after an accent rule, the reference ("Ezra 7:22 · Morning"), and Read on
/// when the whole reading is installed.
private struct DevotionalReadingView: View {
    @Environment(\.councilPalette) private var palette
    let reading: DevotionalReading
    let opens: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.m) {
            if let title = reading.title {
                VStack(alignment: .leading, spacing: QuietSpace.s) {
                    display(title)
                    Text(reading.text)
                        .font(.councilReadingItalic(size: 17, relativeTo: .body))
                        .lineSpacing(4)
                        .foregroundStyle(palette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                display(reading.text)
            }
            Text(reading.excerpt)
                .font(.councilReading())
                .lineSpacing(4)
                .foregroundStyle(palette.text)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: QuietSpace.m) {
                Rectangle()
                    .fill(palette.accent)
                    .frame(width: 24, height: 1)
                    .accessibilityHidden(true)
                Text(foot)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
                Spacer(minLength: QuietSpace.m)
                if opens {
                    HStack(spacing: QuietSpace.xs) {
                        Text("Read on")
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
                }
            }
            .padding(.top, QuietSpace.xs)
        }
        .padding(.vertical, QuietSpace.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var foot: String {
        switch reading.evening {
        case true?: "\(reading.reference) \u{00b7} Evening"
        case false?: "\(reading.reference) \u{00b7} Morning"
        case nil: reading.reference
        }
    }

    private func display(_ text: String) -> some View {
        Text(text)
            .font(.councilDisplay(size: 28, relativeTo: .title2))
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Which book Home reads from, or none: the book's short name with the
/// system's up-and-down chevrons, opening a menu (glass, as every menu is).
/// Hiding it here is undone in Settings.
private struct DevotionalMenu: View {
    @Environment(\.councilPalette) private var palette
    let current: DevotionalBook
    @Binding var choice: String?

    var body: some View {
        Menu {
            Picker("Devotional", selection: Binding(get: { current.id }, set: { choice = $0 })) {
                ForEach(DevotionalBook.allCases) { book in
                    Text(book.shortTitle).tag(book.id)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Hide from Home", systemImage: "eye.slash") {
                choice = DailyDevotionals.off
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
        .accessibilityLabel("Devotional: \(current.shortTitle)")
    }
}
