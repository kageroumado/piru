import StoreKit
import SwiftUI

private enum ClubLegalLinks {
    static let privacyPolicy = URL(string: "https://piruapp.com/privacy/")!
    static let terms = URL(string: "https://piruapp.com/terms/")!
    static let manageSubscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!
}

/// Piru Pro: what it opens, and the ways to have it: by the year, by the month,
/// or once.
///
/// Leads with the feature or item it was opened from (``ClubLead``), or with the
/// whole of Pro when opened from Settings, then lists everything else it holds.
struct ClubView: View {
    var lead: ClubLead?

    @Environment(\.dismiss) private var dismiss
    @State private var shop = SkinShop.shared
    @State private var showManageSubscriptions = false

    var body: some View {
        let standing = PiruClub.standing
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    // Someone who already has Pro is here to see what it holds, not to be sold it.
                    if standing == .visitor || lead != nil { ClubLeadHeader(lead: lead) }

                    ClubFeaturesCard()
                    standingSection(standing)
                    ClubFooter(shop: shop, offersPlans: offersPlans(standing))
                        .padding(.top, Spacing.xxl)
                }
                .padding(Spacing.xxl)
            }
            .themedPage()
            .skinShopNotices()
            .navigationTitle("Piru Pro")
            .inlineNavigationTitle()
            // A free-tier person who has seen this sheet, by any route, has had the offer:
            // What Changed? raises none of its own after that.
            .onAppear { if standing == .visitor { Defaults[.proFirstOfferShown] = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                        .accessibilityLabel(Text("Close"))
                }
            }
            #if os(iOS)
            .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
            #endif
        }
    }

    @ViewBuilder
    private func standingSection(_ standing: PiruClub.Standing) -> some View {
        switch standing {
        case .open:
            ClubNote("Piru Pro is included in this copy of Piru.")
        case .member:
            ClubActiveCard(holding: shop.ownsEverything ? .everything : shop.ownsProForever ? .forever : .subscription) {
                showManageSubscriptions = true
            }
        case let .grace(daysLeft):
            ClubGraceBanner(daysLeft: daysLeft)
            offer(showContinueFree: false)
        case .visitor:
            if PiruClub.giftHasEnded { ClubGiftEndedBanner() }
            offer(showContinueFree: true)
        }
    }

    private func offersPlans(_ standing: PiruClub.Standing) -> Bool {
        guard shop.sellsSkins else { return false }
        switch standing {
        case .grace, .visitor: return true
        case .open, .member: return false
        }
    }

    @ViewBuilder
    private func offer(showContinueFree: Bool) -> some View {
        if shop.sellsSkins {
            ClubPlans(
                shop: shop,
                showContinueFree: showContinueFree,
                onDismiss: { dismiss() },
            )
        } else {
            ClubStoreLink(showContinueFree: showContinueFree, onDismiss: { dismiss() })
        }
    }
}

/// The sheet's first words: the feature that was tapped, and what it does.
private struct ClubLeadHeader: View {
    let lead: ClubLead?

    private var icon: String {
        switch lead {
        case nil: Image.piruProSymbol
        case .calibration: "waveform.path.ecg"
        case .weekEffects: "chart.line.uptrend.xyaxis"
        case .comparisons, .firstWeek: "calendar"
        case .appointmentSummary: "doc.text"
        case .publicLink: "link"
        case .wardrobe: "hanger"
        case .scenery: "photo"
        case .appIcons: "apps.iphone"
        case .skins: "paintpalette"
        }
    }

    private var title: LocalizedStringKey {
        switch lead {
        case nil: "Piru Pro"
        case .calibration: "Know when it wears off for you"
        case .weekEffects: "See how yesterday carries into today"
        case .comparisons: "See how this month compares with the last"
        case .firstWeek: "Keep comparing your weeks"
        case .appointmentSummary: "An answer when your doctor asks how it’s been"
        case .publicLink: "Share a session with someone without Piru"
        case .wardrobe: "Dress Piru for rounds or a night in"
        case .scenery: "A place for Piru"
        case .appIcons: "Piru in another color"
        case .skins: "Aurora and Jellyfish"
        }
    }

