import SwiftUI

/// **Genetics** — the genes whose variants change what this substance does, and
/// what carrying one means, each row carrying the study behind it.
struct PharmacogeneticsSection: View {
    let substance: Substance
    let model: SubstanceDetailModel

    @State private var profileStore = UserProfileStore.shared
    /// Folded by default unless a row matches the user's configured metabolizer status.
    @State private var isExpanded: Bool?

    private var profile: PharmacogeneticProfile {
        profileStore.pharmacogeneticProfile
    }

    private var hasAnyMatch: Bool {
        model.pharmacogenetics.contains {
            !PharmacogeneticMatch.matches(gene: $0.gene, profile: profile).isEmpty
        }
    }

    private var expandedBinding: Binding<Bool> {
        Binding(
            get: { isExpanded ?? hasAnyMatch },
            set: { isExpanded = $0 },
        )
    }

    var body: some View {
        if !model.pharmacogenetics.isEmpty {
            CollapsibleSection(
                "Genetics",
                count: model.pharmacogenetics.count,
                isExpanded: expandedBinding,
            ) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ForEach(model.pharmacogenetics) { hit in
                        let matches = PharmacogeneticMatch.matches(gene: hit.gene, profile: profile)
                        PharmacogeneticRow(hit: hit, accent: substance.category.color, matches: matches)
                        if hit.id != model.pharmacogenetics.last?.id { Divider() }
                    }
                    if hasAnyMatch {
                        Text("Reference highlight only — modeled curves remain unchanged.")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
        }
    }
}

/// One gene: its name, what a variant does, and the study.
struct PharmacogeneticRow: View {
    let hit: SubstanceStore.PharmacogeneticHit
    let accent: Color
    var matches: [PharmacogeneticMatch] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // `verbatim`: gene symbols and rsIDs are nomenclature, not copy.
            Text(verbatim: hit.gene)
                .font(.subheadline.weight(.semibold).monospaced())
                .fixedSize(horizontal: false, vertical: true)
            if !matches.isEmpty {
                FlowLayout(spacing: Spacing.xs) {
                    ForEach(matches) { match in
                        let statusText = String(localized: match.status.displayName)
                        let tint: Color = match.status.isNonStandard ? .cautionText : Theme.accent
                        let fill: Color = match.status.isNonStandard ? .cautionAccent : Theme.accent
                        Text("Matches your \(match.enzyme.rawValue) status: \(statusText)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, 3)
                            .background(fill.opacity(Theme.Opacity.tint), in: skinChipShape())
                    }
                }
            }
            Text(verbatim: ReferenceProse.localized(hit.phenotypeEffects))
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            sourceLine(slug: hit.sourceSlug, detail: nil, citation: hit.citation, accent: accent)
        }
        .padding(matches.isEmpty ? 0 : Spacing.sm)
        .background(
            matches.isEmpty
                ? Color.clear
                : (matches.contains(where: \.status.isNonStandard) ? Color.cautionAccent : Theme.accent).opacity(0.08),
            in: .rect(cornerRadius: Theme.CornerRadius.input, style: .continuous),
        )
        .accessibilityElement(children: .combine)
    }
}

/// **Target evidence** — what the binding actually does, where the row is not a
/// Kᵢ: which signaling pathway an agonist favors, what complex the receptor
/// sits in, and what a scan of a living brain measured.
///
/// One section rather than three, because all three answer the same follow-up
/// question to an affinity table, and three self-hiding sections would cost
/// more screen than their rows are worth. The chip says which kind each row is.
struct TargetEvidenceSection: View {
    let substance: Substance
    let model: SubstanceDetailModel

    @State private var isExpanded = false

    var body: some View {
        if !model.targetEvidence.isEmpty {
            CollapsibleSection(
                "Target Evidence",
                count: model.targetEvidence.count,
                isExpanded: $isExpanded,
            ) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ForEach(model.targetEvidence) { item in
                        TargetEvidenceRow(item: item, accent: substance.category.color)
                        if item.id != model.targetEvidence.last?.id { Divider() }
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
        }
    }
}

struct TargetEvidenceRow: View {
    let item: SubstanceStore.TargetEvidence
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Spacing.sm) {
                // `verbatim`: a target, a complex or a scan modality — lab
                // nomenclature authored in the DB, not catalog keys.
                Text(verbatim: ReferenceProse.localized(item.subject))
                    .sectionLabel()
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(item.kind.label)
                    .capsuleChip(text: Theme.secondaryLabel, fill: accent)
            }
            Text(verbatim: ReferenceProse.localized(item.finding))
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            sourceLine(slug: item.sourceSlug, detail: nil, citation: item.citation, accent: accent)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The cascade a substance sets off after it binds, rendered inside the
/// Pharmacology card rather than as a section of its own: it is the second half
/// of the sentence the card's first half started.
struct SignalingCascadeRow: View {
    let cascade: SubstanceStore.SignallingCascade
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Titled, because it sits directly under the mechanism paragraph in
            // the same card and above the same attribution row. Untitled, the
            // two read as one description written twice, slightly differently.
            // Matches the card's own "Acts on" label.
            Text("Downstream")
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 1)
            // Authored as an arrow chain ("NMDA block -> glutamate surge -> AMPA
            // -> BDNF/TrkB -> mTORC1"), which is the notation the field uses and
            // reads far denser than the same claim as prose.
            Text(verbatim: ReferenceProse.localized(cascade.summary))
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            sourceLine(slug: cascade.sourceSlug, detail: nil, citation: cascade.citation, accent: accent)
        }
        .padding(.top, Spacing.md)
        .accessibilityElement(children: .combine)
    }
}

/// One concentration threshold: the effect, where it starts, and where it is
/// full.
///
/// The range is written `70 – 200 ng/mL` when both ends are concentrations, and
/// as a bare threshold otherwise. `peak_effect` is not always a concentration —
/// citalopram's QTc row keeps 18.5 milliseconds of prolongation in that column —
/// so the second number is only given the unit when it is larger than the
/// first, which is the one thing every real concentration pair has in common.
struct ConcentrationThresholdRow: View {
    let hit: SubstanceStore.ConcentrationThreshold
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Text(verbatim: ReferenceProse.localized(hit.effect))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(verbatim: rangeText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .layoutPriority(1)
            }
            // A plasma concentration means nothing to most readers until it is
            // a dose. Estimated, and marked as one — see ``DoseEquivalent``.
            if let anchor = hit.doseEquivalent {
                let amount = anchor.displayAmount
                Text("≈ \(amount.value.doseFormatted) \(amount.unit.unitDisplay(for: amount.value)) \(anchor.route.displayName.lowercased()) at \(anchor.weightKg.doseFormatted) kg")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            sourceLine(slug: hit.sourceSlug, detail: nil, citation: hit.citation, accent: accent)
                .font(.caption2)
        }
        .accessibilityElement(children: .combine)
    }

    private var rangeText: String {
        guard let threshold = hit.threshold else {
            return hit.peak.map { "\(chemNumber($0)) \(hit.unit)" } ?? ""
        }
        guard let peak = hit.peak, peak > threshold else {
            return "\(chemNumber(threshold)) \(hit.unit)"
        }
        return "\(chemNumber(threshold))–\(chemNumber(peak)) \(hit.unit)"
    }
}
