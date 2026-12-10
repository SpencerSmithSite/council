#if os(iOS)
import UIKit

/// The iPad menu bar's one change to what UIKit builds: no Edit ▸ Find.
///
/// UIKit's stock Find submenu claims ⌘F (with ⌥⌘F, ⌘G, ⇧⌘G and ⌘E), so
/// beside Edit ▸ Search the Library the menu bar would list two ⌘F items.
/// Nothing in the app finds in text (no `.findNavigator`, no find
/// interaction on a text view), so the submenu only ever did nothing. (Why
/// ⌘F didn't reach Search the Library at first is in `CouncilCommands`:
/// where it was placed, not this.) The Mac keeps its Find menu, which
/// AppKit's text views use.
final class CouncilAppDelegate: UIResponder, UIApplicationDelegate {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builder.remove(menu: .find)
    }
}
#endif
