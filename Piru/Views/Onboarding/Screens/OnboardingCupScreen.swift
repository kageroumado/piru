import SwiftData
import SwiftUI

/// A coffee, a tea or a drink: which, how big, and when.
struct OnboardingCupScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    @State private var cup: CupDraft

    init(family: CupFamily) {
        _cup = State(initialValue: CupDraft(family: family, region: .firstRunRegion))
    }

    var body: some View {
        OnboardingPage(Text(cup.family == .hot ? "A Cup" : "A Drink")) {
            OnboardingCard {
                CupTypeChips(cup: cup)
                    .onboardingRow(isFirst: true)
                CupSizePicker(cup: cup)
                    .onboardingRow()
                LogTimeRow(time: $cup.time)
            }
            CupAmount(cup: cup)
        } footer: {
            GlassPillButton(title: "Log") { flow.didLog(cup.log(in: modelContext)) }
        }
        .sensoryFeedback(.selection, trigger: cup.type)
    }
}

private struct CupTypeChips: View {
    let cup: CupDraft
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = IconSize.touchTarget

    var body: some View {
        FlowLayout(spacing: Spacing.md) {
            ForEach(cup.family.types) { type in
                StagedDoseValueChip(title: Text(type.title), isSelected: cup.type == type, pillHeight: chipHeight) {
                    withAnimation(.snappy) { cup.choose(type) }
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}

private struct CupSizePicker: View {
    @Bindable var cup: CupDraft

    var body: some View {
        if cup.sizes.count > 1 {
            Picker("Size", selection: $cup.volumeML.animation(.snappy)) {
                ForEach(cup.sizes, id: \.self) { Text(verbatim: cup.sizeLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
        } else {
            LabeledContent("Size") { Text(verbatim: cup.sizeLabel(cup.volumeML)) }
        }
    }
}

/// What the glass holds, as the Journal will record it.
private struct CupAmount: View {
    let cup: CupDraft

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("About \(cup.amount.doseFormatted) \(cup.unit)")
                .font(.piru(.largeTitle, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText(value: cup.amount))
            Text(cup.family == .hot ? "of caffeine" : "of alcohol")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .padding(.horizontal, Spacing.xs)
        .padding(.top, Spacing.md)
        .accessibilityElement(children: .combine)
    }
}
