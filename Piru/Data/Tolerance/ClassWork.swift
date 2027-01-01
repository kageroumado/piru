import Foundation

/// One mechanism class's full replay input: the contributors aggregated across *all* its engaged
/// targets, the canonical sub-targets (for the card breakdown), and the modulators acting on the
/// class. `Sendable` so it can be handed to a `TaskGroup` child for off-actor integration.
nonisolated struct ClassWork {
    let receptorClass: ReceptorClasses.ReceptorClass
    let subTargets: [String]
    let contributorSubstances: [String]
    /// Most-recent dose onset (minutes since the replay `start`) per logged contributor — the input
    /// to the residual-tolerance relevance filter in
    /// ``ToleranceLayers/tolerance(for:totalMinutes:step:)``. A
    /// substance whose freshest dose is long enough ago that its tolerance contribution has decayed
    /// to nothing is dropped from the snapshot's ``ClassTolerance/contributors`` so the card doesn't
    /// list a drug that hasn't touched this receptor in a year.
    let contributorOnsets: [String: Double]
    let contributors: [ToleranceLayers.Contributor]
    let modulators: [ToleranceLayers.ModulatorContributor]
    /// Median single-dose peak occupancy across this class's contributors — the gauge's
    /// representative occupancy at the usual dose.
    let representativeOccupancy: Double
    /// Schedule-regularity gain factor `∈ (0, 1]` (experimental): `1` for a perfectly regular
    /// cadence (and for < 3 doses), lower for erratic dosing — multiplies the adaptive layer's gain.
    let regularityFactor: Double

    /// Minimum single-dose **peak occupancy** for an engagement to count toward its class (the
    /// meaningfulness gate in ``build(doses:params:now:weightKg:lookbackDays:inclusionEnd:)``). Below ~5%
    /// the receptor is barely engaged at a typical dose, so it shouldn't spawn a card or a contributor
    /// (drops weak off-targets such as ketamine's ~28 µM κ-opioid). Distinct from
    /// ``ToleranceLayers/occupancyPruneEpsilon``, which is the numeric integration tail cutoff.
    nonisolated static let minMeaningfulOccupancy = 0.05

    /// Shared, cheap (serial) preparation for both `simulate` variants: filter the log to the lookback
    /// window, turn each dose into per-target ``ToleranceLayers/Contributor``s, and **group them by
    /// mechanism class**
    /// (action-aware, so a 5-HT2A antagonist isn't a psychedelic), so DAT+NET → one Stimulants unit and
    /// every NMDA site → one Dissociatives unit. Weak off-target engagements (peak occupancy below
    /// ``minMeaningfulOccupancy``) are dropped so they neither spawn a class nor pollute a contributor
    /// list. Returns `nil` when there is nothing to replay.
    nonisolated static func build(
        doses: [ToleranceReplay.SimDose],
        params: [String: PharmacologyParameters],
        now: Date,
        weightKg: Double,
        lookbackDays: Double,
        inclusionEnd: Date? = nil,
    ) -> (work: [ClassWork], totalMinutes: Double)? {
        let cutoff = now.addingTimeInterval(-lookbackDays * 86_400)
        // `inclusionEnd` lets the projection keep *future* scheduled doses (timestamp > now) as
        // contributors: their onsets land past `totalMinutes`, so the now-anchored snapshot
        // integrator (which stops at `totalMinutes`) ignores them, while the forward projector steps
        // through them. Defaults to `now`, the replay's own cutoff.
        let end = inclusionEnd ?? now
        let relevant = doses
            .filter { $0.timestamp <= end && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
        guard let start = relevant.first?.timestamp, weightKg > 0 else { return nil }

        // Both of these are fixed for one replay and were recomputed per dose: the index walks every
        // resolved substance, and a fallback substance's classes walk its targets and the index again.
        let representatives = SubstanceMechanisms.representativeIndex(params)
        var fallbacksByName: [String: Set<ReceptorClasses.ReceptorClass>] = [:]

        var builder = ClassWorkBuilder(weightKg: weightKg)
        for dose in relevant {
            guard let p = params[dose.substance], let doseMg = dose.amountMg else { continue }
            let onset = dose.timestamp.timeIntervalSince(start) / 60

            if p.canComputeOccupancy {
                // Direct path — model the substance on its own pharmacology.
                // Scale by the product's relative bioavailability when authored
                // (e.g., Azstarys 0.75) so escalation and exposure match the
                // parent's plain oral form.
                let deliveredMg = doseMg * (dose.release?.relativeBioavailability ?? 1)
                let escalation = (p.referenceDoseMg ?? 0) > 0 ? deliveredMg / p.referenceDoseMg! : 0
                guard let exposure = builder.appendContributors(
                    sourceParams: p, sourceKey: dose.substance, doseMg: deliveredMg,
                    escalation: escalation, onset: onset,
                    loggedName: dose.substance, restrictToClass: nil, confidenceFloor: .high,
                    release: dose.release,
                ) else { continue }
                builder.appendModulators(exposure: exposure, onset: onset)
                // Extend this dose's occupancy tail with its foldable active metabolites
                // (nordazepam for diazepam, …) — a delayed contributor per parent class.
                builder.appendMetaboliteContributors(
                    exposure: exposure, metabolites: p.metabolites,
                    parentOnset: onset, escalation: escalation, sourceParams: p,
                )
            } else if let refSub = p.referenceDoseMg, refSub > 0 {
                // Missing-PK fallback: model the substance AS its class representative at an
                // equivalent dose, so an RC benzo with only a dose ladder still accrues GABA tolerance.
                // The deep gate still uses the *substance's own* escalation (dose ÷ its heavy ceiling).
                let escalation = doseMg / refSub
                let classes = fallbacksByName[dose.substance]
                    ?? SubstanceMechanisms.fallbackClasses(for: p, representatives: representatives)
                fallbacksByName[dose.substance] = classes
                for cls in classes {
                    guard let rep = representatives[cls],
                          let refRep = rep.referenceDoseMg, refRep > 0 else { continue }
                    let equivalentDoseMg: Double
                    let confidenceFloor: ConfidenceTier
                    if cls == .muOpioid, let mme = p.opioidMMEPerMg {
                        equivalentDoseMg = doseMg * mme
                        confidenceFloor = .low
                    } else if cls == .gaba, let deq = p.diazepamPerMg {
                        equivalentDoseMg = doseMg * deq
                        confidenceFloor = .low
                    } else {
                        // Generic dose-fraction proxy: the same fraction of the heavy ceiling, expressed
                        // in the representative's mg.
                        equivalentDoseMg = (doseMg / refSub) * refRep
                        confidenceFloor = .unverified
                    }
                    _ = builder.appendContributors(
                        sourceParams: rep, sourceKey: "representative|\(cls.rawValue)",
                        doseMg: equivalentDoseMg, escalation: escalation, onset: onset,
                        loggedName: dose.substance, restrictToClass: cls, confidenceFloor: confidenceFloor,
                        release: dose.release,
                    )
                }
            }
        }
        guard !builder.isEmpty else { return nil }
        return (builder.classWork(), now.timeIntervalSince(start) / 60)
    }

    /// Schedule-regularity gain factor `∈ (0, 1]` for a class (**experimental / low-confidence**):
    /// the same exposure on a *regular* cadence anticipates more than the same doses taken erratically,
    /// so the adaptive layer's gain is weighted by dosing predictability. Measured as the inverse
    /// coefficient of variation of inter-dose intervals: `regularity = 1/(1 + CV)`, mapped to
    /// `0.7 + 0.3·regularity` so a perfectly regular cadence (`CV = 0`) is `1.0` (no change — the
    /// calibration goldens dose on a fixed daily cadence and are untouched) and erratic dosing fades to
    /// ~0.7. Returns `1` for fewer than three distinct doses (too little to judge a schedule). A
    /// down-only weight — it never boosts drive above the un-weighted value.
    nonisolated static func scheduleRegularityFactor(contributors: [ToleranceLayers.Contributor]) -> Double {
        // Distinct dose onsets (a dose spawns one contributor per target at the same onset). Spawned
        // metabolite contributors sit at parent-onset + Tmax, which is not a dosing event, so
        // they're excluded — otherwise a regular daily course reads as irregular.
        let onsets = Set(contributors.filter { !$0.isMetabolite }.map(\.onset)).sorted()
        guard onsets.count >= 3 else { return 1 }
        var intervals: [Double] = []
        for index in 1 ..< onsets.count {
            intervals.append(onsets[index] - onsets[index - 1])
        }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return 1 }
        let variance = intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)
        let coefficientOfVariation = variance.squareRoot() / mean
        let regularity = 1 / (1 + coefficientOfVariation)
        return 0.7 + 0.3 * regularity
    }
}

