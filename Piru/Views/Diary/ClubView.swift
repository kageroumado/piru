import StoreKit
import SwiftUI

/// Piru Club: what it opens, and the two ways to join.
///
/// Shown only when someone asks for something in it. While Club is not on sale
/// the page says that everything in it is open.
struct ClubView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var shop = SkinShop.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    MascotStage(outfit: OutfitStore.shared.outfit, mood: .glad)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius))
                    VStack(spacing: Spacing.xl) {
                        ClubReason(icon: "chart.dots.scatter", title: "What changed?", text: "Compare weeks, months, or everything since your last appointment, and take one page of it with you.")
                        ClubReason(icon: "hanger", title: "The whole wardrobe", text: "Every piece on the Diary’s track, every color, and outfits you can save.")
                        ClubReason(icon: "photo.artframe", title: "Places and icons", text: "Rain, stars, a garden and a library behind Piru, and Piru on your Home Screen.")
                    }
                    .padding(Spacing.xxl)
                    .themeCard()
                    switch PiruClub.standing {
                    case .open: ClubNote("Club isn’t open yet. Until it is, everything in it is yours to use.")
                    case .member: ClubNote("You’re in Club. Thank you for keeping Piru going.")
                    case .visitor: ClubPlans(shop: shop)
                    }
                    Text("Logging, curves, interactions, reminders, sync, backups and every safety feature are free, and stay free. What you earn in the Diary is yours to keep, with or without Club.")
                        .captionSecondary()
                        .multilineTextAlignment(.center)
                }
                .padding(Spacing.xxl)
            }
            .themedPage()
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

    var body: some View {
        VStack(spacing: Spacing.lg) {
            ForEach(ClubProducts.all.compactMap { shop.products[$0] }) { product in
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
            Text("Renews until you cancel it in the App Store.")
                .captionSecondary()
            Button("Restore Purchases") { Task(name: "Restore Club") { await shop.restore() } }
                .font(.footnote)
                .disabled(shop.activity != .idle)
        }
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
