import StoreKit
import SwiftUI

private enum ClubLegalLinks {
    static let privacyPolicy = URL(string: "https://piruapp.com/privacy/")!
    static let terms = URL(string: "https://piruapp.com/terms/")!
}

/// Piru Club: what it opens, and the ways to join.
///
/// Leads with personal health and pharmacology intelligence (multi-week
/// comparisons and appointment briefs), with companion wardrobe, scenery and
/// icons included. Shown only when someone asks for something in it. While Club
/// is not on sale the page says that everything in it is open.
struct ClubView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var shop = SkinShop.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    VStack(spacing: Spacing.xl) {
                        ClubReason(icon: "chart.dots.scatter", title: "What Changed?", text: "Compare weeks, months, or the period since your last appointment, and export a one-page summary.")
                        ClubReason(icon: "stethoscope", title: "Next Appointment", text: "Prepare a visit summary with your questions, trends, and diary entries since your last visit. You choose which sections to include.")
                        ClubReason(icon: "hanger", title: "Full Wardrobe", text: "All wardrobe items, every color variant, and saved outfits.")
                        ClubReason(icon: "photo.artframe", title: "Backgrounds & App Icons", text: "Rain, stars, garden, and library backgrounds for Piru, plus custom app icons.")
                    }
                    .padding(Spacing.xxl)
                    .themeCard()
                    switch PiruClub.standing {
                    case .open: ClubNote("Club isn’t open yet. All Club features are unlocked until it opens.")
                    case .member: ClubNote("Piru Club is active. Thanks for supporting Piru.")
                    case .visitor: ClubPlans(shop: shop)
                    }
                    Text("Logging, curves, interactions, reminders, sync, backups, and all safety features are always free. Diary unlocks stay yours with or without Club.")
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
            .navigationTitle(Text(verbatim: "Piru Club"))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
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
                Text(text).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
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

/// The two subscriptions, at the App Store's own prices.
private struct ClubPlans: View {
    let shop: SkinShop
    @State private var loading = false

    private var available: [Product] {
        ClubProducts.all.compactMap { shop.products[$0] }
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            if available.isEmpty {
                Group {
                    if loading {
                        ProgressView()
                    } else {
                        Button("Try Again") {
                            Task(name: "Retry Club products") { await reload() }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(Spacing.xxl)
                .themeCard()
                .task { await reload() }
            } else {
                ForEach(available) { product in
                    Button { shop.buy(product) } label: {
                        HStack {
                            Text(product.displayName).fontWeight(.semibold)
                            Spacer()
                            Text(product.displayPrice)
                        }
                        .padding(Spacing.xxl)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .themeCard()
                    .disabled(shop.activity != .idle)
                }
            }
            Text("Renews until you cancel it in the App Store.")
                .captionSecondary()
            Button("Restore Purchases") { Task(name: "Restore Club") { await shop.restore() } }
                .font(.footnote)
                .disabled(shop.activity != .idle)
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        await shop.loadProducts()
    }
}

/// The small mark on something Club opens.
struct ClubMark: View {
    var body: some View {
        Text("Club")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xxs)
            .background(Theme.accent.opacity(Theme.Opacity.tint), in: Capsule())
    }
}
