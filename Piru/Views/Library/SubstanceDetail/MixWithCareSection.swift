import SwiftUI

/// Prioritized interaction safety card on the substance detail screen.
///
/// Orders direct pharmacodynamic and severe pharmacokinetic risks above enzyme-mediated
/// drug-level changes: Don't mix → Use with caution → Weaker or blunted → Usually low risk.
struct MixWithCareSection: View {
    let substance: Substance
    let collisions: [MixCollisionInsight]
    let valvularWarning: ValvularWarning?
    let majorOffTargets: [DetailOffTargetInsight]
    let contraceptionCaution: MetabolicModulation.Modulator?

    @Environment(\.appNavigator) private var navigator

    private var avoidItems: [MixCollisionInsight] {
        collisions.filter { $0.severity == .avoid }
    }

    private var cautionItems: [MixCollisionInsight] {
        collisions.filter { $0.severity == .caution }
    }

    private var bluntItems: [MixCollisionInsight] {
        collisions.filter { $0.severity == .blunts }
    }

    private var lowRiskItems: [MixCollisionInsight] {
        collisions.filter { $0.severity == .lowRisk }
    }

    private var hasDirectSafety: Bool {
        !avoidItems.isEmpty
            || !cautionItems.isEmpty
            || !bluntItems.isEmpty
            || !lowRiskItems.isEmpty
            || valvularWarning != nil
            || !majorOffTargets.isEmpty
            || contraceptionCaution != nil
    }

