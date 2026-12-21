#if os(iOS)
import AppIntents
import CouncilShared
import CouncilWidgetUI
import SwiftUI
import WidgetKit

/// Read-aloud as a control, for Control Center, the Lock Screen and the
/// Action button: a tap reads aloud whatever was last open (today's
/// Spurgeon if nothing was), another pauses. The wide size fills with the
/// accent and names the passage while it plays.
struct ReadAloudControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.readAloudControl, provider: ReadAloudValue()) { state in
            ControlWidgetToggle("Read Aloud", isOn: state.playing, action: ToggleReadAloudIntent()) { playing in
                Label(playing ? (state.title ?? "Reading aloud") : "Read Aloud",
                      systemImage: playing ? "pause.fill" : "speaker.wave.2.fill")
            }
            .tint(Color(hex: WidgetAccent(stored: WidgetMirror.load().accent).hex.dark))
        }
        .displayName("Read Aloud")
        .description("Reads aloud what you last had open in Council, or today’s Spurgeon.")
    }
}

/// What read-aloud is doing, as the app last wrote it.
struct ReadAloudValue: ControlValueProvider {
    var previewValue: WidgetFlags.ReadAloud { WidgetFlags.ReadAloud(playing: false, title: nil) }

    func currentValue() async throws -> WidgetFlags.ReadAloud {
        WidgetFlags.readAloud()
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}
#endif
