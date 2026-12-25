import SwiftUI

// MARK: - Lead

/// A card's finding in one line, with the sentence that qualifies it under it.
struct UsageLead: View {
    let lead: String
    var readout: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(lead)
                .font(.piru(.title3, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let readout {
                Text(readout)
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chips

/// One choice in a ``UsageChipPicker``.
struct UsageChip: Identifiable, Hashable {
    let id: Int
    let title: String
    let color: Color
}

/// The horizontal strip a card picks its substance from. With `allTitle` it
/// leads with a chip that clears the choice; without, one chip is always chosen.
struct UsageChipPicker: View {
    let chips: [UsageChip]
    var allTitle: LocalizedStringKey?
    @Binding var selection: Int?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.md) {
                if let allTitle {
                    chip(Text(allTitle), color: Theme.accent, isSelected: selection == nil) {
                        selection = nil
                    }
                }
                ForEach(chips) { item in
                    chip(Text(item.title), color: item.color, isSelected: selection == item.id) {
                        selection = allTitle != nil && selection == item.id ? nil : item.id
                    }
                }
            }
            .padding(.horizontal, 1)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func chip(_ title: Text, color: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: Spacing.xs) {
                DifferentiatedSelectionMark(isSelected: isSelected)
                title
                    .font(.caption2.weight(.medium))
            }
            .usageFilterPill(isSelected: isSelected, color: color)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

extension UsageSubstanceStyle {
    /// Picker chips for substance indices, in the order given.
    func chips(_ indices: [Int]) -> [UsageChip] {
        indices.map { UsageChip(id: $0, title: name($0), color: color($0)) }
    }
}

// MARK: - Bar list

/// One row of a ``UsageBarList``.
struct UsageBarItem: Identifiable {
    let id: Int
    let label: String
    /// The figure at the row's trailing edge.
    let value: String
    /// The bar's length against the list's longest, `0…1`.
    let fraction: Double
    let color: Color
    /// A legend dot before the label, for a row that stands for a substance.
    var showsDot = false
    /// What VoiceOver reads after the label; ``value`` when `nil`.
    var spoken: String?
}

/// Labeled horizontal bars: a name, its figure, and a bar against the longest.
struct UsageBarList: View {
    let items: [UsageBarItem]

    var body: some View {
        VStack(spacing: Spacing.lg) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(spacing: Spacing.sm) {
                        if item.showsDot {
                            LegendDot(color: item.color)
                        }
                        Text(item.label)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer(minLength: Spacing.md)
                        Text(item.value)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.secondaryLabel)
                            .monospacedDigit()
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    UsageMeter(fraction: item.fraction, color: item.color)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(item.label))
                .accessibilityValue(Text(item.spoken ?? item.value))
            }
        }
    }
}

/// A thin bar filled to `fraction` of its width.
struct UsageMeter: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        Capsule()
            .fill(Color.platformTertiarySystemFill)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule()
                        .fill(color)
                        .frame(width: max(height, geometry.size.width * min(max(fraction, 0), 1)))
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Split bar

/// One part of a ``UsageSplitBar``.
struct UsageSplitPart: Identifiable {
    let id: Int
    let label: String
    let count: Int
    let color: Color
}

/// A whole divided into its parts, with a legend that names and counts each.
struct UsageSplitBar: View {
    let parts: [UsageSplitPart]

    var body: some View {
        let total = max(parts.reduce(0) { $0 + $1.count }, 1)
        VStack(alignment: .leading, spacing: Spacing.md) {
            GeometryReader { geometry in
                HStack(spacing: Spacing.xxs) {
                    ForEach(parts.filter { $0.count > 0 }) { part in
                        RoundedRectangle(cornerRadius: Theme.CornerRadius.tiny)
                            .fill(part.color)
                            .frame(width: max(3, (geometry.size.width - 2 * CGFloat(parts.count - 1)) * CGFloat(part.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            FlowLayout(spacing: Spacing.xl) {
                ForEach(parts.filter { $0.count > 0 }) { part in
                    HStack(spacing: Spacing.xs) {
                        LegendDot(color: part.color, size: .compact)
                        Text(part.label)
                            .font(.caption2)
                        Text("\(part.count)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Show all

/// The line under a truncated list that opens the rest of it. A list longer
/// than `limit` opens to its first `limit` rows and says so.
struct UsageShowAllButton: View {
    let total: Int
    var limit = UsageShowAllButton.defaultLimit
    @Binding var isExpanded: Bool

    /// The most rows an opened list draws.
    static let defaultLimit = 30

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            label
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var label: Text {
        if isExpanded { return Text("Show fewer") }
        return total > limit ? Text("Show \(limit) of \(total)") : Text("Show all \(total)")
    }
}

extension Array {
    /// The rows a list with a ``UsageShowAllButton`` draws: the first
    /// `collapsed`, or once opened the first `limit`.
    func shown(expanded: Bool, collapsed: Int, limit: Int = UsageShowAllButton.defaultLimit) -> [Element] {
        Array(prefix(expanded ? limit : collapsed))
    }
}

// MARK: - Legend

/// A static legend: a swatch and a name per series.
struct UsageLegendRow: View {
    let items: [(name: String, color: Color)]

    var body: some View {
        FlowLayout(spacing: Spacing.xl) {
            ForEach(items, id: \.name) { item in
                HStack(spacing: Spacing.xs) {
                    LegendDot(color: item.color, size: .compact)
                    Text(item.name)
                        .font(.caption2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A caption under or over a chart: what its marks are.
struct UsageCaption: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Figures

/// A number over its unit, as the cards that open with a row of figures show them.
struct UsageStat: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(value)
                .font(.piru(.title3, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
