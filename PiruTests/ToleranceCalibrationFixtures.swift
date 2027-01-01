import Foundation
@testable import Piru

/// Synthetic pharmacology and dose-log builders shared by the tolerance calibration suites.
///
/// Every substance here is *fictional*: a hand-built ``PharmacologyParameters`` with a known
/// `referenceDoseMg`, so an assertion over the pure
/// ``ToleranceStore/simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` core depends
/// on the model alone and not on bundled-DB numbers that may drift.
@MainActor
enum ToleranceCalibrationFixtures {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Synthetic pharmacology

    /// A synthetic **stimulant-class** substance (DAT reuptake inhibitor) with a deep layer, so the
    /// dose-relative gate is exercisable. The default tight Kᵢ + a class-typical Vd/half-life make
    /// occupancy strongly saturating (≈0.9 even at a third of the heavy dose), which is exactly the
    /// saturation that the escalation gate has to see *through*. `halfMaxNanomolar` is overridable so
    /// the safety-endpoint contrast test can use a looser Kᵢ — a moderate representative occupancy
    /// where ``ClassTolerance/responseFraction`` is a sensitive gauge of the right-shift.
    static func stimulant(
        referenceDoseMg: Double?, halfMaxNanomolar: Double = 20,
        tmaxMinutes: Double? = nil, tmaxConfidence: ConfidenceTier = .unverified,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 135,
            vdLPerKg: 4,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 600,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "DAT", action: .reuptakeInhibitor, halfMaxNanomolar: halfMaxNanomolar, kind: .ki, confidence: .high),
            ],
            tmaxMinutes: tmaxMinutes,
            tmaxConfidence: tmaxConfidence,
        )
    }

    /// A synthetic **μ-opioid** substance (MOR agonist), for the recovery half-life calibration —
    /// the opioid adaptive layer carries the months-scale τ≈20 d (recovery t½ ≈ 14 d).
    static func opioid(referenceDoseMg: Double?, intrinsicEfficacy: Double = 1, halfMaxNanomolar: Double = 50) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 285,
            vdLPerKg: 3,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 180,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "MOR", action: .agonist, halfMaxNanomolar: halfMaxNanomolar, kind: .ki, confidence: .high),
            ],
            intrinsicEfficacy: intrinsicEfficacy,
        )
    }

    /// A synthetic **psychedelic** substance (5-HT2A agonist) — an *endpoint-less* class, used to
    /// assert that classes without a differential safety endpoint report `nil` (Stage C).
    static func psychedelic(
        referenceDoseMg: Double?, tmaxMinutes: Double? = nil, tmaxConfidence: ConfidenceTier = .unverified,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 300,
            vdLPerKg: 4,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 180,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "5-HT2A", action: .agonist, halfMaxNanomolar: 10, kind: .ki, confidence: .high),
            ],
            tmaxMinutes: tmaxMinutes,
            tmaxConfidence: tmaxConfidence,
        )
    }

    /// A synthetic **SERT releaser** (5-HT releasing agent) for the Stage E synthesis split. PK-complete
    /// and routed to ``ReceptorClasses/ReceptorClass/serotonergicReleaser`` via the releasing-agent
    /// action; differs only in ``PharmacologyParameters/suppressesSerotoninSynthesis`` so the two test
    /// substances exercise the same class on two recovery clocks (MDMA-type weeks vs 4-MMC-type days).
    static func serotoninReleaser(
        name _: String, referenceDoseMg: Double?, suppressesSynthesis: Bool, halfMaxNanomolar: Double = 200,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 193,
            vdLPerKg: 5,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 420,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: suppressesSynthesis,
            targets: [
                .init(target: "SERT", action: .releasingAgent, halfMaxNanomolar: halfMaxNanomolar, kind: .ec50, confidence: .high),
            ],
        )
    }

    /// A synthetic **adrenergic** substance (Stage F) — a PK-complete stand-in with one adrenergic
    /// target, so the routing and rebound-axis assertions depend on the model alone. `target`/`action`
    /// pick the class: `"α2A adrenergic"`/`.agonist` → α₂-agonist, `"β1 / β2 adrenergic"`/`.antagonist`
    /// → β-blocker.
    static func adrenergic(
        name _: String, target: String, action: BindingAction, referenceDoseMg: Double?,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 230,
            vdLPerKg: 2.5,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 720,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: target, action: action, halfMaxNanomolar: 20, kind: .ki, confidence: .high),
            ],
        )
    }

    // MARK: - Synthetic pharmacology (Stage D missing-PK fallback)

    /// A **PK-less** benzodiazepine surrogate: a GABA-A PAM target but no Vd / F / half-life / molar
    /// mass, so ``PharmacologyParameters/canComputeOccupancy`` is false. The Stage D fallback must
    /// model it as the Diazepam representative at a dose-fraction-equivalent dose.
    static func pkLessBenzo(
        name _: String = "RC-Benzo", referenceDoseMg: Double?, diazepamPerMg: Double? = nil,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: nil,
            vdLPerKg: nil,
            bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: nil,
            vdConfidence: .unverified,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "GABA-A", action: .positiveAllostericModulator, halfMaxNanomolar: 50, kind: .ki, confidence: .low),
            ],
            diazepamPerMg: diazepamPerMg,
        )
    }

    /// A PK-complete **Alprazolam** — a moderate-half-life GABA-A PAM (t½ 11.5 h, 80% protein-bound).
    /// The tighter Kᵢ relative to ``diazepam(referenceDoseMg:)`` reflects the higher per-mg potency;
    /// combined with the lower Vd and shorter half-life it produces a moderate occupancy that exercises
    /// the shift's dynamic range at therapeutic doses (1 mg) without saturating.
    static func alprazolam(referenceDoseMg: Double) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 309,
            vdLPerKg: 1.0,
            bioavailabilityFraction: 0.9,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 690,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "GABA-A", action: .positiveAllostericModulator, halfMaxNanomolar: 15, kind: .ki, confidence: .high),
            ],
        )
    }

    /// A PK-complete **Diazepam** representative (GABA-A PAM) — the class stand-in the GABA fallback
    /// resolves for `.gaba`. `representsClasses` stands in for the substance's `class_representatives`
    /// row, which is what marks it as the stand-in in the resolved records the engine actually sees.
    static func diazepam(
        referenceDoseMg: Double, metabolites: [PharmacologyParameters.MetaboliteContributor] = [],
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 285,
            vdLPerKg: 1.1,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 2_880,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "GABA-A", action: .positiveAllostericModulator, halfMaxNanomolar: 50, kind: .ki, confidence: .high),
            ],
            metabolites: metabolites,
            representsClasses: [.gaba],
        )
    }

    /// The nordazepam active metabolite for the K.5 goldens — t½ ≈ 100 h, equipotent (100% at GABA-A),
    /// fully formed. `mechanism`/`basis` are parameterized so the "divergent does not fold" and
    /// "non-clinical basis floors confidence" cases share one factory.
    static func nordazepamMetabolite(
        mechanism: String = "scaled", basis: String? = "clinical",
    ) -> PharmacologyParameters.MetaboliteContributor {
        .init(
            metaboliteName: "Nordazepam",
            halfLifeMinutes: 6_000, formationFractionPct: 100, potencyVsParentPct: 100,
            potencyBasis: basis, mechanismVsParent: mechanism,
        )
    }

    /// A **PK-less** opioid surrogate — a MOR agonist with no PK. The Stage D fallback models it as
    /// Morphine, at `dose × opioidMMEPerMg` when the substance carries an MME factor.
    /// `opioidMMEPerMg` stands in for the substance's `opioid_mme` row.
    static func pkLessOpioid(
        name _: String, referenceDoseMg: Double?, opioidMMEPerMg: Double? = nil,
    ) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: nil,
            vdLPerKg: nil,
            bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: nil,
            vdConfidence: .unverified,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "MOR", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .low),
            ],
            opioidMMEPerMg: opioidMMEPerMg,
        )
    }

    /// A PK-complete **Morphine** representative (MOR agonist) — the `.muOpioid` class stand-in.
    static func morphine(referenceDoseMg: Double) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 285,
            vdLPerKg: 3,
            bioavailabilityFraction: 1,
            bioavailabilityConfidence: .high,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: 180,
            vdConfidence: .high,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "MOR", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .high),
            ],
            representsClasses: [.muOpioid],
        )
    }

    /// A **PK-less** cannabinoid surrogate (CB1 agonist) whose class has **no** representative —
    /// the unmodelable case that must stay listed as incomplete data.
    static func pkLessCannabinoid(name _: String = "RC-Cannabinoid", referenceDoseMg: Double?) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: nil,
            vdLPerKg: nil,
            bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified,
            doseScale: 1,
            doseScaleConfidence: .high,
            halfLifeMinutes: nil,
            vdConfidence: .unverified,
            referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "CB1", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .low),
            ],
        )
    }

    /// A **PK-less** psychedelic surrogate (5-HT2A agonist, dose ladder only) — e.g. 4-AcO-DMT. The
    /// Stage D fallback models it as the Psilocin representative.
    static func pkLessPsychedelic(name _: String = "RC-Psychedelic", referenceDoseMg: Double?) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: nil, vdLPerKg: nil, bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: nil, vdConfidence: .unverified, referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "5-HT2A", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .low),
            ],
        )
    }

    /// PK-complete **Psilocin** representative (5-HT2A agonist) — the `.psychedelic5HT2A` stand-in.
    static func psilocin(referenceDoseMg: Double) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 204, vdLPerKg: 4, bioavailabilityFraction: 0.5,
            bioavailabilityConfidence: .high, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: 120, vdConfidence: .high, referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "5-HT2A", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .high),
            ],
            representsClasses: [.psychedelic5HT2A],
        )
    }

    /// A **PK-less** dissociative surrogate (NMDA channel blocker, dose ladder only). Fallback → Ketamine.
    static func pkLessDissociative(name _: String = "RC-Dissociative", referenceDoseMg: Double?) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: nil, vdLPerKg: nil, bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: nil, vdConfidence: .unverified, referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "NMDA", action: .channelBlocker, halfMaxNanomolar: 50, kind: .ki, confidence: .low),
            ],
        )
    }

    /// PK-complete **Ketamine** representative (NMDA channel blocker) — the `.nmdaAntagonist` stand-in.
    static func ketamine(referenceDoseMg: Double) -> PharmacologyParameters {
        PharmacologyParameters(
            molarMassGramsPerMole: 238, vdLPerKg: 2.5, bioavailabilityFraction: 0.2,
            bioavailabilityConfidence: .high, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: 180, vdConfidence: .high, referenceDoseMg: referenceDoseMg,
            suppressesSerotoninSynthesis: false,
            targets: [
                .init(target: "NMDA", action: .channelBlocker, halfMaxNanomolar: 50, kind: .ki, confidence: .high),
            ],
            representsClasses: [.nmdaAntagonist],
        )
    }

    /// `days` once-daily doses of `substance`, the most recent ending `endingHoursBeforeNow` before
    /// the supplied reference instant.
    static func dailyDoses(
        _ substance: String, mg: Double, days: Int, endingHoursBeforeNow: Double = 1, relativeTo reference: Date = now,
    ) -> [ToleranceReplay.SimDose] {
        (0 ..< days).map { dayIndex in
            let daysBack = Double(days - 1 - dayIndex)
            let timestamp = reference.addingTimeInterval(-daysBack * 86_400 - endingHoursBeforeNow * 3_600)
            return ToleranceReplay.SimDose(substance: substance, amountMg: mg, timestamp: timestamp)
        }
    }
}
