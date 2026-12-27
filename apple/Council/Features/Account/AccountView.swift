import CouncilCore
import StoreKit
import SwiftUI

// Council AI and Council Sync: the plans, as the reader will buy them, shown
// before they can be. The server (backend/) is built but not deployed and
// the App Store products don't exist yet, so everything that would buy, sign
// in or restore is disabled and the page says "Coming Soon"
// (`CouncilServices.isLaunched`). The plans and what each includes are real,
// so the page is the one that ships; launch fills in the prices and turns the
// buttons on.
//
// Reached from Settings ("Council AI & Sync", first) and from AI Backend,
// where Council AI sits under the choices it will join.

/// Settings' first section: the way to the plans.
struct AccountSettingsSection: View {
    var body: some View {
        Section {
            NavigationLink {
                AccountView()
            } label: {
                HStack(spacing: QuietSpace.s) {
                    Label("Council AI & Sync", systemImage: "sparkles")
                    Spacer(minLength: 0)
                    if !CouncilServices.isLaunched {
                        ComingSoonBadge()
                    }
                }
            }
        } header: {
            Text("Account")
        }
        .councilListRow()
    }
}

/// Council AI in AI Backend, under the choices: a row like theirs that opens
/// the plans, since it can't be chosen until it can be bought.
struct CouncilAIChoiceRow: View {
    @Environment(\.councilPalette) private var palette

    var body: some View {
        NavigationLink {
            AccountView(focus: .ai)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: "sparkles")
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: QuietSpace.s) {
                        Text("Council AI")
                            .foregroundStyle(palette.text)
                        if !CouncilServices.isLaunched {
                            ComingSoonBadge()
                        }
                    }
                    Text("Answers from Claude, run by Council. No key, no server and no download.")
                        .font(.councilStyle(.subheadline))
                        .foregroundStyle(palette.secondaryLabel)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
    }
}

/// "Coming Soon", in the accent, on a faint wash of it.
struct ComingSoonBadge: View {
    @Environment(\.councilPalette) private var palette

    var body: some View {
        Text("Coming Soon")
            .font(.councilStyle(.caption).weight(.semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, QuietSpace.s)
            .padding(.vertical, QuietSpace.xxs)
            .background(palette.accent.opacity(0.12), in: .capsule)
            .fixedSize()
    }
}

/// The plans page: the four subscriptions as glass cards to choose between,
/// monthly or yearly, then the purchase, sign-in and restore, and tips.
struct AccountView: View {
    @Environment(\.councilPalette) private var palette
    @State private var period: BillingPeriod = .yearly
    @State private var selected: CouncilPlan
    /// The App Store's products by id, for their prices in the reader's
    /// currency. Empty before launch, when there are none to load.
    @State private var products: [String: Product] = [:]

    /// Buying, signing in and restoring go live with launch.
    private var live: Bool { CouncilServices.isLaunched }

    init(focus: CouncilPlan = .both) {
        _selected = State(initialValue: focus)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: QuietSpace.xl) {
                header
                periodPicker
                plans
                purchase
                tips
                legal
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, QuietSpace.l)
            .padding(.vertical, QuietSpace.xl)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Council AI & Sync")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .councilScreenBackground(grouped: true)
        .task { await loadProducts() }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: QuietSpace.m) {
            Image(systemName: "sparkles")
                .font(.system(size: 38 * Font.councilScale, weight: .light))
                .foregroundStyle(palette.accent)
                .frame(width: 84, height: 84)
                .glassEffect(.regular.tint(palette.accent.opacity(0.12)), in: .circle)
                .accessibilityHidden(true)
            Text("Council AI & Sync")
                .font(.councilDisplay(size: 34, relativeTo: .largeTitle))
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
            Text("Ask without a key or a download, and keep your notes on every device.")
                .font(.quietSecondary)
                .foregroundStyle(palette.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !live {
                ComingSoonBadge()
            }
        }
        .padding(.top, QuietSpace.s)
    }

    private var periodPicker: some View {
        Picker("Billing", selection: $period) {
            Text("Monthly").tag(BillingPeriod.monthly)
            Text("Yearly").tag(BillingPeriod.yearly)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 280)
    }

    // MARK: - Plans

    private var plans: some View {
        GlassEffectContainer(spacing: QuietSpace.m) {
            VStack(spacing: QuietSpace.m) {
                ForEach(CouncilPlan.allCases) { plan in
                    PlanCard(plan: plan, period: period,
                             product: products[plan.productID(period)],
                             selected: plan == selected) {
                        withAnimation(.snappy) { selected = plan }
                    }
                }
            }
        }
    }

    // MARK: - Purchase

    private var purchase: some View {
        VStack(spacing: QuietSpace.m) {
            Button {
                // StoreKit's purchase, then `AccountClient.linkPurchase`,
                // arrive with launch. A Sandbox purchase has to send the app
                // transaction too, or Apple's reviewers can't buy.
            } label: {
                Text(live ? purchaseTitle : String(localized: "Coming Soon"))
                    .font(.councilStyle(.headline))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, QuietSpace.xs)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(true)

            GlassEffectContainer(spacing: QuietSpace.s) {
                HStack(spacing: QuietSpace.s) {
                    Button("Sign In", systemImage: "person.crop.circle") {}
                    Button("Restore Purchases", systemImage: "arrow.clockwise") {}
                }
                .buttonStyle(.glass)
                .disabled(true)
            }
        }
    }

    /// "Start Free Week" for a plan with a trial, else "Subscribe".
    private var purchaseTitle: String {
        selected.hasFreeTrial ? String(localized: "Start Free Week") : String(localized: "Subscribe")
    }

