// Supertonic's natural voices: downloading the model, making each line's
// audio off the main actor, and playing it.

import AVFoundation
import Foundation
import Observation
import Synchronization

/// The on-device voices: Supertonic 3's ten, once the model is downloaded.
///
/// Each line is synthesised on a serial queue while the line before it
/// plays (the player calls `prepare` for the next line before `speak` for
/// this one), so reading flows without gaps on any recent device. The model
/// is loaded on first use and let go two minutes after the last line, since
/// it holds ~400 MB.
///
/// Speed: the model's own pace control up to 1.5×, which keeps the voice
/// natural; beyond that the audio is sped up without changing its pitch.
@Observable @MainActor
public final class SupertonicEngine: SpeechEngine {
    nonisolated static let prefix = "supertonic:"

    /// Whether the model is downloaded and complete.
    public private(set) var isInstalled = false
    /// The running download, if any.
    public private(set) var progress: LocalModelDownloadProgress?
    /// Why the last download failed, for the reader.
    public private(set) var failure: String?
    /// Bytes on disk, complete or partial: what deleting frees.
    public private(set) var bytesOnDisk: Int64 = 0

    /// Called when the voices on offer change (a download finishing, a
    /// delete), so the player can list them again.
    @ObservationIgnored public var onVoicesChanged: (() -> Void)?

    public var model: LocalModel { SupertonicModel.model }

    @ObservationIgnored private let store: LocalModelStore?
    @ObservationIgnored private let worker: Worker?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    // Lines being made or made, newest last; at most `cacheLimit`.
    @ObservationIgnored private var lines: [Line] = []
    private static let cacheLimit = 3
    @ObservationIgnored private var releaseTask: Task<Void, Never>?

    // Playback.
    @ObservationIgnored private let audio = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private let tempo = AVAudioUnitTimePitch()
    @ObservationIgnored private var format: AVAudioFormat?
    @ObservationIgnored private var playing: (id: UUID, done: CheckedContinuation<Void, any Error>)?
    @ObservationIgnored private var configurationObserver: (any NSObjectProtocol)?

    /// - Parameter root: Where the model is kept; `SupertonicModel.defaultRoot()`
    ///   when nil. If that can't be found the engine offers no voices.
    public init(root: URL? = nil) {
        if let root = root ?? (try? SupertonicModel.defaultRoot()) {
            let store = LocalModelStore(root: root)
            self.store = store
            worker = Worker(directory: store.directory(for: SupertonicModel.model))
        } else {
            store = nil
            worker = nil
        }
        refreshDiskState()
    }

    // MARK: - SpeechEngine

    public func voices() async -> [SpeechVoice] {
        refreshDiskState()
        guard isInstalled else { return [] }
        return SupertonicModel.voices.map { style in
            SpeechVoice(id: Self.prefix + style.file, name: style.name,
                        detail: String(localized: "Natural · on this device"),
                        kind: .onDevice, language: "en-US")
        }
    }

    public func owns(_ voice: SpeechVoice) -> Bool {
        voice.id.hasPrefix(Self.prefix)
    }

    public func prepare(_ text: String, voice: SpeechVoice, rate: Double) {
        _ = line(text, voice: voice, rate: rate)
    }

    public func speak(_ text: String, voice: SpeechVoice, rate: Double) async throws {
        try Task.checkCancellation()
        releaseTask?.cancel()
        defer { scheduleRelease() }
        let line = line(text, voice: voice, rate: rate)
        let samples = try await Self.value(of: line.task)
        try Task.checkCancellation()
        try await play(samples.samples, sampleRate: samples.sampleRate, tempo: Self.tempo(rate))
    }

    // MARK: - Downloading

    /// Starts the download, or resumes one that was interrupted.
    public func download() {
        guard let store, downloadTask == nil else { return }
        failure = nil
        let model = model
        progress = LocalModelDownloadProgress(modelID: model.id, completedBytes: 0,
                                              totalBytes: model.downloadBytes, phase: .preparing)
        downloadTask = Task {
            do {
                for try await update in store.download(model) {
                    progress = update
                }
            } catch is CancellationError {
                // Kept for resuming.
            } catch {
                failure = error.localizedDescription
            }
            downloadTask = nil
            progress = nil
            refreshDiskState()
            onVoicesChanged?()
        }
    }

