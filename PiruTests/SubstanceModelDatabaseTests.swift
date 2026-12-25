import Foundation
import Testing
@testable import Piru

/// Verifies `SubstanceModelDatabase` Tier-A PopPK-PD anchors, coherent human assays (MDMA, 3-MMC),
/// Lisdexamfetamine prodrug inheritance, extended-release ADHD product routing, and unit conversions.
@Suite("SubstanceModelDatabase — v2 PopPK-PD resolution")
nonisolated struct SubstanceModelDatabaseTests {
    private func params(_ name: String) async -> SubstanceModelParams? {
        await SubstanceStore.shared.ensureAllLoaded()
        let pharma = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])[name]
        return SubstanceModelDatabase.params(name: name, pharmacology: pharma)
    }

    private func sim(_ p: SubstanceModelParams, _ mg: Double, tMax: Double = 16) -> EffectTimeline {
        EffectEngine.simulate(agents: [EffectAgent(params: p, doseMg: mg)], options: .init(tMax: tMax))
    }

    @Test
    func `Amphetamine and Lisdexamfetamine resolve cleanly with distinct prodrug kinetics`() async throws {
        let amp = try #require(await params("amphetamine"))
        #expect(amp.releaser)
        #expect(!amp.isProdrug)
        #expect(amp.wDAT == 1)
        #expect(amp.deplete == 1.0)

        let ldx = try #require(await params("Lisdexamfetamine"))
        let vyvanse = try #require(await params("Vyvanse"))
        #expect(ldx == vyvanse)
        #expect(ldx.isProdrug)
        #expect(abs(ldx.freebaseFraction - 0.296) < 0.001)

        let o = sim(ldx, 100, tMax: 24)
        #expect((o.eu.max() ?? 0) > 0.4)
        #expect((o.eu.min() ?? 0) < -0.05 && (o.eu.min() ?? -1) > -0.30)
    }

    @Test
    func `Methylphenidate resolves as a PET-anchored blocker with sustained Focus and occupancy-gated liking`() async throws {
        let mph = try #require(await params("methylphenidate"))
        #expect(!mph.releaser)
        #expect(mph.deplete == 0)
        #expect(mph.koff == 8.0)
        #expect(mph.wDAT == 1)
        #expect(mph.wNET > 0.5 && mph.wNET < 1.2)
        let o20 = sim(mph, 20)
        #expect((o20.eu.max() ?? 1) < 0.08)
        #expect((o20.drive.max() ?? 0) > 1.0)
        let o40 = sim(mph, 40)
        #expect((o40.eu.max() ?? 0) > 0.20 && (o40.eu.max() ?? 1) < 0.45)
        #expect((o40.drive.max() ?? 0) > 1.5)
    }

    @Test
    func `MDMA resolves SERT-dominant from coherent human HEK293 assay (Simmler 2013)`() async throws {
        let mdma = try #require(await params("MDMA"))
        #expect(mdma.releaser)
        #expect(mdma.wSERT > 3.5 * mdma.wDAT)
        let o = sim(mdma, 100, tMax: 20)
        #expect((o.content.max() ?? 0) > 0.8)
        #expect((o.htSed.max() ?? 0) > 0.1)
        #expect((o.drive.min() ?? -1) > -0.15)
    }

    @Test
    func `SSRI beside methylphenidate produces zero false sedation on Energy`() async throws {
        let sertraline = try #require(await params("Sertraline"))
        #expect(!sertraline.releaser)
        #expect(sertraline.wSERT == 1)
        #expect(sertraline.wDAT < 0.1)

        let alone = sim(sertraline, 100, tMax: 24)
        #expect((alone.drive.min() ?? -1) > -0.05)
        #expect((alone.eu.max() ?? 1) < 0.1)

        let mph = try #require(await params("methylphenidate"))
        let stimulant = sim(mph, 20, tMax: 16)
        let both = EffectEngine.simulate(
            agents: [EffectAgent(params: mph, doseMg: 20), EffectAgent(params: sertraline, doseMg: 100, at: [0.75])],
            options: .init(tMax: 16),
        )
        // Adding an SSRI beside methylphenidate adds no false sedation beyond MPH's own mild offset fatigue.
        #expect((both.drive.min() ?? -1) >= (stimulant.drive.min() ?? 0) - 0.03)
        #expect((both.drive.max() ?? 0) > 0.9 * (stimulant.drive.max() ?? 1))
    }

    @Test
    func `Every calibrated substance stays DA-normalized`() async throws {
        for name in ["amphetamine", "Lisdexamfetamine", "methylphenidate", "mephedrone", "3-MMC", "2-MMC"] {
            let calibrated = try #require(await params(name), "\(name)")
            #expect(calibrated.wDAT == 1, "\(name)")
        }
    }

    @Test
    func `Isomer warmth ordering follows transporter data (mephedrone > 2-MMC)`() async throws {
        let twoMMC = try #require(await params("2-MMC"))
        let meph = try #require(await params("mephedrone"))
        #expect(twoMMC.ke == meph.ke && twoMMC.ka == meph.ka)
        #expect(meph.wSERT > twoMMC.wSERT)
        #expect((sim(meph, 150).content.max() ?? 0) > (sim(twoMMC, 150).content.max() ?? 0))
    }

    @Test
    func `An opioid resolves via curated µ drive with liking and no cardiovascular pressor`() async throws {
        let heroin = try #require(await params("heroin"))
        #expect(heroin.mu > 0)
        let o = sim(heroin, 10)
        #expect((o.liking.max() ?? 0) > 0.3)
        #expect((o.dangerCV.max() ?? 1) == 0)
    }

    @Test
    func `Unmodelable substances resolve to nil while v3.2 CNS substances resolve via catalog`() async throws {
        #expect(await params("vitamin d") == nil)
        #expect(await params("creatine") == nil)

        let lsd = try #require(await params("LSD"))
        #expect((lsd.rec?.c2AAgonist ?? 0) > 0)
        let pregabalin = try #require(await params("Pregabalin"))
        #expect(pregabalin.gaba > 0)
        let buspirone = try #require(await params("Buspirone"))
        #expect((buspirone.rec?.calmAnxio ?? 0) > 0)
        let ketamine = try #require(await params("Ketamine"))
        #expect((ketamine.rec?.nmda ?? 0) > 0)
    }

    @Test
    func `Extended-release ADHD products with authored ProductRelease enter mechanistic dosing`() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let (doses, pharmacology) = await MainActor.run { () -> ([MechanisticSessionModel.DoseInput], [String: PharmacologyParameters]) in
            let concerta = DoseEntry(
                substance: "Methylphenidate",
                amount: 36,
                unit: "mg",
                route: .oral,
                releaseForm: "OROS",
                productName: "Concerta",
                timestamp: start,
            )
            let d = SessionResolveModel.computeMechanisticDoses([concerta], startDate: start)
            let p = ["methylphenidate": SubstanceStore.shared.pharmacologyParameters(forSubstanceName: "Methylphenidate")]
            return (d, p)
        }
        #expect(doses.count == 1)
        #expect(doses[0].releaseInputs?.count == 2)
        #expect(MechanisticSessionModel.supportsMechanisticView(doses, pharmacology: pharmacology))
        let result = try #require(MechanisticSessionModel.compute(
            doses: doses,
            pharmacology: pharmacology,
            tMax: 16,
            sleepProfile: SleepHorizon.Profile(sessionStart: start),
        ))
        #expect((result.timeline.drive.max() ?? 0) > 0.8)
        #expect(result.sleepHorizon != nil)
    }

    @Test
    func `Only calibrated substances trigger Effect Estimates; simulate-only ones do not`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(SubstanceModelDatabase.isCalibratedTrigger("amphetamine"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("Adderall"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("Lisdexamfetamine"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("methylphenidate"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("Ritalin"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("3-MMC"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("2-MMC"))
        #expect(SubstanceModelDatabase.isCalibratedTrigger("mephedrone"))

        #expect(!SubstanceModelDatabase.isCalibratedTrigger("methamphetamine"))
        #expect(!SubstanceModelDatabase.isCalibratedTrigger("kratom"))
        #expect(!SubstanceModelDatabase.isCalibratedTrigger("MDMA"))
        #expect(!SubstanceModelDatabase.isCalibratedTrigger("heroin"))
    }

    @Test
    func `Effect Estimates converts logged mass units identically and omits volume doses`() async {
        let start = Date(timeIntervalSince1970: 0)
        let (mgDoses, gDoses, ugDoses, volDoses, pharmacology) = await MainActor.run {
            let mg = SessionResolveModel.computeMechanisticDoses(
                [DoseEntry(substance: "3-MMC", amount: 100, unit: "mg", route: .oral, timestamp: start)],
                startDate: start,
            )
            let g = SessionResolveModel.computeMechanisticDoses(
                [DoseEntry(substance: "3-MMC", amount: 0.10, unit: "g", route: .oral, timestamp: start)],
                startDate: start,
            )
            let ug = SessionResolveModel.computeMechanisticDoses(
                [DoseEntry(substance: "3-MMC", amount: 100_000, unit: "µg", route: .oral, timestamp: start)],
                startDate: start,
            )
            let vol = SessionResolveModel.computeMechanisticDoses(
                [DoseEntry(substance: "3-MMC", amount: 80, unit: "mL", route: .oral, timestamp: start)],
                startDate: start,
            )
            let p = ["3-mmc": SubstanceStore.shared.pharmacologyParameters(forSubstanceName: "3-MMC")]
            return (mg, g, ug, vol, p)
        }

        let mgAgents = MechanisticSessionModel.effectAgents(doses: mgDoses, pharmacology: pharmacology)
        let gAgents = MechanisticSessionModel.effectAgents(doses: gDoses, pharmacology: pharmacology)
        let ugAgents = MechanisticSessionModel.effectAgents(doses: ugDoses, pharmacology: pharmacology)
        #expect(mgAgents.count == 1)
        #expect(mgAgents == gAgents)
        #expect(mgAgents == ugAgents)
        let eu = EffectEngine.simulate(agents: mgAgents, options: .init(tMax: 12)).eu
        #expect((eu.max() ?? 0) > 0.3)

        #expect(volDoses.isEmpty)
        #expect(MechanisticSessionModel.compute(doses: volDoses, pharmacology: pharmacology, tMax: 12) == nil)
    }

    @Test
    func `Azstarys prodrug flip-flop release enters mechanistic modeling and sustains late focus`() async throws {
        let start = Date(timeIntervalSince1970: 0)
        let (azstarysDoses, irDoses, pharmacology) = await MainActor.run {
            let az = DoseEntry(
                substance: "Methylphenidate",
                amount: 40,
                unit: "mg",
                route: .oral,
                isomer: "D",
                productName: "Azstarys",
                timestamp: start,
            )
            let ir = DoseEntry(
                substance: "Methylphenidate",
                amount: 40,
                unit: "mg",
                route: .oral,
                isomer: "D",
                timestamp: start,
            )
            let azInputs = SessionResolveModel.computeMechanisticDoses([az], startDate: start)
            let irInputs = SessionResolveModel.computeMechanisticDoses([ir], startDate: start)
            let p = ["methylphenidate": SubstanceStore.shared.pharmacologyParameters(forSubstanceName: "Methylphenidate")]
            return (azInputs, irInputs, p)
        }

        let azRelease = try #require(azstarysDoses.first?.releaseInputs)
        #expect(azRelease.contains { if case .firstOrderHalfLife = $0.kind { true } else { false } })

        let azAgents = MechanisticSessionModel.effectAgents(doses: azstarysDoses, pharmacology: pharmacology)
        let irAgents = MechanisticSessionModel.effectAgents(doses: irDoses, pharmacology: pharmacology)
        #expect(azAgents.count == 1)
        #expect(irAgents.count == 1)

        let azTimeline = EffectEngine.simulate(agents: azAgents, options: .init(tMax: 16))
        let irTimeline = EffectEngine.simulate(agents: irAgents, options: .init(tMax: 16))
        // At 12 h post-dose, Azstarys's slow serdexmethylphenidate conversion holds plasma and focus above IR.
        let idx12 = azTimeline.t.firstIndex { $0 >= 12.0 } ?? (azTimeline.t.count - 1)
        #expect(azTimeline.cPlasmaNgMl[idx12] > irTimeline.cPlasmaNgMl[idx12])
        #expect(azTimeline.drive[idx12] > irTimeline.drive[idx12])
        #expect(azTimeline.drive[idx12] > 0.05)
        #expect(irTimeline.drive[idx12] < 0.01)
    }
}
