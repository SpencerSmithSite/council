import CouncilCore
import SwiftUI

/// Settings, shown in a sheet on iPhone and iPad and as the Settings scene on
/// the Mac. Both callers wrap it in a NavigationStack, so it carries none of
/// its own and its rows can push.
///
/// The native counterpart of `SettingsScreen` in
/// lib/src/screens/settings_screen.dart, as a grouped `Form` in its order:
///
/// - **Account**: Council AI & Sync (`AccountSettingsSection`), the plans,
///   marked "Coming Soon" until the server launches.
/// - **Appearance**: Theme (pushes `ThemePickerView`) and Font Size. Flutter
///   gives Font Size a "Reading" group of its own; with one row it reads
///   better beside the theme. It is the reader's `font_size` multiplier,
///   bound to the same `ReaderStyle` the reader's Aa sheet changes, so the
///   two always agree.
/// - **Home**: which catechism Home asks a question from each day, or
///   none (`daily_catechism`), and which of Spurgeon's books it reads from,
///   or none (`daily_devotional`), the same choices as the menus on Home; and
///   the daily reading-plan reminder and its time (`ReadingReminderRows`), as
///   in the menu of each plan on Home.
/// - **Library**: Content Packs (Flutter's "Manage content", pushing
///   `BrowseView`), and Semantic Search only when it couldn't start.
/// - **Your Notes**: Export, every note, highlight and bookmark as one
///   Markdown file (`NotesExportButton`), as on the Notes toolbar.
/// - **Read Aloud**: the voice (pushes `VoicePickerView`) and the speed.
/// - **AI**: the backend (pushes `AIBackendView`) and Show Citations
///   (`show_citations`), which the Ask tab reads to hide the sources under
///   each answer.
/// - **Updates** (Mac only): `UpdateSettingsSection`, owned by the updates
///   feature. iPhone and iPad are updated by the App Store.
/// - **About**: the version and how much the library holds, linked to the
///   website's Sources page.
/// - **Show Onboarding** (`OnboardingGate.replay`) and **Reset All
///   Settings**, confirmed as Flutter confirms it.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeStore.self) private var themeStore
    @Environment(ReaderStyle.self) private var readerStyle
    @Environment(\.councilPalette) private var palette

    /// Home's catechism: an id, `off`, or nil for the default.
    @AppStorage(DailyCatechisms.key) private var catechismChoice: String?
    /// Home's devotional: a book id, `off`, or nil for the default.
    @AppStorage(DailyDevotionals.key) private var devotionalChoice: String?

    /// `getShowCitations` in Dart: true unless switched off.
    @AppStorage(AppSettings.showCitationsKey) private var showCitations = AppSettings.defaultShowCitations

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingReset = false
    /// The Mac's Export button was pressed (`notesExporter`).
    @State private var exportRequested = false
    /// The library's size for About; nil until counted.
    @State private var stats: LibraryStats?

    var body: some View {
        Form {
            // Council AI and Sync, first, as an account is in the system's
            // own Settings. Marked "Coming Soon" until launch.
            AccountSettingsSection()
            appearanceSection
            homeSection
            librarySection
            notesSection
            readAloudSection
            aiSection
            // The Mac's own updater. On iPhone and iPad the App Store
            // updates Council; the version is in About.
            #if os(macOS)
            UpdateSettingsSection()
            #endif
            aboutSection
            resetSection
        }
        .formStyle(.grouped)
        .notesExporter(requested: $exportRequested)
        .navigationTitle("Settings")
        .councilScreenBackground(grouped: true)
        #if os(macOS)
        // The Settings window sizes itself to this: tall enough to show every
        // section without scrolling at the default text size, wide enough
        // for the Font Size slider and the pushed Browse and AI screens.
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 680)
        #endif
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section("Appearance") {
            NavigationLink {
                ThemePickerView()
            } label: {
                // Flutter's `_themeLabel`: the theme's name, Quiet for an unknown id.
                LabeledContent {
                    Text(themeStore.theme.label)
                } label: {
                    Label("Theme", systemImage: "paintpalette")
                }
            }
            FontSizeRow(style: readerStyle)
        }
        .councilListRow()
    }

    // MARK: - Home

    private var homeSection: some View {
        Section("Home") {
            if let catechisms = DailyCatechisms.bundled {
                Picker(selection: Binding(
                    get: { catechisms.catechism(for: catechismChoice)?.id ?? DailyCatechisms.off },
                    set: { catechismChoice = $0 }
                )) {
                    ForEach(catechisms.catechisms) { catechism in
                        Text(catechism.shortTitle).tag(catechism.id)
                    }
                    Text("None").tag(DailyCatechisms.off)
                } label: {
                    Label("Daily Catechism", systemImage: "text.book.closed")
                }
                Picker(selection: Binding(
                    get: { DailyDevotionals.book(for: devotionalChoice)?.id ?? DailyDevotionals.off },
                    set: { devotionalChoice = $0 }
                )) {
                    ForEach(DevotionalBook.allCases) { book in
                        Text(book.shortTitle).tag(book.id)
                    }
                    Text("None").tag(DailyDevotionals.off)
                } label: {
                    Label("Daily Devotional", systemImage: "sun.horizon")
                }
            }
            ReadingReminderRows()
        }
        .councilListRow()
    }

    // MARK: - Library

    private var librarySection: some View {
        Section {
            NavigationLink {
                BrowseView(linksAuthors: false)
            } label: {
                LabeledContent {
                    Text(installedSummary)
                } label: {
                    Label("Content Packs", systemImage: "shippingbox")
                }
            }
            // A status, not a switch: shown only when searching by meaning
            // failed, as there is nothing to say while it works.
            if model.semantic == .unavailable {
                LabeledContent("Semantic Search", value: String(localized: "Unavailable"))
            }
        } header: {
            Text("Library")
        } footer: {
            if model.semantic == .unavailable {
                Text("Searching by meaning couldn't start on this device, so search matches words only.")
            }
        }
        .councilListRow()
    }

    /// Flutter's subtitle on "Manage content", shortened to fit as a value:
    /// how many collections are installed, or "None".
    private var installedSummary: String {
        let count = model.packLibrary.installed.count
        return count == 0 ? String(localized: "None") : String(localized: "\(count) Installed")
    }

    // MARK: - Your Notes

    /// Every note, highlight and bookmark as one Markdown file: the same
    /// export as the Notes toolbar's, for a reader who looks for it here.
    private var notesSection: some View {
        Section("Your Notes") {
            NotesExportButton(style: .row, requested: $exportRequested)
        }
        .councilListRow()
    }

    // MARK: - Read Aloud

    private var readAloudSection: some View {
        @Bindable var player = model.readAloud
        return Section {
            NavigationLink {
                VoicePickerView()
            } label: {
                LabeledContent {
                    Text(player.voice?.name ?? String(localized: "None"))
                } label: {
                    Label("Voice", systemImage: "waveform")
                }
            }
            Picker(selection: $player.rate) {
                ForEach(ReadAloudSettings.rates, id: \.self) { rate in
                    Text(ReadAloudSettings.label(rate)).tag(rate)
                }
            } label: {
                Label("Speed", systemImage: "gauge.with.dots.needle.50percent")
            }
        } header: {
            Text("Read Aloud")
        }
        .councilListRow()
        .task { if player.voices.isEmpty { await player.loadVoices() } }
    }

    // MARK: - AI

    private var aiSection: some View {
        Section {
            NavigationLink {
                AIBackendView()
            } label: {
                // The value says what answers questions now, so the
                // reader needn't open the screen to find out.
                LabeledContent {
                    Text(model.inference.backendName)
                } label: {
                    Label("AI Backend", systemImage: "sparkles")
                }
            }
            Toggle(isOn: $showCitations) {
                Label("Show Citations", systemImage: "quote.bubble")
            }
        } header: {
            Text("AI")
        }
        .councilListRow()
    }

    // MARK: - About

    /// The version, and how much of the library is installed, counted again
    /// whenever a pack changes it. The count links to the website's Sources
    /// page, which lists the whole catalogue: it counts what is installed
    /// here, so the two needn't match, and nothing says they do.
    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: Self.version)
            if let stats {
                LabeledContent("Library") {
                    Link(destination: Self.sourcesURL) {
                        HStack(spacing: 4) {
                            Text(Self.describe(stats))
                            Image(systemName: "arrow.up.forward")
                                .imageScale(.small)
                        }
                    }
                    .councilLink()
                    .accessibilityHint("Opens the list of every source on the Council website")
                }
            }
        } header: {
            Text("About")
        }
        .councilListRow()
        .task(id: StatsKey(ready: model.library != nil, revision: model.contentRevision)) {
            guard let library = model.library else { return }
            stats = try? await library.stats()
        }
    }

    /// The website's page listing every source in the catalogue.
    static let sourcesURL = URL(string: "https://www.spencersmith.site/council/sources.html")!

    /// "112 sources · 108,623 passages".
    private static func describe(_ stats: LibraryStats) -> String {
        let sources = stats.sources == 1 ? String(localized: "1 source")
            : String(localized: "\(stats.sources.formatted()) sources")
        let passages = stats.passages == 1 ? String(localized: "1 passage")
            : String(localized: "\(stats.passages.formatted()) passages")
        return "\(sources) · \(passages)"
    }

    private struct StatsKey: Hashable {
        let ready: Bool
        let revision: Int
    }

    // MARK: - Reset

    private var resetSection: some View {
        Section {
            // Flutter's other whole-app action: the welcome walkthrough again.
            // On iPhone and iPad Settings is itself a sheet, and a cover can't
            // be presented over the app while it is up, so it closes first.
            // On the Mac it is its own window and `dismiss` does nothing.
            Button("Show Onboarding") {
                dismiss()
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    model.onboarding.replay()
                }
            }
            .frame(maxWidth: .infinity)
            Button("Reset All Settings", role: .destructive) {
                confirmingReset = true
            }
            .frame(maxWidth: .infinity)
            .confirmationDialog("Reset All Settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { resetAll() }
            } message: {
                Text("This will reset all preferences to defaults.")
            }
        }
        .councilListRow()
    }

    /// `SettingsProvider.resetAll`: clear the preference keys, then put every
    /// setting held in memory back to its default so the screens change at
    /// once, as Flutter's `load()` after `clearAll` does.
    ///
    /// The stores write through to `UserDefaults` when assigned, so they are
    /// assigned first and the keys removed after, leaving the keys absent
    /// (which is what Dart's `clearAll` leaves) rather than holding default
    /// values. `show_citations` is an `@AppStorage` and follows the removal
    /// by itself. User data is never touched: see `AppSettings.clearAll`.
    private func resetAll() {
        themeStore.themeID = ThemeCatalogue.initialThemeID
        themeStore.quietAccent = .slate
        themeStore.mode = .system
        #if os(macOS)
        themeStore.windowTranslucency = WindowTranslucencyPreferences.defaultScope
        themeStore.windowTransparency = WindowTranslucencyPreferences.defaultTransparency
        themeStore.windowBlur = WindowTranslucencyPreferences.defaultBlur
        #endif
        readerStyle.fontSize = ReaderPreferences.defaultFontSize
        readerStyle.font = ReaderPreferences.defaultFont
        readerStyle.lineSpacing = ReaderPreferences.defaultLineSpacing
        readerStyle.margins = ReaderPreferences.defaultMargins
        readerStyle.justified = ReaderPreferences.defaultJustified
        model.readAloud.rate = ReadAloudSettings.defaultRate
        model.updates.autoCheck = UpdatePreferences.defaultAutoCheck
        AppSettings.clearAll()
        Task { await model.readAloud.loadVoices() }
        // The reading-plan reminder is off again: take its notifications away.
        Task { await model.scheduleReadingReminders() }
    }

    /// "2026.10.29 (8)": the CalVer release date and the build counter, both
    /// set in project.yml and carried into Info.plist.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(release) (\(build))"
    }()
}

