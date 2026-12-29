import StoreKit
import SwiftUI

/// The skin picker: a carousel of live miniatures, and under it what can be
/// done with the skin in front.
///
/// Stopping on a skin **tries it on** — the whole app wears it, this screen
/// included — so a paid skin is seen on the person's own screens before it is
/// bought. A try-on is never persisted (``SkinStore/tryOn(_:)``); what ends it
/// is the host's business, because Settings drops it on the way out while
/// onboarding carries it to the last step.
struct SkinWardrobe: View {
    /// The skin in front. The host owns it, so a grid beside the carousel can
    /// move the carousel too.
    @Binding var focused: Skin
    /// What "Use This Skin" does — the Skins sheet wears the skin and closes.
    /// `nil` leaves the button out: onboarding's Continue keeps whichever skin
    /// is showing.
    var use: ((Skin) -> Void)?
    /// The miniatures' width. Settings shows the picker in a short panel over
    /// the app itself, so its cards are small; onboarding has the whole screen.
    var cardWidth: CGFloat = 176

    var body: some View {
        VStack(spacing: Spacing.lg) {
            SkinCarousel(focused: $focused, cardWidth: cardWidth)
            SkinCaption(skin: focused)
            SkinDots(focused: $focused)
            SkinPrimaryAction(skin: focused, use: use)
                .padding(.horizontal, Spacing.xxxl)
        }
        .skinShopNotices()
    }

    /// 1-based finite slider index for `skin` in `skins`, guarding empty lists
    /// and unknown skins so assistive tech never receives `NaN`.
    nonisolated static func sliderValue(for skin: Skin, in skins: [Skin]) -> Double {
        guard !skins.isEmpty, let index = skins.firstIndex(of: skin) else { return 1 }
        return Double(index + 1)
    }

    /// Valid closed range for a stepped skin slider (`lower < upper`).
    nonisolated static func sliderRange(count: Int) -> ClosedRange<Double> {
        1 ... Double(max(2, count))
    }

    /// Resolves a finite slider position back to a valid skin in `skins`.
    nonisolated static func skin(forSliderValue value: Double, in skins: [Skin]) -> Skin? {
        guard !skins.isEmpty, value.isFinite else { return nil }
        let index = min(max(Int(value.rounded()) - 1, 0), skins.count - 1)
        return skins[index]
    }
}

// MARK: - Carousel

/// Live miniatures of every skin on offer, paged so one sits in front and its
/// neighbors stand back.
private struct SkinCarousel: View {
    @Binding var focused: Skin
    let cardWidth: CGFloat
    @State private var position: Skin?
    @State private var containerWidth: CGFloat = 0

    private nonisolated enum Metrics {
        static let spacing: CGFloat = 16
        /// How far a card that is not in front stands back.
        static let restingScale: CGFloat = 0.88
        static let restingOpacity: CGFloat = 0.7
    }

    var body: some View {
        ScrollViewReader { proxy in
            carousel
                .onAppear { settle(proxy) }
                // The margins that center a card follow the width, which is
                // zero until the row is laid out: the card that was in the
                // middle is not any more once they change.
                .onChange(of: containerWidth) { settle(proxy) }
        }
    }

    /// Puts the skin in front back in the middle, without a slide.
    ///
    /// The list builds this row again when it scrolls back into view, and the
    /// new scroll view comes to rest wherever its first layout leaves it. No
    /// scroll ends there, so nothing would tell ``focused``, and the caption
    /// would name one skin under the picture of another.
    private func settle(_ proxy: ScrollViewProxy) {
        position = focused
        proxy.scrollTo(focused, anchor: .center)
    }

