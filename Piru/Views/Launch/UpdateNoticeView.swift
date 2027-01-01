import SwiftData
import SwiftUI

/// Dispatches an ``UpdateNotice`` to its page, and records it as seen once the
/// page goes away. Seen on dismissal, never on presentation: a notice the app
/// died under is still owed.
struct UpdateNoticeView: View {
    let notice: UpdateNotice
    /// Closes the notice and opens the Skins picker once it has gone.
    let openSkins: () -> Void
    /// Closes the notice and opens the App Icon picker once it has gone.
    var openAppIcons: () -> Void = {}
    /// Closes the notice and opens the Piru Pro sheet once it has gone.
    var openPro: () -> Void = {}

    var body: some View {
        page.onDisappear { notice.markSeen() }
    }

    @ViewBuilder
    private var page: some View {
        switch notice {
        case .classColors: ClassColorsNoticeView()
        case .appStoreRelease: AppStoreReleaseNoticeView()
        case .testFlightSkins: TestFlightSkinsNoticeView(openSkins: openSkins)
        case .skinsLeftTestFlight: SkinsLeftTestFlightNoticeView()
        case .piruProLaunch: PiruProLaunchNoticeView(openAppIcons: openAppIcons)
        case .piruProGiftEnded: PiruProGiftEndedNoticeView(openPro: openPro)
        }
    }
}

/// An icon, a title, a message, any further detail and a stack of buttons,
/// sized to its content.
private struct NoticePage<Title: View, Message: View, Detail: View, Actions: View>: View {
    let systemImage: String
    @ViewBuilder let title: Title
    @ViewBuilder let message: Message
    @ViewBuilder let detail: Detail
    @ViewBuilder let actions: Actions
    @State private var contentHeight: CGFloat
    @State private var safeAreaBottom: CGFloat = 34

    /// `estimatedHeight` sizes the sheet until the content has been measured.
    init(
        systemImage: String,
        estimatedHeight: CGFloat = 480,
        @ViewBuilder title: () -> Title,
        @ViewBuilder message: () -> Message,
        @ViewBuilder detail: () -> Detail,
        @ViewBuilder actions: () -> Actions,
    ) {
        self.systemImage = systemImage
        self.title = title()
        self.message = message()
        self.detail = detail()
        self.actions = actions()
        _contentHeight = State(initialValue: estimatedHeight)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                Image(systemName: systemImage)
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                    .padding(.top, Spacing.xxxl)
                    .accessibilityHidden(true)

                title
                    .font(.piru(.title2, weight: .bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                message
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                detail

                VStack(spacing: Spacing.md) {
                    actions
                }
            }
            .padding(.horizontal, Spacing.xxxl)
            .padding(.bottom, Spacing.xxl)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeAreaBottom = max(0, $0) }
        .presentationDetents([.height(contentHeight + safeAreaBottom)])
        .presentationDragIndicator(.visible)
    }
}

extension NoticePage where Detail == EmptyView {
    init(
        systemImage: String,
        estimatedHeight: CGFloat = 480,
        @ViewBuilder title: () -> Title,
        @ViewBuilder message: () -> Message,
        @ViewBuilder actions: () -> Actions,
    ) {
        self.init(
            systemImage: systemImage, estimatedHeight: estimatedHeight,
            title: title, message: message, detail: { EmptyView() }, actions: actions,
        )
    }
}

// MARK: - Class colors

/// Tells an existing user that substance colors follow class, shows what that
/// does to their own substances, and lets them move or stay. Leaving without
/// choosing keeps the colors they had: that path loses nothing, and Reset All
/// in Substance Colors is there for a later change of mind.
private struct ClassColorsNoticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var samples: [Sample] = []
    @State private var legacyCount = 0
    @State private var hasChosen = false

    private static let sampleLimit = 6

    struct Sample: Identifiable {
        let name: String
        let before: Color
        let after: Color
        var id: String { name }
    }

    var body: some View {
        NoticePage(systemImage: "paintpalette.fill", estimatedHeight: 640) {
            Text("Colors now follow class")
        } message: {
            Text("Every substance now gets a color from its class (stimulants share one family, psychedelics another) so a timeline reads at a glance. You can still give any substance a color of your own.")
        } detail: {
            if !samples.isEmpty {
                ClassColorsSampleCard(samples: samples)
            }

            Text("You have \(legacyCount) substances with previous colors. Switch them to class colors, or keep them as they are.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            GlassPillButton(title: "Use Class Colors") { resolve(adoptClassColors: true) }
            GlassPillButton(title: "Keep My Colors", prominence: .neutral) { resolve(adoptClassColors: false) }
        }
        .task { load() }
        .onDisappear {
            if !hasChosen { resolve(adoptClassColors: false) }
        }
    }

    private func load() {
        let rows = ((try? modelContext.fetch(FetchDescriptor<SubstanceColor>(sortBy: [SortDescriptor(\.substance)]))) ?? [])
            .filter(\.isLegacy)
        legacyCount = rows.count
        // Two rows can share a display name (a relabeled substance and its
        // canonical name); the card shows each name once.
        var shown: Set<String> = []
        var picked: [Sample] = []
        for row in rows where picked.count < Self.sampleLimit {
            let name = CustomSubstanceStore.shared.displayName(for: row.substance)
            guard shown.insert(name).inserted else { continue }
            picked.append(Sample(
                name: name, before: row.color,
                after: SubstanceColorStore.defaultTint(for: row.substance).color,
            ))
        }
        samples = picked
    }

    private func resolve(adoptClassColors: Bool) {
        guard !hasChosen else { return }
        hasChosen = true
        SubstanceColorStore.resolveLegacyRows(adoptClassColors: adoptClassColors, in: modelContext)
        dismiss()
    }
}

