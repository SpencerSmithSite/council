// Plays a line of audio that an engine made itself: Supertonic's on the
// device, or a cloud provider's.

import AVFoundation
import Foundation

/// Plays mono float samples, one line at a time, through AVAudioEngine.
///
/// `tempo` speeds a line up without changing its pitch, for the part of a
/// reading speed the voice itself can't reach.
@MainActor
final class PCMPlayer {
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let tempo = AVAudioUnitTimePitch()
    private var format: AVAudioFormat?
    private var playing: (id: UUID, done: CheckedContinuation<Void, any Error>)?
    private var configurationObserver: (any NSObjectProtocol)?

    /// A breath after each line, as a reader takes, in seconds.
    static let pause = 0.12

    var isPlaying: Bool { playing != nil }

    /// Plays `samples` and returns once they have been heard. Cancelling the
    /// calling task stops them at once and throws `CancellationError`.
    func play(_ samples: [Float], sampleRate: Int, tempo rate: Float) async throws {
        guard !samples.isEmpty else { return }
        let format = try prepare(sampleRate: sampleRate)
        let pause = Int(Double(sampleRate) * Self.pause)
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
            Task { @MainActor in self.cancel(id) }
        }
    }

    /// Stops whatever is playing.
    func stop() {
        guard let current = playing else { return }
        playing = nil
        node.stop()
        current.done.resume(throwing: CancellationError())
    }

    /// Stops the audio engine until the next line, to save power.
    func release() {
        stop()
        audio.stop()
    }

    private func prepare(sampleRate: Int) throws -> AVAudioFormat {
        if format?.sampleRate != Double(sampleRate) {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1) else {
                throw PCMPlayerError.noFormat(sampleRate)
            }
            if self.format == nil {
                audio.attach(node)
                audio.attach(tempo)
                configurationObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main
                ) { [weak self] _ in
                    // Headphones unplugged, a call: the engine has stopped.
                    // The line ends; the next starts the engine again.
                    MainActor.assumeIsolated { self?.interrupted() }
                }
            } else {
                stop()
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

    private func interrupted() {
        guard let current = playing else { return }
        playing = nil
        current.done.resume()
    }

    private func cancel(_ id: UUID) {
        guard let current = playing, current.id == id else { return }
        playing = nil
        node.stop()
        current.done.resume(throwing: CancellationError())
    }
}

enum PCMPlayerError: LocalizedError {
    case noFormat(Int)

    var errorDescription: String? {
        switch self {
        case .noFormat(let rate): "This device can't play audio at \(rate) Hz."
        }
    }
}

/// Decoding the audio that cloud voices send.
enum PCMAudio {
    /// Samples from 16-bit little-endian PCM, the first channel of
    /// `channels`.
    static func samples(int16 data: Data, channels: Int = 1) -> [Float] {
        let stride = max(1, channels) * 2
        let count = data.count / stride
        var out = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let value = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * stride, as: Int16.self))
                out[i] = Float(value) / 32_768
            }
        }
        return out
    }

    /// Samples and sample rate from a WAV file of 16-bit PCM, or nil if
    /// `data` isn't one.
    static func wav(_ data: Data) -> (samples: [Float], sampleRate: Int)? {
        guard data.count >= 12, data.prefix(4) == Data("RIFF".utf8),
              data.subdata(in: 8..<12) == Data("WAVE".utf8)
        else { return nil }
        var offset = 12
        var sampleRate = 0
        var channels = 1
        var bits = 16
        func uint32(_ at: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        }
        func uint16(_ at: Int) -> Int {
            data.withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt16.self))) }
        }
        while offset + 8 <= data.count {
            let id = String(decoding: data.subdata(in: offset..<offset + 4), as: UTF8.self)
            var size = uint32(offset + 4)
            let body = offset + 8
            if id == "fmt ", body + 16 <= data.count {
                channels = uint16(body + 2)
                sampleRate = uint32(body + 4)
                bits = uint16(body + 14)
            } else if id == "data" {
                // Streamed WAVs may give a placeholder size: read to the end.
                if size == 0 || size == 0xFFFF_FFFF || body + size > data.count { size = data.count - body }
                guard bits == 16, sampleRate > 0 else { return nil }
                return (samples(int16: data.subdata(in: body..<body + size), channels: channels), sampleRate)
            }
            offset = body + size + (size & 1)
        }
        return nil
    }

    /// 16-bit mono WAV, for the cache.
    static func wavData(_ samples: [Float], sampleRate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(bytes))
        for sample in samples {
            append(Int16((max(-1, min(1, sample)) * 32_767).rounded()))
        }
        return data
    }
}