    private var text: LocalizedStringKey {
        switch lead {
        case nil:
            "Know how your weeks are going, and have it on one page when your doctor asks."
        case .calibration:
            "Piru fits its effect curves and Sleep Horizon to your check-ins. It also reads your sleep and heart rate from Apple Health."
        case .weekEffects:
            "Mood, Focus, and Body across the whole week, drawn as one curve."
        case .comparisons:
            "Compare 4 weeks with the 4 weeks before. Or compare everything since your last appointment."
        case .firstWeek:
            "Your first compared week is free. Piru Pro compares every week after it."
        case .appointmentSummary:
            "A PDF with your questions, what changed, and your diary notes since the last visit. You choose what goes in."
        case .publicLink:
            "A live web page of your session, end-to-end encrypted. Opening a link is always free."
        case .wardrobe:
            "Two wardrobe collections come with Piru Pro. Each has its own scene. Pro also saves your outfits under a name."
        case .scenery:
            "Rainy Night and Reading Room come with Piru Pro."
        case .appIcons:
            "Midnight and Snow come with Piru Pro."
        case .skins:
            "These two skins come with Piru Pro."
        }
    }

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(symbol: icon)
                .font(.largeTitle)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.piru(.title2, weight: .bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pro.lead")
    }
}

private struct ClubFeaturesCard: View {
    var body: some View {
        VStack(spacing: Spacing.xl) {
            ClubReason(
                icon: "stethoscope",
                title: "An answer when your doctor asks how it’s been",
                text: "What Changed? compares the weeks since your last visit. Next Appointment puts them on one page.",
            )
            ClubReason(
                icon: "waveform.path.ecg",
                title: "Know when it wears off for you",
                text: "Curves and Sleep Horizon fitted to your check-ins and Apple Health.",
            )
            ClubReason(
                icon: "chart.line.uptrend.xyaxis",
                title: "See how yesterday carries into today",
                text: "7-Day Effects follows Mood, Focus, and Body across the week.",
            )
            ClubReason(
                icon: "link",
                title: "Share a session with someone without Piru",
                text: "A live web page, end-to-end encrypted.",
            )
            #if os(iOS)
                ClubReason(
                    icon: "hanger",
                    title: "Dress Piru for rounds or a night in",
                    text: "Two wardrobe collections, the Aurora and Jellyfish skins, two app icons, and saved outfits.",
                )
            #else
                ClubReason(
                    icon: "hanger",
                    title: "Dress Piru for rounds or a night in",
                    text: "Two wardrobe collections, the Aurora and Jellyfish skins, and saved outfits.",
                )
            #endif
        }
        .padding(Spacing.xxl)
        .themeCard()
    }
}

private struct ClubReason: View {
    let icon: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            Image(symbol: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The direct-download Mac build cannot sell, so it sends someone to the App
/// Store version for Pro.
private struct ClubStoreLink: View {
    let showContinueFree: Bool
    let onDismiss: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: Spacing.lg) {
            ClubNote("Piru Pro is sold in the App Store version of Piru.")
            GlassPillButton(title: "Get on the App Store") { openURL(AppIdentity.appStoreURL) }
                .accessibilityIdentifier("pro.cta.appStore")
            if showContinueFree {
                GlassPillButton(title: "Continue free", prominence: .neutral, action: onDismiss)
                    .accessibilityIdentifier("pro.cta.continueFree")
            }
        }
    }
}

private struct ClubNote: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(Spacing.xxl)
            .frame(maxWidth: .infinity)
            .themeCard()
    }
}

private struct ClubActiveCard: View {
    enum Holding {
        case subscription
        /// Piru Pro bought once.
        case forever
        case everything
    }

    let holding: Holding
    let manage: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Piru Pro is active.")
                .font(.headline)
            Group {
                switch holding {
                case .subscription: Text("Your App Store subscription is active.")
                case .forever: Text("You own Piru Pro.")
                case .everything: Text("You own Everything, Forever.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .multilineTextAlignment(.center)
            if holding == .subscription {
                Button("Manage Subscription") {
                    #if os(iOS)
                        manage()
                    #else
                        openURL(ClubLegalLinks.manageSubscriptions)
                    #endif
                }
                .font(.footnote.weight(.medium))
                .padding(.top, Spacing.xs)
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity)
        .themeCard()
    }
}

private struct ClubGraceBanner: View {
    let daysLeft: Int

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "gift.fill")
                .font(.headline)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Piru Pro is free for you for ^[\(daysLeft) more day](inflect: true).")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pro.graceBanner")
    }
}

