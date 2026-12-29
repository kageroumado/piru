import SwiftUI

/// Resolves the dose log into the Sendable snapshots ``SummaryStats`` aggregates.
/// Every equivalence / ladder / duration lookup behind a dose is `@MainActor`, so
/// they happen here, once; the aggregation that follows is pure and off-main-ready.
///
/// One resolver, two consumers: the Insights patterns screen and the PDF clinician
/// report both resolve through ``resolveDoses(entries:end:)`` and
/// ``substances(of:tintMap:)`` and hand the result to
/// ``SummaryStats/report(substances:doses:start:end:journalStart:calendar:dayBoundaryHour:)``, so they can
/// never show different numbers.
enum SummaryStatsResolver {
    /// The dose log resolved up to an end date: every dose with its substance, exposure
    /// and kinetics, which ``substances(of:tintMap:)`` completes with each substance's
    /// title and color.
    ///
    /// The end date decides only which doses are let in, so one value answers for every
    /// end date that lets in the same doses, while the catalog, the custom substances
    /// and units and the body weight it was resolved against stand (``holds(at:)``).
    struct ResolvedDoses {
        /// One substance of the log: its name, the catalog's resolve of the first dose
        /// logged under it, and the currency its doses are summed in.
        fileprivate struct Meta {
            let name: String
            let substance: Substance?
            let currency: ExposureCurrency
        }

        /// The substances in order of first appearance; a dose's `substanceIndex`
        /// points here.
        fileprivate let metas: [Meta]
        let doses: [SummaryDose]
        /// The earliest dose of the log, on either side of the end date.
        let earliest: Date?
        /// The latest dose let in and the earliest one left out.
        fileprivate let lastIncluded: Date?
        fileprivate let firstExcluded: Date?
        fileprivate let dataSignature: String
        fileprivate let customRevision: Int
        fileprivate let weightKg: Double

        /// Whether resolving the same log up to `end` would give these doses again:
        /// `end` lets in the same doses, and every lookup behind them reads what it
        /// read then. The catalog answers by its data signature, the custom
        /// substances by their revision, the custom units by the aliases each
        /// substance was resolved with, and zero-order clearance by the body weight.
        func holds(at end: Date) -> Bool {
            if let lastIncluded, end < lastIncluded { return false }
            if let firstExcluded, firstExcluded <= end { return false }
            guard dataSignature == SubstanceStore.shared.dataSignature,
                  customRevision == CustomSubstanceStore.shared.revision,
                  weightKg == UserProfileStore.shared.effectiveWeightKg
            else { return false }
            let units = CustomUnitStore.shared
            return metas.allSatisfy { meta in
                guard let substance = meta.substance else { return true }
                return substance.customUnitAliases == units.aliases(forSubstanceNamed: substance.name)
            }
        }
    }

    @MainActor
    static func resolve(
        entries: [DoseEntry], tintMap: [String: P3Color], start _: Date, end: Date,
    ) -> (substances: [SummarySubstance], doses: [SummaryDose]) {
        let resolved = resolveDoses(entries: entries, end: end)
        return (substances(of: resolved, tintMap: tintMap), resolved.doses)
    }

