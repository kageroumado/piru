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
                if cup.time != nil {
                    LogTimeRow(time: $cup.time)
                        .onboardingRow()
                }
            }
            CupAmount(cup: cup)
        } footer: {
            GlassPillButton(title: "Log") { flow.didLog(cup.log(in: modelContext)) }
            if cup.time == nil {
                OnboardingLinkButton(title: "Another Time") { withAnimation(.snappy) { cup.time = .now } }
            }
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

/// When it was, once it wasn't just now. The cross goes back to now.
struct LogTimeRow: View {
    @Binding var time: Date?

    var body: some View {
        HStack(spacing: Spacing.md) {
            DatePicker(
                "When", selection: Binding(get: { time ?? .now }, set: { time = $0 }),
                in: ...Date.now, displayedComponents: [.date, .hourAndMinute],
            )
            Button("Just Now", systemImage: "xmark.circle.fill") { withAnimation(.snappy) { time = nil } }
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .padding(.trailing, -OnboardingMetrics.accessoryOutset)
        }
    }
}
