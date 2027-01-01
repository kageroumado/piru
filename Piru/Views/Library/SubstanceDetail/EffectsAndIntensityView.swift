import SwiftUI

/// The pushed "Effects & Intensity" screen, reached from the Effects section's
/// "Show All". Surfaces the drug.community experiential data — the circular
/// dose-intensity dial and the grouped, frequency-ranked reported effects —
/// while keeping first-hand reports as a locale-appropriate outbound link.
///
/// When a substance has no drug.community coverage it degrades to the vetted
/// PsychonautWiki effects grouped by category (the prior "All effects" view).
struct EffectsAndIntensityView: View {
    let substanceName: String
    /// Whether to offer an experience-reports link at all (gated upstream).
    var showsExperienceReports = false

    @State private var model = EffectsIntensityModel()
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !model.spectrumBands.isEmpty {
                    DoseIntensityCard(
                        bands: model.spectrumBands,
                        bandDoseText: model.bandDoseText,
                        citationSlug: "drug.community",
                        citationDeepLink: model.drugCommunityDeepLink,
                        routeName: model.doseRouteName,
                    )
                    .padding(Spacing.xxl)
                    .themeCard()
                }

                if !model.reported.isEmpty {
                    reportedEffects
                } else if !model.fallbackGroups.isEmpty {
                    fallbackEffects
                }

                if showsExperienceReports, let link = reportsLink {
                    reportsCard(link)
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.lg)
        }
        .skinBackdrop()
        .navigationTitle(Text("Effects", comment: "Screen title"))
        .inlineNavigationTitle()
        .task(id: substanceName) { model.load(substanceName: substanceName) }
    }

    // MARK: reported effects (drug.community)

    private var reportedEffects: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.groupedReported, id: \.0) { domain, effects in
                Label {
                    Text(domain.localizedName)
                } icon: {
                    LegendDot(color: domain.color, size: .large)
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.top, domain == model.groupedReported.first?.0 ? 0 : 14)
                .padding(.bottom, Spacing.sm)
                .padding(.leading, Spacing.xs)

                VStack(spacing: 0) {
                    ForEach(effects) { effect in
                        EffectRow(effect: effect, maxFrequency: model.maxReportedFrequency)
                        if effect.id != effects.last?.id {
                            Divider().padding(.leading, Spacing.xs)
                        }
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.xs)
                .themeCard()
            }

            SourceAttributionRow(
                slug: "drug.community",
                label: "Effects",
                deepLink: model.drugCommunityDeepLink,
            )
            .padding(.horizontal, Spacing.xxs)
        }
    }

    // MARK: fallback (PsychonautWiki, no dc coverage)

    private var fallbackEffects: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(model.fallbackGroups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: ReferenceProse.localized(group.category))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .padding(.bottom, Spacing.sm)
                    VStack(spacing: 0) {
                        ForEach(group.effects, id: \.self) { effect in
                            HStack {
                                Text(verbatim: ReferenceProse.localized(effect)).font(.body)
                                Spacer()
                            }
                            .padding(.vertical, 11)
                            if effect != group.effects.last {
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.xxl)
                    .themeCard()
                }
            }
        }
    }

    // MARK: experience reports (locale-aware)

    private var isChineseLocale: Bool {
        locale.language.languageCode?.identifier == "zh"
    }

    /// Chinese users get native FreeODWiki reports; everyone else gets Erowid.
    private var reportsLink: (url: URL, chinese: Bool)? {
        if isChineseLocale, let slug = model.freeodwikiSlug,
           let url = AppSources.freeodwikiURL(slug: slug) {
            return (url, true)
        }
        if let url = AppSources.erowidSearchURL(substance: substanceName) {
            return (url, false)
        }
        return nil
    }

    private func reportsCard(_ link: (url: URL, chinese: Bool)) -> some View {
        Link(destination: link.url) {
            HStack(spacing: Spacing.xl) {
                Image(systemName: "text.book.closed")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if link.chinese {
                        Text("Read experience reports on FreeOD Wiki", comment: "Reports link, Chinese source")
                            .sectionLabel()
                    } else {
                        Text("Search experiences on Erowid", comment: "Reports link, Erowid")
                            .sectionLabel()
                    }
                    Text("First-hand reports. Opens in your browser.", comment: "Reports link caption")
                        .captionSecondary()
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.xxl)
            .themeCard()
        }
        .buttonStyle(.plain)
    }
}