    // MARK: - Tips

    private var tips: some View {
        VStack(spacing: QuietSpace.m) {
            QuietLabel("Leave a Tip")
            Text("A one-time gift. It unlocks nothing and helps keep Council going.")
                .font(.quietSecondary)
                .foregroundStyle(palette.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            GlassEffectContainer(spacing: QuietSpace.s) {
                HStack(spacing: QuietSpace.s) {
                    ForEach(CouncilTip.allCases) { tip in
                        Button {} label: {
                            VStack(spacing: QuietSpace.xs) {
                                Image(systemName: tip.symbol)
                                    .font(.councilStyle(.title3))
                                    .accessibilityHidden(true)
                                Text(products[tip.productID]?.displayPrice ?? tip.title)
                                    .font(.quietMeta)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, QuietSpace.xs)
                        }
                        .accessibilityLabel(tip.title)
                    }
                }
                .buttonStyle(.glass)
                .disabled(!live)
            }
        }
        .padding(.top, QuietSpace.s)
    }

    // MARK: - Legal

    /// The links App Review asks for on any page that sells a subscription
    /// (guideline 3.1.2): the privacy policy and the terms, here Apple's
    /// standard licence.
    private var legal: some View {
        HStack(spacing: QuietSpace.l) {
            Link("Privacy Policy", destination: Self.privacyURL)
            Link("Terms of Use", destination: Self.termsURL)
        }
        .font(.quietMeta)
        .councilLink()
    }

    static let privacyURL = URL(string: "https://www.spencersmith.site/council/privacy.html")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    // MARK: - Products

    /// The App Store's prices, once there is anything to sell. A failure
    /// leaves the cards without prices rather than saying so: the purchase
    /// itself reports what went wrong.
    private func loadProducts() async {
        guard live else { return }
        let ids = CouncilPlan.allProductIDs + CouncilTip.allProductIDs
        guard let found = try? await Product.products(for: ids) else { return }
        products = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// One plan: its name, price, what it includes, and whether it is chosen.
/// Glass, as the controls on the page are: the card is something to press.
private struct PlanCard: View {
    @Environment(\.councilPalette) private var palette
    let plan: CouncilPlan
    let period: BillingPeriod
    let product: Product?
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: QuietSpace.m) {
                Image(systemName: plan.symbol)
                    .font(.councilStyle(.title3))
                    .foregroundStyle(palette.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: QuietSpace.s) {
                    HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                        Text(plan.title)
                            .font(.quietRowTitle)
                            .foregroundStyle(palette.text)
                        Spacer(minLength: 0)
                        if let price {
                            Text(price)
                                .font(.quietSecondary.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.text)
                        }
                    }
                    VStack(alignment: .leading, spacing: QuietSpace.xs) {
                        ForEach(plan.features, id: \.self) { feature in
                            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                                Image(systemName: "checkmark")
                                    .font(.quietMeta.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .accessibilityHidden(true)
                                Text(feature)
                                    .font(.quietSecondary)
                                    .foregroundStyle(palette.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if plan.hasFreeTrial {
                        Text("First week free")
                            .font(.quietMeta.weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.councilStyle(.title3))
                    .foregroundStyle(selected ? palette.accent : palette.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(QuietSpace.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.quietPanel)
        }
        .buttonStyle(.plain)
        .glassEffect(selected ? Glass.regular.tint(palette.accent.opacity(0.14)).interactive()
                              : Glass.regular.interactive(),
                     in: .quietPanel)
        .overlay {
            RoundedRectangle.quietPanel
                .strokeBorder(palette.accent.opacity(selected ? 0.8 : 0), lineWidth: 1.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// "$4.99 a month", from the App Store; nil until it has one.
    private var price: String? {
        guard let product else { return nil }
        return period == .monthly
            ? String(localized: "\(product.displayPrice) a month")
            : String(localized: "\(product.displayPrice) a year")
    }
}

private extension CouncilPlan {
    var title: String {
        switch self {
        case .both: String(localized: "Council AI + Sync")
        case .ai: String(localized: "Council AI")
        case .sync: String(localized: "Council Sync")
        case .supporter: String(localized: "Supporter")
        }
    }

    var symbol: String {
        switch self {
        case .both: "square.stack.3d.up"
        case .ai: "sparkles"
        case .sync: "arrow.triangle.2.circlepath"
        case .supporter: "heart"
        }
    }

    var features: [String] {
        switch self {
        case .both:
            [String(localized: "Everything in Council AI and Council Sync"),
             String(localized: "Less than the two on their own")]
        case .ai:
            [String(localized: "Ask without a key, a server or a download"),
             String(localized: "Answers from Claude by Anthropic, quoting the library"),
             String(localized: "A generous monthly allowance")]
        case .sync:
            [String(localized: "Notes, highlights and bookmarks on every device"),
             String(localized: "Reading plans and Ask history too"),
             String(localized: "iPhone, iPad, Mac, Windows, Linux and Android")]
        case .supporter:
            [String(localized: "No extra features, just thanks"),
             String(localized: "Helps keep Council free and growing")]
        }
    }
}

private extension CouncilTip {
    var title: String {
        switch self {
        case .small: String(localized: "Small Tip")
        case .medium: String(localized: "Kind Tip")
        case .large: String(localized: "Generous Tip")
        }
    }

    var symbol: String {
        switch self {
        case .small: "cup.and.saucer"
        case .medium: "gift"
        case .large: "heart.circle"
        }
    }
}

#Preview {
    NavigationStack { AccountView() }
        .councilTheme(.preview())
        .environment(ReaderStyle.preview())
}