/// The user's own substances, each with the color it has and the one its
/// class gives it.
private struct ClassColorsSampleCard: View {
    let samples: [ClassColorsNoticeView.Sample]

    var body: some View {
        VStack(spacing: Spacing.md) {
            ForEach(samples) { sample in
                HStack(spacing: Spacing.md) {
                    Text(sample.name)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer(minLength: Spacing.md)
                    Circle().fill(sample.before).frame(width: IconSize.iconCompact, height: IconSize.iconCompact)
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.tertiaryLabel)
                    Circle().fill(sample.after).frame(width: IconSize.iconCompact, height: IconSize.iconCompact)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(sample.name))
            }
        }
        .padding(Spacing.xl)
        .background { CardBackground().clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.medium)) }
    }
}

// MARK: - TestFlight and the App Store

/// Tells a TestFlight tester that Piru is on the App Store, what moving keeps,
/// and that staying is fine.
private struct AppStoreReleaseNoticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// Whether this build took paid skins off this person. Then this notice
    /// says why, and stands in for ``SkinsLeftTestFlightNoticeView``.
    @State private var lostSkins = !SkinShop.shared.handover.stranded.isEmpty

    var body: some View {
        NoticePage(systemImage: "arrow.down.app.fill", estimatedHeight: 560) {
            Text("Piru is on the App Store")
        } message: {
            VStack(spacing: Spacing.md) {
                Text("It's the same app with the same journal. Install it from the App Store and it replaces this one, keeping everything you've logged.")
                if lostSkins {
                    Text("Paid skins are only in the App Store version now. Skins you buy or redeem there are yours to keep.")
                }
                Text("From now on, updates come mainly through the App Store.")
            }
        } actions: {
            GlassPillButton(title: "Open App Store") {
                openURL(AppIdentity.appStoreURL)
                dismiss()
            }
            GlassPillButton(title: "Stay on TestFlight", prominence: .neutral) { dismiss() }
        }
        .onDisappear {
            if lostSkins { UpdateNotice.skinsLeftTestFlight.markSeen() }
        }
    }
}

/// Tells a tester who already knows Piru is on the App Store why the paid
/// skin they had is gone from TestFlight, and where it is.
private struct SkinsLeftTestFlightNoticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var wasWearing = SkinShop.shared.handover.strandedWorn != nil

    var body: some View {
        NoticePage(systemImage: "paintbrush.fill") {
            Text("Skins are on the App Store now")
        } message: {
            if wasWearing {
                Text("TestFlight builds no longer include paid skins, so Piru is using the default appearance here. The App Store version includes every skin, and your journal transfers when you switch.")
            } else {
                Text("TestFlight builds no longer include paid skins. The App Store version includes every skin, and your journal transfers when you switch.")
            }
        } actions: {
            GlassPillButton(title: "Open App Store") {
                openURL(AppIdentity.appStoreURL)
                dismiss()
            }
            GlassPillButton(title: "Stay on TestFlight", prominence: .neutral) { dismiss() }
        }
    }
}

/// Tells someone who came from TestFlight that their journal arrived and their
/// skins did not, and how to get them back. The skin they wore is still stored
/// as their choice, so it comes back on its own once they own it.
private struct TestFlightSkinsNoticeView: View {
    let openSkins: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var shop = SkinShop.shared
    @State private var isRedeeming = false

