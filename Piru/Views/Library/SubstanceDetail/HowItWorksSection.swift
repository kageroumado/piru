import SwiftUI

/// Visual "How It Works" mechanism and receptor card.
///
/// Unifies the mechanism headline, provenance-gated ``ClassSignatureView``, calibrated
/// primary receptor bars (with optional nM/species disclosure), unbarred downstream
/// pathways, signaling cascade, and source attribution into one non-redundant surface.
struct HowItWorksSection: View {
    let substance: Substance
    let model: SubstanceDetailModel
    let policy: DisclosurePolicy
    let onGlossary: (PharmacologyGlossarySheet.Topic) -> Void

    @State private var isExpanded: Bool?
    @State private var showLabValues = false
    @State private var expandProse = false

    private var insights: SubstanceDetailInsights {
        model.detailInsights
    }

    private var visibleTargets: [UnifiedReceptorTarget] {
        Array(insights.targets.prefix(6))
    }

    private var composedMechanism: MechanismOfAction? {
        MechanismOfActionDatabase.resolvedMechanism(
            dbMechanism: substance.mechanismOfAction,
            category: substance.category,
        )
    }

    private var defaultExpanded: Bool {
        policy.mechanismDefaultExpanded
    }

    private var expandedBinding: Binding<Bool> {
        Binding(
            get: { isExpanded ?? defaultExpanded },
            set: { isExpanded = $0 },
        )
    }

    private var hasContent: Bool {
        !visibleTargets.isEmpty
            || composedMechanism != nil
            || model.classSignature != nil
            || !insights.downstreamTargets.isEmpty
            || model.signalingCascade != nil
    }

    var body: some View {
        if policy.showsMechanism, hasContent {
            if defaultExpanded {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        HStack(spacing: Spacing.sm) {
                            Text("How It Works")
                                .sectionLabel()
                            Button {
                                onGlossary(.mechanism)
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("What do these mean?")
                            Spacer(minLength: 6)
                            if !visibleTargets.isEmpty {
                                Text("^[\(visibleTargets.count) target](inflect: true)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Theme.secondaryLabel)
                            }
                        }
                        cardBody
                    }
                }
            } else {
                CollapsibleSection(
                    "How It Works",
                    count: visibleTargets.isEmpty ? nil : visibleTargets.count,
                    onInfo: { onGlossary(.mechanism) },
                    isExpanded: expandedBinding,
                ) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        cardBody
                    }
                    .padding(.top, Spacing.sm)
                }
            }
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        if let ingredient = ActiveIngredient.resolve(substance.name) {
            ActiveIngredientNote(
                preparation: substance.displayTitle,
                ingredient: ingredient,
                accent: substance.category.color,
            )
        }

        if let headline = composedMechanism?.displaySummary, !headline.isEmpty {
            mechanismHeadline(headline)
        }

        if let signature = model.classSignature {
            ClassSignatureView(signature: signature, accent: substance.category.color)
        }