    private var carousel: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Metrics.spacing) {
                ForEach(Skin.available) { skin in
                    Button {
                        withAnimation(.snappy) { position = skin }
                    } label: {
                        SkinPreviewCard(skin: skin, animates: skin == focused, width: cardWidth)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(skin == focused ? .isSelected : [])
                    .scrollTransition(.interactive, axis: .horizontal) { card, phase in
                        card
                            .scaleEffect(phase.isIdentity ? 1 : Metrics.restingScale)
                            .opacity(phase.isIdentity ? 1 : Metrics.restingOpacity)
                    }
                    .id(skin)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .contentMargins(.horizontal, max(0, (containerWidth - cardWidth) / 2), for: .scrollContent)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { containerWidth = $0 }
        // The dots and the grid move `focused`; the carousel follows them.
        .onChange(of: focused) { _, skin in
            guard position != skin else { return }
            withAnimation(.snappy) { position = skin }
        }
        // The app re-skins once the scroll comes to rest, never while cards
        // are sliding past: a try-on re-renders every skinned view on screen.
        .onScrollPhaseChange { _, phase in
            guard phase == .idle, let position else { return }
            focused = position
            SkinStore.shared.tryOn(position)
        }
    }
}

// MARK: - Caption

/// The name, centered, and under it what the skin costs this person.
///
/// Each line sits in a slot of fixed height. The app is wearing the skin in
/// front, so these faces change as the carousel moves; with hugging heights
/// the whole picker would shift under the finger.
struct SkinCaption: View {
    let skin: Skin
    @State private var skins = SkinStore.shared

    private enum Slots {
        static let name: CGFloat = 28
        static let status: CGFloat = 18
    }

    private var needsContrastBacking: Bool {
        skins.current.decorations?.scene.veilsDepth == true
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(skin.displayName)
                .font(.piru(.title3))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: Slots.name)
            SkinStatus(skin: skin)
                .frame(height: Slots.status)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.xxs)
        .background {
            if needsContrastBacking {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(skins.current.background.opacity(0.82))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.xxxl)
        .accessibilityElement(children: .combine)
    }
}

/// What a skin costs this person: free, already theirs, or its price.
struct SkinStatus: View {
    let skin: Skin
    @State private var shop = SkinShop.shared

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.piruLabel(.footnote, weight: .semibold))
        }
        .foregroundStyle(Theme.accent)
        .lineLimit(1)
    }

    private var owned: Bool {
        skin.tier != .free && shop.owns(skin)
    }

    private var systemImage: String? {
        if skin.tier == .free { nil } else if owned { "checkmark.seal.fill" } else { "lock.fill" }
    }

    private var title: String {
        if skin.tier == .free {
            String(localized: "Free")
        } else if owned {
            String(localized: "Yours")
        } else if !shop.sellsSkins {
            String(localized: "On the App Store")
        } else {
            shop.product(for: skin)?.displayPrice ?? String(localized: "Paid")
        }
    }
}

// MARK: - Dots

/// One dot per skin, in that skin's own accent: where the carousel stands
/// among all of them, and a track to drag along to reach a far one.
private struct SkinDots: View {
    @Binding var focused: Skin
    @State private var width: CGFloat = 0

    private let skins = Skin.available

    private enum Metrics {
        static let dot: CGFloat = 8
        static let focusedScale: CGFloat = 1.75
        static let height: CGFloat = 28
        static let maxWidth: CGFloat = 320
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(skins) { skin in
                Circle()
                    .fill(skin.accentMark)
                    .overlay { Circle().strokeBorder(.primary.opacity(skin == focused ? 0.5 : 0.12), lineWidth: 1) }
                    .frame(width: Metrics.dot, height: Metrics.dot)
                    .scaleEffect(skin == focused ? Metrics.focusedScale : 1)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: Metrics.maxWidth)
        .frame(height: Metrics.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { drag in
                guard width > 0 else { return }
                let index = Int(drag.location.x / width * CGFloat(skins.count))
                let skin = skins[min(max(index, 0), skins.count - 1)]
                if skin != focused { focused = skin }
            },
        )
        .animation(.snappy, value: focused)
        .sensoryFeedback(.selection, trigger: focused)
        .accessibilityRepresentation {
            if skins.count > 1 {
                let index = skins.firstIndex(of: focused) ?? 0
                Slider(
                    value: Binding(
                        get: { SkinWardrobe.sliderValue(for: focused, in: skins) },
                        set: { newValue in
                            if let selected = SkinWardrobe.skin(forSliderValue: newValue, in: skins),
                               selected != focused {
                                focused = selected
                            }
                        },
                    ),
                    in: SkinWardrobe.sliderRange(count: skins.count),
                    step: 1,
                ) {
                    Text("Skin")
                }
                .accessibilityLabel(Text("Skin"))
                .accessibilityValue(Text(verbatim: "\(index + 1)/\(skins.count), \(String(localized: focused.displayName))"))
                .accessibilityIdentifier("skins.pickerSlider")
            } else {
                Text(focused.displayName)
                    .accessibilityLabel(Text("Skin"))
                    .accessibilityValue(Text(focused.displayName))
                    .accessibilityIdentifier("skins.pickerSlider")
            }
        }
    }
}

// MARK: - Actions

/// The one thing to do with the skin in front, in a slot of fixed height. The
/// skin being worn has nothing to do, and says so in place of a button.
struct SkinPrimaryAction: View {
    let skin: Skin
    let use: ((Skin) -> Void)?

