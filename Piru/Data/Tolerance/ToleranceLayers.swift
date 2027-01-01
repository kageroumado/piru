import Foundation

/// Integrating one mechanism class's contributors into its ln-shift layers: the per-cell dynamics of
/// the replay, the active-window arithmetic that bounds them, and the readouts (combined drive and
/// occupancy, the representative peak) taken off the same contributor list.
enum ToleranceLayers {
    /// One substance-dose's contribution to one target: PK shape + the nM prefactor + that target's
    /// half-saturation constant, plus the `[onset, expiry]` active window that bounds the integration.
    nonisolated struct Contributor {
        let onset: Double
        let expiry: Double
        let ke: Double
        let ka: Double
        let prefactorNanomolar: Double
        /// The dose's integrated free-concentration curve in nM, for a substance whose elimination is
        /// **capacity-limited** (ethanol): `dC/dt = absorption − Vmax·C/(Km+C)` has no closed form, so
        /// the shape is sampled once per dose and read back by interpolation. `nil` for the
        /// first-order contributors, which multiply ``prefactorNanomolar`` by the Bateman shape.
        let track: PKModel.ConcentrationTrack?
        /// Multi-input release kinetics for an extended-release product (Concerta, Ritalin LA, …).
        let kinetics: DoseKinetics?
        let halfMaxNanomolar: Double
        let confidence: ConfidenceTier
        /// Dose-relative **escalation** factor `dose ÷ the substance's heavy ceiling` for the dose
        /// that spawned this contributor — the deep-layer gate's signal (`0` when the substance has
        /// no reference dose, which keeps the gate closed). Identical across all of a dose's targets.
        let escalation: Double
        /// Whether the source substance suppresses serotonin synthesis — drives the SERT class's
        /// slow synthesis pool. `true` only for the MDMA-type entactogens; the fallback surrogates
        /// follow their representative (MDMA ⇒ `true`). Identical across all of a dose's targets.
        let suppressesSynthesis: Bool
        /// Source substance's **intrinsic efficacy** ∈ (0, 1] — scales the adaptive/synthesis
        /// tolerance *drive* this contributor produces, so a partial agonist (mitragynine) entrenches
        /// less per unit occupancy. `1` for a full agonist / unknown. Identical across a dose's targets.
        let intrinsicEfficacy: Double
        /// Whether this contributor is a **spawned active metabolite** rather than a real logged
        /// dose. Its onset is the parent's onset + Tmax, which is not a dosing event — so it must be
        /// excluded from ``ClassWork/scheduleRegularityFactor(contributors:)`` (else a regular daily course
        /// reads as irregular,
        /// its cadence halved by the interleaved metabolite onsets).
        var isMetabolite = false

        /// Free concentration (nM) `dt` minutes after this contributor's onset — the one place the
        /// two elimination shapes meet, so every consumer (the drive sum, the peak, the active
        /// window) reads a capacity-limited dose the same way it reads a first-order one.
        func concentrationNanomolar(afterMinutes dt: Double) -> Double {
            guard dt >= 0 else { return 0 }
            if let track { return track.value(atMinutes: dt) }
            if let kinetics { return prefactorNanomolar * kinetics.concentration(at: dt) }
            return prefactorNanomolar * PKModel.concentration(at: dt, ke: ke, ka: ka)
        }

        /// Minutes from onset to this contributor's peak concentration.
        var peakOffsetMinutes: Double {
            track?.peakMinutes ?? kinetics?.peakMinutes ?? PKModel.tmax(ke: ke, ka: ka)
        }
    }

    /// One co-active substance's tolerance-modulation contribution at one affected class.
    nonisolated struct ModulatorContributor {
        let onset: Double
        let expiry: Double
        let ke: Double
        let ka: Double
        let prefactorNanomolar: Double
        /// The integrated curve for a capacity-limited modulator — see ``Contributor/track``.
        let track: PKModel.ConcentrationTrack?
        /// Multi-input release kinetics for an extended-release modulator.
        let kinetics: DoseKinetics?
        let halfMaxNanomolar: Double
        let muFactor: Double

        /// Free concentration (nM) `dt` minutes after onset, by whichever elimination shape applies.
        func concentrationNanomolar(afterMinutes dt: Double) -> Double {
            guard dt >= 0 else { return 0 }
            if let track { return track.value(atMinutes: dt) }
            if let kinetics { return prefactorNanomolar * kinetics.concentration(at: dt) }
            return prefactorNanomolar * PKModel.concentration(at: dt, ke: ke, ka: ka)
        }
    }

