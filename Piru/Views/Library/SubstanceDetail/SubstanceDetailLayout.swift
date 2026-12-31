import SwiftUI

/// The placement-driven composition of the substance-detail screen. It coordinates
/// the visual detail sections and decides — per the user's disclosure tier and the
/// compound's spine — which sections render inline, which start folded, and which
/// are hidden. The single source of truth is ``DisclosurePolicy/placement(for:spine:)``.
struct SubstanceDetailLayout: View {
    let substance: Substance
    /// Threaded separately from `substance`: `Substance` is `Equatable` on `id`
    /// alone, so diffing `substance` misses personalized `Display as` renames
    /// and route overrides unless their values sit as explicit stored inputs.
    let displayTitle: String
    let originalNameSubtitle: String?
    let personalOverride: CustomSubstanceEntry?
    /// Threaded separately from `substance` so it survives the shell→full-record
    /// swap: `Substance` is `Equatable` on `id` alone, so diffing `substance`
    /// can't see the overview appear and SwiftUI would skip this whole layout.
    let overview: SubstanceOverview?
    let model: SubstanceDetailModel
    let policy: DisclosurePolicy
    let profile: UserProfile
    let routes: RouteResolution
    let routeSelection: Binding<RouteOfAdministration>
    let saltSelection: Binding<String?>
    let isomerSelection: Binding<String?>
    /// The product the page opened on, preselected in Branded formulations.
    @Binding var selectedProduct: SubstanceStore.BrandProduct?
    let historyEntries: [DoseEntry]
    let inventoryItems: [InventoryItem]
    let selectedSaltForm: String?
    /// The user's personal-override notes for this substance, if any.
    let personalNotes: String?
    let showAllEffects: Binding<Bool>
    let onOpenNervewingReport: (NervewingReport) -> Void
    let onGlossary: (PharmacologyGlossarySheet.Topic) -> Void

    private func placement(_ section: DetailSection) -> SectionPlacement {
        policy.placement(for: section, displayClass: substance.displayClass)
    }

    private var insights: SubstanceDetailInsights {
        model.detailInsights
    }

    private var majorOffTargets: [DetailOffTargetInsight] {
        insights.offTargets.filter { $0.concernLevel.lowercased() == "high" }
    }

    /// Acute polymorphic prodrug conversions whose metabolizer variation chart adds
    /// information not already captured by the dual-curve washout chart (e.g., Codeine → Morphine).
    /// Excludes multi-day washout metabolites (e.g., Norfluoxetine) already charted in `InYourBodyDetailSection`.
    private var polymorphicMetabolites: [ActiveMetabolite] {
        model.activeMetabolites.filter {
            $0.conversionVariesByGenetics && $0.isMateriallyActive && ($0.halfLifeMinutes ?? 0) < 1440
        }
    }