    @State private var skins = SkinStore.shared
    @State private var shop = SkinShop.shared
    @Environment(\.openURL) private var openURL

    private static let height: CGFloat = 52

    var body: some View {
        ZStack {
            button
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(height: Self.height)
    }

    @ViewBuilder private var button: some View {
        if shop.owns(skin) {
            if let use {
                if skin == skins.chosen {
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .accessibilityHidden(true)
                        Text("Current skin")
                            .font(.piruLabel(.subheadline, weight: .semibold))
                    }
                    .foregroundStyle(Theme.secondaryLabel)
                } else {
                    GlassPillButton(title: "Use This Skin") { use(skin) }
                }
            }
        } else if !shop.sellsSkins {
            GlassPillButton(title: "Get on the App Store") { openURL(AppIdentity.appStoreURL) }
        } else if let product = shop.product(for: skin) {
            GlassPillButton(title: "Unlock \(skin.displayName) · \(product.displayPrice)") {
                let skin = skin
                shop.buy(product) {
                    // Wear what was just bought, if it is still the one in front.
                    if shop.owns(skin), skins.tryingOn == skin { use?(skin) }
                }
            }
            .disabled(shop.activity != .idle)
        } else {
            GlassPillButton(title: "Paid", prominence: .neutral) {}
                .disabled(true)
        }
    }
}

/// Every skin at once, and Restore Purchases: the two things that are about the
/// shop rather than about the skin in front, stacked under onboarding's picker.
struct SkinShopOffers: View {
    var body: some View {
        SkinEverythingOffer()
        SkinRestoreButton()
    }
}

/// "Everything, Forever": the one purchase that covers every skin. To whoever
/// has bought it, the same row says it is theirs.
struct SkinEverythingOffer: View {
    @State private var shop = SkinShop.shared

    var body: some View {
        if shop.ownsEverything {
            row { Label("Yours", systemImage: "checkmark.seal.fill") }
        } else if let product = shop.everythingProduct {
            Button {
                shop.buy(product)
            } label: {
                row { Text(product.displayPrice) }
            }
            .disabled(shop.activity != .idle)
        }
    }

    private func row(@ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Spacing.xl) {
            CaptionedRowLabel(
                title: "Everything, Forever",
                systemImage: "sparkles",
                caption: Text("Every skin there is and every skin still to come."),
            )
            Spacer(minLength: 0)
            trailing()
                .font(.piruLabel(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
    }
}

struct SkinRestoreButton: View {
    @State private var shop = SkinShop.shared

    var body: some View {
        // A TestFlight build has nothing to restore: it sells no skins.
        if shop.sellsSkins { button }
    }

    private var button: some View {
        Button {
            Task(name: "Restore skins") { await shop.restore() }
        } label: {
            Label("Restore Purchases", systemImage: "arrow.clockwise")
        }
        .disabled(shop.activity != .idle)
    }
}

/// Opens Apple's sheet for an App Store offer code, such as a skin given away
/// in the community.
struct SkinRedeemButton: View {
    @State private var isRedeeming = false

    var body: some View {
        Button {
            isRedeeming = true
        } label: {
            Label("Redeem a Code", systemImage: "giftcard")
        }
        .skinCodeRedemption(isPresented: $isRedeeming)
    }
}

// MARK: - Notices

extension View {
    /// The alert for a purchase that is pending, failed, or found nothing to
    /// restore. One per screen that can start a purchase.
    func skinShopNotices() -> some View {
        modifier(SkinShopNotices())
    }
}

private struct SkinShopNotices: ViewModifier {
    @State private var shop = SkinShop.shared

    func body(content: Content) -> some View {
        content.alert(title, isPresented: presented) {
            Button("OK") { shop.notice = nil }
        } message: {
            Text(message)
        }
    }

    private var presented: Binding<Bool> {
        Binding(get: { shop.notice != nil }, set: { if !$0 { shop.notice = nil } })
    }

    private var title: LocalizedStringResource {
        switch shop.notice {
        case .pending: "Waiting for Approval"
        case .nothingToRestore: "Nothing to Restore"
        case .failed, nil: "Purchase Not Completed"
        }
    }

    private var message: LocalizedStringResource {
        switch shop.notice {
        case .pending: "The skin unlocks as soon as the purchase is approved."
        case .nothingToRestore: "This Apple Account has no Piru purchases."
        case .failed, nil: "Nothing was charged. You can try again."
        }
    }
}