    /// Resolves each dose of `entries` up to `end` into its substance, exposure and
    /// kinetics.
    @MainActor
    static func resolveDoses(entries: [DoseEntry], end: Date) -> ResolvedDoses {
        let opioids = SubstanceStore.shared.opioidEquivalences()
        let benzos = SubstanceStore.shared.benzoEquivalences()

        var substanceCache: [String: Substance?] = [:]
        func lookup(_ name: String) -> Substance? {
            let key = name.lowercased()
            if let hit = substanceCache[key] { return hit }
            let result = SubstanceLibrary.lookup(name)
            substanceCache[key] = result
            return result
        }

        // One resolved substance + currency per name, computed on first sight.
        var indexByName: [String: Int] = [:]
        var metas: [ResolvedDoses.Meta] = []
        var doses: [SummaryDose] = []
        var earliest: Date?
        var lastIncluded: Date?
        var firstExcluded: Date?

        // Overlap needs doses that landed before the window but are still active
        // inside it, so include everything up to `end`; per-window stats filter
        // themselves in `SummaryStats`.
        for entry in entries {
            let timestamp = entry.timestamp
            earliest = min(earliest ?? timestamp, timestamp)
            guard timestamp <= end else {
                firstExcluded = min(firstExcluded ?? timestamp, timestamp)
                continue
            }
            lastIncluded = max(lastIncluded ?? timestamp, timestamp)

            let logged = entry.substance
            let substance = lookup(logged)
            let canonical = substance?.name ?? logged
            let canonicalKey = canonical.lowercased()

            let index: Int
            if let existing = indexByName[canonicalKey] {
                index = existing
            } else {
                // Both tables key by name, but the opioid table is lowercase while
                // the benzo names come from the DB's `canonical_name` (title-case),
                // so match case-insensitively.
                let opioid = opioids.first { $0.name.lowercased() == canonicalKey && $0.mmePerMg != nil }
                let benzo = benzos.first { $0.name.lowercased() == canonicalKey && $0.diazepamPerMg != nil }
                index = metas.count
                indexByName[canonicalKey] = index
                metas.append(ResolvedDoses.Meta(
                    name: canonical, substance: substance, currency: currency(for: substance, opioid: opioid, benzo: benzo),
                ))
            }
            let meta = metas[index]

            // An unknown dose is a dose taken with no exposure to sum.
            let quantity = entry.quantity
            let exposure = quantity == nil ? nil : exposureValue(
                currency: meta.currency, substance: meta.substance, entry: entry,
                doseMg: quantity?.milligrams, opioids: opioids, benzos: benzos,
            )
            doses.append(SummaryDose(
                substanceIndex: index, timestamp: timestamp,
                exposure: exposure, kinetics: entry.modeledKinetics(substance: meta.substance)?.kinetics,
            ))
        }

        return ResolvedDoses(
            metas: metas, doses: doses, earliest: earliest, lastIncluded: lastIncluded, firstExcluded: firstExcluded,
            dataSignature: SubstanceStore.shared.dataSignature,
            customRevision: CustomSubstanceStore.shared.revision,
            weightKg: UserProfileStore.shared.effectiveWeightKg,
        )
    }

    /// Each substance of `resolved` under the title and color it shows with.
    @MainActor
    static func substances(of resolved: ResolvedDoses, tintMap: [String: P3Color]) -> [SummarySubstance] {
        resolved.metas.map { meta in
            SummarySubstance(
                name: meta.name,
                displayName: CustomSubstanceStore.shared.displayName(for: meta.name, fallback: meta.substance?.displayTitle),
                tint: SubstancePalette.tint(for: meta.name, tintMap: tintMap),
                unit: unitLabel(currency: meta.currency),
                currency: meta.currency,
            )
        }
    }

    /// `journalStart` is the first dose in the whole journal, which `entries`
    /// may not hold when a range or substance filter cut them.
    @MainActor
    static func report(
        entries: [DoseEntry], tintMap: [String: P3Color], start: Date, end: Date, journalStart: Date?,
    ) -> JournalSummary {
        let (substances, doses) = resolve(entries: entries, tintMap: tintMap, start: start, end: end)
        return SummaryStats.report(
            substances: substances, doses: doses, start: start, end: end,
            journalStart: journalStart, calendar: .current,
        )
    }

    // MARK: - Currency

    private static func currency(for substance: Substance?, opioid: OpioidEquivalence?, benzo: BenzoEquivalence?) -> ExposureCurrency {
        if opioid != nil { return .mme }
        if benzo != nil { return .diazepam }
        // A substance with a common-dose ladder gets the normalized fallback.
        if let substance, let range = substance.doseRange(for: substance.defaultRoute) ?? substance.routes.first?.doses,
           range.common != nil {
            return .commonDose
        }
        return .milligrams
    }

    private static func exposureValue(
        currency: ExposureCurrency, substance: Substance?, entry: DoseEntry,
        doseMg: Double?, opioids: [OpioidEquivalence], benzos: [BenzoEquivalence],
    ) -> Double? {
        let key = (substance?.name ?? entry.substance).lowercased()
        switch currency {
        case .mme:
            guard let doseMg else { return nil }
            return opioids.first { $0.name.lowercased() == key }?.mme(forDoseMg: doseMg)
        case .diazepam:
            guard let doseMg else { return nil }
            return benzos.first { $0.name.lowercased() == key }?.diazepamEquivalent(forDoseMg: doseMg)
        case .commonDose:
            // A common dose is a point on the base-form ladder; an extended-release
            // dose isn't a multiple of it (see `Substance.tierLadder`).
            guard let substance, BaseReleaseForm.contains(entry.releaseForm) else { return nil }
            guard let dose = substance.quantity(of: entry) else { return nil }
            return substance.scalingLadder(for: entry.route)?.commonDoses(of: dose)
        case .milligrams:
            return doseMg
        }
    }

    private static func unitLabel(currency: ExposureCurrency) -> String {
        switch currency {
        case .mme: String(localized: "MME")
        case .diazepam: String(localized: "mg diazepam-eq")
        case .commonDose: String(localized: "common doses")
        case .milligrams: "mg"
        }
    }
}
