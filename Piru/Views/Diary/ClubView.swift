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
        // A subscription or the gift never opens these, so the sheet sells the one purchase that does.
        let sellsEverything = lead?.comesWithEverything == true && !PiruClub.hasEverything
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    // Someone who already has Pro is here to see what it holds, not to be sold it.
                    if standing == .visitor || lead != nil { ClubLeadHeader(lead: lead) }

                    if sellsEverything {
                        EverythingContentsCard()
                        ClubPlans(
                            shop: shop,
                            onlyEverything: true,
                            showContinueFree: standing == .visitor,
                            onDismiss: { dismiss() },
                        )
                    } else {
                        ClubFeaturesCard()
                        standingSection(standing)
                        Text("Skins, scenes, and app icons are sold apart from Piru Pro. Everything, Forever has all of them.")
                            .captionSecondary()
                            .multilineTextAlignment(.center)
                    }

                    Text("Logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups stay free.")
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
            .navigationTitle(sellsEverything ? "Everything, Forever" : "Piru Pro")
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
        }
    }

    private var title: LocalizedStringKey {
        switch lead {
        case nil: "Piru Pro"
        case .calibration: "Curves fitted to you"
        case .weekEffects: "Your last 7 days as one curve"
        case .comparisons: "Compare longer stretches"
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
            "Piru Pro shows more of your journal at once. It also fits your curves to you."
        case .calibration:
            "Piru fits its effect curves and Sleep Horizon to your check-ins. It also reads your sleep and heart rate from Apple Health."
        case .weekEffects:
            "Mood, Focus, and Body across the whole week. Each day carries into the next."
        case .comparisons:
            "Compare 4 weeks with the 4 weeks before. Or compare everything since your last appointment."
        case .firstWeek:
            "Your first compared week is free. Piru Pro compares every week after it."
        case .appointmentSummary:
            "A PDF with your questions, what changed, and your diary notes since the last visit. You choose what goes in."
        case .publicLink:
            "Share a session as a live web page. The page is end-to-end encrypted. Opening a link is always free."
        case .wardrobe:
            "Every piece in every color. Save outfits under a name."
        case .scenery:
            "4 scenes behind Piru: Garden, Rainy Night, Stars, and Reading Room. They come with Everything, Forever."
        case .appIcons:
            "8 more colors for Piru on your Home Screen. They come with Everything, Forever."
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
                icon: "waveform.path.ecg",
                title: "Curves fitted to you",
                text: "Effect curves and Sleep Horizon follow your check-ins and Apple Health.",
            )
            ClubReason(
                icon: "chart.line.uptrend.xyaxis",
                title: "7-Day Effects",
                text: "Mood, Focus, and Body across your last 7 days.",
            )
            ClubReason(
                icon: "stethoscope",
                title: "What Changed? and Next Appointment",
                text: "Compare 4 weeks or everything since your last visit. Export a one-page summary.",
            )
            ClubReason(
                icon: "link",
                title: "Public links",
                text: "Share a live session through an encrypted link.",
            )
            ClubReason(
                icon: "hanger",
                title: "The whole wardrobe",
                text: "Every wardrobe piece in every color. Save your outfits.",
            )
        }
        .padding(Spacing.xxl)
        .themeCard()
    }
}

/// What the one-time purchase holds: Piru Pro, and everything sold apart from it.
private struct EverythingContentsCard: View {
    var body: some View {
        VStack(spacing: Spacing.xl) {
            ClubReason(icon: Image.piruProSymbol, title: "Piru Pro for good", text: "Every Piru Pro feature. You pay once.")
            ClubReason(icon: "paintpalette", title: "Every skin", text: "Every skin in the shop. New skins are included.")
            ClubReason(icon: "photo", title: "Every scene", text: "Garden, Rainy Night, Stars, and Reading Room behind Piru.")
            ClubReason(icon: "apps.iphone", title: "Every app icon", text: "8 more colors for Piru on your Home Screen.")
            ClubReason(icon: "person.2", title: "Family Sharing", text: "Your Family Sharing group gets it too.")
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
            Text(ownsEverything ? LocalizedStringKey("You own Everything, Forever.") : "Your App Store subscription is active.")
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

/// Annual, Monthly, and Everything, Forever options at the App Store's own localized prices.
private struct ClubPlans: View {
    let shop: SkinShop
    /// Offers Everything, Forever alone, for what no subscription opens.
    var onlyEverything = false
    let showContinueFree: Bool
    let onDismiss: () -> Void

    @State private var selected: ClubPlanChoice = .annual
    @State private var loading = false
    @State private var failedLoads = 0
    @State private var isAnnualTrialEligible: Bool?

    private var annualProduct: Product? {
        onlyEverything ? nil : shop.products[ClubProducts.annual]
    }

    private var monthlyProduct: Product? {
        onlyEverything ? nil : shop.products[ClubProducts.monthly]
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

            if annualProduct != nil || monthlyProduct != nil {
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
                    title: "Everything, Forever",
                    badge: "Pay once",
                    subtitle: "Piru Pro with every skin, scene, and app icon",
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
