import StoreKit
import SwiftUI

private enum ClubLegalLinks {
    static let privacyPolicy = URL(string: "https://piruapp.com/privacy/")!
    static let terms = URL(string: "https://piruapp.com/terms/")!
    static let manageSubscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!
}

/// Piru Pro: what it opens, and the ways to join.
///
/// Leads with the feature it was opened from (``ClubLead``), or with the whole
/// of Pro when opened from Settings, then lists everything else it holds.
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

                    switch standing {
                    case .open:
                        ClubNote("Piru Pro is included in this copy of Piru.")
                    case .member:
                        ClubActiveCard(ownsEverything: shop.ownsEverything) {
                            showManageSubscriptions = true
                        }
                    case let .grace(daysLeft):
                        ClubGraceBanner(daysLeft: daysLeft)
                        ClubPlans(
                            shop: shop,
                            showContinueFree: false,
                            onDismiss: { dismiss() },
                        )
                    case .visitor:
                        if PiruClub.giftHasEnded { ClubGiftEndedBanner() }
                        ClubPlans(
                            shop: shop,
                            showContinueFree: true,
                            onDismiss: { dismiss() },
                        )
                    }

                    Text("Core logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups stay free.")
                        .captionSecondary()
                        .multilineTextAlignment(.center)

                    HStack(spacing: Spacing.xl) {
                        Link("Terms of Use", destination: ClubLegalLinks.terms)
                        Link("Privacy Policy", destination: ClubLegalLinks.privacyPolicy)
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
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
}

/// The sheet's first words: the feature that was tapped, and what it does.
private struct ClubLeadHeader: View {
    let lead: ClubLead?

    private var icon: String {
        switch lead {
        case nil: "sparkles"
        case .calibration: "waveform.path.ecg"
        case .weekEffects: "chart.line.uptrend.xyaxis"
        case .comparisons, .firstWeek: "calendar"
        case .appointmentSummary: "doc.text"
        case .publicLink: "link"
        case .wardrobe: "hanger"
        case .scenery: "photo"
        case .appIcons: "app"
        }
    }

    private var title: LocalizedStringKey {
        switch lead {
        case nil: "See further than today"
        case .calibration: "Curves fitted to you"
        case .weekEffects: "Your last 7 days as one curve"
        case .comparisons: "Compare 4 weeks, or since your last visit"
        case .firstWeek: "Keep comparing your weeks"
        case .appointmentSummary: "One page for your appointment"
        case .publicLink: "A link anyone can open"
        case .wardrobe: "The whole wardrobe"
        case .scenery: "A place for Piru"
        case .appIcons: "Piru in another color"
        }
    }

    private var text: LocalizedStringKey {
        switch lead {
        case nil:
            "Curves fitted to your own check-ins, a rolling 7-day view, 4-week comparisons, and a one-page summary for your next appointment."
        case .calibration:
            "Piru adjusts its effect curves and Sleep Horizon to your own check-ins, and to your sleep and heart rate from Apple Health."
        case .weekEffects:
            "Mood, Focus, and Body across the whole week, with each day carried into the next."
        case .comparisons:
            "The same questions over a longer stretch: 4 weeks beside the 4 before, or everything since your last appointment."
        case .firstWeek:
            "Your first compared week is free. Piru Pro compares every week after it, 4 weeks at a time, and everything since your last appointment."
        case .appointmentSummary:
            "Your questions, what changed, and your diary notes since the last visit, as a PDF. You choose which sections go in."
        case .publicLink:
            "Share a session as a live, end-to-end encrypted web page. Opening a link is always free."
        case .wardrobe:
            "Every piece in every color, and outfits saved under a name."
        case .scenery:
            "4 backgrounds behind Piru: a garden, a rainy night, the stars, and a reading room."
        case .appIcons:
            "8 more app icons for your Home Screen."
        }
    }

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: icon)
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
                icon: "waveform.path.ecg",
                title: "Personalized Curves & Sleep",
                text: "Calibrate effect curves and Sleep Horizon from your check-ins and Apple Health sleep and heart rate.",
            )
            ClubReason(
                icon: "chart.line.uptrend.xyaxis",
                title: "7-Day Effects",
                text: "Rolling 7-day Mood, Focus, and Body curves that carry each day into the next.",
            )
            ClubReason(
                icon: "stethoscope",
                title: "What Changed? & Next Appointment",
                text: "Compare 4 weeks or since your last visit, and export a one-page PDF summary.",
            )
            ClubReason(
                icon: "link",
                title: "Public Links, Wardrobe & Icons",
                text: "Share live encrypted session links, plus the full wardrobe, backgrounds, and app icons.",
            )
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
            Image(systemName: icon)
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
    let ownsEverything: Bool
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
            Text(ownsEverything ? LocalizedStringKey("Unlocked with Everything, Forever.") : "Active App Store subscription.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
            if !ownsEverything {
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
            Text("30-Day Gift Active · ^[\(daysLeft) day](inflect: true) remaining — thank you for being here early.")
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
            Text("Your 30-day gift has ended. Thank you for being here early.")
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

/// Annual, Monthly, and Everything, Forever options at the App Store's own localized prices.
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
        shop.everythingProduct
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
            "Start 14-Day Free Trial"
        case .annual:
            "Subscribe Annually · \(product.displayPrice)"
        case .monthly:
            "Subscribe Monthly · \(product.displayPrice)"
        case .forever:
            "Buy Everything, Forever · \(product.displayPrice)"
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
                            Text("Piru Pro’s plans didn’t load.").sectionLabel()
                        }
                        Text("Check your connection, then try again.")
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

            if hasAnyProduct {
                Text("Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period.")
                    .captionSecondary()
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Restore Purchases") {
                Task(name: "Restore Piru Pro") { await shop.restore() }
            }
            .font(.footnote)
            .disabled(shop.activity != .idle)
            .accessibilityIdentifier("pro.cta.restore")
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
                    badge: trialEligible ? "14-Day Free Trial" : nil,
                    subtitle: trialEligible
                        ? "14 days free, then \(annual.displayPrice)/year"
                        : "\(annual.displayPrice)/year",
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
                    subtitle: "\(monthly.displayPrice)/month",
                    price: monthly.displayPrice,
                    isSelected: activeSelection == .monthly,
                ) {
                    select(.monthly)
                }
                .accessibilityIdentifier("pro.plan.monthly")
            }

            if let forever = foreverProduct {
                ClubPlanCard(
                    title: "Everything, Forever",
                    badge: "Pay Once · Family Sharing",
                    subtitle: "Piru Pro forever + every current and future app skin",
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
