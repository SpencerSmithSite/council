// Turns a line of text into audio with Supertonic 3's four ONNX models.
// Follows Supertone's reference pipeline (py/helper.py in the Supertonic
// repository, MIT); the Flutter app has the same port
// (lib/src/speech/supertonic_synthesizer.dart).

import Foundation
import OnnxRuntimeBindings

/// Supertonic 3, loaded: four ONNX Runtime sessions, the model's
/// configuration, its character table, and the voice styles read so far.
///
/// Not thread-safe on its own: `SupertonicEngine` keeps one and calls it from
/// one serial queue. Loading costs ~400 MB of memory and a second or so, so
/// the engine loads it on first use and lets it go when reading stops.
final class SupertonicSynthesizer {
    enum Error: Swift.Error, LocalizedError {
        case missingFile(String)
        case badConfig(String)
        case unexpectedOutput(String)

        var errorDescription: String? {
            switch self {
            case .missingFile(let path): "The natural voices are missing \(path). Download them again in Settings."
            case .badConfig(let detail): "The natural voices could not be read (\(detail)). Download them again in Settings."
            case .unexpectedOutput(let detail): "The natural voice failed (\(detail))."
            }
        }
    }

    /// Denoising steps. Supertone's default; fewer is faster and rougher.
    static let steps = 8
    /// The pace Supertone's examples use as natural.
    static let naturalSpeed: Float = 1.05

    let sampleRate: Int
    private let baseChunkSize: Int
    private let chunkCompressFactor: Int
    private let latentDim: Int
    private let indexer: [Int]

    private let durationPredictor: ORTSession
    private let textEncoder: ORTSession
    private let vectorEstimator: ORTSession
    private let vocoder: ORTSession
    private let directory: URL
    private var styles: [String: Style] = [:]

    private struct Style {
        let ttl: ORTValue
        let dp: ORTValue
    }

