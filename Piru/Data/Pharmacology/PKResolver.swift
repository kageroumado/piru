import Foundation

/// Resolves the one-compartment oral PK parameters a dose needs — the elimination
/// half-life and the `(ke, ka)` rate constants — from a substance model, its
/// aliases, and an acute duration profile.
///
/// This is the single home for half-life fallback and `ka`-from-time-to-peak
/// resolution. Never re-derive either at a call site — ``ActiveSubstanceCalculator``
/// (body-load), ``HalfLifeCalculatorView`` and ``SteadyStateView`` (the two PK
/// tools), and ``ActiveSubstanceState`` all read through here so they can't disagree.
///
/// Runs on the main actor, like the substance/duration model it reads (`midpoint`
/// and `resolveDuration` are `@MainActor`). The output is plain scalars, so the
/// `BodyLevelsManager` resolves a substance's ``Params`` once here and then reuses
/// the `(ke, ka)` doubles across an off-main per-day body-load replay against the
/// `nonisolated` ``PKModel``.
enum PKResolver {
    /// Resolved one-compartment oral PK parameters for a dose.
    struct Params: Equatable {
        /// Elimination half-life in minutes.
        let halfLifeMinutes: Double
        /// Elimination rate constant (per minute), `ln(2) / t½`.
        let ke: Double
        /// Absorption rate constant (per minute) — from the profile's time-to-peak
        /// when one is known, else ``PKModel/defaultKa(ke:)``.
        let ka: Double
    }

    /// Resolve the elimination half-life (minutes) from the substance's own record. `nil` when the
    /// database knows none — which is the honest answer for a compound nobody has measured, and is
    /// what every caller must keep handling.
    static func halfLifeMinutes(substance: Substance?) -> Double? {
        guard let hl = substance?.halfLifeMinutes, hl > 0 else { return nil }
        return hl
    }

    /// The half-life (minutes) for a *specific logged dose*, depot-aware: a depot
    /// administration reports its slow terminal half-life, not the parent molecule's
    /// fast elimination. Every body-load path that has the entry in hand should use
    /// this rather than ``halfLifeMinutes(substance:)`` so a depot ester
    /// isn't shown clearing in days. `nil` when no half-life can be resolved.
    static func halfLifeMinutes(for entry: DoseEntry, substance: Substance?) -> Double? {
        depotHalfLifeMinutes(entry: entry) ?? halfLifeMinutes(substance: substance)
    }

    // MARK: - Depot administrations

    /// A depot dose that must not carry a depot heuristic below this, so a bad match
    /// can never fabricate a plausible-looking short half-life. 21 days spans the
    /// long injectable esters (undecylate) and the LAI antipsychotics (paliperidone
    /// palmitate ~25–49 d, aripiprazole ~30–47 d) closely enough for a body-load
    /// magnitude; the ester curves that *are* modeled bypass it with a real rate.
    private static let defaultDepotHalfLifeDays = 21.0

    /// Whether a dose is a **depot administration** — released slowly from a depot
    /// over days-to-weeks rather than acting acutely. Two signals: an injectable
    /// hormone ester (Estradiol Valerate IM/SC), or a formulation the catalog flags
    /// depot (`releaseForm` "DEP": LAI antipsychotics, Vivitrol, Depo-Provera). These
    /// have no acute onset/peak/offset curve, and their terminal half-life is
    /// governed by slow release (flip-flop kinetics), not the molecule's elimination.
    static func isDepot(entry: DoseEntry) -> Bool {
        isDepot(
            releaseForm: entry.releaseForm, route: entry.route, saltForm: entry.saltForm,
            substanceUID: entry.substanceUID, substance: entry.substance,
        )
    }

    /// ``isDepot(entry:)`` over the dose fields it reads, for a caller holding a value
    /// snapshot of the dose.
    static func isDepot(
        releaseForm: String?, route: RouteOfAdministration, saltForm: String?, substanceUID: String?, substance: String,
    ) -> Bool {
        if releaseForm == "DEP" { return true }
        guard route == .intramuscular || route == .subcutaneous else { return false }
        let uid = substanceUID ?? SubstanceLibrary.substanceUID(for: substance)
        return SubstanceStore.shared.isEster(saltForm, forParentUID: uid)
    }

