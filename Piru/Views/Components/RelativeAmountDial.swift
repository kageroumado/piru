import SwiftUI

/// The five-step dial from "A little" to "A lot", resting on "Usual", for
/// something nobody measures. A native slider carries drag, keyboard stepping,
/// and VoiceOver adjustment; visual step stops and anchor labels let sighted
/// users see all five stops and tap straight to the center or either end.
struct RelativeAmountDial: View {
    @Binding var amount: RelativeAmount

    private static let range = Double(RelativeAmount.little.rawValue) ... Double(RelativeAmount.lot.rawValue)

    private var position: Binding<Double> {
        Binding(
            get: { Double(amount.rawValue) },
            set: { amount = RelativeAmount.clamped($0) },
        )
    }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Text(amount.label)
                .screenTitle()
                .contentTransition(.opacity)
                .accessibilityHidden(true)

            Slider(value: position, in: Self.range, step: 1)
                .tint(Theme.accent)
                .accessibilityRepresentation {
                    Color.clear
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("How much"))
                        .accessibilityValue(Text(amount.label))
                        .accessibilityHint(Text("Adjusts between a little and a lot"))
                        .accessibilityIdentifier("levelDial.slider")
                        .accessibilityAdjustableAction { direction in
                            let steps = RelativeAmount.allCases
                            guard let idx = steps.firstIndex(of: amount) else { return }
                            switch direction {
                            case .increment:
                                if idx + 1 < steps.count { amount = steps[idx + 1] }
                            case .decrement:
                                if idx > 0 { amount = steps[idx - 1] }
                            @unknown default:
                                break
                            }
                        }
                }

            stepStops

            anchorLabels
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: amount)
    }

    /// Five tactile step marks aligned across the track with the center
    /// "Usual" notch subtly emphasized.
    private var stepStops: some View {
        HStack(spacing: 0) {
            ForEach(RelativeAmount.allCases, id: \.self) { step in
                stepStopButton(step)
                if step != .lot {
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, Spacing.xs)
    }

    private func stepStopButton(_ step: RelativeAmount) -> some View {
        let isSelected = step == amount
        let dotSize: CGFloat = isSelected ? 7 : (step.isDefault ? 6 : 4)
        return Button {
            withAnimation(.snappy) { amount = step }
        } label: {
            Circle()
                .fill(isSelected ? AnyShapeStyle(Theme.accent) : (step.isDefault ? AnyShapeStyle(Theme.secondaryLabel) : AnyShapeStyle(Theme.tertiaryLabel)))
                .frame(width: dotSize, height: dotSize)
                .frame(width: 24, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(step.label))
        .accessibilityIdentifier("levelDial.stop.\(step.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Leading, resting-center, and trailing labels — each tappable to jump
    /// straight to that step.
    private var anchorLabels: some View {
        HStack {
            anchorButton(.little)
            Spacer()
            anchorButton(.usual)
            Spacer()
            anchorButton(.lot)
        }
        .font(.caption.weight(.medium))
    }

    private func anchorButton(_ step: RelativeAmount) -> some View {
        let isSelected = amount == step
        return Button {
            withAnimation(.snappy) { amount = step }
        } label: {
            Text(step.label)
                .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondaryLabel))
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}
