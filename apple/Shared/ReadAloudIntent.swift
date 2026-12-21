import AppIntents
import Foundation

/// How the read-aloud control reaches the player: the app sets `handler`
/// as it launches (`AppModel`), and the control's intent, which the system
/// runs in the app's process, calls it. Built into both the app and the
/// widget extension, as an intent a control runs in the app must be.
@MainActor
enum ReadAloudRemote {
    static var handler: ((Bool) async -> Void)?
}

#if os(iOS)
/// Starts or pauses read-aloud from the control in Control Center, on the
/// Lock Screen or on the Action button: an audio intent, so the system runs
/// it in the app, in the background, without bringing the app forward.
struct ToggleReadAloudIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Read Aloud"
    static let description = IntentDescription(
        "Reads aloud what you last had open in Council, or today’s Spurgeon if nothing is open, and pauses it.")

    @Parameter(title: "Reading aloud")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await ReadAloudRemote.handler?(value)
        return .result()
    }
}
#endif
