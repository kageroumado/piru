import Foundation

/// Which mechanism classes a substance has, as the tolerance engine reads them: the engagements that
/// survive the mechanism and selectivity gates, the classes a PK-less substance can still be modeled in
/// through a class representative, and the logged substances nothing can model at all.
enum SubstanceMechanisms {
    /// The PK-complete **class representative** for each class present in `params`, derived from the
    /// records themselves: every resolved substance carries the classes it stands in for
    /// (``PharmacologyParameters/representsClasses``, from the bundled DB's `class_representatives`),
    /// so the replay needs no second table threaded alongside `params`.
    ///
    /// A class whose representative is absent, or present without usable pharmacology, has **no**
    /// fallback — its PK-less members stay listed as "can't predict yet".
    nonisolated static func representativeIndex(
        _ params: [String: PharmacologyParameters],
    ) -> [ReceptorClasses.ReceptorClass: PharmacologyParameters] {
        var out: [ReceptorClasses.ReceptorClass: PharmacologyParameters] = [:]
        for candidate in params.values {
            for cls in candidate.representsClasses where out[cls] == nil {
                out[cls] = candidate
            }
        }
        return out
    }

    /// How many times weaker than a substance's **own primary mechanism** an engagement may be and
    /// still count as one of that substance's tolerance mechanisms (the selectivity gate in
    /// ``mechanismYardstickNanomolar(_:)``).
    ///
    /// People titrate a dose against the mechanism they are taking the drug for, so the primary target
    /// sits near half-saturation (`O ≈ 0.5`, concentration ≈ its constant) at an ordinary dose. A
    /// co-engagement whose constant is `N×` higher is then at `≈ 1/(1 + N)` occupancy — 1% at `N = 100`,
    /// a fifth of ``ClassWork/minMeaningfulOccupancy``. So past 100× a target can only clear the
    /// occupancy gate when the primary mechanism is several-fold over-saturated, and the card it spawns
    /// says more about
    /// the dose than about the drug. The ratio is relative, never absolute, because the absolute numbers
    /// are not comparable across mechanisms: alcohol works at millimolar (GABA-A ≈ 3 mM, NMDA ≈ 50 mM)
    /// and both of those are real mechanisms, 17× apart.
    ///
    /// Rebound-only classes are excluded from being the yardstick — see ``mechanismYardstickNanomolar(_:)``.
    nonisolated static let mechanismSelectivityWindow = 100.0

    /// A substance's engaged targets **as the tolerance engine reads them**, with each reuptake
    /// transporter reduced to its uptake-function potency. Everything else passes through untouched; it
    /// is the one place the engine narrows a substance's engagements, so the yardstick, the selectivity
    /// gate, the "can't predict yet" list and the contributor builder all agree on the half-max.
    ///
    /// Tolerance to a transporter is tolerance to its *function*: how much reuptake the drug blocks at
    /// the concentrations it reaches. For a receptor measured both ways — a binding affinity (Kᵢ/Kd) and
    /// a functional uptake-inhibition IC₅₀ — the IC₅₀ is therefore the occupancy-relevant constant, even
    /// when it is the weaker number. So when a reuptake-inhibitor receptor carries a functional IC₅₀
    /// engagement, its binding-affinity engagements are dropped from the tolerance view; the receptor is
    /// represented by the IC₅₀ alone. A receptor with only a binding Kᵢ keeps it (the IC₅₀ was never
    /// measured, not measured and discarded), and the binding Kᵢ still feeds the comparative class
    /// signature and the affinity tiers, which read the full engagement set directly.
    ///
    /// The rule is mechanism-general, not substance-specific. Sertraline is the case it was written for
    /// — its DAT binding Kᵢ (25 nM) is ~13× tighter than its DA-uptake IC₅₀ (315 nM, Owens 2001), and
    /// reading the binding value made an SSRI model a stimulant-tolerance curve at an antidepressant
    /// dose. Across the library it also switches methylphenidate's NET and naphyrone's DAT/SERT to their
    /// functional constants; neither loses a tolerance class (the functional values stay well inside the
    /// selectivity window of each drug's primary transporter), so the only class-level effect is
    /// sertraline shedding the spurious stimulant card.
    nonisolated static func toleranceTargets(
        _ p: PharmacologyParameters,
    ) -> [PharmacologyParameters.TargetEngagement] {
        let functionalUptakeBases = Set(
            p.targets
                .filter { $0.action == .reuptakeInhibitor && $0.kind == .ic50 }
                .map(\.targetBase),
        )
        guard !functionalUptakeBases.isEmpty else { return p.targets }
        // Preserves the tightest-first order (a filter never reorders), which the yardstick's
        // first-match scan and the contributor builder's per-receptor dedup both depend on.
        return p.targets.filter { engagement in
            !(engagement.action == .reuptakeInhibitor
                && engagement.kind != .ic50
                && functionalUptakeBases.contains(engagement.targetBase))
        }
    }

