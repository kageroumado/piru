import SwiftUI

extension BodyLevelsManager {
    /// The main-actor half of a body-load computation: the resolved dose set, the
    /// per-series display metadata, and the sample grid. Built on the main actor
    /// (every substance/duration lookup behind it is `@MainActor`); its `doses` +
    /// `dates` then cross to the off-main sampler, and ``assemble(values:)`` folds
    /// the returned amounts back into a ``BodyLoadTrail`` on the main actor.
    struct Plan {
        /// Per-series display metadata, parallel to the sampler's outer array.
        struct SeriesMeta {
            let displayName: String
            let canonicalName: String
            let color: Color
            let unit: String
            /// The series' first dose; every later one is expressed in its unit.
            let unitOf: DoseQuantity
        }

        /// A series is one substance in one unit family — a substance logged in
        /// both mL and mg is two non-addable series. Mirrors ``ActiveSubstanceCalculator``.
        private struct SeriesKey: Hashable {
            let name: String
            let family: DoseQuantity.Family
        }

        /// Every field of a dose its kinetics are resolved from besides its amount.
        private struct FormKey: Hashable {
            let substance: String
            let substanceUID: String?
            let route: RouteOfAdministration
            let saltForm: String?
            let isomer: String?
            let releaseForm: String?
            let productName: String?
            let meal: MealState?
            let consumptionDurationMinutes: Double

            init(_ entry: BodyLoadEntry) {
                substance = entry.substance
                substanceUID = entry.substanceUID
                route = entry.route
                saltForm = entry.saltForm
                isomer = entry.isomer
                releaseForm = entry.releaseForm
                productName = entry.productName
                meal = entry.meal
                consumptionDurationMinutes = entry.consumptionDurationMinutes
            }
        }

        /// How a dose of one ``FormKey`` is modeled.
        private enum Form {
            /// Not at all: no modeled release, or no half-life and no fixed-rate clearance.
            case unmodeled
            /// Its own first-order kinetics, the same for every amount.
            case firstOrder(DoseKinetics)
            /// Fixed-rate clearance shared with the substance's other doses, scaled by the amount.
            case zeroOrder(PKModel.ZeroOrderKinetics)
        }

        let dates: [Date]
        let doses: [BodyLoadDose]
        let meta: [SeriesMeta]

