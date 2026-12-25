import Foundation
import Testing
@testable import Piru

@Suite("ProdrugKinetics")
struct ProdrugKineticsTests {
    // MARK: - Pure kinetic math

    @Test
    func `Parent decays exponentially and complements converted fraction`() {
        let kinetics = ProdrugKinetics(
            parentName: "Lisdexamfetamine",
            metaboliteName: "d-amphetamine",
            metaboliteSubstanceName: "Amphetamine",
            enzyme: "Peptidase",
            parentHalfLifeMinutes: 25,
            metaboliteHalfLifeMinutes: 581,
            reportedMetaboliteTmaxMinutes: 227,
            formationFractionPct: 29.7,
        )
        #expect(abs(kinetics.parentFraction(at: 0) - 1.0) < 1e-9)
        #expect(abs(kinetics.convertedFraction(at: 0) - 0.0) < 1e-9)
        #expect(abs(kinetics.parentFraction(at: 25) - 0.5) < 1e-9)
        #expect(abs(kinetics.convertedFraction(at: 25) - 0.5) < 1e-9)
        #expect(kinetics.convertedFraction(at: 125) > 0.96)
        for t in [0.0, 10, 25, 60, 180, 600] {
            #expect(abs(kinetics.parentFraction(at: t) + kinetics.convertedFraction(at: t) - 1.0) < 1e-9)
        }
    }

    @Test
    func `Lisdexamfetamine active metabolite Bateman curve rises to peak 1.0 and persists past parent`() {
        let ldx = ProdrugKinetics(
            parentName: "Lisdexamfetamine",
            metaboliteName: "d-amphetamine",
            metaboliteSubstanceName: "Amphetamine",
            enzyme: "Peptidase",
            parentHalfLifeMinutes: 25,
            metaboliteHalfLifeMinutes: 581,
            reportedMetaboliteTmaxMinutes: 227,
            formationFractionPct: 29.7,
        )
        #expect(ldx.metaboliteNormalized(at: 0) == 0)
        let peakT = ldx.metabolitePeakMinutes
        // Analytic Bateman peak ln(581/25)/(kp - km) ≈ 118.6 min
        #expect(peakT > 110 && peakT < 130)
        #expect(abs(ldx.metaboliteNormalized(at: peakT) - 1.0) < 1e-9)
        // Monotone rise before peak, decay after peak
        #expect(ldx.metaboliteNormalized(at: 30) < ldx.metaboliteNormalized(at: 60))
        #expect(ldx.metaboliteNormalized(at: 60) < ldx.metaboliteNormalized(at: peakT))
        #expect(ldx.metaboliteNormalized(at: peakT) > ldx.metaboliteNormalized(at: 360))
        // At 12h parent is effectively gone while active d-amphetamine remains >40%
        #expect(ldx.parentFraction(at: 720) < 0.001)
        #expect(ldx.metaboliteNormalized(at: 720) > 0.40)
    }

    @Test
    func `Degenerate kp == km limit uses L'Hopital form safely without NaN or Inf`() {
        let equal = ProdrugKinetics(
            parentName: "Parent",
            metaboliteName: "Metabolite",
            metaboliteSubstanceName: nil,
            enzyme: "CYP2D6",
            parentHalfLifeMinutes: 120,
            metaboliteHalfLifeMinutes: 120,
            reportedMetaboliteTmaxMinutes: nil,
            formationFractionPct: nil,
        )
        let kp = equal.parentRateConstant
        let expectedPeak = 1.0 / kp
        #expect(abs(equal.metabolitePeakMinutes - expectedPeak) < 1e-9)
        #expect(abs(equal.metaboliteNormalized(at: expectedPeak) - 1.0) < 1e-9)

        let rawAtPeak = equal.rawMetaboliteLevel(at: expectedPeak)
        #expect(abs(rawAtPeak - exp(-1)) < 1e-9)

        let nearEqual = ProdrugKinetics(
            parentName: "Parent",
            metaboliteName: "Metabolite",
            metaboliteSubstanceName: nil,
            enzyme: "CYP2D6",
            parentHalfLifeMinutes: 120,
            metaboliteHalfLifeMinutes: 120.00000001,
            reportedMetaboliteTmaxMinutes: nil,
            formationFractionPct: nil,
        )
        for sample in equal.sample(steps: 60) {
            #expect(sample.parentFraction.isFinite && sample.parentFraction >= 0 && sample.parentFraction <= 1)
            #expect(sample.metaboliteNormalized.isFinite && sample.metaboliteNormalized >= 0 && sample.metaboliteNormalized <= 1)
            #expect(sample.convertedFraction.isFinite && sample.convertedFraction >= 0 && sample.convertedFraction <= 1)
        }
        #expect(abs(nearEqual.metaboliteNormalized(at: expectedPeak) - 1.0) < 1e-6)
    }

