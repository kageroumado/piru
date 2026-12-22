import SwiftUI

/// The five-step dial from "A little" to "A lot", for something nobody
/// measures. A native slider, so it drags, steps from the keyboard and adjusts
/// under VoiceOver as every other slider does.
struct RelativeAmountDial: View {
    @Binding var amount: RelativeAmount

    private static let range = Double(RelativeAmount.little.rawValue) ... Double(RelativeAmount.lot.rawValue)

    private var position: Binding<Double> {
        Binding(
            get: { Double(amount.rawValue) },
            set: { amount = RelativeAmount(rawValue: Int($0.rounded())) ?? .usual },
        )
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Text(amount.label)
                .screenTitle()
                .contentTransition(.opacity)
                .accessibilityHidden(true)
                .padding(.bottom, Spacing.xs)
            Slider(value: position, in: Self.range, step: 1)
                .tint(Theme.accent)
                .accessibilityLabel("How much")
                .accessibilityValue(Text(amount.label))
            HStack {
                Text(RelativeAmount.little.label)
                Spacer()
                Text(RelativeAmount.lot.label)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Theme.secondaryLabel)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: amount)
    }
}
