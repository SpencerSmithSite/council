import CouncilWidgetUI
import Testing
@testable import CouncilCore

/// The widgets carry their own copy of Quiet's accents (CouncilWidgetUI
/// can't link CouncilCore); it must stay the same as the theme's.
@Suite struct WidgetAccentTests {
    @Test func everyAccentMatchesQuiets() {
        #expect(WidgetAccent.allCases.map(\.rawValue) == QuietAccent.allCases.map(\.rawValue))
        for accent in QuietAccent.allCases {
            let widget = WidgetAccent(stored: accent.rawValue)
            #expect(accent.light.argb32 == 0xFF00_0000 | widget.hex.light)
            #expect(accent.dark.argb32 == 0xFF00_0000 | widget.hex.dark)
        }
    }
}
