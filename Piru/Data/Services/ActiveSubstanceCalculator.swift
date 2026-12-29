import SwiftUI

// MARK: - Active Substance Model

struct ActiveSubstance: Identifiable {
    /// The canonical substance name: the key for colors, half-lives and lookups.
    let name: String
    /// What the user calls these doses: their shared ``DoseTitle`` (Dexamfetamine,
    /// Concerta, the user's relabel), or the substance's ``Substance/displayTitle``
    /// (Paracetamol in a UK region, 普瑞巴林 in Chinese) when the doses disagree.
    let displayName: String
    let unit: String
    /// A quantity in ``unit``, for converting ``totalRemaining`` to another unit of its family.
    let unitOf: DoseQuantity
    let color: Color
    /// `nil` for a substance cleared at a fixed rate (alcohol), which has none.
    let halfLifeMinutes: Double?
    let totalDosed: Double
    /// Mass currently inside the body (excluding any unconsumed portion of an
    /// in-progress over-time intake).
    let totalRemaining: Double
    /// Share of `totalDosed` already eliminated by the model (`0...1`).
    /// Computed from total uneliminated mass so an in-progress drink does not
    /// misreport unconsumed volume as eliminated.
    let eliminatedFraction: Double
    let doses: [DoseInfo]
    /// When the modeled remainder falls below ``ActiveSubstanceCalculator/activeFloor``
    /// of the logged amount, leaving the substance off the active list if nothing
    /// else is logged; `nil` when the model gives no time.
    let activeUntil: Date?
    /// A shared clearance pool, rather than independently cleared drinks.
    var zeroOrderCourse: PKModel.ZeroOrderCourse?

    /// Identity carries the unit: a substance logged in both mL and mg yields two
    /// rows (they are not addable), and `ForEach` needs them to differ.
    var id: String {
        "\(name)|\(unit)"
    }

    struct DoseInfo: Identifiable {
        let id = UUID()
        let amount: Double
        /// Only first-order doses have an independently attributable remainder.
        let remaining: Double?
        let timestamp: Date
        /// This dose's release and elimination. Shared zero-order clearance reads
        /// ``ActiveSubstance/zeroOrderCourse`` instead of summing individual tails.
        let kinetics: DoseKinetics
    }

    func remaining(at date: Date) -> Double {
        if let course = zeroOrderCourse, let first = doses.first,
           let zeroOrder = first.kinetics.zeroOrder {
            return course.content(at: date).remainingMg / course.kinetics.bioavailability
                * first.amount / zeroOrder.doseMg
        }
        return doses.reduce(0) { sum, dose in
            let elapsed = date.timeIntervalSince(dose.timestamp) / 60
            return elapsed >= 0 ? sum + dose.amount * dose.kinetics.fractionRemaining(at: elapsed) : sum
        }
    }

    func circulating(at date: Date) -> Double {
        if let course = zeroOrderCourse, let first = doses.first,
           let zeroOrder = first.kinetics.zeroOrder {
            return course.content(at: date).circulatingMg / course.kinetics.bioavailability
                * first.amount / zeroOrder.doseMg
        }
        return doses.reduce(0) { sum, dose in
            let elapsed = date.timeIntervalSince(dose.timestamp) / 60
            return elapsed >= 0 ? sum + dose.amount * dose.kinetics.concentration(at: elapsed) : sum
        }
    }
}

// MARK: - Calculator

enum ActiveSubstanceCalculator {
    /// The share of a dose still in the body below which the dose no longer counts as active.
    static let activeFloor = 0.03

    /// Half-lives after which a dose absorbed faster than it is eliminated is under
    /// ``activeFloor`` for good: its remaining share is at most `(1 + ke·t)·e^(−ke·t)`,
    /// which is 0.8% at ten half-lives and only falls from there.
    private static let clearedAfterHalfLives = 10.0

    /// Whether `entry`, where it is modeled at all, is one input taken at once and
    /// eliminated on its substance's own half-life: no consumption span, no depot,
    /// no product with an authored release. Such a dose absorbs faster than it is
    /// eliminated, whatever its route, meal or effect profile
    /// (``PKModel/estimateKa(timeToPeak:ke:)``).
    ///
    /// Asked without the route where it can be, since the route is decoded on every
    /// read: a dose with no salt form is a depot by its release form alone, because
    /// an injected ester is named on the salt form.
    private static func followsSubstanceHalfLife(_ entry: DoseEntry) -> Bool {
        guard entry.consumptionDurationMinutes == nil else { return false }
        let releaseForm = entry.releaseForm
        let isDepot = entry.saltForm == nil ? releaseForm == "DEP" : PKResolver.isDepot(entry: entry)
        guard !isDepot else { return false }
        return DoseEntry.productRelease(named: entry.productName, releaseForm: releaseForm) == nil
    }