    /// Stops the download, keeping what has arrived.
    public func cancelDownload() {
        downloadTask?.cancel()
    }

    public var isDownloading: Bool { downloadTask != nil }

    /// Deletes the model, stopping its download and letting it go from
    /// memory first.
    public func delete() async throws {
        guard let store else { return }
        if let downloadTask {
            downloadTask.cancel()
            await downloadTask.value
        }
        stopPlayback()
        lines.forEach { $0.cancel() }
        lines = []
        await worker?.unload()
        defer {
            refreshDiskState()
            onVoicesChanged?()
        }
        try await store.delete(model)
    }

    /// The model's licence text, once downloaded.
    public func licenseText() -> String? {
        guard let store else { return nil }
        let url = store.directory(for: model).appending(path: SupertonicModel.licensePath)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public func refreshDiskState() {
        guard let store else { return }
        isInstalled = store.isDownloaded(model)
        bytesOnDisk = store.bytesOnDisk(for: model)
    }

    // MARK: - Lines

    private final class Line {
        let key: String
        let task: Task<Samples, any Error>
        let cancelled: CancelFlag

        init(key: String, task: Task<Samples, any Error>, cancelled: CancelFlag) {
            self.key = key
            self.task = task
            self.cancelled = cancelled
        }

        func cancel() {
            cancelled.set()
            task.cancel()
        }
    }

    struct Samples: Sendable {
        let samples: [Float]
        let sampleRate: Int
    }

    /// The line for `text` in `voice` at `rate`, from the cache or started now.
    private func line(_ text: String, voice: SpeechVoice, rate: Double) -> Line {
        let style = String(voice.id.dropFirst(Self.prefix.count))
        let speed = Self.modelSpeed(rate)
        let key = "\(style)|\(speed)|\(text)"
        if let index = lines.firstIndex(where: { $0.key == key }) {
            return lines[index]
        }
        let cancelled = CancelFlag()
        let worker = worker
        let task = Task<Samples, any Error>.detached(priority: .userInitiated) {
            guard let worker else { throw SupertonicSynthesizer.Error.missingFile("onnx") }
            return try await worker.synthesize(text, style: style, speed: speed, cancelled: cancelled)
        }
        let line = Line(key: key, task: task, cancelled: cancelled)
        lines.append(line)
        while lines.count > Self.cacheLimit {
            lines.removeFirst().cancel()
        }
        return line
    }

    /// The model's pace for a reading speed: its own control as far as 1.5×.
    nonisolated static func modelSpeed(_ rate: Double) -> Float {
        SupertonicSynthesizer.naturalSpeed * Float(min(rate, 1.5))
    }

    /// What playback adds on top of `modelSpeed`.
    nonisolated static func tempo(_ rate: Double) -> Float {
        Float(rate / min(rate, 1.5))
    }

    /// Two minutes after the last line, let the model and the audio go.
    private func scheduleRelease() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self, self.playing == nil else { return }
            self.lines.forEach { $0.cancel() }
            self.lines = []
            self.audio.stop()
            await self.worker?.unload()
        }
    }

    /// Awaits `task`, but gives up at once if the caller is cancelled
    /// (leaving `task` to finish for the cache).
    private static func value(of task: Task<Samples, any Error>) async throws -> Samples {
        let once = Once()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Samples, any Error>) in
                once.set(continuation)
                Task { once.resume(with: await task.result) }
            }
        } onCancel: {
            once.resume(with: .failure(CancellationError()))
        }
    }

    // MARK: - Playback

    private func play(_ samples: [Float], sampleRate: Int, tempo rate: Float) async throws {
        guard !samples.isEmpty else { return }
        let format = try prepareAudio(sampleRate: sampleRate)
        // A breath after the line, as a reader takes.
        let pause = sampleRate / 8
        let frames = AVAudioFrameCount(samples.count + pause)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let channel = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = frames
        samples.withUnsafeBufferPointer { source in
            channel.update(from: source.baseAddress!, count: samples.count)
        }
        (channel + samples.count).initialize(repeating: 0, count: pause)
        tempo.rate = rate

        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                if let old = playing {
                    playing = nil
                    node.stop()
                    old.done.resume(throwing: CancellationError())
                }
                playing = (id, done)
                node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
                    Task { @MainActor in self?.finished(id) }
                }
                if !node.isPlaying { node.play() }
            }
        } onCancel: {
            Task { @MainActor in self.cancelPlayback(id) }
        }
    }

    private func prepareAudio(sampleRate: Int) throws -> AVAudioFormat {
        if format?.sampleRate != Double(sampleRate) {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1) else {
                throw SupertonicSynthesizer.Error.unexpectedOutput("no audio format at \(sampleRate) Hz")
            }
            if self.format == nil {
                audio.attach(node)
                audio.attach(tempo)
                configurationObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main
                ) { [weak self] _ in
                    // Headphones unplugged, a call: the engine has stopped.
                    // The line ends; the next starts the engine again.
                    MainActor.assumeIsolated { self?.finishPlayback() }
                }
            } else {
                audio.disconnectNodeOutput(node)
                audio.disconnectNodeOutput(tempo)
            }
            audio.connect(node, to: tempo, format: format)
            audio.connect(tempo, to: audio.mainMixerNode, format: format)
            self.format = format
        }
        if !audio.isRunning {
            audio.prepare()
            try audio.start()
        }
        return format!
    }

    private func finished(_ id: UUID) {
        guard let current = playing, current.id == id else { return }
        playing = nil
        current.done.resume()
    }

    private func finishPlayback() {
        guard let current = playing else { return }
        playing = nil
        current.done.resume()
    }

    private func cancelPlayback(_ id: UUID) {
        guard let current = playing, current.id == id else { return }
        playing = nil
        node.stop()
        current.done.resume(throwing: CancellationError())
    }

    private func stopPlayback() {
        guard let current = playing else { return }
        playing = nil
        node.stop()
        current.done.resume(throwing: CancellationError())
    }
}

