import Foundation

/// Where a tap on a widget opens the app: a `council://` link the widget
/// carries and the app's windows act on (`RootView`).
public enum WidgetLink: Hashable, Sendable {
    /// Home, as it is.
    case home
    /// Home, at a reading plan.
    case plan(id: String)
    /// Every day of a reading plan.
    case planDays(id: String)
    /// A work in the reader: at `unitID`'s section, or where the reader last
    /// left it when nil.
    case reader(sourceID: Int, title: String, unitID: Int?)
    /// Home, with today's catechism answer showing: the Lock Screen can't
    /// show it in place.
    case catechismAnswer
    /// The devotional for the hour, in full: the reader when Spurgeon's
    /// collection is installed, Home otherwise.
    case devotional

    public static let scheme = "council"
    static let host = "open"

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = Self.host
        switch self {
        case .home:
            parts.path = "/home"
        case .plan(let id):
            parts.path = "/plan"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        case .planDays(let id):
            parts.path = "/plan-days"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        case .reader(let sourceID, let title, let unitID):
            parts.path = "/reader"
            parts.queryItems = [URLQueryItem(name: "source", value: String(sourceID)),
                                URLQueryItem(name: "title", value: title)]
                + (unitID.map { [URLQueryItem(name: "unit", value: String($0))] } ?? [])
        case .catechismAnswer:
            parts.path = "/catechism-answer"
        case .devotional:
            parts.path = "/devotional"
        }
        return parts.url ?? URL(string: "council://open/home")!
    }

    public init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == Self.scheme, parts.host == Self.host
        else { return nil }
        func value(_ name: String) -> String? {
            parts.queryItems?.first { $0.name == name }?.value
        }
        switch parts.path {
        case "/home": self = .home
        case "/plan":
            guard let id = value("id") else { return nil }
            self = .plan(id: id)
        case "/plan-days":
            guard let id = value("id") else { return nil }
            self = .planDays(id: id)
        case "/reader":
            guard let source = value("source").flatMap(Int.init), let title = value("title") else { return nil }
            self = .reader(sourceID: source, title: title, unitID: value("unit").flatMap(Int.init))
        case "/catechism-answer": self = .catechismAnswer
        case "/devotional": self = .devotional
        default: return nil
        }
    }
}

/// The widgets' kinds, shared by the extension that declares them and the
/// app that asks for them to be drawn again.
public enum WidgetKinds {
    public static let tracker = "site.spencersmith.council.tracker"
    public static let today = "site.spencersmith.council.today"
    public static let devotional = "site.spencersmith.council.devotional"
    public static let continueReading = "site.spencersmith.council.continue"
    public static let churchYear = "site.spencersmith.council.church-year"
    public static let catechism = "site.spencersmith.council.catechism"
    public static let verse = "site.spencersmith.council.verse"
    public static let quote = "site.spencersmith.council.quote"
    public static let readAloudControl = "site.spencersmith.council.read-aloud"
}
