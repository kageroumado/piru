import SwiftUI

/// Compact "Reported Effects" card on the main substance detail screen.
///
/// Replaces the 280pt inline dose-intensity dial on the main scroll so the primary page
/// stays scannable, while pushing ``EffectsAndIntensityView`` (which hosts the interactive
/// dial and full domain-grouped effect list) from "All effects".
struct CompactEffectsSection: View {
    let substance: Substance
    let policy: DisclosurePolicy
    @Binding var showAllEffects: Bool

    @State private var bands: [SpectrumBand] = []
    @State private var dcDeepLink: URL?

    private let mainEffectsLimit = 6

    private var commonBand: SpectrumBand? {
        bands.first(where: { $0.bandKey.lowercased() == "common" }) ?? bands.first
    }

    private var commonDoseText: String? {
        guard let route = substance.routes.first(where: { $0.route == substance.defaultRoute })
            ?? substance.routes.first else {
            return nil
        }
        return route.doses.bandDoseText(unit: route.unit)[2]
    }

    var body: some View {
        content
            .task(id: "\(substance.name)|\(ContentLanguage.current.rawValue)") {
                bands = SubstanceStore.shared.spectrumBands(forSubstanceName: substance.name)
                dcDeepLink = SubstanceSourceLinks.deepLink("drug.community", substance: substance)
            }
    }

    @ViewBuilder
    private var content: some View {
        if substance.displayClass != .nonRecreational {
            if let band = commonBand {
                spectrumCard(band)
            } else {
                fallbackEffectsSection
            }
        }
    }

    private func spectrumCard(_ band: SpectrumBand) -> some View {
        let maxCount = max(band.topEffects.map(\.frequency).max() ?? 1, 1)

        return Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    Text("Reported Effects")
                        .sectionLabel()
                    Spacer(minLength: 6)
                    if let dose = commonDoseText {
                        Text("At \(dose)", comment: "Common dose label on Reported Effects card")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, 3)
                            .background(Color.platformTertiarySystemFill, in: skinChipShape())
                    }
                }

                if !band.summary.isEmpty {
                    Text(verbatim: ReferenceProse.localized(band.summary))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: Spacing.sm) {
                    ForEach(band.topEffects.prefix(4), id: \.name) { effect in
                        HStack(spacing: Spacing.sm) {
                            Text(verbatim: ReferenceProse.localized(effect.displayName))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            FrequencyBar(fraction: Double(effect.frequency) / Double(maxCount))
                                .frame(width: 68)
                            Text("\(effect.frequency) reports")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.secondaryLabel)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: 74, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                HStack(spacing: SourceAttributionRow.glyphSpacing) {
                    SourceAttributionGlyph()
                    Text("User reports")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    if let dcDeepLink {
                        Link(destination: dcDeepLink) {
                            Text(verbatim: "substance.wiki")
                                .font(.caption2)
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(verbatim: "substance.wiki")
                            .font(.caption2)
                            .foregroundStyle(Theme.accent)
                    }
                    Spacer(minLength: 8)
                    Button {
                        showAllEffects = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("All effects")
                                .font(.caption2.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, Spacing.xxs)
            }
        }
    }

    @ViewBuilder
    private var fallbackEffectsSection: some View {
        let curated = policy.showsRichSubjective ? substance.subjectiveEffects : []
        let hasAllEffects = !substance.effects.isEmpty
        let mainEffects = Array(curated.prefix(mainEffectsLimit))
        let showsMoreEffects = curated.count > mainEffects.count || substance.effects.count > curated.count

        if !mainEffects.isEmpty || hasAllEffects {
            Section {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    HStack {
                        Text("Reported Effects")
                            .sectionLabel()
                        Spacer()
                        if showsMoreEffects || (mainEffects.isEmpty && hasAllEffects) {
                            Button {
                                showAllEffects = true
                            } label: {
                                HStack(spacing: 3) {
                                    Text("All effects")
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .accessibilityHidden(true)
                                }
                                .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !mainEffects.isEmpty, mainEffects.contains(where: { !$0.description.isEmpty }) {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            ForEach(mainEffects, id: \.name) { effect in
                                VStack(alignment: .leading, spacing: Spacing.xxs) {
                                    Text(verbatim: ReferenceProse.localized(effect.name))
                                        .font(.subheadline.weight(.medium))
                                    if !effect.description.isEmpty {
                                        Text(verbatim: ReferenceProse.localized(effect.description))
                                            .captionSecondary()
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    } else {
                        let chips = !mainEffects.isEmpty ? mainEffects.map(\.name) : Array(substance.effects.prefix(8))
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(chips, id: \.self) { effect in
                                Text(verbatim: ReferenceProse.localized(effect))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.platformTertiarySystemFill, in: skinChipShape())
                            }
                        }
                    }
                }
            }
        }
    }
}