    /// Computes the active substances at `now` (default: the present) from dose
    /// history using a one-compartment PK model. Parameterizing `now` is what
    /// lets a body-load readout be produced for any past — or projected future —
    /// date, which the Insights "in your body over time" graph samples across a
    /// day grid. Only doses at or before `now` contribute (causality).
    static func compute(
        from entries: [DoseEntry],
        colorMap: [String: Color],
        now: Date = .now,
    ) -> [ActiveSubstance] {
        // Batch lookups: each unique name is resolved once, with what every dose of
        // it shares.
        struct Resolved {
            let substance: Substance?
            /// Whether no dose of the substance gets an estimate (``Substance/modelsBodyLoad``).
            let hasNoBodyLoad: Bool
            /// Minutes after which a dose eliminated on the substance's own half-life
            /// is under the floor; `nil` when the catalog knows no half-life.
            let clearedAfterMinutes: Double?
        }
        var substanceCache: [String: Resolved] = [:]
        func cachedLookup(_ name: String) -> Resolved {
            let key = name.lowercased()
            if let cached = substanceCache[key] { return cached }
            let substance = SubstanceLibrary.lookup(name)
            let result = Resolved(
                substance: substance,
                hasNoBodyLoad: substance?.modelsBodyLoad == false,
                clearedAfterMinutes: PKResolver.halfLifeMinutes(substance: substance).map { $0 * clearedAfterHalfLives },
            )
            substanceCache[key] = result
            return result
        }

        // The group key carries the unit family, not just the name. Two doses of
        // the same substance in µg/mg/g are one group (converted into whichever
        // unit arrived first); a dose in mL or IU is a *different* quantity and
        // gets its own group rather than being summed into a mass total.
        struct GroupKey: Hashable {
            let name: String
            let family: DoseQuantity.Family
        }
        var grouped: [GroupKey: (name: String, title: String?, fallbackTitle: String, unit: String, unitOf: DoseQuantity, halfLife: Double?, doses: [ActiveSubstance.DoseInfo], totalDosed: Double, totalInBody: Double, totalUneliminated: Double, activeUntil: Date?)] = [:]
        var pooled: [GroupKey: [DoseEntry]] = [:]

        for entry in entries {
            // The tests that turn a dose away come cheapest first: most of a long
            // journal is doses that cleared long ago, and each field read off a dose
            // costs more than the arithmetic on it.
            let substanceName = entry.substance
            let resolved = cachedLookup(substanceName)
            if resolved.hasNoBodyLoad { continue }
            let substance = resolved.substance

            let timestamp = entry.timestamp
            let elapsed = now.timeIntervalSince(timestamp) / 60
            guard elapsed >= 0 else { continue }
            if let clearedAfter = resolved.clearedAfterMinutes, elapsed > clearedAfter,
               followsSubstanceHalfLife(entry) { continue }

            // No amount, no body load: 0 remaining of 0 dosed is not a fraction.
            guard let dose = substance?.quantity(of: entry) ?? entry.quantity else { continue }
            // Supplements (whose readout would be "clear in 5 months" noise) and doses
            // whose release nobody authored get no estimate; a depot decays on its
            // slow depot half-life, alcohol at its fixed rate (see `modeledKinetics`).
            guard let modeled = entry.modeledKinetics(substance: substance) else { continue }
            let kinetics = modeled.kinetics
            let halfLife = modeled.halfLifeMinutes

            if kinetics.zeroOrder != nil {
                let key = GroupKey(name: substance?.name ?? substanceName, family: dose.family)
                pooled[key, default: []].append(entry)
                continue
            }

            let uneliminatedFraction = kinetics.fractionRemaining(at: elapsed)
            guard uneliminatedFraction > activeFloor else { continue }
            let inBodyFraction = kinetics.fractionInBody(at: elapsed)
            let inBody = entry.amount * inBodyFraction
            let uneliminated = entry.amount * uneliminatedFraction
            let activeUntil = kinetics.minutesUntilRemaining(activeFloor)
                .map { timestamp.addingTimeInterval($0 * 60) }

            let name = substance?.name ?? substanceName
            let key = GroupKey(name: name, family: dose.family)
            let title = DoseTitle.resolve(for: entry)

            if var existing = grouped[key] {
                // Express this dose in the group's established unit; the key's
                // family guarantees the two convert.
                guard let amount = dose.value(inUnitOf: existing.unitOf) else { continue }
                let convertedInBody = amount * inBodyFraction
                existing.doses.append(ActiveSubstance.DoseInfo(
                    amount: amount,
                    remaining: convertedInBody,
                    timestamp: timestamp,
                    kinetics: kinetics,
                ))
                existing.totalDosed += amount
                existing.totalInBody += convertedInBody
                existing.totalUneliminated += amount * uneliminatedFraction
                existing.activeUntil = [existing.activeUntil, activeUntil].compactMap(\.self).max()
                if existing.title != title { existing.title = nil }
                grouped[key] = existing
            } else {
                grouped[key] = (
                    name: name,
                    title: title,
                    fallbackTitle: substance?.displayTitle ?? substanceName,
                    // The unit the user actually logged. Taking it from the
                    // library's `defaultUnit` instead printed "7.2 mg" under two
                    // 3.6 g doses of gabapentin — right number, wrong suffix.
                    unit: entry.unit,
                    unitOf: dose,
                    halfLife: halfLife,
                    doses: [ActiveSubstance.DoseInfo(
                        amount: entry.amount,
                        remaining: inBody,
                        timestamp: timestamp,
                        kinetics: kinetics,
                    )],
                    totalDosed: entry.amount,
                    totalInBody: inBody,
                    totalUneliminated: uneliminated,
                    activeUntil: activeUntil,
                )
            }
        }

        let firstOrder = grouped.map { _, info in
            let color = colorMap[info.name.lowercased()] ?? Theme.accent
            let eliminated = info.totalDosed > 0 ? max(0, 1 - info.totalUneliminated / info.totalDosed) : 0
            return ActiveSubstance(
                name: info.name,
                displayName: info.title ?? info.fallbackTitle,
                unit: info.unit,
                unitOf: info.unitOf,
                color: color,
                halfLifeMinutes: info.halfLife,
                totalDosed: info.totalDosed,
                totalRemaining: info.totalInBody,
                eliminatedFraction: eliminated,
                doses: info.doses.sorted { $0.timestamp > $1.timestamp },
                activeUntil: info.activeUntil,
            )
        }
        let zeroOrder = pooled.compactMap { key, entries -> ActiveSubstance? in
            let substance = cachedLookup(key.name).substance
            let sorted = entries.sorted { $0.timestamp < $1.timestamp }
            guard let first = sorted.first,
                  let quantity = substance?.quantity(of: first) ?? first.quantity,
                  let kinetics = first.modeledKinetics(substance: substance)?.kinetics.zeroOrder
            else { return nil }
            let doses = sorted.compactMap { entry -> PKModel.ZeroOrderCourse.Dose? in
                guard let mg = TimelineCurveModel.zeroOrderDoseMilligrams(amount: entry.amount, unit: entry.unit) else { return nil }
                return PKModel.ZeroOrderCourse.Dose(timestamp: entry.timestamp, amountMg: mg, endTime: entry.endTime)
            }
            let course = PKModel.ZeroOrderCourse(doses: doses, kinetics: kinetics.kinetics)
            // Old, cleared occasions must not dilute today's remaining percentage.
            // Keep their small residual in the pool, but use the current occasion
            // for the displayed dose total and activity threshold.
            var start = 0
            var occasionMg = 0.0
            for (index, dose) in doses.enumerated() {
                if index == 0 || dose.timestamp > doses[index - 1].timestamp,
                   course.content(at: dose.timestamp, includingDosesAtDate: false).remainingMg <= occasionMg * kinetics.kinetics.bioavailability * activeFloor {
                    start = index
                    occasionMg = 0
                }
                occasionMg += dose.amountMg
            }
            let currentContent = course.content(at: now)
            let remainingMg = currentContent.remainingMg
            let targetMg = occasionMg * kinetics.kinetics.bioavailability * activeFloor
            guard remainingMg > targetMg else { return nil }
            let mgPerUnit = kinetics.doseMg / first.amount
            let info = sorted.dropFirst(start).compactMap { entry -> ActiveSubstance.DoseInfo? in
                guard let dose = substance?.quantity(of: entry) ?? entry.quantity,
                      let amount = dose.value(inUnitOf: quantity),
                      let modeled = entry.modeledKinetics(substance: substance) else { return nil }
                return ActiveSubstance.DoseInfo(amount: amount, remaining: nil, timestamp: entry.timestamp, kinetics: modeled.kinetics)
            }
            let titles = Set(sorted.dropFirst(start).map { DoseTitle.resolve(for: $0) })
            let totalDosed = occasionMg / mgPerUnit
            let totalUneliminated = remainingMg / kinetics.kinetics.bioavailability / mgPerUnit
            let eliminated = totalDosed > 0 ? max(0, 1 - totalUneliminated / totalDosed) : 0
            return ActiveSubstance(
                name: key.name,
                displayName: titles.count == 1 ? (titles.first ?? key.name) : (substance?.displayTitle ?? key.name),
                unit: first.unit, unitOf: quantity,
                color: colorMap[key.name.lowercased()] ?? Theme.accent,
                halfLifeMinutes: nil,
                totalDosed: totalDosed,
                totalRemaining: currentContent.inBodyMg / kinetics.kinetics.bioavailability / mgPerUnit,
                eliminatedFraction: eliminated,
                doses: Array(info.reversed()),
                activeUntil: course.dateUntilRemaining(targetMg),
                zeroOrderCourse: course,
            )
        }
        return (firstOrder + zeroOrder).sorted { $0.eliminatedFraction < $1.eliminatedFraction }
    }
}