/// Flutter's Font Size row and slider: the multiplier as a value ("1.2×"),
/// then a slider from 0.8 to 1.5 in tenths (`divisions: 7`), with small and
/// large type glyphs at its ends as in the system's Text Size control.
private struct FontSizeRow: View {
    @Bindable var style: ReaderStyle
    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Text(Self.label(style.fontSize))
                    .monospacedDigit()
            } label: {
                Label("Font Size", systemImage: "textformat.size")
            }
            Slider(value: steppedSize, in: ReaderPreferences.fontSizeRange, step: ReaderStyle.fontSizeStep) {
                Text("Font Size")
            } minimumValueLabel: {
                Image(systemName: "textformat.size.smaller")
                    .foregroundStyle(palette.secondaryLabel)
                    .accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "textformat.size.larger")
                    .foregroundStyle(palette.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .labelsHidden()
            .accessibilityValue(Self.label(style.fontSize))
        }
    }

    /// The slider's value rounded to tenths, so a drag lands on 1.2 rather
    /// than 1.2000000000000002 and the Aa sheet's steps line up with it.
    private var steppedSize: Binding<Double> {
        Binding {
            style.fontSize
        } set: { value in
            let range = ReaderPreferences.fontSizeRange
            style.fontSize = min(max((value * 10).rounded() / 10, range.lowerBound), range.upperBound)
        }
    }

    static func label(_ size: Double) -> String {
        String(format: "%.1f×", size)
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .councilTheme(.preview())
        .environment(ReaderStyle.preview())
        .environment(AppModel())
}