        /// Resolve the log into a plan, or `nil` when nothing has a modeled
        /// body-load in the window (only supplements / unmodeled forms logged).
        @MainActor
        static func build(entries: [BodyLoadEntry], colorMap: [String: Color], range: UsageTimeRange, now: Date) -> Plan? {
            let dates = sampleDates(range: range, entries: entries, now: now)
            guard !dates.isEmpty else { return nil }

            var substanceCache: [String: Substance?] = [:]
            func lookup(_ name: String) -> Substance? {
                let key = name.lowercased()
                if let hit = substanceCache[key] { return hit }
                let result = SubstanceLibrary.lookup(name)
                substanceCache[key] = result
                return result
            }

            /// How a dose is modeled, resolved once per distinct ``FormKey``.
            var forms: [FormKey: Form] = [:]
            func form(of entry: BodyLoadEntry, substance: Substance?) -> Form {
                let key = FormKey(entry)
                if let known = forms[key] { return known }
                // A depot administration keeps its slow depot half-life and no acute
                // absorption limb (see PKResolver / ActiveSubstanceCalculator), so it
                // plots as a slow depot decay rather than a fast base-drug spike.
                let isDepot = entry.isDepot
                let resolved: Form = if !isDepot, !entry.hasModeledRelease {
                    .unmodeled
                } else if let halfLife = entry.halfLifeMinutes(substance: substance, isDepot: isDepot) {
                    .firstOrder(PKResolver.kinetics(
                        for: entry.releaseFields, substance: substance, halfLifeMinutes: halfLife, isDepot: isDepot,
                    ))
                } else if let substance,
                          let zeroOrder = SubstanceStore.shared.zeroOrderKinetics(
                              forSubstanceName: substance.name, weightKg: UserProfileStore.shared.effectiveWeightKg,
                          ) {
                    .zeroOrder(zeroOrder)
                } else {
                    .unmodeled
                }
                forms[key] = resolved
                return resolved
            }

            // A first-order dose whose tail has run out before the window
            // opens adds under 0.1% of itself to any sample
            // (``BodyLevelsManager/tailHalfLives``). A fixed-rate dose
            // stays: its clearance runs with the doses after it.
            let windowStart = dates[0]
            var seriesIndex: [SeriesKey: Int] = [:]
            var meta: [SeriesMeta] = []
            var doses: [BodyLoadDose] = []

            for entry in entries where entry.timestamp <= now {
                if entry.route.isLocalOnly { continue }
                let substance = lookup(entry.substance)
                // Same exclusions as `ActiveSubstanceCalculator`: supplements clear
                // over days-to-weeks (their body-load readout is noise), and a
                // release form nobody authored a release or envelope for has no
                // honest absorption limb.
                if substance?.modelsBodyLoad == false { continue }
                guard let dose = entry.quantity(using: substance) else { continue }
                let kinetics: DoseKinetics
                switch form(of: entry, substance: substance) {
                case .unmodeled:
                    continue
                case let .firstOrder(resolved):
                    let tailEnd = entry.timestamp.addingTimeInterval(resolved.tailMinutes(halfLives: BodyLevelsManager.tailHalfLives) * 60)
                    guard tailEnd >= windowStart else { continue }
                    kinetics = resolved
                case let .zeroOrder(zeroOrder):
                    guard let doseMg = TimelineCurveModel.zeroOrderDoseMilligrams(amount: entry.amount, unit: entry.unit) else { continue }
                    kinetics = .zeroOrder(zeroOrder, doseMg: doseMg, consumptionDurationMinutes: entry.consumptionDurationMinutes)
                }

                let name = substance?.name ?? entry.substance
                let key = SeriesKey(name: name, family: dose.family)
                let index: Int
                if let existing = seriesIndex[key] {
                    index = existing
                } else {
                    index = meta.count
                    seriesIndex[key] = index
                    meta.append(SeriesMeta(
                        displayName: CustomSubstanceStore.current.displayName(for: name, fallback: substance?.displayTitle),
                        canonicalName: name,
                        color: SubstancePalette.color(for: name, colorMap: colorMap),
                        unit: entry.unit,
                        unitOf: dose,
                    ))
                }
                // Express in the series' established unit; the key's family
                // guarantees the two convert.
                guard let amount = dose.value(inUnitOf: meta[index].unitOf) else { continue }
                doses.append(BodyLoadDose(
                    seriesIndex: index, amount: amount, timestamp: entry.timestamp, kinetics: kinetics,
                ))
            }

            guard !doses.isEmpty else { return nil }
            return Plan(dates: dates, doses: doses, meta: meta)
        }

        /// Fold the sampler's per-series amounts back into a trail: normalize each
        /// series to its own peak, drop series that never rose above the floor,
        /// and order by doses logged in the window, so the substances logged most
        /// lead the legend and are the lines the chart draws by default.
        @MainActor
        func assemble(values: [[Double]]) -> BodyLoadTrail {
            var doseCounts = [Int](repeating: 0, count: meta.count)
            if let start = dates.first {
                for dose in doses where dose.timestamp >= start {
                    doseCounts[dose.seriesIndex] += 1
                }
            }
            var series: [BodyLoadTrail.Series] = []
            for (index, meta) in meta.enumerated() {
                guard index < values.count else { continue }
                let amounts = values[index]
                let peak = amounts.max() ?? 0
                guard peak > 0 else { continue }
                let points = amounts.enumerated().map { i, amount in
                    BodyLoadTrail.Point(id: i, date: dates[i], amount: amount, fraction: amount / peak)
                }
                series.append(BodyLoadTrail.Series(
                    id: index, displayName: meta.displayName, canonicalName: meta.canonicalName,
                    color: meta.color, unit: meta.unit, peak: peak, doseCount: doseCounts[index], points: points,
                ))
            }
            series.sort { lhs, rhs in
                lhs.doseCount != rhs.doseCount ? lhs.doseCount > rhs.doseCount : lhs.peak > rhs.peak
            }
            return BodyLoadTrail(dates: dates, series: series)
        }

