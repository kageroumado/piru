import SwiftUI

// MARK: - Everyday forms

/// The ways an inhaled dose is measured, above its amount: a cigarette, a
/// vape, a joint, or a weighed amount.
struct StagedDoseFormChips: View {
    let forms: [EverydayForm]
    /// `nil` when the dose is weighed.
    let selection: EverydayForm?
    let pillHeight: CGFloat
    let onSelect: (EverydayForm?) -> Void

    var body: some View {
        StagedDoseChipRow {
            ForEach(forms) { form in
                StagedDoseValueChip(
                    title: Text(form.title), isSelected: selection == form, pillHeight: pillHeight,
                ) { onSelect(form) }
            }
            StagedDoseValueChip(title: Text("Weight"), isSelected: selection == nil, pillHeight: pillHeight) {
                onSelect(nil)
            }
        }
    }
}

/// The usual piece counts, one tap each, under the stepper that covers the rest.
struct StagedDoseCountChips: View {
    let form: EverydayForm
    let amount: Double
    let pillHeight: CGFloat
    let onSelect: (Double) -> Void

    var body: some View {
        HStack(spacing: Spacing.md) {
            ForEach(EverydayForm.countChoices, id: \.self) { count in
                StagedDoseValueChip(
                    title: Text(verbatim: count == 0.5 ? "½" : count.doseFormatted),
                    isSelected: amount == count,
                    pillHeight: pillHeight,
                ) { onSelect(count) }
                    .accessibilityLabel(Text(verbatim: "\(count.doseFormatted) \(form.unit.unitDisplay(for: count))"))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The amount of a form taken by level: the level in words over its dial.
struct StagedDoseLevelBlock: View {
    @Binding var item: StagedDose

    private var level: Binding<RelativeAmount> {
        Binding(
            get: { item.relativeAmount ?? .usual },
            set: {
                item.isUnknownAmount = true
                item.relativeAmount = $0
            },
        )
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            RelativeAmountDial(amount: level)
            Text("Saved without a numeric dose. Draws a dotted timing curve; excluded from body load, totals, and tolerance.")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            item.isUnknownAmount = true
            if item.relativeAmount == nil {
                item.relativeAmount = .usual
            }
        }
    }
}

// MARK: - Chips

/// One scrolling line of ``StagedDoseValueChip``s. Bleeds into the enclosing
/// staged card's horizontal margin with trailing breathing room and a gentle
/// edge fade so wide strength rows (e.g. Ozempic's pen doses + Custom) scroll
/// cleanly instead of clipping mid-label on compact widths.
struct StagedDoseChipRow<Chips: View>: View {
    @ViewBuilder let chips: Chips

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.md) { chips }
                // The selected chip's border straddles its edge; vertical
                // inset keeps the scroll clip off its top and bottom, while
                // horizontal padding aligns resting chips with card content
                // and leaves breathing room past the last chip.
                .padding(.vertical, Spacing.xxs)
                .padding(.leading, Spacing.xxl)
                .padding(.trailing, Spacing.xxxl)
        }
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Spacing.md)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Spacing.xxl)
            }
        }
        .padding(.horizontal, -Spacing.xxl)
    }
}

/// A value to pick with one tap in the staged editor: a tablet strength, a
/// piece count, a drink.
struct StagedDoseValueChip: View {
    let title: Text
    let isSelected: Bool
    let pillHeight: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title
                .sectionLabel()
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 26)
                .padding(.horizontal, 13)
                .frame(height: pillHeight)
                .background(
                    isSelected ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                    in: skinChipShape(),
                )
                .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                .overlay(skinChipShape().stroke(isSelected ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