/// Every voice read-aloud can use, grouped by where it comes from, each with
/// a button to hear it. Tapping a row chooses it.
struct VoicePickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @State private var personalVoiceAllowed = SystemSpeechEngine.personalVoiceAuthorized

    var body: some View {
        let player = model.readAloud
        Form {
            if let engine = player.onDevice {
                NaturalVoicesSection(engine: engine, player: player)
            }
            ForEach([SpeechVoice.Kind.system], id: \.self) { kind in
                let voices = player.voices.filter { $0.kind == kind }
                if !voices.isEmpty {
                    Section {
                        ForEach(voices) { voice in
                            VoiceRow(voice: voice, chosen: voice.id == player.voice?.id,
                                     previewing: player.previewing == voice.id,
                                     choose: { player.select(voice) },
                                     preview: { player.preview(voice) })
                        }
                    } header: {
                        Text(Self.title(kind))
                    } footer: {
                        if kind == .system { systemFooter }
                    }
                    .councilListRow()
                }
            }
            if let cloud = player.cloud {
                CloudVoicesSections(engine: cloud, player: player)
            }
            if !personalVoiceAllowed, SystemSpeechEngine.canRequestPersonalVoice {
                Section {
                    Button("Use My Personal Voice") {
                        Task {
                            personalVoiceAllowed = await SystemSpeechEngine.requestPersonalVoice()
                            await player.loadVoices()
                        }
                    }
                }
                .councilListRow()
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Voice")
        .councilScreenBackground(grouped: true)
        .task {
            player.cloud?.keysChanged()
            await player.loadVoices()
        }
        .onDisappear { player.stopPreview() }
        .asksBeforeCloudVoice(player, inSettings: true)
    }

    @ViewBuilder
    private var systemFooter: some View {
        #if os(iOS)
        Text("For the most natural voices, download Premium voices in Settings › Accessibility › Spoken Content › Voices › English. Siri's voices aren't available to apps.")
        #else
        Text("For the most natural voices, download Premium voices in System Settings › Accessibility › Spoken Content › System Voice › Manage Voices. Siri's voices aren't available to apps.")
        #endif
    }

    private static func title(_ kind: SpeechVoice.Kind) -> String {
        switch kind {
        case .onDevice: String(localized: "On This Device")
        case .system: String(localized: "System Voices")
        case .cloud: String(localized: "Cloud Voices")
        }
    }
}

private struct VoiceRow: View {
    let voice: SpeechVoice
    let chosen: Bool
    let previewing: Bool
    let choose: () -> Void
    let preview: () -> Void
    @Environment(\.councilPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Button(action: choose) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.name)
                            .foregroundStyle(palette.text)
                        Text(voice.detail)
                            .font(.councilStyle(.caption))
                            .foregroundStyle(palette.secondaryLabel)
                    }
                    Spacer(minLength: 8)
                    if chosen {
                        Image(systemName: "checkmark")
                            .foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            Button(previewing ? "Stop Sample" : "Play Sample",
                   systemImage: previewing ? "stop.circle" : "play.circle") {
                preview()
            }
            .labelStyle(.iconOnly)
            .font(.councilStyle(.title3))
            .buttonStyle(.borderless)
            .tint(palette.accent)
        }
    }
}