    /// The depot terminal half-life (minutes) for a depot dose, or `nil` when the
    /// dose is not a depot. An injectable ester derives it from its `ester_pk`
    /// terminal release rate (`ln2 / k1`, the flip-flop terminal slope — ~3 d for
    /// valerate, ~8 d for cypionate); a catalog-only ester (undecylate, no curve)
    /// or a non-ester depot falls back to ``defaultDepotHalfLifeDays``.
    static func depotHalfLifeMinutes(entry: DoseEntry) -> Double? {
        depotHalfLifeMinutes(entry: entry, isDepot: isDepot(entry: entry))
    }

    /// ``depotHalfLifeMinutes(entry:)`` for a caller that has already asked
    /// ``isDepot(entry:)`` — the check reads the entry's route, form and salt
    /// and resolves the parent substance, so a per-entry loop asks once.
    static func depotHalfLifeMinutes(entry: DoseEntry, isDepot: Bool) -> Double? {
        depotHalfLifeMinutes(substanceUID: entry.substanceUID, substance: entry.substance, saltForm: entry.saltForm, isDepot: isDepot)
    }

    /// ``depotHalfLifeMinutes(entry:isDepot:)`` over the dose fields it reads, for a caller
    /// holding a value snapshot of the dose.
    static func depotHalfLifeMinutes(substanceUID: String?, substance: String, saltForm: String?, isDepot: Bool) -> Double? {
        guard isDepot else { return nil }
        if let uid = substanceUID ?? SubstanceLibrary.substanceUID(for: substance),
           let label = saltForm,
           let k1 = SubstanceStore.shared.esters(forParentUID: uid).first(where: { $0.label == label })?.parameters?.k1,
           k1 > 0 {
            return log(2) / k1 * 24 * 60 // days → minutes
        }
        return defaultDepotHalfLifeDays * 24 * 60
    }