/// Shown to someone whose 30-day gift ran out, so the sheet doesn't greet them as a stranger.
private struct ClubGiftEndedBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "gift")
                .font(.headline)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Your 30 free days of Piru Pro have ended.")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pro.giftEndedBanner")
    }
}

/// Annual, Monthly, and Forever at the App Store's own localized prices.
private struct ClubPlans: View {
    let shop: SkinShop
    let showContinueFree: Bool
    let onDismiss: () -> Void

    @State private var selected: ClubPlanChoice = .annual
    @State private var loading = false
    @State private var failedLoads = 0
    @State private var isAnnualTrialEligible: Bool?

    private var annualProduct: Product? {
        shop.products[ClubProducts.annual]
    }

    private var monthlyProduct: Product? {
        shop.products[ClubProducts.monthly]
    }

    private var foreverProduct: Product? {
        shop.products[ClubProducts.forever]
    }

    private var hasAnyProduct: Bool {
        annualProduct != nil || monthlyProduct != nil || foreverProduct != nil
    }

    private var trialEligible: Bool {
        isAnnualTrialEligible ?? shop.isAnnualTrialEligible ?? false
    }

    private var activeSelection: ClubPlanChoice {
        switch selected {
        case .annual where annualProduct != nil: .annual
        case .monthly where monthlyProduct != nil: .monthly
        case .forever where foreverProduct != nil: .forever
        default:
            if annualProduct != nil {
                .annual
            } else if monthlyProduct != nil {
                .monthly
            } else {
                .forever
            }
        }
    }

    private var selectedProduct: Product? {
        switch activeSelection {
        case .annual: annualProduct
        case .monthly: monthlyProduct
        case .forever: foreverProduct
        }
    }

    private var primaryButtonTitle: LocalizedStringResource {
        guard let product = selectedProduct else { return "Continue" }
        return switch activeSelection {
        case .annual where trialEligible:
            "Try 14 days free"
        case .annual:
            "Subscribe for \(product.displayPrice) a year"
        case .monthly:
            "Subscribe for \(product.displayPrice) a month"
        case .forever:
            "Buy for \(product.displayPrice)"
        }
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            if !hasAnyProduct {
                VStack(spacing: Spacing.sm) {
                    if loading {
                        ProgressView()
                    } else {
                        // A retry that fails again says so, or the tap looks like it did nothing.
                        if failedLoads > 1 {
                            Text("Still no answer from the App Store.").sectionLabel()
                        } else {
                            Text("The prices didn’t load.").sectionLabel()
                        }
                        Text("Check your connection. Then try again.")
                            .captionSecondary()
                            .multilineTextAlignment(.center)
                        Button("Try Again") {
                            Task(name: "Retry Piru Pro products") { await reload() }
                        }
                        .padding(.top, Spacing.xs)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(Spacing.xxl)
                .themeCard()
                .task { await reload() }
            } else {
                ClubPlanOptions(
                    annualProduct: annualProduct,
                    monthlyProduct: monthlyProduct,
                    foreverProduct: foreverProduct,
                    trialEligible: trialEligible,
                    activeSelection: activeSelection,
                    select: { selected = $0 },
                )

                if let product = selectedProduct {
                    GlassPillButton(title: primaryButtonTitle) {
                        shop.buy(product)
                    }
                    .disabled(shop.activity != .idle)
                    .accessibilityIdentifier("pro.cta.purchase")
                }
            }

            if showContinueFree {
                GlassPillButton(title: "Continue free", prominence: .neutral, action: onDismiss)
                    .accessibilityIdentifier("pro.cta.continueFree")
            }
        }
        .task(id: annualProduct?.id) {
            await checkTrialEligibility()
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        await shop.loadProducts()
        if !hasAnyProduct { failedLoads += 1 }
        await checkTrialEligibility()
    }

    private func checkTrialEligibility() async {
        if let annual = annualProduct, let subscription = annual.subscription {
            isAnnualTrialEligible = await subscription.isEligibleForIntroOffer
        } else {
            isAnnualTrialEligible = false
        }
    }
}

private enum ClubPlanChoice: Hashable {
    case annual
    case monthly
    case forever
}

/// The fine print under the offer: the renewal terms, what stays free, and one row of
/// Restore Purchases and the legal links, which stacks when the row is too wide.
private struct ClubFooter: View {
    let shop: SkinShop
    let offersPlans: Bool

    private var sellsSubscriptions: Bool {
        offersPlans && (shop.products[ClubProducts.annual] != nil || shop.products[ClubProducts.monthly] != nil)
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            VStack(spacing: Spacing.xs) {
                if sellsSubscriptions {
                    Text("Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period.")
                }
                Text("Logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups stay free.")
                Text("Other skins are sold apart from Piru Pro.")
            }
            .captionSecondary()
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xl) { links }
                VStack(spacing: Spacing.sm) { links }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryLabel)
        }
    }

    @ViewBuilder
    private var links: some View {
        if offersPlans {
            Button("Restore Purchases") {
                Task(name: "Restore Piru Pro") { await shop.restore() }
            }
            .buttonStyle(.plain)
            .disabled(shop.activity != .idle)
            .accessibilityIdentifier("pro.cta.restore")
        }
        Link("Terms of Use", destination: ClubLegalLinks.terms)
        Link("Privacy Policy", destination: ClubLegalLinks.privacyPolicy)
    }
}