/// Supertonic's voices: offered for download until they are on the device,
/// then listed like any other voice, with the download's size, a way to
/// delete it, and the licence the model comes under.
private struct NaturalVoicesSection: View {
    let engine: SupertonicEngine
    let player: ReadAloudPlayer
    @Environment(\.councilPalette) private var palette
    @State private var confirmingDelete = false
    @State private var deleteFailure: String?

    var body: some View {
        Section {
            if engine.isInstalled {
                ForEach(player.voices.filter { $0.kind == .onDevice }) { voice in
                    VoiceRow(voice: voice, chosen: voice.id == player.voice?.id,
                             previewing: player.previewing == voice.id,
                             choose: { player.select(voice) },
                             preview: { player.preview(voice) })
                }
                NavigationLink("Licence") { NaturalVoicesLicenceView(engine: engine) }
                Button("Delete Natural Voices", role: .destructive) { confirmingDelete = true }
            } else if let progress = engine.progress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(progress.phase == .preparing ? "Preparing…" : "Downloading…")
                            .foregroundStyle(palette.text)
                        Spacer()
                        Text("\(progress.percent)%")
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryLabel)
                    }
                    ProgressView(value: progress.fraction)
                        .tint(palette.accent)
                }
                .accessibilityElement(children: .combine)
                Button("Stop Download", role: .cancel) { engine.cancelDownload() }
            } else {
                Text("Natural Voices")
                    .foregroundStyle(palette.text)
                Button(engine.bytesOnDisk > 0 ? "Resume Download (\(engine.model.approximateSize))"
                                              : "Download (\(engine.model.approximateSize))",
                       systemImage: "arrow.down.circle") {
                    engine.download()
                }
                .tint(palette.accent)
                if let failure = engine.failure ?? deleteFailure {
                    Text(failure)
                        .font(.councilStyle(.caption))
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("On This Device")
        }
        .councilListRow()
        .confirmationDialog("Delete the natural voices?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await engine.delete()
                        deleteFailure = nil
                    } catch {
                        deleteFailure = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("This frees \(LocalModelDownloads.size(engine.bytesOnDisk)). You can download them again at any time.")
        }
        .onAppear { engine.refreshDiskState() }
    }
}

