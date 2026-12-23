// Reads a work aloud from a chosen section onward, a sentence or a verse at a
// time, through whichever engine owns the chosen voice.

import AVFoundation
import Foundation
#if canImport(MediaPlayer)
import MediaPlayer
#endif
import Observation

/// The app's one read-aloud session: what is being read, where it has got
/// to, and the controls. One for the whole app rather than one per reader,
/// so listening carries on when the reader leaves the page or locks the
/// phone, and the lock screen and headphones can pause it.
///
/// It reads a section's `SpeechScript` line by line, then fetches the next
/// section and carries on to the end of the work. Pausing cancels the line
/// being said; resuming says that line again from its start, which is what a
/// listener wants after a pause anyway.
@Observable @MainActor
public final class ReadAloudPlayer {
    public enum Status: Equatable, Sendable {
        case idle
        case loading
        case playing
        case paused
        case failed(String)
    }

    /// Where the reading has got to, for the reader to mark and follow.
    public struct Position: Equatable, Sendable {
        public let sourceID: Int
        public let unitID: Int
        /// The words being said, as UTF-16 offsets into the unit's content;
        /// nil while the section's heading is read.
        public let range: Range<Int>?
        public let segment: Int?
    }

    public private(set) var status: Status = .idle
    /// The work being read, while there is one.
    public private(set) var sourceID: Int?
    public private(set) var workTitle = ""
    public private(set) var sectionTitle = ""
    public private(set) var position: Position?
    public private(set) var voices: [SpeechVoice] = []
    public private(set) var voice: SpeechVoice?
    /// The voice a reader is trying in Settings, while it speaks.
    public private(set) var previewing: SpeechVoice.ID?

    /// A cloud voice is sent the text it says, so nothing is sent to its
    /// service until the reader has allowed it once. While this is set, what
    /// was started waits for `allow` or `refuse`.
    public private(set) var consentNeeded: ConsentRequest?

    /// The service to ask about, and what the reader's yes will start.
    public struct ConsentRequest: Identifiable, Equatable, Sendable {
        public let provider: CloudVoiceProvider
        /// Whether it was asked for in Settings, by choosing or trying a
        /// voice, rather than where the reading is.
        public let inSettings: Bool
        /// The voice being tried, or nil for a reading.
        let sample: SpeechVoice?
        let generation: Int
        /// Of this one time of asking: the same question put again is another.
        public let id = UUID()
    }

    public var rate: Double {
        didSet {
            guard rate != oldValue else { return }
            ReadAloudSettings.setRate(rate, in: defaults)
            // The line being said keeps its old speed otherwise.
            if status == .playing { restart() }
        }
    }

    public var isActive: Bool { sourceID != nil }
    public var isPlaying: Bool { status == .playing || status == .loading }

    @ObservationIgnored private let engines: [any SpeechEngine]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var library: Library?
    @ObservationIgnored private var sections: [SectionHeader] = []
    @ObservationIgnored private var sectionIndex = 0
    /// Whether `script` holds the section at `sectionIndex` yet.
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var script: [SpeechUtterance] = []
    @ObservationIgnored private var line = 0
    /// The segment asked for in a section that hasn't loaded yet. Kept here,
    /// so pausing before the text arrives doesn't lose the verse.
    @ObservationIgnored private var startSegment: Int?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped whenever a run is replaced, so a run that was cancelled can't
    /// write over the state of the one that followed it.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var remoteReady = false

    public init(engines: [any SpeechEngine]? = nil, defaults: UserDefaults = .standard) {
        self.engines = engines ?? [SupertonicEngine(), CloudSpeechEngine(), SystemSpeechEngine()]
        self.defaults = defaults
        self.rate = ReadAloudSettings.rate(in: defaults)
        onDevice?.onVoicesChanged = { [weak self] in
            Task { await self?.loadVoices() }
        }
        onDevice?.onRemoving = { [weak self] in self?.letGoOfOnDeviceVoice() }
    }

    /// The natural voices' engine, for Settings to download and delete them.
    public var onDevice: SupertonicEngine? {
        engines.lazy.compactMap { $0 as? SupertonicEngine }.first
    }

