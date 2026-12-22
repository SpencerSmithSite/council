// Supertonic's natural voices: downloading the model, making each line's
// audio off the main actor, and playing it.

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
    /// Called before the model is deleted, so the player can stop asking it
    /// for lines.
    @ObservationIgnored var onRemoving: (() -> Void)?

    public var model: LocalModel { SupertonicModel.model }

    @ObservationIgnored private let store: LocalModelStore?
    @ObservationIgnored private let worker: Worker?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    // Lines being made or made, newest last; at most `cacheLimit`.
    @ObservationIgnored private var lines: [Line] = []
    private static let cacheLimit = 3
    @ObservationIgnored private var releaseTask: Task<Void, Never>?

    @ObservationIgnored private let player = PCMPlayer()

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
        let samples: Samples
        do {
            samples = try await awaitCancellable(line.task)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A line that failed is made afresh next time.
            lines.removeAll { $0 === line }
            throw error
        }
        try Task.checkCancellation()
        try await player.play(samples.samples, sampleRate: samples.sampleRate, tempo: Self.tempo(rate))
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
        onRemoving?()
        player.stop()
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
        // One made ahead that failed is let go of at once, so that it is made
        // afresh when its turn comes.
        Task { [weak self] in
            if case .failure = await task.result { self?.lines.removeAll { $0 === line } }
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
            guard !Task.isCancelled, let self, !self.player.isPlaying else { return }
            self.lines.forEach { $0.cancel() }
            self.lines = []
            self.player.release()
            await self.worker?.unload()
        }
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
}