/// Accumulates one replay's per-class state — contributors, sub-targets, single-dose peaks,
/// "driven by" recency, and modulation edges — behind mutating append methods, and assembles the
/// final ``ClassWork`` list. One instance lives for one
/// ``ClassWork/build(doses:params:now:weightKg:lookbackDays:inclusionEnd:)`` run.
private nonisolated struct ClassWorkBuilder {
    let weightKg: Double

    init(weightKg: Double) {
        self.weightKg = weightKg
    }

    private var contributorsByClass: [ReceptorClasses.ReceptorClass: [ToleranceLayers.Contributor]] = [:]
    private var subTargetsByClass: [ReceptorClasses.ReceptorClass: [String]] = [:]
    // Single-dose peak occupancies per class — the gauge's representative-occupancy input (median).
    private var peaksByClass: [ReceptorClasses.ReceptorClass: [Double]] = [:]
    private var seenSubTarget: [ReceptorClasses.ReceptorClass: Set<String>] = [:]
    // Substance names driving each class, in most-recent-first order (the "driven by" chips). The
    // log is walked oldest→newest, so the most recent dose of a substance wins its position.
    private var substanceRecency: [ReceptorClasses.ReceptorClass: [String: Double]] = [:]
    // Tolerance-modulation contributors keyed by the *affected* class: an NMDA
    // antagonist onboard lowers μ-opioid tolerance development, etc.
    private var modulatorsByClass: [ReceptorClasses.ReceptorClass: [ToleranceLayers.ModulatorContributor]] = [:]

    /// The PK + occupancy prefactor a substance's pharmacology resolves to for one dose, plus the
    /// most-potent surviving engagement per class — the modulator-presence driver the direct path
    /// reuses. `nil` when the source can't compute occupancy.
    struct DoseExposure {
        let ke: Double
        let ka: Double
        let prefactorNanomolar: Double
        /// Set for a capacity-limited dose (ethanol) — see ``ToleranceLayers/Contributor/track``.
        let track: PKModel.ConcentrationTrack?
        /// Set for a dose naming an authored ``ProductRelease`` (Concerta, Ritalin LA, …).
        let kinetics: DoseKinetics?
        let bestTargetByClass: [ReceptorClasses.ReceptorClass: PharmacologyParameters.TargetEngagement]
    }

    /// What one substance's pharmacology resolves to whatever the dose, under this replay's body
    /// weight: its PK constants and the engagements that survive the mechanism, selectivity and
    /// per-receptor gates, in tightest-first order. Built once per source substance — the gates walk
    /// ``SubstanceMechanisms/toleranceTargets(_:)`` three times and `ka` costs a Newton solve, and a
    /// year's log doses one substance hundreds of times.
    ///
    /// Everything downstream of the dose itself (the nM prefactor, the peak, the active window) stays
    /// per dose, and is computed from exactly the expression it was before, so no replay value moves.
    struct SubstancePlan {
        /// One engagement with its class and canonical name resolved, the per-receptor duplicates
        /// already dropped.
        struct Engagement {
            let receptorClass: ReceptorClasses.ReceptorClass
            let engagement: PharmacologyParameters.TargetEngagement
            let canonicalTarget: String
        }

        let vd: Double
        let molarMassGramsPerMole: Double
        let bioavailabilityFraction: Double
        let ke: Double
        let ka: Double
        let hasSaturableElimination: Bool
        /// ``ConfidenceTier/min`` of everything the substance itself contributes to a contributor's
        /// confidence: its Vd, bioavailability and dose-scale grades, and the onset grade above.
        let pkConfidence: ConfidenceTier
        let engagements: [Engagement]
    }

    /// One ``SubstancePlan`` per source substance, keyed as the caller names it: the logged
    /// substance on the direct path, the class representative on the fallback path.
    private var plans: [String: SubstancePlan?] = [:]

    var isEmpty: Bool {
        contributorsByClass.isEmpty
    }

    /// The source's plan, resolving it on first sight. `nil` when the pharmacology cannot carry an
    /// occupancy curve at all — the same guards ``appendContributors`` used to run per dose.
    private mutating func plan(for sourceParams: PharmacologyParameters, key: String) -> SubstancePlan? {
        if let cached = plans[key] { return cached }
        let built = Self.buildPlan(for: sourceParams, weightKg: weightKg)
        plans[key] = built
        return built
    }

    private static func buildPlan(
        for sourceParams: PharmacologyParameters, weightKg: Double,
    ) -> SubstancePlan? {
        guard sourceParams.canComputeOccupancy,
              let vdPerKg = sourceParams.vdLPerKg, let mw = sourceParams.molarMassGramsPerMole,
              let f = sourceParams.bioavailabilityFraction
        else { return nil }
        let vd = vdPerKg * weightKg
        guard vd > 0, mw > 0 else { return nil }
        // Capacity-limited elimination (ethanol) is a property of the substance; only the curve it
        // integrates is per dose.
        let hasSaturable = sourceParams.saturableElimination != nil
        guard hasSaturable || (sourceParams.halfLifeMinutes ?? 0) > 0 else { return nil }
        let halfLife = sourceParams.halfLifeMinutes ?? 0
        let ke = hasSaturable ? 0 : PKModel.ke(fromHalfLifeMinutes: halfLife)
        // Real absorption rate from onset/Tmax where the substance carries one, else the
        // `4·ke` elimination-derived default. `peakOccupancy`, `decayWindowMinutes`, and the per-cell
        // integration all read this same `ka`, so timing/amplitude stay internally consistent.
        let ka = if let saturable = sourceParams.saturableElimination {
            saturable.kaPerMin
        } else {
            sourceParams.tmaxMinutes.map { PKModel.estimateKa(timeToPeak: $0, ke: ke) }
                ?? PKModel.defaultKa(ke: ke)
        }
        // Only badge the prediction down for a *guessed onset*: with no Tmax we fall back to `4·ke`
        // (unchanged behavior), so the onset contributes no uncertainty (`.high` = min no-op). A
        // saturable dose rides the absorption rate its own parameter set states, graded with it.
        let onsetConfidence: ConfidenceTier = if let saturable = sourceParams.saturableElimination {
            saturable.confidence
        } else {
            sourceParams.tmaxMinutes == nil ? .high : sourceParams.tmaxConfidence
        }

        // One engagement per receptor per class: the bindings table holds a row per
        // *measurement*, so a substance measured at one receptor by several assays (ketamine's
        // seven NMDA rows, pregabalin's two α2δ-1 rows) arrives as several engagements sharing a
        // `targetBase`. The Gaddum sum in the integrator is for several ligands competing at one
        // site; the same ligand counted N times is N× its real drive. Tightest-first order makes
        // the first engagement per base the one to keep.
        var seenReceptors = Set<String>()
        var engagements: [SubstancePlan.Engagement] = []
        let yardstick = SubstanceMechanisms.mechanismYardstickNanomolar(sourceParams)
        let netYardstick = SubstanceMechanisms.netReuptakeYardstickNanomolar(sourceParams)
        for engagement in SubstanceMechanisms.toleranceTargets(sourceParams) {
            // Mechanism-direction gate: off-mechanism engagements (a 5-HT2A antagonist, an α7
            // antagonist) classify to `.unknown` and are skipped — no card.
            let cls = ReceptorClasses.classify(target: engagement.target, action: engagement.action)
            guard cls != .unknown else { continue }
            // Selectivity gate: a target two orders of magnitude weaker than this substance's own
            // primary mechanism is not one of its mechanisms (ketamine's 42 µM μ-opioid against its
            // 300 nM NMDA), whatever the dose makes of it. Selective NRIs (atomoxetine: 5 nM NET vs
            // 1,451 nM DAT) apply the same ratio against their NET potency for stimulant DAT rows.
            guard SubstanceMechanisms.withinSelectivityWindow(engagement, yardstick: yardstick) else { continue }
            if cls == .catecholamineStimulant,
               !SubstanceMechanisms.withinSelectivityWindow(engagement, yardstick: netYardstick) { continue }
            guard seenReceptors.insert("\(cls)|\(engagement.targetBase)").inserted else { continue }
            engagements.append(SubstancePlan.Engagement(
                receptorClass: cls,
                engagement: engagement,
                canonicalTarget: ReceptorClasses.canonicalTarget(engagement.target),
            ))
        }
        return SubstancePlan(
            vd: vd,
            molarMassGramsPerMole: mw,
            bioavailabilityFraction: f,
            ke: ke,
            ka: ka,
            hasSaturableElimination: hasSaturable,
            pkConfidence: Swift.min(
                sourceParams.vdConfidence, sourceParams.bioavailabilityConfidence,
                sourceParams.doseScaleConfidence, onsetConfidence,
            ),
            engagements: engagements,
        )
    }

    /// Build per-target ``ToleranceLayers/Contributor``s for one dose from `sourceParams`' PK + targets,
    /// grouping
    /// them into the by-class accumulators. The shared path both replay stages run:
    /// - **Direct** — `sourceParams` is the substance's own pharmacology, `restrictToClass` nil,
    ///   `confidenceFloor` `.high` (a no-op `min`).
    /// - **Fallback** — `sourceParams` is a class representative's, `restrictToClass`
    ///   pins it to the one class being surrogate-modeled (so Morphine→MOR only, not its
    ///   off-targets), and `confidenceFloor` (`.low` MME / `.unverified` dose-fraction) is
    ///   `min`-combined into every contributor so the class badges as predicted-not-measured.
    ///
    /// `doseMg` is the *effective* dose to expose at (the logged mg directly, or the
    /// representative-equivalent mg); `loggedName` is always the user's logged substance so the
    /// "driven by" chips keep their name. Returns the dose's ``DoseExposure`` (for the direct
    /// path's modulators), or `nil` when the source PK is insufficient.
    mutating func appendContributors(
        sourceParams: PharmacologyParameters, sourceKey: String, doseMg: Double,
        escalation: Double, onset: Double,
        loggedName: String, restrictToClass: ReceptorClasses.ReceptorClass?,
        confidenceFloor: ConfidenceTier,
        release: ProductRelease? = nil,
    ) -> DoseExposure? {
        guard let plan = plan(for: sourceParams, key: sourceKey) else { return nil }
        let vd = plan.vd
        let mw = plan.molarMassGramsPerMole
        let f = plan.bioavailabilityFraction
        // Capacity-limited elimination (ethanol): the dose's whole concentration curve is
        // integrated once here from Vmax/Km/Vd/ka and carried on the contributor, because no
        // (ke, ka) pair describes a decline that is linear rather than exponential. A substance
        // with a half-life never reaches this branch — see `PharmacologyParameters.saturableElimination`.
        let track = plan.hasSaturableElimination
            ? sourceParams.saturableTrackNanomolar(doseMg: doseMg, weightKg: weightKg)
            : nil
        // A capacity-limited substance ships no half-life, so a dose its track cannot describe
        // (a zero amount) has no elimination shape at all.
        guard track != nil || !plan.hasSaturableElimination else { return nil }
        let ke = plan.ke
        let ka = plan.ka
        // free molar = fu·(F·dose·scale/Vd)·shape /1000 /MW ; ×1e9 → nM. One concentration()
        // call per contributor per step then multiplies this prefactor. `fractionUnbound` corrects
        // total→free plasma concentration so occupancy matches the assay conditions (Kᵢ is measured
        // against free drug). `doseScale` converts a logged preparation mass to active-compound mass.
        // A saturable dose carries its concentrations on the track instead, already in nM.
        let fu = sourceParams.fractionUnbound
        let prefactorNanomolar = fu * (f * doseMg * sourceParams.doseScale / vd) / 1_000 / mw * 1e9
        let kinetics: DoseKinetics? = if track == nil, let release, !release.inputs.isEmpty {
            DoseKinetics(
                ke: ke,
                inputs: release.inputs.map { input in
                    let kind: DoseKinetics.Input.Release = switch input.kind {
                    case let .firstOrder(timeToPeak?) where timeToPeak > 0:
                        .firstOrder(ka: PKModel.estimateKa(timeToPeak: timeToPeak, ke: ke))
                    case .firstOrder:
                        .firstOrder(ka: ka)
                    case let .firstOrderHalfLife(minutes):
                        .firstOrder(ka: PKModel.ke(fromHalfLifeMinutes: minutes))
                    case let .zeroOrder(minutes):
                        .zeroOrder(minutes: minutes)
                    }
                    return DoseKinetics.Input(
                        fraction: input.fraction, lagMinutes: input.lagMinutes, release: kind,
                    )
                },
            )
        } else {
            nil
        }

        // Most-potent *surviving* target per class (targets are tightest-first, so the first per
        // class wins) — drives any modulation edge's presence curve.
        var bestTargetByClass: [ReceptorClasses.ReceptorClass: PharmacologyParameters.TargetEngagement] = [:]
        for planned in plan.engagements {
            let cls = planned.receptorClass
            let engagement = planned.engagement
            // Fallback path: only build the representative's targets that fall in the one class
            // being surrogate-modeled.
            if let restrictToClass, cls != restrictToClass { continue }
            // Meaningfulness gate: skip engagements barely occupied at this dose (weak off-targets).
            let peak = if let track {
                PKModel.occupancy(concentration: track.peakValue, halfMax: engagement.halfMaxNanomolar)
            } else if let kinetics {
                PKModel.occupancy(
                    concentration: prefactorNanomolar * kinetics.peakConcentration,
                    halfMax: engagement.halfMaxNanomolar,
                )
            } else {
                ToleranceLayers.peakOccupancy(
                    prefactorNanomolar: prefactorNanomolar, ke: ke, ka: ka,
                    halfMaxNanomolar: engagement.halfMaxNanomolar,
                )
            }
            guard peak >= ClassWork.minMeaningfulOccupancy else { continue }
            peaksByClass[cls, default: []].append(peak)

            if bestTargetByClass[cls] == nil { bestTargetByClass[cls] = engagement }
            let expiry = onset + ToleranceLayers.decayWindowMinutes(
                ke: ke, ka: ka, prefactorNanomolar: prefactorNanomolar,
                halfMaxNanomolar: engagement.halfMaxNanomolar, track: track, kinetics: kinetics,
            )
            contributorsByClass[cls, default: []].append(
                ToleranceLayers.Contributor(
                    onset: onset, expiry: expiry, ke: ke, ka: ka,
                    prefactorNanomolar: prefactorNanomolar,
                    track: track,
                    kinetics: kinetics,
                    halfMaxNanomolar: engagement.halfMaxNanomolar,
                    confidence: Swift.min(plan.pkConfidence, engagement.confidence, confidenceFloor),
                    escalation: escalation,
                    suppressesSynthesis: sourceParams.suppressesSerotoninSynthesis,
                    intrinsicEfficacy: sourceParams.intrinsicEfficacy,
                ),
            )
            if seenSubTarget[cls, default: []].insert(planned.canonicalTarget).inserted {
                subTargetsByClass[cls, default: []].append(planned.canonicalTarget)
            }
            substanceRecency[cls, default: [:]][loggedName] = onset
        }
        return DoseExposure(
            ke: ke, ka: ka, prefactorNanomolar: prefactorNanomolar, track: track, kinetics: kinetics,
            bestTargetByClass: bestTargetByClass,
        )
    }

    /// Register one dose as a tolerance modulator for any class it modulates. Presence is
    /// the occupancy of its most-potent target *of the modulating class*, so the edge fires
    /// only while the modulator is actually onboard (concentration/overlap-gated). Direct
    /// path only — a PK-less modulator can't be time-resolved.
    mutating func appendModulators(exposure: DoseExposure, onset: Double) {
        for (modClass, best) in exposure.bestTargetByClass {
            for edge in ToleranceModulation.edges(forModulatorClass: modClass) {
                let expiry = onset + ToleranceLayers.decayWindowMinutes(
                    ke: exposure.ke, ka: exposure.ka, prefactorNanomolar: exposure.prefactorNanomolar,
                    halfMaxNanomolar: best.halfMaxNanomolar, track: exposure.track, kinetics: exposure.kinetics,
                )
                modulatorsByClass[edge.affectedClass, default: []].append(
                    ToleranceLayers.ModulatorContributor(
                        onset: onset, expiry: expiry, ke: exposure.ke, ka: exposure.ka,
                        prefactorNanomolar: exposure.prefactorNanomolar,
                        track: exposure.track,
                        kinetics: exposure.kinetics,
                        halfMaxNanomolar: best.halfMaxNanomolar,
                        muFactor: edge.muFactor,
                    ),
                )
            }
        }
    }

    /// Spawn additional ``ToleranceLayers/Contributor``s for a dose's **foldable active metabolites**:
    /// each is
    /// a delayed, formation×potency-scaled echo of the parent at the same mechanism class, decaying
    /// on the metabolite's own (usually slower) half-life — so diazepam's nordazepam tail keeps
    /// GABA occupied for days after the parent itself has cleared. It reuses the parent dose's
    /// ``DoseExposure`` (its nM prefactor + per-class best target), routing each metabolite into the
    /// parent's engaged classes: a `scaled` metabolite shares the parent's mechanism by definition,
    /// so its occupancy adds at the same targets. `divergent`/`unknown` metabolites never reach here
    /// (``MetaboliteContributor/canFold`` gates them out) — they are a different drug, not a tail.
    mutating func appendMetaboliteContributors(
        exposure: DoseExposure, metabolites: [PharmacologyParameters.MetaboliteContributor],
        parentOnset: Double, escalation: Double, sourceParams: PharmacologyParameters,
    ) {
        guard !exposure.bestTargetByClass.isEmpty else { return }
        // The metabolite doesn't appear until the parent is absorbed and metabolized, so its onset
        // is delayed by the parent's Tmax.
        let parentTmax = exposure.kinetics?.peakMinutes ?? PKModel.tmax(ke: exposure.ke, ka: exposure.ka)
        let baseConfidence = Swift.min(
            sourceParams.vdConfidence, sourceParams.bioavailabilityConfidence, sourceParams.doseScaleConfidence,
        )
        for metabolite in metabolites where metabolite.canFold {
            let keMetabolite = PKModel.ke(fromHalfLifeMinutes: metabolite.halfLifeMinutes)
            // Formation-rate-limited absorption: the metabolite's input rate is the parent's
            // ke (it appears as the parent is eliminated). Skip the degenerate ka≈ke case the
            // one-compartment `ka/(ka−ke)` shape can't represent.
            let kaMetabolite = exposure.ke
            guard keMetabolite > 0, kaMetabolite > 0, abs(kaMetabolite - keMetabolite) > 1e-9 else { continue }
            let prefactor = metabolite.foldPrefactor * exposure.prefactorNanomolar
            guard prefactor > 0 else { continue }
            let onset = parentOnset + parentTmax
            for (cls, best) in exposure.bestTargetByClass {
                let peak = ToleranceLayers.peakOccupancy(
                    prefactorNanomolar: prefactor, ke: keMetabolite, ka: kaMetabolite,
                    halfMaxNanomolar: best.halfMaxNanomolar,
                )
                guard peak >= ClassWork.minMeaningfulOccupancy else { continue }
                let expiry = onset + ToleranceLayers.decayWindowMinutes(
                    ke: keMetabolite, ka: kaMetabolite, prefactorNanomolar: prefactor,
                    halfMaxNanomolar: best.halfMaxNanomolar,
                )
                // A non-clinical potency basis may be an affinity constant, not a clinical
                // equivalence, so floor the folded contributor to `.low`.
                let confidence = metabolite.isClinicalBasis
                    ? Swift.min(baseConfidence, best.confidence)
                    : Swift.min(baseConfidence, best.confidence, .low)
                contributorsByClass[cls, default: []].append(
                    ToleranceLayers.Contributor(
                        onset: onset, expiry: expiry, ke: keMetabolite, ka: kaMetabolite,
                        prefactorNanomolar: prefactor, track: nil, kinetics: nil,
                        halfMaxNanomolar: best.halfMaxNanomolar,
                        confidence: confidence, escalation: escalation,
                        suppressesSynthesis: sourceParams.suppressesSerotoninSynthesis,
                        intrinsicEfficacy: sourceParams.intrinsicEfficacy,
                        isMetabolite: true,
                    ),
                )
            }
        }
    }

    /// Assemble the accumulated state into the final per-class work list.
    func classWork() -> [ClassWork] {
        contributorsByClass.map { receptorClass, contributors -> ClassWork in
            let recency = substanceRecency[receptorClass] ?? [:]
            let names = recency.sorted { $0.value > $1.value }.map(\.key)
            return ClassWork(
                receptorClass: receptorClass,
                subTargets: subTargetsByClass[receptorClass] ?? [],
                contributorSubstances: names,
                contributorOnsets: recency,
                contributors: contributors, modulators: modulatorsByClass[receptorClass] ?? [],
                representativeOccupancy: ToleranceLayers.median(peaksByClass[receptorClass] ?? []),
                regularityFactor: ClassWork.scheduleRegularityFactor(contributors: contributors),
            )
        }
    }
}