    /// The cloud voices' engine, for Settings to manage their keys.
    public var cloud: CloudSpeechEngine? {
        engines.lazy.compactMap { $0 as? CloudSpeechEngine }.first
    }

    // MARK: - Voices

    /// Lists every engine's voices and settles on the saved one, else the
    /// best English voice for the reader's region.
    public func loadVoices() async {
        var all: [SpeechVoice] = []
        for engine in engines {
            all += await engine.voices()
        }
        voices = all
        let saved = ReadAloudSettings.voiceID(in: defaults)
        voice = all.first { $0.id == saved } ?? Self.defaultVoice(in: all)
    }

    public func select(_ voice: SpeechVoice) {
        self.voice = voice
        ReadAloudSettings.setVoiceID(voice.id, in: defaults)
        if status == .playing { restart(inSettings: true) }
    }

    /// Says the sample line in `voice`, pausing any reading first. Calling
    /// it again for the same voice stops the sample.
    public func preview(_ voice: SpeechVoice) {
        if isPlaying { pause() }
        let stopping = previewing == voice.id
        cancelRun()
        previewing = nil
        guard !stopping, let engine = engine(for: voice) else { return }
        guard mayRead(with: voice, inSettings: true, sample: voice) else { return }
        previewing = voice.id
        // Same session as reading, so a sample plays with the iPhone's
        // silent switch on (the default session obeys the switch).
        activateAudioSession()
        let generation = generation
        task = Task {
            try? await engine.speak(ReadAloudSettings.sample, voice: voice, rate: rate)
            if generation == self.generation { previewing = nil }
        }
    }

    /// Stops a sample that is playing; reading isn't affected.
    public func stopPreview() {
        guard previewing != nil else { return }
        cancelRun()
        previewing = nil
    }

    // MARK: - Asking before a cloud voice

    /// Whether `voice` may be sent text: any voice of the device's, and a
    /// cloud voice whose service the reader has allowed. Asks when they have
    /// yet to be asked.
    private func mayRead(with voice: SpeechVoice, inSettings: Bool, sample: SpeechVoice? = nil) -> Bool {
        guard let provider = CloudVoiceProvider.ofVoice(voice.id),
              !SharingConsent.isAllowed(provider.consentKey, in: defaults) else { return true }
        consentNeeded = ConsentRequest(provider: provider, inSettings: inSettings, sample: sample,
                                       generation: generation)
        return false
    }

    /// The reader's yes: kept for good, and what was waiting for it starts.
    ///
    /// Only an answer to the question being asked now counts, and only once.
    /// One that comes after the reader has said no in another window, stopped,
    /// or gone on to another voice allows nothing: they are asked again when
    /// it next matters.
    public func allow(_ request: ConsentRequest) {
        guard consentNeeded == request else { return }
        consentNeeded = nil
        SharingConsent.allow(request.provider.consentKey, in: defaults)
        guard request.generation == generation else { return }
        if let sample = request.sample {
            preview(sample)
        } else {
            resume()
        }
    }

    /// The reader's no: it stays paused, and pressing play asks again.
    public func refuse(_ request: ConsentRequest) {
        if consentNeeded == request { consentNeeded = nil }
    }

    // MARK: - Reading

    /// Starts reading `title` at section `start` of `sections`, from segment
    /// `segment` of it (a tapped verse) or from its heading.
    public func play(sourceID: Int, title: String, sections: [SectionHeader], start: Int,
                     segment: Int? = nil, library: Library) {
        guard sections.indices.contains(start) else { return }
        cancelRun()
        previewing = nil
        self.library = library
        self.sourceID = sourceID
        self.sections = sections
        workTitle = title
        sectionIndex = start
        loaded = false
        script = []
        line = 0
        sectionTitle = sections[start].title ?? ""
        startSegment = segment
        run()
    }

    public func pause() {
        guard status == .playing || status == .loading else { return }
        cancelRun()
        status = .paused
        updateNowPlaying()
    }

    public func resume() {
        guard isActive, status == .paused || isFailed else { return }
        run()
    }