/// The OpenRAIL-M licence Supertonic's weights come under, as downloaded
/// with them: its use restrictions apply to whoever runs the model.
private struct NaturalVoicesLicenceView: View {
    let engine: SupertonicEngine
    @Environment(\.councilPalette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Link("View online", destination: SupertonicModel.licenseURL)
                    .councilLink()
                Text(engine.licenseText() ?? "")
                    .font(.councilStyle(.footnote).monospaced())
                    .foregroundStyle(palette.text)
                    .textSelection(.enabled)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Licence")
        .councilScreenBackground(grouped: true)
    }
}

/// Cloud voices, one section per provider. Gemini and Grok use the keys
/// saved in Settings ▸ AI; ElevenLabs has a key of its own, entered here.
private struct CloudVoicesSections: View {
    let engine: CloudSpeechEngine
    let player: ReadAloudPlayer
    @Environment(\.councilPalette) private var palette
    @State private var elevenLabsKey = ""
    @State private var keyFailure: String?

    var body: some View {
        ForEach(CloudVoiceProvider.allCases) { provider in
            let voices = player.voices.filter { $0.id.hasPrefix("cloud:\(provider.rawValue):") }
            if engine.hasKey(provider) || provider == .elevenlabs {
                Section {
                    ForEach(voices) { voice in
                        VoiceRow(voice: voice, chosen: voice.id == player.voice?.id,
                                 previewing: player.previewing == voice.id,
                                 choose: { player.select(voice) },
                                 preview: { player.preview(voice) })
                    }
                    if provider == .elevenlabs {
                        elevenLabsKeyRows
                    }
                } header: {
                    Text("\(provider.label) Voices")
                } footer: {
                    Text(Self.footer(provider))
                }
                .councilListRow()
            }
        }
        if !engine.hasKey(.gemini) || !engine.hasKey(.xai) {
            Section {
            } footer: {
                Text("Gemini and Grok voices appear here once you add a key for them in Settings › AI.")
            }
        }
    }

    @ViewBuilder
    private var elevenLabsKeyRows: some View {
        if engine.hasKey(.elevenlabs) {
            Button("Remove ElevenLabs Key", role: .destructive) {
                do {
                    try engine.setElevenLabsKey("")
                    keyFailure = nil
                    Task { await player.loadVoices() }
                } catch {
                    keyFailure = error.localizedDescription
                }
            }
            if let keyFailure {
                Text(keyFailure).font(.councilStyle(.caption)).foregroundStyle(palette.error)
            }
        } else {
            SecureField("ElevenLabs API key", text: $elevenLabsKey)
                .textContentType(.password)
                .autocorrectionDisabled()
                .onSubmit(saveKey)
            Button("Save Key", action: saveKey)
                .disabled(elevenLabsKey.trimmingCharacters(in: .whitespaces).isEmpty)
                .tint(palette.accent)
            if let keyFailure {
                Text(keyFailure).font(.councilStyle(.caption)).foregroundStyle(.red)
            }
        }
    }