/// One reported-effect row: name, a frequency bar, the report count, and the
/// dose band it emerges at.
private struct EffectRow: View {
    let effect: ReportedEffect
    let maxFrequency: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: Spacing.lg) {
                Text(verbatim: ReferenceProse.localized(effect.displayName))
                    .font(.body)
                    .lineLimit(1)
                Spacer(minLength: 8)
                FrequencyBar(fraction: Double(effect.reportCount) / Double(max(maxFrequency, 1)))
                    .frame(width: 80)
                Text("\(effect.reportCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(width: 34, alignment: .trailing)
            }
            if let band = effect.emergesBandName {
                Text("Emerges at \(band)", comment: "Effect dose-emergence caption")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ReferenceProse.localized(effect.displayName))
        .accessibilityValue(Text("\(effect.reportCount) reports"))
    }
}

@MainActor
@Observable
final class EffectsIntensityModel {
    var spectrumBands: [SpectrumBand] = []
    var bandDoseText: [Int: String] = [:]
    var doseRouteName: String?
    var reported: [ReportedEffect] = []
    var fallbackGroups: [EffectGroup] = []
    var freeodwikiSlug: String?
    var drugCommunityDeepLink: URL?

    var maxReportedFrequency: Int {
        reported.map(\.reportCount).max() ?? 1
    }

    var groupedReported: [(EffectDomain, [ReportedEffect])] {
        EffectDomain.allCases.compactMap { domain in
            let items = reported.filter { $0.domain == domain }
            return items.isEmpty ? nil : (domain, items)
        }
    }

    func load(substanceName: String) {
        let store = SubstanceStore.shared
        spectrumBands = store.spectrumBands(forSubstanceName: substanceName)
        reported = store.reportedEffects(forSubstanceName: substanceName)
        if reported.isEmpty {
            fallbackGroups = store.effectsByCategory(forSubstanceName: substanceName)
        }
        let substance = SubstanceLibrary.resolveFull(substanceName)
        if reported.isEmpty, fallbackGroups.isEmpty {
            let subjectiveGroups = store.subjectiveEffectsByCategory(forSubstanceName: substanceName)
            if !subjectiveGroups.isEmpty {
                fallbackGroups = subjectiveGroups
            } else if let substance, !substance.subjectiveEffects.isEmpty {
                var seen: Set<String> = []
                let names = substance.subjectiveEffects.map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
                if !names.isEmpty {
                    fallbackGroups = [EffectGroup(category: String(localized: "Reported effects"), effects: names)]
                }
            }
        }
        freeodwikiSlug = substance?.freeodwikiSlug
        if let substance {
            if let route = substance.routes.first(where: { $0.route == substance.defaultRoute })
                ?? substance.routes.first {
                bandDoseText = route.doses.bandDoseText(unit: route.unit)
                doseRouteName = route.route.displayName
            }
            drugCommunityDeepLink = SubstanceSourceLinks.deepLink("drug.community", substance: substance)
        }
    }
}

extension ReportedEffect {
    /// Localized name of the dose band this effect emerges at, if known.
    var emergesBandName: String? {
        guard let band = emergesBand else { return nil }
        let keys = ["Threshold", "Light", "Common", "Strong", "Heavy", "Overdose"]
        guard band >= 0, band < keys.count else { return nil }
        let dummy = SpectrumBand(bandIndex: band, bandKey: keys[band], summary: "", topEffects: [])
        return dummy.localizedBandName
    }
}

extension EffectDomain {
    var localizedName: String {
        switch self {
        case .emotional: String(localized: "Emotional", comment: "Effect domain")
        case .cognitive: String(localized: "Cognitive", comment: "Effect domain")
        case .sensory: String(localized: "Sensory", comment: "Effect domain")
        case .physical: String(localized: "Physical", comment: "Effect domain")
        case .social: String(localized: "Social", comment: "Effect domain")
        }
    }

    var color: Color {
        switch self {
        case .emotional: Oklch(l: 0.7043, c: 0.2079, h: 358.49).displayP3.color
        case .cognitive: Oklch(l: 0.6574, c: 0.1825, h: 260.53).displayP3.color
        case .sensory: Oklch(l: 0.7352, c: 0.1579, h: 69.20).displayP3.color
        case .physical: Oklch(l: 0.6850, c: 0.1569, h: 153.92).displayP3.color
        case .social: Oklch(l: 0.6699, c: 0.2053, h: 299.17).displayP3.color
        }
    }
}