    /// Integrate one prepared ``ClassWork`` into its tolerance snapshot — the unit of work both `simulate`
    /// drivers run (serially or as a `TaskGroup` child).
    nonisolated static func tolerance(
        for work: ClassWork, totalMinutes: Double, step: Double,
    ) -> ClassTolerance {
        let params = ReceptorClasses.parameters(for: work.receptorClass)
        let state = integrateTarget(
            contributors: work.contributors, modulators: work.modulators,
            params: params, totalMinutes: totalMinutes, step: step,
            regularityFactor: work.regularityFactor,
        )
        let inputConfidence = work.contributors.map(\.confidence).min() ?? .unverified
        // The differential safety endpoint's right-shift — `exp` of its two parallel ln-shift
        // layers, or `nil` when the class has no endpoint. Same occupancy, its own kinetics.
        let safetyShiftFactor: Double? = params.safetyEndpoint == nil
            ? nil
            : Foundation.exp(state.sAcuteSafety + state.sAdaptiveSafety)
        return ClassTolerance(
            receptorClass: work.receptorClass,
            sAcute: state.sAcute, sAdaptive: state.sAdaptive, sDeep: state.sDeep,
            sSynthesis: state.sSynthesis,
            chronicExposure: state.chronicExposure,
            representativeOccupancy: work.representativeOccupancy,
            occupancyNow: combinedOccupancy(work.contributors, atMinutes: totalMinutes),
            confidence: Swift.min(inputConfidence, params.confidence),
            subTargets: work.subTargets,
            contributors: relevantContributors(work: work, params: params, totalMinutes: totalMinutes),
            safetyShiftFactor: safetyShiftFactor,
            safetyEndpointKind: params.safetyEndpoint?.kind,
            effectShifts: state.effectShifts,
        )
    }

    /// Integrate one class's three right-shift layers (`sAcute`/`sAdaptive`/`sDeep`) over
    /// `[0, totalMinutes]`, fine-stepping only inside the contributors' merged active windows and
    /// crossing idle gaps with the exact closed-form layer decay (see
    /// ``ToleranceReplay/simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)``).
    nonisolated static func integrateTarget(
        contributors rawContributors: [Contributor],
        modulators rawModulators: [ModulatorContributor],
        params: ReceptorClasses.Parameters,
        totalMinutes: Double,
        step: Double,
        regularityFactor: Double = 1,
    ) -> (sAcute: Double, sAdaptive: Double, sDeep: Double, sSynthesis: Double, sAcuteSafety: Double, sAdaptiveSafety: Double, chronicExposure: Double, effectShifts: [ReceptorClasses.EffectAxis: Double]) {
        var sAcute = 0.0
        var sAdaptive = 0.0
        var sDeep = 0.0
        // The slow serotonin-synthesis pool — gated per-cell on whether any currently-active
        // contributor is a synthesis suppressor (MDMA-type), so the SERT class recovers over weeks for
        // entactogens but only days for the cathinones. `0` for every class with `synthesisShiftMax 0`.
        var sSynthesis = 0.0
        // The chronicity duty-cycle accumulator — the leaky time-averaged occupancy that gates the
        // deep layer. Reaches months of history via the 1-year replay window (see `defaultLookbackDays`).
        var chronicExposure = 0.0
        // The differential safety endpoint's two parallel ln-shift layers — acute + adaptive
        // only, no deep, no escalation gate; driven by the same occupancy. Left at 0 when the class has
        // no endpoint (the result then `exp`s to a neutral `1`).
        var sAcuteSafety = 0.0
        var sAdaptiveSafety = 0.0
        let safetyEndpoint = params.safetyEndpoint
        // The effect-ladder endpoints: one adaptive-only ln-shift per effect, same occupancy, its
        // own kinetics. Parallel to `sEffect` by index. Empty for non-ladder classes.
        let effectEndpoints = params.effectEndpoints
        var sEffect = [Double](repeating: 0, count: effectEndpoints.count)
        func effectShifts() -> [ReceptorClasses.EffectAxis: Double] {
            guard !effectEndpoints.isEmpty else { return [:] }
            return Dictionary(uniqueKeysWithValues: effectEndpoints.indices.map { (effectEndpoints[$0].axis, exp(sEffect[$0])) })
        }
        guard totalMinutes > 0, step > 0, !rawContributors.isEmpty else {
            return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts())
        }

