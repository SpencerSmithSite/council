import CouncilWidgetUI
import SwiftUI
import WidgetKit

// Every widget in every size, on the design's Thursday: morning, then the
// evening after the day was ticked off. Xcode's canvas switches each to dark
// with its Color Scheme variant; CouncilWidgetUI's previews and the snapshot
// tests (CouncilWidgetUITests) draw both schemes side by side.

#Preview("Tracker · small", as: .systemSmall) { TrackerWidget() } timeline: { CouncilEntry.sample() }
#Preview("Tracker · medium", as: .systemMedium) { TrackerWidget() } timeline: { CouncilEntry.sample() }
#Preview("Tracker · large", as: .systemLarge) { TrackerWidget() } timeline: { CouncilEntry.sample() }

#Preview("Today · medium", as: .systemMedium) { TodayWidget() } timeline: {
    CouncilEntry.sample()
    CouncilEntry.sample(evening: true)
}
#Preview("Today · small", as: .systemSmall) { TodayWidget() } timeline: { CouncilEntry.sample() }

#Preview("Morning and Evening", as: .systemMedium) { DevotionalWidget() } timeline: {
    CouncilEntry.sample()
    CouncilEntry.sample(evening: true)
}
#Preview("Continue reading", as: .systemSmall) { ContinueReadingWidget() } timeline: { CouncilEntry.sample() }
#Preview("Church year", as: .systemSmall) { ChurchYearWidget() } timeline: { CouncilEntry.sample() }

#Preview("Catechism · small", as: .systemSmall) { CatechismWidget() } timeline: {
    CouncilEntry.sample()
    CouncilEntry.sample(answered: true)
}
#Preview("Catechism · medium", as: .systemMedium) { CatechismWidget() } timeline: {
    CouncilEntry.sample()
    CouncilEntry.sample(answered: true)
}
#Preview("Verse", as: .systemSmall) { VerseWidget() } timeline: { CouncilEntry.sample() }
#Preview("Quote", as: .systemMedium) { QuoteWidget() } timeline: { CouncilEntry.sample() }

#if os(iOS)
#Preview("Lock Screen · streak ring", as: .accessoryCircular) { TrackerWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · streak", as: .accessoryInline) { TrackerWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · plan ring", as: .accessoryCircular) { TodayWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · today", as: .accessoryRectangular) { TodayWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · verse", as: .accessoryRectangular) { VerseWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · catechism", as: .accessoryRectangular) { CatechismWidget() } timeline: { CouncilEntry.sample() }
#Preview("Lock Screen · evening", as: .accessoryRectangular) { DevotionalWidget() } timeline: {
    CouncilEntry.sample(evening: true)
}
#Preview("Lock Screen · season", as: .accessoryInline) { ChurchYearWidget() } timeline: { CouncilEntry.sample() }
#endif