    /// The natural voices are being deleted: pause rather than go on asking a
    /// model that has gone for the next line. Resuming uses whichever voice is
    /// chosen by then.
    private func letGoOfOnDeviceVoice() {
        if voice?.kind == .onDevice { pause() }
        if let previewing, voices.first(where: { $0.id == previewing })?.kind == .onDevice { stopPreview() }
    }

    public func togglePlayback() {
        isPlaying ? pause() : resume()
    }

    /// Ends the session: nothing is being read and the bar goes away.
    public func stop() {
        cancelRun()
        status = .idle
        sourceID = nil
        position = nil
        loaded = false
        script = []
        sections = []
        clearNowPlaying()
    }

    /// On to the next verse or paragraph, or the next section after the last.
    public func skipForward() {
        // With no lines yet there is no verse to skip, and going by the count
        // of them would skip the whole section.
        guard isActive, loaded else { return }
        let current = script.indices.contains(line) ? script[line].segment : nil
        var next = line + 1
        while script.indices.contains(next), script[next].segment == current, current != nil {
            next += 1
        }
        if next < script.count {
            line = next
            restartOrMark()
        } else {
            nextSection()
        }
    }

    /// Back to the start of this verse or paragraph, or to the one before
    /// when already at its start.
    public func skipBack() {
        guard isActive, script.indices.contains(line) else { return }
        let current = script[line].segment
        var start = line
        while start > 0, script[start - 1].segment == current { start -= 1 }
        if start == line, line > 0 {
            let previous = script[line - 1].segment
            start = line - 1
            while start > 0, script[start - 1].segment == previous { start -= 1 }
        }
        line = start
        restartOrMark()
    }

    public func nextSection() {
        guard isActive, sectionIndex + 1 < sections.count else { return }
        moveToSection(sectionIndex + 1)
    }

    public func previousSection() {
        guard isActive else { return }
        // Within a section, back to its start first, as a track does.
        moveToSection(line > 2 ? sectionIndex : max(sectionIndex - 1, 0))
    }

    // MARK: - The run

    private var isFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    private func moveToSection(_ index: Int) {
        let wasPlaying = isPlaying
        cancelRun()
        sectionIndex = index
        loaded = false
        script = []
        line = 0
        startSegment = nil
        sectionTitle = sections[index].title ?? ""
        if wasPlaying || status == .idle {
            run()
        } else {
            status = .paused
            position = Position(sourceID: sourceID ?? 0, unitID: sections[index].id, range: nil, segment: nil)
            updateNowPlaying()
        }
    }

    private func restart(inSettings: Bool = false) {
        cancelRun()
        run(inSettings: inSettings)
    }

    /// After a skip: say the new line if reading, else just move the mark.
    private func restartOrMark() {
        if isPlaying {
            restart()
        } else {
            markLine()
        }
    }

    private func cancelRun() {
        generation += 1
        consentNeeded = nil
        task?.cancel()
        task = nil
    }

    /// Reads from the current line (or from `startSegment` once the section is
    /// fetched) to the end of the work.
    private func run(inSettings: Bool = false) {
        task?.cancel()
        previewing = nil
        consentNeeded = nil
        generation += 1
        let generation = generation
        status = .loading
        activateAudioSession()
        setUpRemoteCommands()
        task = Task {
            if voices.isEmpty { await loadVoices() }
            guard generation == self.generation else { return }
            guard let voice, let engine = engine(for: voice) else {
                status = .failed(String(localized: "No voice is available. Choose one in Settings ▸ Read Aloud."))
                return
            }
            guard mayRead(with: voice, inSettings: inSettings) else {
                status = .paused
                updateNowPlaying()
                return
            }
            while generation == self.generation {
                do {
                    if !loaded {
                        guard try await loadSection(generation) else { return }
                    }
                    if line >= script.count {
                        guard sectionIndex + 1 < sections.count else {
                            finish()
                            return
                        }
                        sectionIndex += 1
                        loaded = false
                        script = []
                        line = 0
                        continue
                    }
                    let utterance = script[line]
                    status = .playing
                    markLine()
                    if script.indices.contains(line + 1) {
                        engine.prepare(script[line + 1].text, voice: voice, rate: rate)
                    }
                    try await engine.speak(utterance.text, voice: voice, rate: rate)
                    guard generation == self.generation else { return }
                    line += 1
                } catch is CancellationError {
                    // The voice stopped of its own accord, with nothing having
                    // replaced this run: paused, not still playing.
                    guard generation == self.generation else { return }
                    status = .paused
                    updateNowPlaying()
                    return
                } catch {
                    guard generation == self.generation else { return }
                    status = .failed(error.localizedDescription)
                    updateNowPlaying()
                    return
                }
            }
        }
    }