// MARK: - Off the main actor

extension SupertonicEngine {
    /// Owns the synthesiser and runs every call to it on one serial queue,
    /// which is what ONNX Runtime sessions and the style cache need.
    final class Worker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "site.spencersmith.council.supertonic", qos: .userInitiated)
        private let directory: URL
        /// Only touched on `queue`.
        private var synthesizer: SupertonicSynthesizer?

        init(directory: URL) {
            self.directory = directory
        }

        func synthesize(_ text: String, style: String, speed: Float, cancelled: CancelFlag) async throws -> Samples {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    do {
                        if cancelled.isSet { throw CancellationError() }
                        if synthesizer == nil {
                            synthesizer = try SupertonicSynthesizer(directory: directory)
                        }
                        let synthesizer = synthesizer!
                        let samples = try synthesizer.synthesize(text, style: style, speed: speed,
                                                                 isCancelled: { cancelled.isSet })
                        continuation.resume(returning: Samples(samples: samples, sampleRate: synthesizer.sampleRate))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }

        /// Lets the model go from memory once anything queued has finished.
        func unload() async {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    synthesizer = nil
                    continuation.resume()
                }
            }
        }
    }

    final class CancelFlag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool { value.load(ordering: .relaxed) }
        func set() { value.store(true, ordering: .relaxed) }
    }

    /// Resumes a continuation once, whichever comes first: the result or the
    /// caller's cancellation, which may come before the continuation exists.
    final class Once: Sendable {
        private let state = Mutex<(continuation: CheckedContinuation<Samples, any Error>?,
                                   result: Result<Samples, any Error>?, done: Bool)>((nil, nil, false))

        func set(_ continuation: CheckedContinuation<Samples, any Error>) {
            let result = state.withLock { state -> Result<Samples, any Error>? in
                if let result = state.result {
                    state.result = nil
                    state.done = true
                    return result
                }
                state.continuation = continuation
                return nil
            }
            if let result { continuation.resume(with: result) }
        }

        func resume(with result: Result<Samples, any Error>) {
            let continuation = state.withLock { state -> CheckedContinuation<Samples, any Error>? in
                guard !state.done else { return nil }
                if let continuation = state.continuation {
                    state.continuation = nil
                    state.done = true
                    return continuation
                }
                if state.result == nil { state.result = result }
                return nil
            }
            continuation?.resume(with: result)
        }
    }
}