private struct ClubPlanOptions: View {
    let annualProduct: Product?
    let monthlyProduct: Product?
    let foreverProduct: Product?
    let trialEligible: Bool
    let activeSelection: ClubPlanChoice
    let select: (ClubPlanChoice) -> Void

    var body: some View {
        VStack(spacing: Spacing.md) {
            if let annual = annualProduct {
                ClubPlanCard(
                    title: "Annual",
                    badge: trialEligible ? "14 days free" : nil,
                    subtitle: trialEligible
                        ? "Free for 14 days. Then \(annual.displayPrice) a year."
                        : "\(annual.displayPrice) a year",
                    price: annual.displayPrice,
                    isSelected: activeSelection == .annual,
                ) {
                    select(.annual)
                }
                .accessibilityIdentifier("pro.plan.annual")
            }

            if let monthly = monthlyProduct {
                ClubPlanCard(
                    title: "Monthly",
                    badge: nil,
                    subtitle: "\(monthly.displayPrice) a month",
                    price: monthly.displayPrice,
                    isSelected: activeSelection == .monthly,
                ) {
                    select(.monthly)
                }
                .accessibilityIdentifier("pro.plan.monthly")
            }

            if let forever = foreverProduct {
                ClubPlanCard(
                    title: "Lifetime",
                    badge: nil,
                    subtitle: "Pay once. Piru Pro stays yours.",
                    price: forever.displayPrice,
                    isSelected: activeSelection == .forever,
                ) {
                    select(.forever)
                }
                .accessibilityIdentifier("pro.plan.forever")
            }
        }
    }
}

private struct ClubPlanCard: View {
    let title: LocalizedStringKey
    let badge: LocalizedStringKey?
    let subtitle: LocalizedStringKey
    let price: String
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .center, spacing: Spacing.lg) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryLabel)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.sm) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, Spacing.sm)
                                .padding(.vertical, Spacing.xxs)
                                .background(Theme.accent.opacity(Theme.Opacity.tint), in: Capsule())
                        }
                    }
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Spacing.sm)

                Text(verbatim: price)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .themeCard()
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The small mark on features unlocked by Piru Pro.
struct ClubMark: View {
    var title: LocalizedStringKey = "Pro"

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xxs)
            .background(Theme.accent.opacity(Theme.Opacity.tint), in: Capsule())
    }
}

/// The badge marking the exclusive Founder app icon for pre-1.20 users.
struct FounderMark: View {
    @Environment(\.colorScheme) private var colorScheme

    private var gold: Color {
        colorScheme == .dark
            ? Color(red: 0.89, green: 0.76, blue: 0.46)
            : Color(red: 0.54, green: 0.38, blue: 0.08)
    }

    var body: some View {
        Text("Founder")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(gold)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xxs)
            .background(gold.opacity(colorScheme == .dark ? 0.18 : 0.14), in: Capsule())
    }
}