    @Test
    func `Negative elapsed time yields zero across all curves`() {
        let kinetics = ProdrugKinetics(
            parentName: "Codeine",
            metaboliteName: "morphine",
            metaboliteSubstanceName: "Morphine",
            enzyme: "CYP2D6",
            parentHalfLifeMinutes: 165,
            metaboliteHalfLifeMinutes: 174,
            reportedMetaboliteTmaxMinutes: nil,
            formationFractionPct: nil,
        )
        #expect(kinetics.parentFraction(at: -10) == 0)
        #expect(kinetics.metaboliteNormalized(at: -10) == 0)
        #expect(kinetics.convertedFraction(at: -10) == 0)
    }

    // MARK: - Bundled DB lookups

    @Test
    @MainActor
    func `Bundled DB resolves Lisdexamfetamine and Vyvanse alias with exact DB half-lives and Tmax`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let ldx = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Lisdexamfetamine"))
        #expect(ldx.parentName == "Lisdexamfetamine")
        #expect(abs(ldx.parentHalfLifeMinutes - 25.0) < 1.0)
        #expect(abs(ldx.metaboliteHalfLifeMinutes - 581.0) < 5.0)
        #expect(abs((ldx.reportedMetaboliteTmaxMinutes ?? 0) - 227.0) < 5.0)
        #expect(ldx.metaboliteDisplayName.lowercased().contains("amphetamine"))

        let byAlias = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Vyvanse"))
        #expect(byAlias == ldx)
    }

    @Test
    @MainActor
    func `Bundled DB resolves Codeine, Psilocybin, Heroin, and Tramadol prodrug profiles`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let codeine = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Codeine"))
        #expect(codeine.metaboliteDisplayName == "Morphine")
        #expect(codeine.parentHalfLifeMinutes > 100 && codeine.metaboliteHalfLifeMinutes > 100)

        let psilocybin = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Psilocybin"))
        #expect(psilocybin.metaboliteDisplayName == "Psilocin")
        #expect(psilocybin.parentHalfLifeMinutes < psilocybin.metaboliteHalfLifeMinutes)
        #expect(psilocybin.reportedMetaboliteTmaxMinutes != nil)

        let heroin = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Heroin"))
        #expect(heroin.parentHalfLifeMinutes < 20)
        #expect(heroin.metaboliteHalfLifeMinutes > 100)

        let tramadol = try #require(SubstanceStore.shared.prodrugKinetics(forSubstanceName: "Tramadol"))
        #expect(tramadol.parentHalfLifeMinutes > 200)
        #expect(tramadol.metaboliteHalfLifeMinutes > tramadol.parentHalfLifeMinutes)
    }

    @Test
    @MainActor
    func `Non-prodrugs return nil from bundled DB prodrug lookup`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        for name in ["Caffeine", "Ibuprofen", "MDMA", "Diazepam", "Pregabalin", "Amphetamine"] {
            #expect(SubstanceStore.shared.prodrugKinetics(forSubstanceName: name) == nil, "\(name) should not resolve as a prodrug")
        }
    }
}