    /// The half-max constant of a substance's **tightest tolerance-bearing engagement** — the
    /// denominator of the selectivity gate above. `nil` when the substance engages no tolerance class.
    ///
    /// Reads ``toleranceTargets(_:)`` (still tightest-first), so a reuptake transporter contributes its
    /// uptake-function IC₅₀, not its tighter binding affinity — and this is a first-match scan. A
    /// rebound-only class (``ReceptorClasses/ReceptorClass/hostsReboundWarningOnly``) cannot be the
    /// yardstick: those model a discontinuation rebound rather than a tolerance curve, and a
    /// sub-nanomolar adrenergic affinity would otherwise disqualify every real mechanism the substance
    /// has (CBG binds α₂ at 0.2 nM and CB1 at 380 nM — CB1 is still what CBG does).
    nonisolated static func mechanismYardstickNanomolar(_ p: PharmacologyParameters) -> Double? {
        toleranceTargets(p).first {
            let cls = ReceptorClasses.classify(target: $0.target, action: $0.action)
            return cls != .unknown && !cls.hostsReboundWarningOnly && $0.halfMaxNanomolar > 0
        }?.halfMaxNanomolar
    }

    /// Tightest pure-NET reuptake-inhibitor constant on `p`, used alongside the class yardstick so a
    /// selective NRI's weak DAT off-target (atomoxetine: 5 nM NET vs 1,451 nM DAT) cannot pass as a
    /// primary psychostimulant mechanism.
    nonisolated static func netReuptakeYardstickNanomolar(_ p: PharmacologyParameters) -> Double? {
        toleranceTargets(p).first {
            ReceptorClasses.isNETReuptakeInhibitor(target: $0.target, action: $0.action) && $0.halfMaxNanomolar > 0
        }?.halfMaxNanomolar
    }

    /// Whether `engagement` is close enough to the substance's own primary mechanism to be one of its
    /// tolerance mechanisms — the selectivity gate (``mechanismSelectivityWindow``). Applied wherever a
    /// target is turned into class membership, so the contributor path, the missing-PK fallback and the
    /// "can't predict yet" list all agree on which mechanisms a substance has.
    nonisolated static func withinSelectivityWindow(
        _ engagement: PharmacologyParameters.TargetEngagement, yardstick: Double?,
    ) -> Bool {
        guard let yardstick, yardstick > 0 else { return true }
        return engagement.halfMaxNanomolar <= mechanismSelectivityWindow * yardstick
    }

    /// The tolerance classes a **PK-less** substance can still be modeled in via a class representative
    /// (missing-PK fallback): each class it belongs to — by its named, mechanism-gated targets **or** by
    /// its pharmacological category (benzodiazepine → GABA, opioid → μ, …) — for which a PK-complete
    /// class representative plus both reference doses (the substance's own and the representative's)
    /// exist. Empty ⇒ genuinely unmodelable (stays "can't predict yet"). Shared by
    /// ``ClassWork/build(doses:params:now:weightKg:lookbackDays:inclusionEnd:)``
    /// (which builds the surrogate contributors) and ``incompleteData``.
    ///
    /// The **category** path is what rescues the RC tail:
    /// a designer benzo / fluoro-amphetamine / RC opioid that ships no binding rows still
    /// drives its class, because its category alone identifies the mechanism. It composes with the target
    /// path, so a substance with partial bindings still picks up any category class its targets missed.
    nonisolated static func fallbackClasses(
        for substanceParams: PharmacologyParameters, params: [String: PharmacologyParameters],
    ) -> Set<ReceptorClasses.ReceptorClass> {
        fallbackClasses(for: substanceParams, representatives: representativeIndex(params))
    }