        if !visibleTargets.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(visibleTargets) { target in
                    CalibratedTargetRow(
                        target: target,
                        accent: substance.category.color,
                        showLabValues: showLabValues,
                    )
                }
            }

            if visibleTargets.contains(where: { $0.bestValueNM != nil }) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { showLabValues.toggle() }
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(showLabValues ? "Hide lab values" : "Show lab binding values (nM · species)")
                            .font(.caption.weight(.semibold))
                        Image(systemName: showLabValues ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        } else if let description = composedMechanism?.displayDescription, !description.isEmpty {
            Text(verbatim: description)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(expandProse ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
            if ProseLength.exceeds(220, description) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expandProse.toggle() }
                } label: {
                    Text(expandProse ? "Show less" : "Show full mechanism")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }

        if !insights.downstreamTargets.isEmpty || model.signalingCascade != nil {
            Divider().opacity(0.45)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("DOWNSTREAM EFFECTS")
                    .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(Theme.secondaryLabel)
                if !insights.downstreamTargets.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(insights.downstreamTargets.prefix(6), id: \.self) { name in
                            Text(verbatim: name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Theme.secondaryLabel)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, Spacing.xs)
                                .background(Color.platformTertiarySystemFill, in: skinChipShape())
                        }
                    }
                }
                if let cascade = model.signalingCascade {
                    Text(verbatim: ReferenceProse.localized(cascade.summary))
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    sourceLine(
                        slug: cascade.sourceSlug,
                        detail: nil,
                        citation: cascade.citation,
                        accent: substance.category.color,
                    )
                }
            }
        }

        if let slug = model.provenance?.mechanismSource {
            SourceAttributionRow(
                slug: slug,
                label: "Mechanism",
                deepLink: SubstanceSourceLinks.deepLink(slug, substance: substance),
                substanceName: substance.name,
                field: .mechanism,
            )
        }
    }

    /// A long headline's lead clause and the rest of it: English breaks at its first
    /// semicolon, Japanese after its first sentence. `nil` keeps the headline whole.
    static func splitHeadline(_ headline: String) -> (lead: String, rest: String)? {
        guard ProseLength.exceeds(65, headline) else { return nil }
        let lead: Substring
        let rest: Substring
        if let semi = headline.firstIndex(of: ";") {
            lead = headline[..<semi]
            rest = headline[headline.index(after: semi)...]
        } else if let stop = headline.firstIndex(of: "。"), headline.index(after: stop) < headline.endIndex {
            lead = headline[...stop]
            rest = headline[headline.index(after: stop)...]
        } else {
            return nil
        }
        return (lead.trimmingCharacters(in: .whitespaces), rest.trimmingCharacters(in: .whitespaces))
    }

    @ViewBuilder
    private func mechanismHeadline(_ headline: String) -> some View {
        if let (lead, rest) = Self.splitHeadline(headline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: lead)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                if !rest.isEmpty {
                    Text(verbatim: rest.prefix(1).uppercased() + rest.dropFirst())
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text(verbatim: headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
        }
    }
}

private struct CalibratedTargetRow: View {
    let target: UnifiedReceptorTarget
    let accent: Color
    let showLabValues: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: target.roleSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(target.isNegligible ? Theme.secondaryLabel : accent)
                    .frame(width: 15)
                    .accessibilityHidden(true)

                HStack(spacing: Spacing.xs) {
                    Text(verbatim: target.name)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(target.isNegligible ? Theme.secondaryLabel : Color.primary)
                    if let system = target.plainSystem {
                        Text(verbatim: system)
                            .scaledSystemFont(size: 10, weight: .regular, relativeTo: .caption2)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .frame(minWidth: 116, alignment: .leading)

                Text(target.isNegligible ? "Negligible" : target.actionKind.localizedLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(width: 82, alignment: .leading)
                    .lineLimit(1)

                BioPercentBar(
                    percent: target.visualStrength * 100.0,
                    accent: target.isNegligible ? Theme.secondaryLabel : accent,
                )
                .frame(height: 7)
            }
            .accessibilityElement(children: .combine)

            if showLabValues, let affinity = target.formattedAffinity {
                HStack(spacing: Spacing.sm) {
                    Text(verbatim: "\(target.measureKind) \(affinity)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                    if let species = target.species, !species.isEmpty {
                        Text(verbatim: species)
                            .scaledSystemFont(size: 9, weight: .semibold, relativeTo: .caption2)
                            .foregroundStyle(species.lowercased().contains("human") ? Color.infoText : Theme.secondaryLabel)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.platformTertiarySystemFill, in: skinChipShape())
                    }
                }
                .padding(.leading, 23)
            }
        }
    }
}

extension UnifiedReceptorTarget.ActionKind {
    var localizedLabel: LocalizedStringResource {
        switch self {
        case .releases: "Releases"
        case .blocksReuptake: "Boosts level"
        case .blocks: "Blocks"
        case .quiets: "Quiets"
        case .partial: "Partial"
        case .activates: "Activates"
        case .amplifies: "Amplifies"
        case .modulates: "Modulates"
        }
    }
}