    var body: some View {
        if hasDirectSafety {
            Section {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Mix With Care")
                        .sectionLabel()

                    if !avoidItems.isEmpty {
                        SafetyOutcomeBand(
                            symbol: "xmark.octagon.fill",
                            title: "Don't mix",
                            tint: .dangerText,
                            fill: .dangerAccent,
                        ) {
                            ForEach(avoidItems) { item in
                                CollisionInsightRow(item: item) { name in
                                    navigator.push(.substance(name: name))
                                }
                            }
                        }
                    }

                    if !cautionItems.isEmpty || valvularWarning != nil || !majorOffTargets.isEmpty || contraceptionCaution != nil {
                        SafetyOutcomeBand(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Use with caution",
                            tint: .cautionText,
                            fill: .cautionAccent,
                        ) {
                            ForEach(cautionItems) { item in
                                CollisionInsightRow(item: item) { name in
                                    navigator.push(.substance(name: name))
                                }
                            }
                            if let valvularWarning {
                                ValvularWarningBanner(warning: valvularWarning, accent: substance.category.color)
                            }
                            if let contraceptionCaution {
                                ContraceptionCautionBanner(inducer: contraceptionCaution)
                            }
                            ForEach(majorOffTargets.prefix(2)) { off in
                                OffTargetHighlightRow(offTarget: off)
                            }
                        }
                    }

                    if !bluntItems.isEmpty {
                        SafetyOutcomeBand(
                            symbol: "arrow.down.circle.fill",
                            title: "Weaker or blunted",
                            tint: .infoText,
                            fill: .infoAccent,
                        ) {
                            ForEach(bluntItems) { item in
                                CollisionInsightRow(item: item) { name in
                                    navigator.push(.substance(name: name))
                                }
                            }
                        }
                    }

                    if !lowRiskItems.isEmpty {
                        SafetyOutcomeBand(
                            symbol: "info.circle.fill",
                            title: "Usually low risk",
                            tint: .infoText,
                            fill: .infoAccent,
                        ) {
                            ForEach(lowRiskItems) { item in
                                CollisionInsightRow(item: item) { name in
                                    navigator.push(.substance(name: name))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Enzyme-mediated drug-level bridge card on the substance detail screen.
struct DrugLevelsEnzymeSection: View {
    let substanceName: String
    let hubs: [EnzymeBridgeHub]

    @Environment(\.appNavigator) private var navigator

    private var outgoingHubs: [EnzymeBridgeHub] {
        hubs.filter { $0.direction == .blocksOthers || $0.direction == .speedsOthers }
    }

    private var incomingHubs: [EnzymeBridgeHub] {
        hubs.filter { $0.direction == .clearedBy }
    }

    var body: some View {
        if !outgoingHubs.isEmpty || !incomingHubs.isEmpty {
            Section {
                DirectionalEnzymeBridgeView(
                    substanceName: substanceName,
                    outgoingHubs: outgoingHubs,
                    incomingHubs: incomingHubs,
                    onSelectDrug: { name in
                        navigator.push(.substance(name: name))
                    },
                )
            }
        }
    }
}

/// Standalone thermoregulation & hydration guidance card with rendered inline Markdown.
struct WaterHeatDetailSection: View {
    let guidance: WaterHeatGuidance
    let accent: Color
    let labelColor: Color

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Label("Water & Heat", systemImage: "drop.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 6)
                    EditorialPill(
                        label: Text(verbatim: SafetyProse.localized(guidance.headline)),
                        foreground: labelColor,
                        background: accent.opacity(Theme.Opacity.tint),
                    )
                    .accessibilityLabel(Text("Guideline: \(SafetyProse.localized(guidance.headline))"))
                }
                Text(AttributedString(markdownOrPlain: SafetyProse.localized(guidance.body)))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Standalone Common Myths card wrapping ``MythBustList``.
struct CommonMythsDetailSection: View {
    let misconceptions: [MythBust]
    let accent: Color

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Common Myths")
                    .sectionLabel()
                MythBustList(misconceptions: misconceptions, accent: accent)
            }
        }
    }
}

// MARK: - Subviews

private struct SafetyOutcomeBand<Content: View>: View {
    let symbol: String
    let title: LocalizedStringResource
    let tint: Color
    let fill: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, Spacing.xs)
            .background(fill.opacity(Theme.Opacity.tint), in: skinChipShape())

            VStack(alignment: .leading, spacing: Spacing.md) {
                content()
            }
            .padding(.leading, Spacing.xxs)
        }
    }
}

private struct CollisionInsightRow: View {
    let item: MixCollisionInsight
    let onSelectDrug: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(verbatim: SafetyProse.title(item.title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                if !item.reasonTag.isEmpty {
                    Text(verbatim: SafetyProse.localized(item.reasonTag))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }

            if let weeks = item.washoutWeeks {
                Label("Wait \(weeks) weeks after stopping", systemImage: "clock.badge.exclamationmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.dangerText)
            }

            if !item.exampleDrugs.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(item.exampleDrugs, id: \.self) { drug in
                        CollisionDrugPill(
                            name: drug,
                            isAvoid: item.severity == .avoid,
                            onTap: onSelectDrug,
                        )
                    }
                }
            } else if !item.shortNote.isEmpty {
                Text(AttributedString(markdownOrPlain: SafetyProse.localized(item.shortNote)))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct CollisionDrugPill: View {
    let name: String
    let isAvoid: Bool
    let onTap: (String) -> Void

    var body: some View {
        if let substance = SubstanceLibrary.lookup(name) {
            Button { onTap(name) } label: { pillContent(substance.displayTitle) }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens \(substance.displayTitle)"))
        } else {
            pillContent(SafetyProse.title(name))
        }
    }

    private func pillContent(_ title: String) -> some View {
        HStack(spacing: Spacing.xs) {
            if isAvoid {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.dangerText)
                    .accessibilityHidden(true)
            }
            Text(verbatim: title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.platformTertiarySystemFill, in: skinChipShape())
        .accessibilityElement(children: .combine)
    }
}

private struct OffTargetHighlightRow: View {
    let offTarget: DetailOffTargetInsight

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: SafetyProse.localized(offTarget.target))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
            if !offTarget.consequence.isEmpty {
                Text(verbatim: SafetyProse.localized(offTarget.consequence))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