    /// Derive `(ke, ka)` from a half-life, an optional acute duration profile,
    /// and an optional cited route Tmax (`pk_routes.tmax_min`). `ka` is fitted
    /// to the duration profile's onset + come-up midpoint when positive, else
    /// to `tmaxMinutes` when positive, else ``PKModel/defaultKa(ke:)``.
    static func rateConstants(
        halfLifeMinutes: Double,
        duration: DurationProfile?,
        tmaxMinutes: Double? = nil,
    ) -> (ke: Double, ka: Double) {
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLifeMinutes)
        if let duration {
            let timeToPeak = (duration.onset?.midpoint ?? 0) + (duration.comeup?.midpoint ?? 0)
            if timeToPeak > 0 {
                return (ke, PKModel.estimateKa(timeToPeak: timeToPeak, ke: ke))
            }
        }
        if let tmaxMinutes, tmaxMinutes > 0 {
            return (ke, PKModel.estimateKa(timeToPeak: tmaxMinutes, ke: ke))
        }
        return (ke, PKModel.defaultKa(ke: ke))
    }

    // MARK: - A logged dose's kinetics

    /// The kinetics one logged dose follows: the single resolution behind every
    /// body-load figure of a dose (the amount still in the body, the In Your Body
    /// curve, the clear time, the timeline bubble's remaining share, the Insights
    /// trail), so none can model a different release than another.
    ///
    /// - A depot keeps one input at ``PKModel/defaultKa(ke:)`` for its long `ke`: its
    ///   slow release is the rate.
    /// - A product with an authored ``ProductRelease`` sums its inputs on the dose's
    ///   `ke`. An input with no Tmax of its own absorbs at the rate fitted to
    ///   `baseDuration` (the parent's immediate-release profile); one with an
    ///   absorption half-life absorbs at that rate, slower than elimination if it
    ///   says so; and a meal holds every input back by `mealDelayMinutes`, as it
    ///   holds back the stomach.
    /// - Anything else is one input fitted to `duration`: the product's effect
    ///   envelope or the base profile, the meal already applied.
    static func kinetics(
        halfLifeMinutes: Double,
        isDepot: Bool,
        release: ProductRelease?,
        baseDuration: DurationProfile?,
        duration: DurationProfile?,
        tmaxMinutes: Double? = nil,
        mealDelayMinutes: Double = 0,
        consumptionDurationMinutes: Double = 0,
    ) -> DoseKinetics {
        if isDepot {
            let (ke, ka) = rateConstants(halfLifeMinutes: halfLifeMinutes, duration: nil)
            return .immediate(ke: ke, ka: ka, consumptionDurationMinutes: consumptionDurationMinutes)
        }
        guard let release, !release.inputs.isEmpty else {
            let (ke, ka) = rateConstants(halfLifeMinutes: halfLifeMinutes, duration: duration, tmaxMinutes: tmaxMinutes)
            return .immediate(ke: ke, ka: ka, consumptionDurationMinutes: consumptionDurationMinutes)
        }
        let (ke, immediateKa) = rateConstants(halfLifeMinutes: halfLifeMinutes, duration: baseDuration, tmaxMinutes: tmaxMinutes)
        let inputs = release.inputs.map { input -> DoseKinetics.Input in
            let kind: DoseKinetics.Input.Release = switch input.kind {
            case let .firstOrder(timeToPeak?) where timeToPeak > 0:
                .firstOrder(ka: PKModel.estimateKa(timeToPeak: timeToPeak, ke: ke))
            case .firstOrder:
                .firstOrder(ka: immediateKa)
            case let .firstOrderHalfLife(minutes):
                .firstOrder(ka: PKModel.ke(fromHalfLifeMinutes: minutes))
            case let .zeroOrder(minutes):
                .zeroOrder(minutes: minutes)
            }
            return DoseKinetics.Input(
                fraction: input.fraction, lagMinutes: input.lagMinutes + max(0, mealDelayMinutes), release: kind,
            )
        }
        return DoseKinetics(ke: ke, inputs: inputs, consumptionDurationMinutes: consumptionDurationMinutes)
    }

    /// The fields of a logged dose that decide its release: what it is, how it was
    /// taken, the product it names, the meal before it, and any consumption span.
    struct DoseForm {
        let substance: String
        let route: RouteOfAdministration
        let saltForm: String?
        let isomer: String?
        let productName: String?
        let releaseForm: String?
        let meal: MealState?
        var consumptionDurationMinutes: Double = 0
    }

    /// ``kinetics(halfLifeMinutes:isDepot:release:baseDuration:duration:mealDelayMinutes:consumptionDurationMinutes:)``
    /// for a logged dose, resolving the base profile for its form, the product's release
    /// and envelope, and the meal logged with it. The one place a dose's fields become
    /// kinetics: ``DoseEntry`` and the off-main body-load snapshot both answer here.
    static func kinetics(
        for form: DoseForm, substance: Substance?, halfLifeMinutes: Double, isDepot: Bool,
    ) -> DoseKinetics {
        let base = substance?.resolveDuration(for: form.route, saltForm: form.saltForm, isomer: form.isomer)
        let envelope = DoseEntry.productDuration(named: form.productName, releaseForm: form.releaseForm)
        let release = DoseEntry.productRelease(named: form.productName, releaseForm: form.releaseForm)
        let shifted = MealState.shifting(
            envelope ?? base, by: form.meal, substance: form.substance, product: form.productName, route: form.route,
        )
        let mealDelay = release == nil ? 0
            : form.meal?.onsetDelay(forSubstance: form.substance, product: form.productName, route: form.route)?.minutes ?? 0
        let tmaxMinutes = SubstanceLibrary.pkRouteTmaxMinutes(for: substance?.name ?? form.substance, route: form.route)
        return kinetics(
            halfLifeMinutes: halfLifeMinutes,
            isDepot: isDepot,
            release: release,
            baseDuration: base,
            duration: shifted,
            tmaxMinutes: tmaxMinutes,
            mealDelayMinutes: mealDelay,
            consumptionDurationMinutes: form.consumptionDurationMinutes,
        )
    }

    /// Full resolution from a caller-resolved duration. `duration` is whichever
    /// acute profile the caller already picks — a per-product envelope, a
    /// route/salt/isomer-specific profile, or `nil`. `nil` result when no
    /// half-life can be resolved.
    static func params(substance: Substance?, duration: DurationProfile?, tmaxMinutes: Double? = nil) -> Params? {
        guard let halfLife = halfLifeMinutes(substance: substance) else { return nil }
        let (ke, ka) = rateConstants(halfLifeMinutes: halfLife, duration: duration, tmaxMinutes: tmaxMinutes)
        return Params(halfLifeMinutes: halfLife, ke: ke, ka: ka)
    }

    /// Full resolution that also resolves the route's acute profile (or cited
    /// `pk_routes.tmax_min` when no acute profile exists) off the substance
    /// model — the convenience the single-dose and steady-state PK tools use.
    static func params(substance: Substance?, route: RouteOfAdministration) -> Params? {
        guard !route.isLocalOnly else { return nil }
        let tmax = substance.flatMap { SubstanceLibrary.pkRouteTmaxMinutes(for: $0.name, route: route) }
        return params(substance: substance, duration: substance?.resolveDuration(for: route), tmaxMinutes: tmax)
    }
}