        let contributors = rawContributors.sorted { $0.onset < $1.onset }
        let modulators = rawModulators.sorted { $0.onset < $1.onset }

        // Merge contributor windows into the disjoint intervals where *some* contributor is active
        // (occupancy ≥ ε). Outside them occupancy is 0, so every layer decays toward 0 analytically —
        // no need to walk the grid.
        var merged: [(lo: Double, hi: Double)] = []
        for c in contributors {
            if var last = merged.last, c.onset <= last.hi {
                last.hi = Swift.max(last.hi, c.expiry)
                merged[merged.count - 1] = last
            } else {
                merged.append((c.onset, c.expiry))
            }
        }

        let lastCell = Int((totalMinutes / step).rounded(.up)) - 1
        guard lastCell >= 0 else { return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts()) }

        /// Closed-form recovery over an idle span of `minutes` (occupancy ≡ 0): each ln-shift layer
        /// decays toward 0 (with no active contributor the escalation gate is closed anyway, so deep
        /// only relaxes). Exact for the linear leaky integrators. The safety endpoint's two layers
        /// decay on their own time-constants — the opioid respiratory layer recovers *faster* than
        /// the analgesic adaptive (τ 10 d vs 20 d), the source of the reset-after-break overdose gap.
        func recover(_ minutes: Double) {
            guard minutes > 0 else { return }
            sAcute *= exp(-minutes / params.tauAcuteMinutes)
            sAdaptive *= exp(-minutes / params.tauAdaptiveMinutes)
            sDeep *= exp(-minutes / params.tauDeepMinutes)
            sSynthesis *= exp(-minutes / params.tauSynthesisMinutes)
            chronicExposure *= exp(-minutes / ReceptorClasses.tauChronicExposureMinutes)
            if let safetyEndpoint {
                sAcuteSafety *= exp(-minutes / safetyEndpoint.tauAcuteMinutes)
                sAdaptiveSafety *= exp(-minutes / safetyEndpoint.tauAdaptiveMinutes)
            }
            for i in effectEndpoints.indices {
                sEffect[i] *= exp(-minutes / effectEndpoints[i].tauAdaptiveMinutes)
            }
        }

        var activeContributors: [Contributor] = []
        var activeModulators: [ModulatorContributor] = []
        var nextContributor = 0
        var nextModulator = 0
        var lastSteppedCell = -1 // index of the last grid cell that was fine-stepped

        for interval in merged {
            // Cells (interior midpoint = (index + 0.5)·step) whose midpoint falls inside this window.
            let firstCell = Swift.max(0, Int((interval.lo / step - 0.5).rounded(.up)))
            let lastCellInRun = Swift.min(lastCell, Int((interval.hi / step - 0.5).rounded(.down)))
            guard firstCell <= lastCellInRun else { continue }

            // Jump the idle cells between the last fine-stepped cell and this run.
            if firstCell > lastSteppedCell + 1 {
                recover(Double(firstCell - lastSteppedCell - 1) * step)
            }

            for cell in firstCell ... lastCellInRun {
                let cellStart = Double(cell) * step
                let cellLength = Swift.min(step, totalMinutes - cellStart)
                if cellLength <= 0 { break }
                let midpoint = cellStart + cellLength / 2

                while nextContributor < contributors.count, contributors[nextContributor].onset <= midpoint {
                    activeContributors.append(contributors[nextContributor]); nextContributor += 1
                }
                while nextModulator < modulators.count, modulators[nextModulator].onset <= midpoint {
                    activeModulators.append(modulators[nextModulator]); nextModulator += 1
                }

                // Combined occupancy via **Gaddum competitive summation**: `Σ(Cᵢ/Kᵢ)/(1 + Σ(Cᵢ/Kᵢ))`,
                // the correct form for several ligands competing at one shared target. It reduces exactly
                // to `C/(C+K)` for a single ligand (so single-substance behavior is unchanged) but does
                // not over-count co-occupancy the way the probabilistic union `1 − ∏(1 − Oᵢ)` did (two
                // half-sat ligands → 0.667, not 0.75). Accumulated inline while compacting expired
                // contributors in place — no per-cell allocation (the hot path over a dense log). The
                // peak escalation among the *currently-active* contributors drives the deep gate.
                var sumRatio = 0.0
                // Σ efficacyᵢ·(Cᵢ/Kᵢ) — the numerator of the occupancy-weighted intrinsic efficacy that
                // scales the adaptive/synthesis drive.
                var sumEffRatio = 0.0
                var maxEscalation = 0.0
                // Whether any currently-active contributor suppresses serotonin synthesis —
                // the slow synthesis pool's drive (OR over survivors).
                var anySynthesisSuppressor = false
                var writeIndex = 0
                for readIndex in activeContributors.indices {
                    let contributor = activeContributors[readIndex]
                    if contributor.expiry < midpoint { continue }
                    if writeIndex != readIndex { activeContributors[writeIndex] = contributor }
                    writeIndex += 1
                    if contributor.escalation > maxEscalation { maxEscalation = contributor.escalation }
                    if contributor.suppressesSynthesis { anySynthesisSuppressor = true }
                    let concentration = contributor.concentrationNanomolar(afterMinutes: midpoint - contributor.onset)
                    if concentration > 0 {
                        let ratio = concentration / contributor.halfMaxNanomolar
                        sumRatio += ratio
                        sumEffRatio += contributor.intrinsicEfficacy * ratio
                    }
                }
                if writeIndex < activeContributors.count {
                    activeContributors.removeLast(activeContributors.count - writeIndex)
                }
                let occupancy = sumRatio / (1 + sumRatio)
                // Occupancy-weighted intrinsic efficacy of the currently-bound contributors: full
                // agonists (efficacy 1) leave the drive unchanged and every single-full-agonist golden is
                // untouched; a partial-agonist-dominated class (mitragynine at μ) entrenches less. `1`
                // when nothing is bound this cell (no drive accrues then anyway).
                let efficacyDrive = sumRatio > 0 ? sumEffRatio / sumRatio : 1

                // μ(t): tolerance-modulation factor driving the adaptive layer only,
                // same inline-compaction pattern.
                var modulation = 1.0
                if !activeModulators.isEmpty {
                    var modWriteIndex = 0
                    for readIndex in activeModulators.indices {
                        let modulator = activeModulators[readIndex]
                        if modulator.expiry < midpoint { continue }
                        if modWriteIndex != readIndex { activeModulators[modWriteIndex] = modulator }
                        modWriteIndex += 1
                        let freeConcentration = modulator.concentrationNanomolar(afterMinutes: midpoint - modulator.onset)
                        if freeConcentration > 0 {
                            let presence = freeConcentration / (modulator.halfMaxNanomolar + freeConcentration)
                            modulation *= (1 - (1 - modulator.muFactor) * presence)
                        }
                    }
                    if modWriteIndex < activeModulators.count {
                        activeModulators.removeLast(activeModulators.count - modWriteIndex)
                    }
                }

                // Chronicity duty-cycle accumulator: a leaky integrator toward the current occupancy
                // (shiftMax 1, drive 1, τ≈21 d) — it sits near the time-averaged occupancy, so many
                // doses/day → high, once-daily therapeutic → ~0.1–0.2, occasional → ~0.
                chronicExposure = PDModel.stepShift(
                    current: chronicExposure, shiftMax: 1, occupancy: occupancy, drive: 1,
                    dtMinutes: cellLength, tauMinutes: ReceptorClasses.tauChronicExposureMinutes,
                )

                // Advance the ln-shift layers. The **deep** layer's drive is the product of two
                // smoothsteps: how *heavy* dosing is (magnitude, on the dose-relative escalation) ×
                // how *sustained* it is (chronicity, on `chronicExposure`). Neither alone suffices — a
                // heavy one-off binge or a therapeutic daily dose both stay dark; deep entrenches only
                // under sustained heavy use. Magnitude keys on escalation because saturating occupancy
                // makes therapeutic and heavy dosing look identical at the receptor.
                sAcute = PDModel.stepShift(
                    current: sAcute, shiftMax: params.acuteShiftMax, occupancy: occupancy,
                    drive: 1, dtMinutes: cellLength, tauMinutes: params.tauAcuteMinutes,
                )
                let magnitude = PDModel.smoothstepGate(
                    maxEscalation, threshold: ReceptorClasses.deepMagnitudeThreshold, width: ReceptorClasses.deepMagnitudeWidth,
                )
                let chronicity = PDModel.smoothstepGate(
                    chronicExposure, threshold: ReceptorClasses.deepChronicityThreshold, width: ReceptorClasses.deepChronicityWidth,
                )
                let gate = magnitude * chronicity
                // The adaptive layer's gain also carries the schedule-regularity factor (experimental,
                // low-confidence): the same exposure on a regular cadence anticipates more than erratic
                // dosing. `1` for perfectly regular (and for < 3 doses), ≤ 1 for erratic — never boosts.
                sAdaptive = PDModel.stepShift(
                    current: sAdaptive, shiftMax: params.adaptiveShiftMax, occupancy: occupancy,
                    drive: modulation * efficacyDrive * regularityFactor, dtMinutes: cellLength,
                    tauMinutes: params.tauAdaptiveMinutes,
                )
                sDeep = PDModel.stepShift(
                    current: sDeep, shiftMax: params.deepShiftMax, occupancy: occupancy,
                    drive: gate, dtMinutes: cellLength, tauMinutes: params.tauDeepMinutes,
                )
                // The slow synthesis pool: same occupancy, driven only while a
                // synthesis-suppressing contributor is active — so MDMA-type entactogens build this
                // weeks-τ pool while the cathinone releasers (drive 0) never do. Inert for every class
                // whose `synthesisShiftMax` is 0 (no shift accrues regardless of the drive).
                sSynthesis = PDModel.stepShift(
                    current: sSynthesis, shiftMax: params.synthesisShiftMax, occupancy: occupancy,
                    drive: (anySynthesisSuppressor ? 1 : 0) * efficacyDrive, dtMinutes: cellLength,
                    tauMinutes: params.tauSynthesisMinutes,
                )

                // The differential safety endpoint's two parallel layers — same occupancy,
                // its own kinetics, no deep and no escalation gate. The acute layer is `drive: 1`; the
                // adaptive layer shares the primary's tolerance-modulation `μ`.
                if let safetyEndpoint {
                    sAcuteSafety = PDModel.stepShift(
                        current: sAcuteSafety, shiftMax: safetyEndpoint.acuteShiftMax, occupancy: occupancy,
                        drive: 1, dtMinutes: cellLength, tauMinutes: safetyEndpoint.tauAcuteMinutes,
                    )
                    sAdaptiveSafety = PDModel.stepShift(
                        current: sAdaptiveSafety, shiftMax: safetyEndpoint.adaptiveShiftMax, occupancy: occupancy,
                        drive: modulation, dtMinutes: cellLength, tauMinutes: safetyEndpoint.tauAdaptiveMinutes,
                    )
                }

                // The effect-ladder endpoints — adaptive-only, same occupancy and the primary's
                // tolerance-modulation μ, each on its own kinetics. A `shiftMax 0` endpoint (anxiolysis,
                // memory, coordination) never accrues, so its shift stays exp(0) = 1: no tolerance.
                for i in effectEndpoints.indices {
                    sEffect[i] = PDModel.stepShift(
                        current: sEffect[i], shiftMax: effectEndpoints[i].adaptiveShiftMax, occupancy: occupancy,
                        drive: modulation, dtMinutes: cellLength, tauMinutes: effectEndpoints[i].tauAdaptiveMinutes,
                    )
                }
            }
            lastSteppedCell = lastCellInRun
        }

        // Final idle tail from the last fine-stepped cell to `now` (covers a partial last cell exactly).
        recover(totalMinutes - Double(lastSteppedCell + 1) * step)
        return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts())
    }

    /// Minutes after onset by which this contributor's occupancy has decayed below
    /// ``occupancyPruneEpsilon`` — its active-window length. Inverts the Hill isotherm and the
    /// one-compartment decay tail: occupancy `< ε ⇔ C < ε/(1−ε)·K`, and on the tail
    /// `C ≈ prefactor·(ka/(ka−ke))·e^{−ke·dt}`, so `dt = ln(peakAmp / Cthreshold) / ke`. Always covers at
    /// least the absorption peak (`Tmax`) so a contributor is never dropped before it has acted, and the
    /// `ka/(ka−ke)` coefficient over-estimates the amplitude, so the window errs long (safe).
    nonisolated static func decayWindowMinutes(
        ke: Double, ka: Double, prefactorNanomolar: Double, halfMaxNanomolar: Double,
        epsOcc: Double = occupancyPruneEpsilon, track: PKModel.ConcentrationTrack? = nil,
        kinetics: DoseKinetics? = nil,
    ) -> Double {
        guard halfMaxNanomolar > 0 else { return 0 }
        // A capacity-limited dose states its own window: the concentration reaches zero rather than
        // trailing an exponential, so the grid's crossing is the window, with no tail to extrapolate.
        if let track {
            return Swift.max(
                track.peakMinutes * 1.5,
                track.endMinutes(atOrBelow: (epsOcc / (1 - epsOcc)) * halfMaxNanomolar),
            )
        }
        if let kinetics {
            guard prefactorNanomolar > 0 else { return 0 }
            let cThreshold = (epsOcc / (1 - epsOcc)) * halfMaxNanomolar
            let peakConc = prefactorNanomolar * kinetics.peakConcentration
            guard peakConc > 0 else { return 0 }
            let terminalRate = Swift.max(kinetics.terminalRate, 1e-12)
            let endConc = Swift.max(prefactorNanomolar * kinetics.concentration(at: kinetics.releaseEndMinutes), peakConc)
            let ratio = endConc / cThreshold
            let dtTail = ratio > 1 ? log(ratio) / terminalRate : 0
            return Swift.max(kinetics.peakMinutes * 1.5, kinetics.releaseEndMinutes + dtTail)
        }
        guard ke > 0, ka > 0, prefactorNanomolar > 0 else { return 0 }
        let tmax = PKModel.tmax(ke: ke, ka: ka)
        let cThreshold = (epsOcc / (1 - epsOcc)) * halfMaxNanomolar
        let coeff = abs(ka - ke) < 1e-10 ? 1 : ka / (ka - ke)
        let peakAmp = prefactorNanomolar * Swift.max(coeff, 1e-300)
        let ratio = peakAmp / cThreshold
        let dtTail = ratio > 1 ? log(ratio) / ke : 0
        return Swift.max(tmax * 1.5, dtTail)
    }

    /// The class's **tolerance-memory time constant** — the slowest engaged ln-shift layer, so a class
    /// with a months-scale deep layer (opioids) remembers a substance far longer than one that only
    /// adapts over days (GABA). Layers with a zero ceiling don't run, so they don't extend the memory.
    private nonisolated static func toleranceMemoryTauMinutes(_ p: ReceptorClasses.Parameters) -> Double {
        var tau = p.tauAcuteMinutes
        if p.adaptiveShiftMax > 0 { tau = Swift.max(tau, p.tauAdaptiveMinutes) }
        if p.deepShiftMax > 0 { tau = Swift.max(tau, p.tauDeepMinutes) }
        if p.synthesisShiftMax > 0 { tau = Swift.max(tau, p.tauSynthesisMinutes) }
        return tau
    }

    /// Fraction of a unit adaptive shift that must survive to `now` for a substance to still count as a
    /// contributor. At 5%, a GABA drug (adaptive τ ≈ 14 d) drops out ~6 weeks after its last dose — so a
    /// benzo taken once a year ago never appears, while one taken last week (receptors still restoring)
    /// does. This governs the *label list only*; the integrated shift number already decays on its own.
    nonisolated static let contributorRelevanceFloor = 0.05

    /// Drop contributors whose freshest dose is old enough that their residual tolerance has decayed
    /// below ``contributorRelevanceFloor`` — the fix for "the card lists every substance ever logged".
    /// Presence (drug still on board) is a separate, shorter-horizon question the occupancy surfaces
    /// answer; this is the tolerance-memory horizon, which is why a cleared-but-recent benzo stays.
    private nonisolated static func relevantContributors(
        work: ClassWork, params: ReceptorClasses.Parameters, totalMinutes: Double,
    ) -> [String] {
        let tau = toleranceMemoryTauMinutes(params)
        guard tau > 0 else { return work.contributorSubstances }
        return work.contributorSubstances.filter { name in
            guard let onset = work.contributorOnsets[name] else { return true }
            let dt = totalMinutes - onset
            return dt <= 0 || Foundation.exp(-dt / tau) >= contributorRelevanceFloor
        }
    }

    /// Median of a peak-occupancy list (sorted middle element), `0` when empty — the gauge's
    /// representative occupancy at the usual dose.
    nonisolated static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Single-dose **peak** fractional occupancy of one engagement, evaluated at the modeled Tmax — the
    /// meaningfulness gate in ``ClassWork/build(doses:params:now:weightKg:lookbackDays:inclusionEnd:)``.
    /// A receptor barely touched at a typical dose shouldn't spawn a tolerance card or appear as a
    /// contributor.
    nonisolated static func peakOccupancy(
        prefactorNanomolar: Double, ke: Double, ka: Double, halfMaxNanomolar: Double,
    ) -> Double {
        guard ke > 0, ka > 0, halfMaxNanomolar > 0, prefactorNanomolar > 0 else { return 0 }
        let tmax = PKModel.tmax(ke: ke, ka: ka)
        let peakConc = prefactorNanomolar * PKModel.concentration(at: tmax, ke: ke, ka: ka)
        return peakConc / (peakConc + halfMaxNanomolar)
    }

    /// Combined **drive** `Σ Cᵢ/Kᵢ` of a class at absolute time `t` (minutes since the replay `start`) —
    /// the competitive-summation quantity *before* the saturating `Σ/(1+Σ)` squash. Unbounded, so unlike
    /// occupancy it keeps its dynamic range and decays cleanly with concentration; it also grows linearly
    /// as substances stack, so it shows co-ingestion loading the same receptor. Pure PK — escalation and
    /// intrinsic efficacy weight the tolerance drive, not the receptor load, so this reads none of them.
    /// Metabolite contributors are ordinary members of the list, so a nordazepam tail keeps loading GABA
    /// after its parent has cleared.
    nonisolated static func combinedDrive(_ contributors: [Contributor], atMinutes t: Double) -> Double {
        var sumRatio = 0.0
        for c in contributors where t >= c.onset && c.halfMaxNanomolar > 0 {
            sumRatio += c.concentrationNanomolar(afterMinutes: t - c.onset) / c.halfMaxNanomolar
        }
        return sumRatio
    }

    /// Combined fractional occupancy `Σ/(1+Σ)` at `t`. **Saturates** — for a tight-Kᵢ class like the real
    /// benzodiazepines it pins near 1 across a wide concentration range, so it is a poor "how much is
    /// still on board" signal (it reads ~100% for many half-lives after the last dose). Use
    /// ``ToleranceLoadTrails/loadTrail(doses:params:now:weightKg:receptorClass:horizonMinutes:stepMinutes:pastHorizonMinutes:lookbackDays:)``
    /// for clearance/loading; this stays for callers that genuinely want the saturating fraction.
    private nonisolated static func combinedOccupancy(_ contributors: [Contributor], atMinutes t: Double) -> Double {
        let d = combinedDrive(contributors, atMinutes: t)
        return d / (1 + d)
    }

    /// Peak combined drive over the `windowMinutes` before `endMinutes` — the reference the load trail
    /// normalizes against, so "load" reads as a fraction of the user's *own* recent peak rather than an
    /// absolute occupancy that saturates. Samples the grid and each contributor's Tmax (so a short spike
    /// between grid points isn't missed).
    nonisolated static func recentPeakDrive(
        _ contributors: [Contributor], endMinutes: Double, windowMinutes: Double, stepMinutes: Double,
    ) -> Double {
        let lo = Swift.max(0, endMinutes - windowMinutes)
        var peak = 0.0
        var t = lo
        while t <= endMinutes {
            peak = Swift.max(peak, combinedDrive(contributors, atMinutes: t))
            t += stepMinutes
        }
        for c in contributors {
            let tp = c.onset + c.peakOffsetMinutes
            if tp >= lo, tp <= endMinutes {
                peak = Swift.max(peak, combinedDrive(contributors, atMinutes: tp))
            }
        }
        return peak
    }

    /// Occupancy below which a contributor is treated as fully decayed and dropped from the integration.
    /// At 1e-9 the discarded tail's effect on the ln-shift layers is ≪ 1e-6 (far below the integer-percent
    /// the UI shows); the golden test (`ToleranceGoldenTests`) pins the resulting numbers to the dense
    /// replay within 1e-6 to keep this honest.
    nonisolated static let occupancyPruneEpsilon = 1e-9
}