    /// Loads the model from `directory`, a `LocalModelStore` model directory.
    init(directory: URL) throws {
        self.directory = directory
        let onnx = directory.appending(path: "onnx", directoryHint: .isDirectory)

        let config = try Self.json(onnx.appending(path: "tts.json"))
        guard let config = config as? [String: Any],
              let ae = config["ae"] as? [String: Any],
              let ttl = config["ttl"] as? [String: Any],
              let sampleRate = (ae["sample_rate"] as? NSNumber)?.intValue,
              let baseChunkSize = (ae["base_chunk_size"] as? NSNumber)?.intValue,
              let chunkCompressFactor = (ttl["chunk_compress_factor"] as? NSNumber)?.intValue,
              let latentDim = (ttl["latent_dim"] as? NSNumber)?.intValue
        else { throw Error.badConfig("tts.json") }
        self.sampleRate = sampleRate
        self.baseChunkSize = baseChunkSize
        self.chunkCompressFactor = chunkCompressFactor
        self.latentDim = latentDim

        guard let indexer = try Self.json(onnx.appending(path: "unicode_indexer.json")) as? [NSNumber] else {
            throw Error.badConfig("unicode_indexer.json")
        }
        self.indexer = indexer.map(\.intValue)

        let env = try ORTEnv(loggingLevel: .warning)
        func session(_ name: String) throws -> ORTSession {
            let url = onnx.appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
                throw Error.missingFile("onnx/\(name)")
            }
            let options = try ORTSessionOptions()
            try options.setGraphOptimizationLevel(.all)
            return try ORTSession(env: env, modelPath: url.path(percentEncoded: false), sessionOptions: options)
        }
        durationPredictor = try session("duration_predictor.onnx")
        textEncoder = try session("text_encoder.onnx")
        vectorEstimator = try session("vector_estimator.onnx")
        vocoder = try session("vocoder.onnx")
    }

    /// Mono float samples at `sampleRate` for `text`, said by `style` (a
    /// voice style file's name, as `F1`) at `speed` (`naturalSpeed` is
    /// natural pace).
    ///
    /// `isCancelled` is checked between denoising steps, so a line nobody
    /// wants any more stops costing time.
    func synthesize(_ text: String, style name: String, speed: Float,
                    isCancelled: () -> Bool = { false }) throws -> [Float] {
        try autoreleasepool {
            let style = try loadStyle(name)
            let ids = Self.textIDs(Self.preprocess(text), indexer: indexer)
            let n = ids.count
            let textIDs = try Self.tensor(ids.map(Int64.init), elementType: .int64, shape: [1, NSNumber(value: n)])
            let textMask = try Self.tensor([Float](repeating: 1, count: n), elementType: .float, shape: [1, 1, NSNumber(value: n)])

            // How long the line lasts, in seconds.
            let durationOut = try run(durationPredictor, ["text_ids": textIDs, "style_dp": style.dp,
                                                          "text_mask": textMask])
            guard let seconds = try Self.floats(durationOut).first, seconds.isFinite, seconds > 0 else {
                throw Error.unexpectedOutput("no duration")
            }
            let duration = seconds / speed

            let textEmbedding = try run(textEncoder, ["text_ids": textIDs, "style_ttl": style.ttl,
                                                      "text_mask": textMask])

            // Noise in the latent space, as long as the line, then denoised.
            let wavLength = Int(duration * Float(sampleRate))
            let chunk = baseChunkSize * chunkCompressFactor
            let latentLength = max(1, (wavLength + chunk - 1) / chunk)
            let channels = latentDim * chunkCompressFactor
            var latent = Self.gaussian(count: channels * latentLength)
            let latentMask = try Self.tensor([Float](repeating: 1, count: latentLength), elementType: .float,
                                             shape: [1, 1, NSNumber(value: latentLength)])
            let latentShape: [NSNumber] = [1, NSNumber(value: channels), NSNumber(value: latentLength)]
            let totalStep = try Self.tensor([Float(Self.steps)], elementType: .float, shape: [1])

            for step in 0..<Self.steps {
                if isCancelled() { throw CancellationError() }
                let out = try run(vectorEstimator, [
                    "noisy_latent": try Self.tensor(latent, elementType: .float, shape: latentShape),
                    "text_emb": textEmbedding,
                    "style_ttl": style.ttl,
                    "text_mask": textMask,
                    "latent_mask": latentMask,
                    "current_step": try Self.tensor([Float(step)], elementType: .float, shape: [1]),
                    "total_step": totalStep,
                ])
                latent = try Self.floats(out)
                guard latent.count == channels * latentLength else {
                    throw Error.unexpectedOutput("latent of \(latent.count)")
                }
            }
            if isCancelled() { throw CancellationError() }

            let wav = try Self.floats(run(vocoder, ["latent": try Self.tensor(latent, elementType: .float,
                                                                               shape: latentShape)]))
            // The vocoder pads to whole chunks; keep what the line lasts.
            return Array(wav.prefix(max(0, wavLength)))
        }
    }

    // MARK: - Steps

    private func run(_ session: ORTSession, _ inputs: [String: ORTValue]) throws -> ORTValue {
        guard let name = try session.outputNames().first else { throw Error.unexpectedOutput("no outputs") }
        let outputs = try session.run(withInputs: inputs, outputNames: [name], runOptions: nil)
        guard let value = outputs[name] else { throw Error.unexpectedOutput("no \(name)") }
        return value
    }

    private func loadStyle(_ name: String) throws -> Style {
        if let style = styles[name] { return style }
        let url = directory.appending(path: "voice_styles/\(name).json")
        guard let json = try Self.json(url) as? [String: Any] else { throw Error.badConfig("\(name).json") }
        func tensor(_ key: String) throws -> ORTValue {
            guard let entry = json[key] as? [String: Any],
                  let dims = entry["dims"] as? [NSNumber],
                  let data = entry["data"]
            else { throw Error.badConfig("\(name).json \(key)") }
            var values: [Float] = []
            Self.flatten(data, into: &values)
            guard values.count == dims.reduce(1, { $0 * $1.intValue }) else {
                throw Error.badConfig("\(name).json \(key) size")
            }
            return try Self.tensor(values, elementType: .float, shape: dims)
        }
        let style = Style(ttl: try tensor("style_ttl"), dp: try tensor("style_dp"))
        styles[name] = style
        return style
    }

    // MARK: - Text

    /// Supertone's `_preprocess_text` for English: decomposed, symbols the
    /// model doesn't know turned into ones it does, closed with a full stop,
    /// and tagged with the language.
    static func preprocess(_ text: String, language: String = "en") -> String {
        var text = text.decomposedStringWithCompatibilityMapping
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !isEmoji($0) }))
        let replacements: [(String, String)] = [
            ("–", "-"), ("‑", "-"), ("—", "-"), ("_", " "),
            ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"),
            ("´", "'"), ("`", "'"), ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "),
            ("→", " "), ("←", " "),
        ]
        for (from, to) in replacements { text = text.replacingOccurrences(of: from, with: to) }
        for symbol in ["♥", "☆", "♡", "©", "\\"] { text = text.replacingOccurrences(of: symbol, with: "") }
        text = text.replacingOccurrences(of: "@", with: " at ")
            .replacingOccurrences(of: "e.g.,", with: "for example, ")
            .replacingOccurrences(of: "i.e.,", with: "that is, ")
        for mark in [",", ".", "!", "?", ";", ":", "'"] {
            text = text.replacingOccurrences(of: " " + mark, with: mark)
        }
        while text.contains("\"\"") { text = text.replacingOccurrences(of: "\"\"", with: "\"") }
        while text.contains("''") { text = text.replacingOccurrences(of: "''", with: "'") }
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if let last = text.unicodeScalars.last, !".!?;:,'\")]}…。」』】〉》›»".unicodeScalars.contains(last) {
            text += "."
        } else if text.isEmpty {
            text = "."
        }
        return "<\(language)>\(text)</\(language)>"
    }

    private static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1F600...0x1F64F, 0x1F300...0x1F5FF, 0x1F680...0x1F6FF, 0x1F700...0x1F77F, 0x1F780...0x1F7FF,
             0x1F800...0x1F8FF, 0x1F900...0x1F9FF, 0x1FA00...0x1FA6F, 0x1FA70...0x1FAFF, 0x2600...0x26FF,
             0x2700...0x27BF, 0x1F1E6...0x1F1FF:
            true
        default:
            false
        }
    }

    /// The model's id for each character; 0 for one it has no id for.
    static func textIDs(_ text: String, indexer: [Int]) -> [Int] {
        text.unicodeScalars.map { scalar in
            let code = Int(scalar.value)
            return indexer.indices.contains(code) ? max(0, indexer[code]) : 0
        }
    }

    // MARK: - Helpers

    private static func json(_ url: URL) throws -> Any {
        guard let data = try? Data(contentsOf: url) else {
            throw Error.missingFile(url.pathComponents.suffix(2).joined(separator: "/"))
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    private static func flatten(_ value: Any, into values: inout [Float]) {
        if let array = value as? [Any] {
            for element in array { flatten(element, into: &values) }
        } else if let number = value as? NSNumber {
            values.append(number.floatValue)
        }
    }

    private static func tensor<T>(_ values: [T], elementType: ORTTensorElementDataType,
                                  shape: [NSNumber]) throws -> ORTValue {
        let data = values.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress!, length: $0.count) }
        return try ORTValue(tensorData: data, elementType: elementType, shape: shape)
    }

    private static func floats(_ value: ORTValue) throws -> [Float] {
        let info = try value.tensorTypeAndShapeInfo()
        guard info.elementType == .float else { throw Error.unexpectedOutput("element type \(info.elementType.rawValue)") }
        let data = try value.tensorData()
        return withExtendedLifetime(value) {
            Array(UnsafeRawBufferPointer(start: data.bytes, count: data.length).assumingMemoryBound(to: Float.self))
        }
    }

    /// Standard normal noise (Box–Muller).
    static func gaussian(count: Int) -> [Float] {
        var generator = SystemRandomNumberGenerator()
        var values = [Float]()
        values.reserveCapacity(count + 1)
        while values.count < count {
            let u1 = max(Double.leastNonzeroMagnitude, Double.random(in: 0..<1, using: &generator))
            let u2 = Double.random(in: 0..<1, using: &generator)
            let r = (-2 * Foundation.log(u1)).squareRoot()
            values.append(Float(r * cos(2 * .pi * u2)))
            values.append(Float(r * sin(2 * .pi * u2)))
        }
        return Array(values.prefix(count))
    }
}
