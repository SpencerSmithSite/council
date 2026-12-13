// What a Council account can be paid for: the subscriptions and tips the
// App Store sells, and what each one turns on. The server's own list is
// backend/src/config.ts (`PLANS`, `PRODUCTS`); the product ids here must be
// the same strings, because the server finds a purchase's plan by its id.
//
// Prices are deliberately not here. The App Store sets them per country and
// `Product.displayPrice` reads them back in the reader's own currency, so a
// price written in the app would be wrong somewhere, and out of date the day
// it changed in App Store Connect.

import Foundation

/// Whether Council's own services can be bought and used yet.
///
/// Council AI and Council Sync are built but not launched: the server isn't
/// deployed and the App Store products don't exist. Until they do, the app
/// shows the plans and marks them "Coming Soon", and every action that would
/// buy, sign in or send anything stays disabled. Launching is setting
/// `serviceURL` to the deployed server.
public enum CouncilServices {
    /// The deployed server (backend/), or nil before launch.
    public static let serviceURL: URL? = nil

    /// True once the server is deployed: purchases, sign-in and sync go live.
    public static var isLaunched: Bool { serviceURL != nil }
}

/// How often a subscription renews.
public enum BillingPeriod: String, CaseIterable, Sendable, Identifiable {
    case monthly
    case yearly

    public var id: String { rawValue }
}

/// One subscription in the "Council" subscription group, in the order the
/// plans are offered. A reader holds at most one: the group's levels let
/// them move between them, as the App Store does for any group.
public enum CouncilPlan: String, CaseIterable, Sendable, Identifiable {
    /// Council AI and Council Sync together, for less than the two apart.
    case both
    /// Questions answered by Council's own AI: no model to download, no key.
    case ai
    /// Notes, highlights, bookmarks, reading plans and Ask history on every
    /// device the reader signs in on.
    case sync
    /// Nothing extra: for a reader who wants to keep Council going.
    case supporter

    public var id: String { rawValue }

    /// Whether the plan answers questions with Council AI.
    public var includesAI: Bool { self == .ai || self == .both }

    /// Whether the plan syncs the reader's notes and history.
    public var includesSync: Bool { self == .sync || self == .both }

    /// The App Store product id for this plan, billed every `period`:
    /// `site.spencersmith.council.ai.monthly` and so on.
    public func productID(_ period: BillingPeriod) -> String {
        "site.spencersmith.council.\(rawValue).\(period.rawValue)"
    }

    /// Every subscription product id, for loading them from the App Store.
    public static var allProductIDs: [String] {
        allCases.flatMap { plan in BillingPeriod.allCases.map(plan.productID) }
    }

    /// The plan and period a product id names, or nil for anything else.
    public init?(productID: String) {
        let prefix = "site.spencersmith.council."
        guard productID.hasPrefix(prefix) else { return nil }
        let parts = productID.dropFirst(prefix.count).split(separator: ".")
        guard parts.count == 2,
              let plan = CouncilPlan(rawValue: String(parts[0])),
              BillingPeriod(rawValue: String(parts[1])) != nil
        else { return nil }
        self = plan
    }

    /// Whether the App Store offers a free week to someone who has never
    /// subscribed in the group. Only the plans with Council AI have one:
    /// the trial is how a reader finds out whether its answers are worth
    /// paying for, and Sync is easier to judge without one.
    public var hasFreeTrial: Bool { includesAI }
}

/// A one-off gift, a consumable in App Store Connect. It buys nothing and
/// the server never hears of it.
public enum CouncilTip: String, CaseIterable, Sendable, Identifiable {
    case small
    case medium
    case large

    public var id: String { rawValue }

    /// `site.spencersmith.council.tip.small` and so on.
    public var productID: String { "site.spencersmith.council.tip.\(rawValue)" }

    public static var allProductIDs: [String] { allCases.map(\.productID) }
}
