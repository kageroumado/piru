import Foundation
import Testing
@testable import Piru

/// The fallback for a substance the primary path cannot model — no PK (so
/// ``PharmacologyParameters/canComputeOccupancy`` is false) or no binding rows at all. Its class
/// representative stands in for it at a dose-fraction-equivalent dose, keeping the logged name and
/// flooring confidence; a class with no representative is surfaced as incomplete data rather than
/// silently dropped.
@Suite("Tolerance representative fallback")
@MainActor
struct ToleranceRepresentativeFallbackTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - PK-less benzo still builds GABA tolerance via the Diazepam representative

    @Test
    func `A PK-less benzo still accrues GABA tolerance, modeled as the Diazepam representative`() throws {
        // RC-Benzo: GABA-A PAM, 5 mg heavy ceiling, no PK. Diazepam: PK-complete, 30 mg heavy ceiling.
        // 10 mg/day RC-Benzo → dose-fraction equiv (10/5)·30 = 60 mg diazepam → real GABA right-shift.
        let params = [
            "RC-Benzo": Cal.pkLessBenzo(referenceDoseMg: 5),
            "Diazepam": Cal.diazepam(referenceDoseMg: 30),
        ]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("RC-Benzo", mg: 10, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let gaba = try #require(states[.gaba]) // previously dropped → only in incompleteData
        #expect(gaba.responseFraction < 1) // the surrogate exposure produced a right-shift
        #expect(gaba.shiftFactor > 1)
        #expect(gaba.confidence == .unverified) // dose-fraction surrogate → unverified floor
        #expect(gaba.contributors == ["RC-Benzo"]) // the user's logged name, not the representative's

        // And it is not reported as incomplete data: the fallback can model it.
        let incomplete = SubstanceMechanisms.incompleteData(
            doses: Cal.dailyDoses("RC-Benzo", mg: 10, days: 14), params: params, now: Self.now,
        )
        #expect(!incomplete.contains("RC-Benzo"))
    }

    @Test
    func `A PK-less psychedelic still accrues 5-HT2A tolerance, modeled as the Psilocin representative`() throws {
        // 4-AcO-DMT-style: a 5-HT2A agonist with a dose ladder but no PK. Without a representative it
        // was stranded in "can't predict yet"; Psilocin now stands in for it.
        let params = [
            "RC-Psychedelic": Cal.pkLessPsychedelic(referenceDoseMg: 30),
            "Psilocin": Cal.psilocin(referenceDoseMg: 20),
        ]
        let doses = Cal.dailyDoses("RC-Psychedelic", mg: 30, days: 5)
        let states = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        let psychedelic = try #require(states[.psychedelic5HT2A])
        #expect(psychedelic.responseFraction < 1)
        #expect(psychedelic.shiftFactor > 1)
        #expect(psychedelic.confidence == .unverified)
        #expect(psychedelic.contributors == ["RC-Psychedelic"])
        #expect(!SubstanceMechanisms.incompleteData(doses: doses, params: params, now: Self.now).contains("RC-Psychedelic"))
    }

    @Test
    func `A PK-less dissociative still accrues NMDA tolerance, modeled as the Ketamine representative`() throws {
        let params = [
            "RC-Dissociative": Cal.pkLessDissociative(referenceDoseMg: 100),
            "Ketamine": Cal.ketamine(referenceDoseMg: 150),
        ]
        let doses = Cal.dailyDoses("RC-Dissociative", mg: 100, days: 5)
        let states = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        let nmda = try #require(states[.nmdaAntagonist])
        #expect(nmda.responseFraction < 1)
        #expect(nmda.confidence == .unverified)
        #expect(nmda.contributors == ["RC-Dissociative"])
        #expect(!SubstanceMechanisms.incompleteData(doses: doses, params: params, now: Self.now).contains("RC-Dissociative"))
    }

    // MARK: - No representative ⇒ stays incomplete, builds nothing

    @Test
    func `A PK-less substance whose class has no representative builds nothing and stays incomplete`() {
        // CB1 has no class representative, so the fallback can't model it.
        let params = ["RC-Cannabinoid": Cal.pkLessCannabinoid(referenceDoseMg: 10)]
        let doses = Cal.dailyDoses("RC-Cannabinoid", mg: 20, days: 14)
        let states = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        #expect(states[.cannabinoidCB1] == nil) // no surrogate contributors → no card
        #expect(states.isEmpty)

        let incomplete = SubstanceMechanisms.incompleteData(doses: doses, params: params, now: Self.now)
        #expect(incomplete.contains("RC-Cannabinoid")) // honestly surfaced as "can't predict yet"
    }

    // MARK: - Category fallback: a benzo with NO bindings still drives GABA via its category

    @Test
    func `A categorised benzo with no binding rows still accrues GABA tolerance via its category`() throws {
        // Mirrors Bromazepam in the real DB: full dose ladder, but NO targets at all — so the target
        // path can't classify it. Its Benzodiazepine category alone routes it to GABA → Diazepam.
        let noTargetBenzo = PharmacologyParameters(
            molarMassGramsPerMole: 316, vdLPerKg: 1.2, bioavailabilityFraction: 0.84,
            bioavailabilityConfidence: .high, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: 1_020, vdConfidence: .high, referenceDoseMg: 12,
            suppressesSerotoninSynthesis: false,
            targets: [], // ← the whole point: no receptor rows
            categoryClasses: [.gaba],
        )
        let params = ["RC-CategoryBenzo": noTargetBenzo, "Diazepam": Cal.diazepam(referenceDoseMg: 30)]
        let doses = Cal.dailyDoses("RC-CategoryBenzo", mg: 12, days: 14)
        let states = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        let gaba = try #require(states[.gaba]) // previously silently dropped entirely
        #expect(gaba.shiftFactor > 1)
        #expect(gaba.contributors == ["RC-CategoryBenzo"]) // keeps the logged name
        #expect(gaba.confidence == .unverified) // dose-fraction surrogate floor
        // Not surfaced as incomplete, because the category fallback models it.
        #expect(!SubstanceMechanisms.incompleteData(doses: doses, params: params, now: Self.now).contains("RC-CategoryBenzo"))
    }

    @Test
    func `A categorised substance whose class has no representative stays incomplete`() {
        // Category maps to a class (cannabinoid) that has NO representative → can't be modeled → honestly
        // surfaced as "can't predict yet" rather than silently dropped.
        let noTargetCannabinoid = PharmacologyParameters(
            molarMassGramsPerMole: nil, vdLPerKg: nil, bioavailabilityFraction: nil,
            bioavailabilityConfidence: .unverified, doseScale: 1, doseScaleConfidence: .high,
            halfLifeMinutes: nil, vdConfidence: .unverified, referenceDoseMg: 10,
            suppressesSerotoninSynthesis: false, targets: [], categoryClasses: [.cannabinoidCB1],
        )
        let params = ["RC-CategoryCannabinoid": noTargetCannabinoid]
        let doses = Cal.dailyDoses("RC-CategoryCannabinoid", mg: 10, days: 14)
        let states = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        #expect(states[.cannabinoidCB1] == nil)
        #expect(SubstanceMechanisms.incompleteData(doses: doses, params: params, now: Self.now).contains("RC-CategoryCannabinoid"))
    }
}