    var body: some View {
        // Header — identity above the fold: name, category chip, unified status/Rx/OTC
        // pill, optional enzyme-perpetrator warning, and curated aliases.
        SubstanceDetailHeader(
            substance: substance,
            displayTitle: displayTitle,
            originalNameSubtitle: originalNameSubtitle,
            insights: insights,
        )

        // Your history — the user's own data leads (only when entries exist).
        if !historyEntries.isEmpty {
            HistorySection(entries: historyEntries, model: model, defaultUnit: substance.defaultUnit)
            if substance.name.caseInsensitiveCompare("Caffeine") == .orderedSame {
                CaffeineBedtimeDetailSection(historyEntries: historyEntries, accent: substance.category.color)
            }
            ToleranceRecoveryTipSection(timestamps: historyEntries.map(\.timestamp))
            if let analyte = DepotLevels.analyte(forSubstanceUID: substance.substanceUID) {
                DepotLevelsSection(analyte: analyte)
            }
        }

        // Dose & Duration — inline on the recreational spine; falls back to isolated
        // Nervewing n=1 estimates for rare compounds with zero standard dose/duration.
        if placement(.doseDuration) == .inline {
            if routes.activeSubstanceRoute != nil {
                DoseDurationSection(
                    routes: routes,
                    routeSelection: routeSelection,
                    saltSelection: saltSelection,
                    isomerSelection: isomerSelection,
                    provenance: model.provenance,
                    model: model,
                    selectedProduct: $selectedProduct,
                )
            } else if let nw = model.nervewingData, nw.hasFallbackDoseOrDuration {
                NervewingFallbackDoseSection(
                    substance: substance,
                    data: nw,
                    onOpenReport: onOpenNervewingReport,
                )
            }
            WikiDoseReferenceSection(records: model.wikiDoseReferences)
        }

        WikiTimingSection(records: model.wikiTimings)

        // Safety & Interactions — prioritized direct collisions above directional
        // enzyme-level bridges, shown on both recreational and medical spines.
        MixWithCareSection(
            substance: substance,
            collisions: insights.bodyCollisions,
            valvularWarning: model.valvularWarning,
            majorOffTargets: majorOffTargets,
            contraceptionCaution: model.contraceptionCaution,
        )

        DrugLevelsEnzymeSection(
            substanceName: substance.displayTitle,
            hubs: insights.enzymeHubs,
        )

        // Overview prose — supports FreeOD Wiki and Nervewing fills/replacements.
        OverviewSection(
            overview: overview,
            substance: substance,
            leadNervewingReport: model.nervewingData?.leadReport,
            onOpenNervewingReport: onOpenNervewingReport,
        )

        // Inventory — directly under Overview.
        InventoryStockSection(
            substanceName: substance.name,
            selectedSaltForm: selectedSaltForm,
            inventoryItems: inventoryItems,
        )
        .ownRecordsOnly()

        // Reported Effects — compact summary + top 4 bars on the main screen;
        // "All effects" pushes the interactive dial and full grouped list.
        if placement(.effects) == .inline {
            CompactEffectsSection(substance: substance, policy: policy, showAllEffects: showAllEffects)
        }

        // First-person field reports (Nervewing), collapsed by default.
        if let nw = model.nervewingData {
            NervewingReportsSection(
                substance: substance,
                data: nw,
                onOpenReport: onOpenNervewingReport,
            )
        }

        // Class-specific ladders (self-hide outside benzodiazepines / antidepressants).
        BenzoDurationSection(substance: substance, model: model)
        DrugClassSection(substance: substance)

        // In Your Body — cross-route absorption, dual-curve active-metabolite clearance,
        // deduplicated metabolites, and folded PK study details.
        if placement(.pharmacokinetics) != .hidden {
            InYourBodyDetailSection(
                substance: substance,
                model: model,
                policy: policy,
                onGlossary: onGlossary,
            )
        }

        // Polymorphic active-metabolite conversion chart (e.g., Codeine → Morphine CYP2D6).
        if !polymorphicMetabolites.isEmpty {
            AlsoActiveSection(
                substance: substance,
                model: model,
                metabolites: polymorphicMetabolites,
                onGlossary: onGlossary,
            )
        }

        // How It Works — mechanism headline, class signature, calibrated target bars,
        // unbarred downstream effects, and signaling cascade.
        if placement(.mechanism) != .hidden {
            HowItWorksSection(
                substance: substance,
                model: model,
                policy: policy,
                onGlossary: onGlossary,
            )
        }

        // Water & Heat + Common Myths (recreational spine only).
        if placement(.water) == .inline, let water = substance.waterHeat {
            WaterHeatDetailSection(
                guidance: water,
                accent: substance.category.color,
                labelColor: substance.category.labelColor,
            )
        }

        if placement(.misconceptions) == .inline, !substance.misconceptions.isEmpty {
            CommonMythsDetailSection(
                misconceptions: substance.misconceptions,
                accent: substance.category.color,
            )
        }

        // Reference depth: off-targets, genetics, target evidence, family context,
        // peptides, notes, identity, chemistry, and sources — each folded cleanly.
        referenceDepth
    }