        /// The ascending sample grid: ``ModeledChartWindow``'s span at a range-appropriate
        /// step. Steps are chosen so a short-half-life sawtooth stays legible on the
        /// tighter ranges while a year renders its envelope without a 17k-point comb,
        /// and a span shorter than its range (a young log) gets at least ~480 samples.
        @MainActor
        static func sampleDates(range: UsageTimeRange, entries: [BodyLoadEntry], now: Date) -> [Date] {
            let firstDose = entries.lazy.map(\.timestamp).filter { $0 <= now }.min()
            let window = ModeledChartWindow(range: range, firstDose: firstDose, now: now)
            let start = window.start
            let span = window.length
            guard span > 0 else { return [] }

            var step: Double = switch range {
            case .sevenDays: 900 // 15 min
            case .thirtyDays: 3_600 // 1 h
            case .ninetyDays: 3 * 3_600
            case .oneYear: 12 * 3_600
            case .all: max(6 * 3_600, span / 1_000)
            }
            step = min(step, max(60, span / 480))
            // Never exceed ~2000 points regardless of range/span.
            if span / step > 2_000 { step = span / 2_000 }

            var dates: [Date] = []
            var t = start
            while t <= now {
                dates.append(t)
                t = t.addingTimeInterval(step)
            }
            if dates.last != now { dates.append(now) }
            return dates
        }
    }
}

/// What a plan asks of a logged dose, answered from its stored fields exactly as the
/// `DoseEntry` members of the same names answer from the model.
extension BodyLoadEntry {
    /// The amount parsed against `substance`'s units, its aliases included, or as written
    /// when the substance is unknown; `nil` for an unknown dose.
    func quantity(using substance: Substance?) -> DoseQuantity? {
        guard !isUnknownDose else { return nil }
        return substance?.quantity(amount, unit: unit) ?? DoseQuantity(amount, unit: unit)
    }

    var namesUnmodeledForm: Bool {
        DoseEntry.namesUnmodeledForm(releaseForm: releaseForm)
    }

    @MainActor var hasModeledRelease: Bool {
        DoseEntry.hasModeledRelease(productName: productName, releaseForm: releaseForm)
    }

    var consumptionDurationMinutes: Double {
        guard let endTime else { return 0 }
        return max(0, endTime.timeIntervalSince(timestamp) / 60)
    }

    @MainActor var releaseFields: PKResolver.DoseForm {
        PKResolver.DoseForm(
            substance: substance, route: route, saltForm: saltForm, isomer: isomer,
            productName: productName, releaseForm: releaseForm, meal: meal,
            consumptionDurationMinutes: consumptionDurationMinutes,
        )
    }

    @MainActor var isDepot: Bool {
        PKResolver.isDepot(
            releaseForm: releaseForm, route: route, saltForm: saltForm, substanceUID: substanceUID, substance: substance,
        )
    }

    /// The depot-aware half-life ``PKResolver/halfLifeMinutes(for:substance:)`` gives the
    /// model, for a caller that has already asked ``isDepot``.
    @MainActor
    func halfLifeMinutes(substance resolved: Substance?, isDepot: Bool) -> Double? {
        PKResolver.depotHalfLifeMinutes(substanceUID: substanceUID, substance: substance, saltForm: saltForm, isDepot: isDepot)
            ?? PKResolver.halfLifeMinutes(substance: resolved)
    }
}