    /// ``fallbackClasses(for:params:)`` over an index a caller already built, so a replay walking a
    /// log does not rebuild it per dose.
    nonisolated static func fallbackClasses(
        for substanceParams: PharmacologyParameters,
        representatives: [ReceptorClasses.ReceptorClass: PharmacologyParameters],
    ) -> Set<ReceptorClasses.ReceptorClass> {
        guard substanceParams.referenceDoseMg != nil else { return [] }
        func hasRepresentative(_ cls: ReceptorClasses.ReceptorClass) -> Bool {
            guard let rep = representatives[cls] else { return false }
            return rep.canComputeOccupancy && rep.referenceDoseMg != nil
        }
        var classes: Set<ReceptorClasses.ReceptorClass> = []
        let yardstick = mechanismYardstickNanomolar(substanceParams)
        let netYardstick = netReuptakeYardstickNanomolar(substanceParams)
        var hasDirectStimulantTarget = false
        for engagement in toleranceTargets(substanceParams) {
            let cls = ReceptorClasses.classify(target: engagement.target, action: engagement.action)
            guard cls != .unknown, withinSelectivityWindow(engagement, yardstick: yardstick) else { continue }
            if cls == .catecholamineStimulant,
               !withinSelectivityWindow(engagement, yardstick: netYardstick) { continue }
            if cls == .catecholamineStimulant { hasDirectStimulantTarget = true }
            guard hasRepresentative(cls) else { continue }
            classes.insert(cls)
        }
        // Category-inferred classes (independent of binding data) — the RC-tail rescue.
        // Skip the stimulant category fallback for selective NRIs (viloxazine, atomoxetine) whose
        // measured targets are pure NET reuptake inhibition with no dopaminergic stimulant target.
        let isSelectiveNRI = netYardstick != nil && !hasDirectStimulantTarget
        for cls in substanceParams.categoryClasses where hasRepresentative(cls) {
            if cls == .catecholamineStimulant, isSelectiveNRI { continue }
            classes.insert(cls)
        }
        return classes
    }

    /// Logged substances inside the window that *would* drive a tolerance class but can't be modeled
    /// because their occupancy inputs are incomplete (no Vd / F / half-life / molar mass / graded
    /// target). These are surfaced as "can't predict yet" rather than silently contributing nothing —
    /// the heavy-kratom safety case. A substance with no tolerance-bearing target at all (action /
    /// mechanism mismatch only) is *not* incomplete data, just out of scope, so it isn't listed.
    ///
    /// A PK-less substance that a **class representative** *can* model (the missing-PK fallback below
    /// builds surrogate contributors for at least one of its classes) counts as complete: it is
    /// predicted, at a degraded confidence. Only a substance with no
    /// representative-backed fallback for any of its classes stays listed here. The eligibility test
    /// mirrors ``fallbackClasses(for:params:)`` so the two never disagree.
    nonisolated static func incompleteData(
        doses: [ToleranceReplay.SimDose], params: [String: PharmacologyParameters], now: Date,
    ) -> [String] {
        let cutoff = now.addingTimeInterval(-ToleranceReplay.defaultLookbackDays * 86_400)
        var seen = Set<String>()
        var result: [String] = []
        for dose in doses.sorted(by: { $0.timestamp > $1.timestamp })
            where dose.timestamp <= now && dose.timestamp >= cutoff {
            guard !seen.contains(dose.substance) else { continue }
            guard let p = params[dose.substance], !p.canComputeOccupancy else { continue }
            // A substance is tolerance-relevant when a named target classifies to a non-rebound
            // mechanism or its category alone implies one (a designer benzo with no binding rows), so a
            // vitamin with a stray binding row is never flagged. The rebound-hosting adrenergic classes
            // are excluded: they barely tolerize and have no tolerance curve to predict, so a
            // PK-less clonidine or propranolol produces no card rather than an "incomplete" one.
            let yardstick = mechanismYardstickNanomolar(p)
            let hasTargetMechanism = toleranceTargets(p).contains(where: {
                let cls = ReceptorClasses.classify(target: $0.target, action: $0.action)
                return cls != .unknown && !cls.hostsReboundWarningOnly
                    && withinSelectivityWindow($0, yardstick: yardstick)
            })
            guard hasTargetMechanism || !p.categoryClasses.isEmpty else { continue }
            // A representative-backed fallback (target- or category-inferred) can still model it ⇒ not incomplete.
            guard fallbackClasses(for: p, params: params).isEmpty else { continue }
            seen.insert(dose.substance)
            result.append(dose.substance)
        }
        return result
    }
}