    /// Fetches the section to read. False when run `generation` was stopped or
    /// replaced while it waited: the text is then for a section the reader has
    /// left, and is dropped.
    private func loadSection(_ generation: Int) async throws -> Bool {
        guard let library, sections.indices.contains(sectionIndex) else { throw CancellationError() }
        let header = sections[sectionIndex]
        sectionTitle = header.title ?? ""
        let found = try await library.contentUnits(ids: [header.id])[header.id]
        guard generation == self.generation else { return false }
        guard let row = found else {
            // A section that has gone (a pack change): read on past it.
            loaded = true
            script = []
            line = 0
            startSegment = nil
            return true
        }
        let title = row.title ?? header.title
        let content = row.content
        let built = await Task.detached(priority: .userInitiated) {
            SpeechScript.utterances(title: title, content: content, passage: SegmentedPassage(content))
        }.value
        guard generation == self.generation else { return false }
        loaded = true
        script = built
        line = startSegment.flatMap { from in built.firstIndex { ($0.segment ?? -1) >= from } } ?? 0
        startSegment = nil
        return true
    }

    private func finish() {
        status = .idle
        sourceID = nil
        position = nil
        clearNowPlaying()
    }

    private func markLine() {
        guard let sourceID, sections.indices.contains(sectionIndex), script.indices.contains(line) else { return }
        let utterance = script[line]
        position = Position(sourceID: sourceID, unitID: sections[sectionIndex].id,
                            range: utterance.isHeading ? nil : utterance.start..<utterance.end,
                            segment: utterance.segment)
        updateNowPlaying()
    }

    private func engine(for voice: SpeechVoice) -> (any SpeechEngine)? {
        engines.first { $0.owns(voice) }
    }

    /// The saved voice is gone (or there never was one): the best English
    /// voice for the reader's region, else the best English voice at all.
    static func defaultVoice(in voices: [SpeechVoice]) -> SpeechVoice? {
        let region = Locale.current.region?.identifier ?? "US"
        let local = voices.filter { $0.kind == .system && $0.language == "en-\(region)" }
        // Never a cloud voice: those cost the reader money, so only ever by choice.
        return local.first ?? voices.first { $0.kind == .system && $0.language.hasPrefix("en") }
            ?? voices.first { $0.kind != .cloud }
    }

    // MARK: - System integration

    /// Spoken audio, like a podcast or audiobook: it plays with the silent
    /// switch on and keeps going on the lock screen. Every sound the player
    /// makes, samples included, goes through here first.
    private func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        #endif
    }

    /// Play, pause and skip from the lock screen, Control Center, the Mac's
    /// media keys and headphones. The handlers are `@Sendable`, not main-actor
    /// closures, since MediaPlayer doesn't promise which thread calls them;
    /// each hops to the main actor itself.
    private func setUpRemoteCommands() {
        #if canImport(MediaPlayer)
        guard !remoteReady else { return }
        remoteReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.nextTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.skipForward() }
            return .success
        }
        center.previousTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.skipBack() }
            return .success
        }
        #endif
    }

    private func updateNowPlaying() {
        #if canImport(MediaPlayer)
        guard isActive else { return }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: sectionTitle.isEmpty ? workTitle : sectionTitle,
            MPMediaItemPropertyAlbumTitle: workTitle,
            MPMediaItemPropertyArtist: "Council",
            MPNowPlayingInfoPropertyPlaybackRate: status == .playing ? 1.0 : 0.0,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = status == .playing ? .playing : .paused
        #endif
        #endif
    }

    private func clearNowPlaying() {
        #if canImport(MediaPlayer)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
        #endif
    }
}