    private func saveKey() {
        do {
            try engine.setElevenLabsKey(elevenLabsKey)
            elevenLabsKey = ""
            keyFailure = nil
            Task { await player.loadVoices() }
        } catch {
            keyFailure = error.localizedDescription
        }
    }

    private static func footer(_ provider: CloudVoiceProvider) -> String {
        let billing = String(localized: "Billed by \(provider.label) to your account for each line read. Lines you have heard are kept on this device, so hearing them again is free.")
        return switch provider {
        case .gemini, .xai: billing
        case .elevenlabs: String(localized: "Uses your own ElevenLabs key, kept in the Keychain. ") + billing
        }
    }
}

// MARK: - Reading reminder

/// The daily reading-plan reminder: a switch, and the time once it is on.
/// In Settings ▸ Home and in the sheet a plan's menu on Home opens, so the
/// two are the same rows over the same preferences (`ReadingReminderSettings`,
/// shared with the Flutter app).
///
/// Turning it on asks to show notifications the first time. Where Council's
/// notifications have been turned off in the system's settings the switch
/// stays off and says where to turn them on, as an instruction.
///
/// The line under it (`ReadingReminderOutlook`) says while it is off that the
/// reminder is for a reading plan, and that one has to be begun first; and
/// while it is on, when nothing comes today. Settings otherwise keeps no
/// explanatory footers, but this switch was taken for a reminder of
/// everything on Home, and with no plan begun it sat there on and no
/// reminder ever came (issue 330).
struct ReadingReminderRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ReadingReminderSettings.enabledKey) private var enabled = false
    @AppStorage(ReadingReminderSettings.minutesKey) private var minutes = ReadingReminderSettings.defaultMinutes
    /// Council's notifications are off in the system's settings.
    @State private var denied = false

    var body: some View {
        Toggle(isOn: Binding(get: { enabled && !denied }, set: turn)) {
            Label("Reading Plan Reminder", systemImage: "bell")
        }
        // On arrival and on coming back from the system's settings, where
        // the reader may just have allowed (or stopped) notifications.
        .task(id: scenePhase) {
            guard enabled, scenePhase == .active else { return }
            denied = await ReadingReminderScheduler.isDenied()
        }
        if denied {
            VStack(alignment: .leading, spacing: QuietSpace.s) {
                Text(Self.deniedText)
                    .font(.councilStyle(.footnote))
                    .foregroundStyle(.secondary)
                if let url = Self.settingsURL {
                    Button(Self.settingsTitle) { openURL(url) }
                        .councilLink()
                }
            }
        } else if enabled {
            DatePicker(selection: time, displayedComponents: .hourAndMinute) {
                Label("Time", systemImage: "clock")
            }
        }
        if !denied, let line = model.reminderOutlook?.line() {
            Text(line)
                .font(.councilStyle(.footnote))
                .foregroundStyle(.secondary)
        }
    }

    private func turn(_ on: Bool) {
        guard on else {
            enabled = false
            Task { await model.scheduleReadingReminders() }
            return
        }
        Task {
            let allowed = await ReadingReminderScheduler.requestAuthorization()
            denied = !allowed
            enabled = allowed
            await model.scheduleReadingReminders()
        }
    }

    /// `minutes` as a time today, for the picker.
    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            Task { await model.scheduleReadingReminders() }
        }
    }

    #if os(iOS)
    private static let deniedText: LocalizedStringKey = "Notifications for Council are off. Turn them on in Settings ▸ Notifications ▸ Council."
    private static let settingsURL = URL(string: UIApplication.openNotificationSettingsURLString)
    private static let settingsTitle: LocalizedStringKey = "Open Settings"
    #else
    private static let deniedText: LocalizedStringKey = "Notifications for Council are off. Turn them on in System Settings ▸ Notifications ▸ Council."
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    private static let settingsTitle: LocalizedStringKey = "Open System Settings"
    #endif
}
