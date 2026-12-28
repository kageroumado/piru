import SwiftUI

/// The last first-run question, on a phone: whether sessions are shared, and
/// which of two looks to wear. Then the demo journal, or an empty one.
struct OnboardingCustomizeScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        @Bindable var flow = flow
        OnboardingPage(
            Text("Make Piru fit your routine"),
            subtitle: Text("Change any of this later in Settings."),
        ) {
            OnboardingCard {
                Toggle(isOn: $flow.sharesSessions) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Share sessions with friends")
                        Text("See each other's timelines side by side.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.accent)
                .onboardingRow(isFirst: true)
            }
            LookPicker(selection: flow.look) { flow.tryOn($0) }
        } footer: {
            GlassPillButton(title: "Preview Piru") { flow.previewDemo() }
            OnboardingLinkButton(title: "Skip to Empty Journal") { flow.skipPreview() }
                .disabled(flow.isPreparingDemo)
        }
        // The catalog the demo journal is seeded from, loading while this is read.
        .task { await SubstanceStore.shared.ensureAllLoaded() }
    }
}

/// The two looks side by side, each a miniature of the journal wearing it.
private struct LookPicker: View {
    let selection: OnboardingAudienceProfile.Look
    let choose: (OnboardingAudienceProfile.Look) -> Void

    private enum Metrics {
        static let previewWidth: CGFloat = 132
        static let ringWidth: CGFloat = 3
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            ForEach(OnboardingAudienceProfile.Look.allCases) { look in
                Button { choose(look) } label: {
                    VStack(spacing: Spacing.md) {
                        SkinPreviewCard(skin: look.skin, width: Metrics.previewWidth)
                            .environment(\.colorScheme, look == .instrument ? .dark : .light)
                            .accessibilityHidden(true)
                            .overlay {
                                RoundedRectangle(
                                    cornerRadius: SkinPreviewCard.cornerRadius(width: Metrics.previewWidth) + Metrics.ringWidth,
                                    style: .continuous,
                                )
                                .strokeBorder(look == selection ? Theme.accent : .clear, lineWidth: Metrics.ringWidth)
                                .padding(-Metrics.ringWidth - 2)
                            }
                        VStack(spacing: Spacing.xxs) {
                            Text(look.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(look.detail)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryLabel)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableCardStyle(scale: 0.97))
                .accessibilityAddTraits(look == selection ? .isSelected : [])
            }
        }
        .padding(.top, Spacing.sm)
    }
}

extension OnboardingAudienceProfile.Look {
    var title: LocalizedStringResource {
        switch self {
        case .classic: "Classic Piru"
        case .instrument: "Dark Instrument"
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .classic: "Rose, light or dark with your phone."
        case .instrument: "Neutral graphite, always dark."
        }
    }
}