    @ViewBuilder private var referenceDepth: some View {
        OffTargetSection(substance: substance, model: model)
        PharmacogeneticsSection(substance: substance, model: model)
        TargetEvidenceSection(substance: substance, model: model)
        ClassContextSection(model: model)
        SubstancePeptideSection(substance: substance)

        if let personalNotes, !personalNotes.trimmingCharacters(in: .whitespaces).isEmpty {
            Section("Your Notes") {
                Text(personalNotes)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        InfoDisclosureSection(substance: substance, model: model)

        if placement(.chemistry) != .hidden, ChemistrySection.hasData(for: substance) {
            ChemistrySection(
                substance: substance,
                showsMechanism: policy.showsMechanism,
                moleculeStructure: model.moleculeStructure,
            )
        }
        if placement(.sources) != .hidden {
            let links = model.sourceLinks(for: substance)
            if !links.isEmpty {
                SourcesSection(showsSources: true, links: links)
            }
        }
    }
}

private struct ToleranceRecoveryTipSection: View {
    let timestamps: [Date]

    @Environment(\.appNavigator) private var navigator
    @State private var tips = ContextualTipStore.shared

    private var showsTip: Bool {
        let days = ContextualTipRules.distinctCalendarDays(of: timestamps)
        return tips.shouldShowToleranceRecovery(distinctDaysLogged: days)
    }

    var body: some View {
        if showsTip {
            Section {
                ContextualTipBanner(
                    tip: .toleranceRecovery,
                    onAction: {
                        tips.markToleranceVisited()
                        navigator.open(.insight(.tolerance), home: .insights)
                    },
                    onDismiss: {
                        tips.dismiss(.toleranceRecovery)
                    },
                )
            }
        }
    }
}

/// The detail header — identity above the fold as a background-less title block:
/// display name, category chip, unified Rx/OTC/status badge, optional enzyme-perpetrator
/// warning flag, and curated aliases with overflow count.
struct SubstanceDetailHeader: View {
    let substance: Substance
    let displayTitle: String
    let originalNameSubtitle: String?
    let insights: SubstanceDetailInsights

    @State private var profileStore = UserProfileStore.shared

    /// Everyday non-prescription compounds that have hospital IV/injectable regulatory
    /// entries (e.g. neonatal IV caffeine citrate) and must never show a prescription-only
    /// `Rx` badge in the substance hero.
    private static let nonPrescriptionEverydayNames: Set<String> = [
        "caffeine", "nicotine", "alcohol", "theobromine", "theacrine", "taurine", "l-theanine",
    ]

    private var statusMarkerKind: SubstanceStatusMarker.Kind? {
        SubstanceStatusMarker.Kind.resolve(for: substance)
    }

    private var perpetratorFlag: EnzymeBridgeHub? {
        insights.enzymeHubs.first { $0.direction == .blocksOthers || $0.direction == .speedsOthers }
    }

    private var unifiedStatusLabel: String? {
        Self.resolvedStatusLabel(
            for: substance,
            statusMarkerKind: statusMarkerKind,
            regulatorySummary: insights.regulatorySummary,
        )
    }

    /// Resolves the hero status badge while guarding OTC, dietary-supplement, and
    /// everyday non-prescription compounds from misleading `Rx` badges derived from
    /// hospital injectable formulations.
    static func resolvedStatusLabel(
        for substance: Substance,
        statusMarkerKind: SubstanceStatusMarker.Kind?,
        regulatorySummary: String?,
    ) -> String? {
        if statusMarkerKind == .prescription { return "Rx" }
        guard statusMarkerKind == nil, let reg = regulatorySummary else { return nil }

        let isBareRx = reg.caseInsensitiveCompare("Rx") == .orderedSame
            || reg.caseInsensitiveCompare("POM") == .orderedSame
        let isPrescriptionLike = isBareRx
            || reg.caseInsensitiveCompare("Rx / OTC") == .orderedSame
            || reg.caseInsensitiveCompare("POM / P") == .orderedSame
        let isUnscheduled = reg.caseInsensitiveCompare("Unscheduled") == .orderedSame

        if nonPrescriptionEverydayNames.contains(substance.name.lowercased()),
           isPrescriptionLike || isUnscheduled {
            return nil
        }
        if isBareRx,
           substance.displayClass == .otc || substance.regulatoryStatus?.lowercased() == "otc" {
            return "OTC"
        }
        if isPrescriptionLike,
           substance.category == .supplement
           || substance.medicalCategory?.caseInsensitiveCompare("Supplement") == .orderedSame {
            return nil
        }
        return reg
    }

    /// Popular aliases shown as text before the overflow count. When Medical mode
    /// leads the hero title with a local brand, the generic name leads here; in
    /// Full mode, the user's regional flagship brand leads before generic aliases.
    private var shownAliases: [String] {
        var list: [String] = []
        let generic = substance.genericDisplayTitle
        if generic.caseInsensitiveCompare(displayTitle) != .orderedSame,
           originalNameSubtitle?.caseInsensitiveCompare(generic) != .orderedSame {
            list.append(generic)
        }
        if substance.displayName == nil,
           let localBrand = LocalBrandName.resolve(canonicalName: substance.name, active: true),
           localBrand.caseInsensitiveCompare(displayTitle) != .orderedSame,
           !list.contains(where: { $0.caseInsensitiveCompare(localBrand) == .orderedSame }) {
            list.append(localBrand)
        }
        for alias in substance.popularAliases where list.count < 4 {
            let duplicate = alias.caseInsensitiveCompare(displayTitle) == .orderedSame
                || originalNameSubtitle?.caseInsensitiveCompare(alias) == .orderedSame
                || list.contains { $0.caseInsensitiveCompare(alias) == .orderedSame }
            if !duplicate { list.append(alias) }
        }
        return list
    }

    private var overflowCount: Int {
        let shown = Set(shownAliases.map { $0.lowercased() })
        let extras = substance.aliases.filter { alias in
            !shown.contains(alias.lowercased())
                && alias.caseInsensitiveCompare(displayTitle) != .orderedSame
                && originalNameSubtitle?.caseInsensitiveCompare(alias) != .orderedSame
        }
        return extras.count
    }

    var body: some View {
        Section {
            EmptyView()
        } header: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(displayTitle)
                        .font(.piru(size: 40, weight: .heavy, design: .rounded, relativeTo: .largeTitle, maximumSize: 64))
                        .skinHeroTitle()
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    if let subtitle = originalNameSubtitle {
                        Text(verbatim: subtitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.secondaryLabel)
                            .accessibilityLabel(Text("Original name: \(subtitle)"))
                    }
                }

                FlowLayout(spacing: Spacing.sm) {
                    if profileStore.libraryMode == .medical,
                       substance.isApprovedMedicine,
                       let medicalCategory = substance.medicalCategory,
                       !medicalCategory.isEmpty {
                        MedicalCategoryChip(medicalCategory: medicalCategory)
                    } else {
                        CategoryChip(category: substance.category)
                    }

                    if let badge = unifiedStatusLabel {
                        Text(verbatim: badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.xs)
                            .background(Color.platformTertiarySystemFill, in: skinChipShape())
                            .accessibilityLabel(statusMarkerKind.map { Text($0.detail) } ?? Text(verbatim: badge))
                    } else if let kind = statusMarkerKind {
                        SubstanceStatusMarker(kind: kind)
                    }

                    if let perp = perpetratorFlag {
                        perpetratorBadge(for: perp)
                    }
                }

                if !shownAliases.isEmpty {
                    Text(verbatim: aliasLine)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(aliasAccessibilityLabel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textCase(nil)
            .listRowInsets(EdgeInsets())
        }
        #if canImport(UIKit)
        .listSectionSpacing(8)
        #endif
    }

    private func perpetratorBadge(for hub: EnzymeBridgeHub) -> some View {
        let isBlocking = hub.direction == .blocksOthers
        let tint: Color = isBlocking ? .cautionText : .infoText
        let fill: Color = isBlocking ? .cautionAccent : .infoAccent
        return Label {
            if let washout = hub.washoutWeeksOrDays {
                let span = washout.isWeeks
                    ? String(localized: "\(washout.value) wk", comment: "Enzyme washout duration in weeks")
                    : String(localized: "\(washout.value)d", comment: "Enzyme washout duration in days")
                if isBlocking {
                    Text("Slows \(hub.pathway) for \(span)", comment: "Hero enzyme inhibitor badge with washout")
                } else {
                    Text("Speeds up \(hub.pathway) for \(span)", comment: "Hero enzyme inducer badge with washout")
                }
            } else if isBlocking {
                Text("Slows \(hub.pathway)", comment: "Hero enzyme inhibitor badge")
            } else {
                Text("Speeds up \(hub.pathway)", comment: "Hero enzyme inducer badge")
            }
        } icon: {
            Image(systemName: "arrow.triangle.branch")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(fill.opacity(Theme.Opacity.tint), in: skinChipShape())
        .lineLimit(1)
    }

    private var aliasLine: String {
        var parts = shownAliases
        if overflowCount > 0 {
            parts.append(String(localized: "\(overflowCount) more", comment: "Alias overflow count"))
        }
        return parts.joined(separator: " · ")
    }

    private var aliasAccessibilityLabel: String {
        let names = shownAliases.joined(separator: ", ")
        if overflowCount > 0 {
            return String(localized: "Also known as \(names), and \(overflowCount) other names.")
        }
        return String(localized: "Also known as \(names).")
    }
}

/// The category tag in the detail header ("Empathogen", "Stimulant").
struct CategoryChip: View {
    let category: SubstanceCategory

    var body: some View {
        Text(category.displayName)
            .heroChip(text: category.labelColor, fill: category.color)
            .accessibilityLabel(Text(category.displayName))
    }
}

/// Clinical category chip shown on approved medicines when Library Mode is `.medical`.
private struct MedicalCategoryChip: View {
    let medicalCategory: String

    var body: some View {
        let backing = LibraryFamily.medicalCategoryBackingCategory(medicalCategory)
        Text(medicalCategory)
            .heroChip(text: backing.labelColor, fill: LibraryFamily.medicalCategoryColor(medicalCategory))
            .accessibilityLabel(Text(medicalCategory))
    }
}
