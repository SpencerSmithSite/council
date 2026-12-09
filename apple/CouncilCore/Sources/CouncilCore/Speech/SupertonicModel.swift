// Supertonic 3, the on-device voice model: which files, from where, and
// where they are kept. The Flutter app pins the same files
// (lib/src/speech/supertonic_model.dart).

import Foundation

/// Supertonic 3, by Supertone: a 99M-parameter text-to-speech model that
/// reads raw text (no phonemiser, so nothing GPL comes with it) in 31
/// languages, with ten voices.
///
/// Fetched from Hugging Face at a pinned commit, through `LocalModelStore`,
/// which checks every file's size and SHA-256 before the model counts as
/// installed. The repository was archived by Supertone in 2026, so the pin
/// also guards against it changing hands.
///
/// The weights are under the OpenRAIL-M licence (its use restrictions travel
/// with the model, so the licence is downloaded with it and shown in
/// Settings); Supertone's example code, which `SupertonicSynthesizer`
/// follows, is MIT.
public enum SupertonicModel {
    /// The store's catalogue entry. Only `id`, `name`, `repository`,
    /// `revision` and `files` mean anything to a speech model; the rest are
    /// the language-model fields `LocalModel` requires, filled in plainly.
    public static let model = LocalModel(
        id: "supertonic-3",
        name: "Supertonic natural voices",
        repository: "supertone-oss-archive/supertonic-3",
        revision: "aafc6e32416a594460b32413efc49d7fe4ce6d46",
        files: files,
        ramMB: 500,
        minDeviceRAMMB: 0,
        minPhoneRAMMB: 0,
        maxTokens: 0,
        contextBudgetChars: 0,
        thinksByDefault: false,
        note: "Ten natural voices that run on this device, with no account or internet once downloaded.")

    /// The ten voice styles, in the repository's order. The names are
    /// Council's: Supertone numbers them F1–F5 and M1–M5.
    public static let voices: [(file: String, name: String)] = [
        ("F1", "Ada"), ("F2", "Beatrice"), ("F3", "Clara"), ("F4", "Dorothy"), ("F5", "Eleanor"),
        ("M1", "Alfred"), ("M2", "Bernard"), ("M3", "Cedric"), ("M4", "Desmond"), ("M5", "Edmund"),
    ]

    /// Where the licence is, relative to the model directory.
    public static let licensePath = "LICENSE"
    public static let licenseURL = URL(string: "https://huggingface.co/supertone-oss-archive/supertonic-3/blob/aafc6e32416a594460b32413efc49d7fe4ce6d46/LICENSE")!

    /// Sizes and SHA-256 from the pinned commit. The four ONNX files are
    /// LFS objects, whose ids are their SHA-256; the JSON files and the
    /// licence were hashed from the same commit.
    static let files: [LocalModelFile] = [
        .init(path: "LICENSE", bytes: 15_007,
              sha256: "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f"),
        .init(path: "onnx/tts.json", bytes: 8_253,
              sha256: "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        .init(path: "onnx/unicode_indexer.json", bytes: 277_676,
              sha256: "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        .init(path: "onnx/duration_predictor.onnx", bytes: 3_700_147,
              sha256: "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        .init(path: "onnx/text_encoder.onnx", bytes: 36_416_150,
              sha256: "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        .init(path: "onnx/vector_estimator.onnx", bytes: 256_534_781,
              sha256: "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
        .init(path: "onnx/vocoder.onnx", bytes: 101_424_195,
              sha256: "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
        .init(path: "voice_styles/F1.json", bytes: 292_046,
              sha256: "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
        .init(path: "voice_styles/F2.json", bytes: 292_423,
              sha256: "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
        .init(path: "voice_styles/F3.json", bytes: 290_794,
              sha256: "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
        .init(path: "voice_styles/F4.json", bytes: 291_808,
              sha256: "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
        .init(path: "voice_styles/F5.json", bytes: 291_479,
              sha256: "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
        .init(path: "voice_styles/M1.json", bytes: 291_748,
              sha256: "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        .init(path: "voice_styles/M2.json", bytes: 292_055,
              sha256: "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        .init(path: "voice_styles/M3.json", bytes: 290_198,
              sha256: "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        .init(path: "voice_styles/M4.json", bytes: 291_522,
              sha256: "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        .init(path: "voice_styles/M5.json", bytes: 291_469,
              sha256: "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
    ]

    /// `SpeechModels` in Application Support, beside `MLXModels`, and like
    /// it excluded from backups by the store.
    public static func defaultRoot(bundleIdentifier: String? = Bundle.main.bundleIdentifier) throws -> URL {
        try LocalModelStore.defaultRoot(bundleIdentifier: bundleIdentifier)
            .deletingLastPathComponent()
            .appending(path: "SpeechModels", directoryHint: .isDirectory)
    }
}