    var body: some View {
        NoticePage(systemImage: "paintbrush.fill", estimatedHeight: 520) {
            Text("TestFlight skins didn't transfer")
        } message: {
            message
        } actions: {
            GlassPillButton(title: "See Skins", action: openSkins)
            GlassPillButton(title: "Redeem a Code", prominence: .neutral) { isRedeeming = true }
        }
        .skinCodeRedemption(isPresented: $isRedeeming)
        // A redeemed code brings a skin back while the notice is up.
        .onChange(of: shop.owned) {
            if shop.handover.stranded.contains(where: shop.owns) { dismiss() }
        }
    }

    @ViewBuilder
    private var message: some View {
        let handover = shop.handover
        if let worn = handover.strandedWorn {
            Text("Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store, so Piru is using the default appearance for now. Get \(String(localized: worn.displayName)) here and it applies automatically.")
        } else if handover.stranded.count == 1, let skin = handover.stranded.first {
            Text("Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store. Get \(String(localized: skin.displayName)) here to keep it permanently.")
        } else {
            Text("Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store. Get them here to keep them permanently.")
        }
    }
}

// MARK: - Piru Pro launch gift

/// Welcomes existing pre-1.20 users to Piru Pro: assures them everything from
/// 1.19 stays free, confirms their automatic 30-day gift with no billing and the
/// day it ends, names what Pro adds, and surfaces their permanent Founder app icon.
private struct PiruProLaunchNoticeView: View {
    let openAppIcons: () -> Void

    @Environment(\.dismiss) private var dismiss
    /// Read once: reading the standing is what starts the gift's clock.
    @State private var giftEnd: Date? = {
        PiruClub.syncPreProGrantIfNeeded()
        return PiruClub.giftEndDate
    }()

    var body: some View {
        NoticePage(systemImage: "sparkles", estimatedHeight: 680) {
            Text("30 days of Piru Pro, on us")
        } message: {
            VStack(spacing: Spacing.md) {
                Text("Everything you used in Piru stays free.")
                if let giftEnd {
                    Text("Because you were here before Piru Pro, it is open to you until \(giftEnd, format: .dateTime.month(.wide).day()), with no sign-up and no billing.")
                } else {
                    Text("Because you were here before Piru Pro, 30 days of Piru Pro are active right now—no sign-up and no automatic billing.")
                }
                #if os(macOS)
                    Text("Your exclusive Founder app icon is also unlocked permanently on iPhone and iPad.")
                #endif
            }
        } detail: {
            ProGiftContents()
            #if os(iOS)
                HStack(spacing: Spacing.xl) {
                    Image(PiruAppIcon.founder.previewName)
                        .resizable()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack(spacing: Spacing.sm) {
                            Text("Founder")
                                .font(.headline)
                            FounderMark()
                        }
                        Text("Yours to keep, in Settings ▸ App Icon.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Spacing.xl)
                .background { CardBackground().clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.medium)) }
                .accessibilityElement(children: .combine)
            #endif
        } actions: {
            #if os(iOS)
                GlassPillButton(title: "Choose Founder Icon", action: openAppIcons)
                GlassPillButton(title: "Continue", prominence: .neutral) { dismiss() }
            #else
                GlassPillButton(title: "Continue") { dismiss() }
            #endif
        }
    }
}

/// What the gift opens, so the 30 days get used: each line names where to find it.
private struct ProGiftContents: View {
    private static let lines: [(icon: String, text: LocalizedStringKey)] = [
        ("chart.line.uptrend.xyaxis", "7-Day Effects, in Insights"),
        ("calendar", "4 Weeks and Since Appointment, in What Changed?"),
        ("doc.text", "A one-page summary, in Next Appointment"),
        ("waveform.path.ecg", "Curves fitted to your check-ins"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("New with Piru Pro").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryLabel)
            ForEach(Self.lines, id: \.icon) { line in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    Image(systemName: line.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(line.text)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Spacing.xl)
        .background { CardBackground().clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.medium)) }
        .accessibilityElement(children: .combine)
    }
}

/// Tells someone whose 30-day gift ran out that it has, once: what stays theirs,
/// what Pro held, and that nothing they wrote is gone.
private struct PiruProGiftEndedNoticeView: View {
    let openPro: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NoticePage(systemImage: "gift", estimatedHeight: 520) {
            Text("Your 30 days of Piru Pro have ended")
        } message: {
            VStack(spacing: Spacing.md) {
                Text("Thank you for being here early. Everything that was free before Piru Pro is still free, and the Founder icon stays yours.")
                Text("7-Day Effects, longer comparisons, the appointment summary, and fitted curves are part of Piru Pro again. Nothing you logged or wrote is gone.")
            }
        } actions: {
            GlassPillButton(title: "See Piru Pro", action: openPro)
            GlassPillButton(title: "Continue free", prominence: .neutral) { dismiss() }
        }
        .accessibilityIdentifier("notice.proGiftEnded")
    }
}
