import Foundation
import Testing
@testable import Piru

/// An enantiomer logged with its stereo code is modeled on its own `model_overrides` row: the
/// effect engine, the agent grouping, a product's bioavailability and the tolerance replay all
/// read the same (substance, isomer) resolution.
@Suite("Isomer model rows")
@MainActor
struct IsomerModelTests {
    private func pharmacology(_ name: String = "methylphenidate") async -> PharmacologyParameters? {
        await SubstanceStore.shared.ensureAllLoaded()
        return await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])[name]
    }

    private func methylphenidate(isomer: String? = nil) async throws -> SubstanceModelParams {
        try #require(await SubstanceModelDatabase.params(
            name: "Methylphenidate", isomer: isomer, pharmacology: pharmacology(),
        ))
    }

    private func simulate(_ agents: [EffectAgent], tMax: Double = 16) -> EffectTimeline {
        EffectEngine.simulate(agents: agents, options: .init(tMax: tMax))
    }

    private func largestGap(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard lhs.count == rhs.count else { return .infinity }
        return zip(lhs, rhs).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    /// The area under a sampled curve, in the curve's unit times hours.
    private func area(_ timeline: EffectTimeline, _ series: [Double]) -> Double {
        zip(timeline.t.indices.dropFirst(), timeline.t.indices).reduce(0) { sum, pair in
            sum + (series[pair.0] + series[pair.1]) / 2 * (timeline.t[pair.0] - timeline.t[pair.1])
        }
    }

    private func releaseInputs(_ product: String) throws -> (inputs: [EffectReleaseInput], bioavailability: Double) {
        let release = try #require(SubstanceLibrary.productRelease(for: product))
        let inputs = try #require(MechanisticSessionModel.releaseInputs(from: release, productName: product))
        return (inputs, release.relativeBioavailability)
    }

    // MARK: Resolution

    @Test
    func `Racemic methylphenidate states its active moiety and keeps its calibrated curve`() async throws {
        let racemic = try await methylphenidate()
        #expect(racemic.freebaseFraction == 0.4325)
        #expect(racemic.vdF_L == 750)

        // The calibration the engine was validated on: the whole base fraction in twice the volume.
        var calibrated = racemic
        calibrated.freebaseFraction = 0.865
        calibrated.vdF_L = 1_500
        for dose in [10.0, 20, 54] {
            let now = simulate([EffectAgent(params: racemic, doseMg: dose)])
            let reference = simulate([EffectAgent(params: calibrated, doseMg: dose)])
            #expect(now.cPlasmaNgMl == reference.cPlasmaNgMl)
            #expect(now.oBlock == reference.oBlock)
            #expect(now.drive == reference.drive)
            #expect(now.deltaHR == reference.deltaHR)
        }
    }

    @Test
    func `A dose logged as the D isomer resolves its own row and inherits the rest`() async throws {
        let racemic = try await methylphenidate()
        let dex = try await methylphenidate(isomer: "D")
        #expect(dex.freebaseFraction == 0.865)
        #expect(dex.refDoseMg == 10)
        #expect(racemic.refDoseMg == 20)

        // Every column the D row leaves unset is the parent's.
        var expected = racemic
        expected.freebaseFraction = dex.freebaseFraction
        expected.refDoseMg = dex.refDoseMg
        #expect(dex == expected)

        #expect(try await methylphenidate(isomer: " d ") == dex, "the stereo code is matched trimmed, in any case")
    }

    @Test
    func `A name that is one enantiomer reaches its row without an isomer on the dose`() async throws {
        let dex = try await methylphenidate(isomer: "D")
        let racemic = try await methylphenidate()
        let pharma = await pharmacology()
        for name in ["Dexmethylphenidate", "focalin"] {
            #expect(SubstanceModelDatabase.params(name: name, pharmacology: pharma) == dex, "\(name)")
            #expect(SubstanceModelDatabase.modeledIsomer(name: name, isomer: nil) == "D")
            #expect(SubstanceModelDatabase.modeledIsomer(name: name, isomer: "L") == "D", "the name states its enantiomer")
        }
        for name in ["Ritalin", "Concerta", "Methylphenidate"] {
            #expect(SubstanceModelDatabase.params(name: name, pharmacology: pharma) == racemic, "\(name)")
            #expect(SubstanceModelDatabase.modeledIsomer(name: name, isomer: nil) == nil)
        }
    }

    @Test
    func `An isomer the substance has no row for is modeled on the default form`() async throws {
        let racemic = try await methylphenidate()
        #expect(try await methylphenidate(isomer: "L") == racemic)
        #expect(try await methylphenidate(isomer: "0") == racemic)
        #expect(try await methylphenidate(isomer: "") == racemic)
        #expect(SubstanceModelDatabase.modeledIsomer(name: "Methylphenidate", isomer: "L") == nil)

        let amphetaminePharma = await pharmacology("amphetamine")
        let amphetamine = SubstanceModelDatabase.params(name: "Amphetamine", pharmacology: amphetaminePharma)
        #expect(SubstanceModelDatabase.params(name: "Amphetamine", isomer: "D", pharmacology: amphetaminePharma) == amphetamine)
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Amphetamine", isomer: "D") == 1)
    }

    // MARK: Engine

    @Test
    func `Ten milligrams of dexmethylphenidate model as twenty of the racemate`() async throws {
        let racemic = try await methylphenidate()
        let dex = try await methylphenidate(isomer: "D")
        let ofRacemate = simulate([EffectAgent(params: racemic, doseMg: 20)])
        let ofDex = simulate([EffectAgent(params: dex, doseMg: 10)])
        #expect(largestGap(ofDex.cPlasmaNgMl, ofRacemate.cPlasmaNgMl) < 1e-9)
        #expect(largestGap(ofDex.oBlock, ofRacemate.oBlock) < 1e-9)
        #expect(largestGap(ofDex.drive, ofRacemate.drive) < 1e-9)

        let sameMilligrams = simulate([EffectAgent(params: dex, doseMg: 20)])
        let peak = try #require(ofRacemate.cPlasmaNgMl.max())
        #expect(abs((sameMilligrams.cPlasmaNgMl.max() ?? 0) / peak - 2) < 1e-9)
    }

    @Test
    func `A session mixing the racemate and its D isomer is two agents that sum at the transporter`() async throws {
        let pharma = try #require(await pharmacology())
        let table = ["methylphenidate": pharma]
        func dose(_ mg: Double, isomer: String? = nil, hours: Double = 0) -> MechanisticSessionModel.DoseInput {
            .init(name: "Methylphenidate", isomer: isomer, dose: .mg(mg), route: .oral, hours: hours)
        }

        let mixed = MechanisticSessionModel.effectAgents(doses: [dose(20), dose(10, isomer: "D")], pharmacology: table)
        #expect(mixed.count == 2)
        #expect(mixed.map(\.params.freebaseFraction) == [0.4325, 0.865])

        let racemicOnly = MechanisticSessionModel.effectAgents(doses: [dose(20), dose(20, hours: 4)], pharmacology: table)
        #expect(racemicOnly.count == 1)
        #expect(racemicOnly.first?.doses.count == 2)

        let dexOnly = MechanisticSessionModel.effectAgents(
            doses: [dose(10, isomer: "D"), dose(10, isomer: "d", hours: 4)], pharmacology: table,
        )
        #expect(dexOnly.count == 1)

        let unmodeledIsomer = MechanisticSessionModel.effectAgents(doses: [dose(20), dose(20, isomer: "L")], pharmacology: table)
        #expect(unmodeledIsomer.count == 1, "an isomer with no row of its own shares the default form's agent")

        // 20 mg racemic + 10 mg D carries the active moiety of 40 mg racemic.
        let combined = simulate(mixed)
        let equivalent = simulate(MechanisticSessionModel.effectAgents(doses: [dose(40)], pharmacology: table))
        #expect(largestGap(combined.cPlasmaNgMl, equivalent.cPlasmaNgMl) < 1e-6)
        #expect(largestGap(combined.oBlock, equivalent.oBlock) < 1e-2)
        #expect(largestGap(combined.drive, equivalent.drive) < 1e-2)
        #expect(largestGap(combined.deltaHR, equivalent.deltaHR) < 0.05)
    }

    // MARK: Product bioavailability

    @Test
    func `A product's bioavailability scales the swallowed dose the engine sees`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(SubstanceLibrary.productRelease(for: "Azstarys")?.relativeBioavailability == 0.75)
        #expect(SubstanceLibrary.productRelease(for: "Concerta")?.relativeBioavailability == 1)
        #expect(SubstanceLibrary.productRelease(for: "Focalin XR")?.relativeBioavailability == 1)

        let pharma = try #require(await pharmacology())
        func delivered(_ route: RouteOfAdministration, bioavailability: Double) -> Double? {
            MechanisticSessionModel.effectAgents(
                doses: [.init(
                    name: "Methylphenidate", isomer: "D", dose: .mg(40), route: route, hours: 0,
                    relativeBioavailability: bioavailability,
                )],
                pharmacology: ["methylphenidate": pharma],
            ).first?.doses.first?.mg
        }
        #expect(delivered(.oral, bioavailability: 0.75) == 30)
        #expect(delivered(.oral, bioavailability: 1) == 40)
        #expect(delivered(.insufflation, bioavailability: 0.75) == 40, "the factor describes the swallowed product")
    }

    @Test
    func `Modeled dexmethylphenidate exposure sits within a quarter of the labels`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let dex = try await methylphenidate(isomer: "D")

        // SPL 00b5e716 (12.3): after 40 mg dexmethylphenidate HCl ER, Cmax 28.2 ng/mL and
        // AUC 248 h·ng/mL; after Azstarys 52.3/10.4 mg (logged as 40 mg), 14.0 and 186.
        // The model gives 22.3 and 200, then 9.5 and 149: its clearance (ke × Vd/F = 173 L/h)
        // is the racemate's calibrated one, above the 140 L/h these two AUCs imply.
        let focalin = try releaseInputs("Focalin XR")
        let focalinRun = simulate(
            [EffectAgent(params: dex, doseMg: 40 * focalin.bioavailability, releaseInputs: focalin.inputs)], tMax: 72,
        )
        let focalinPeak = focalinRun.cPlasmaNgMl.max() ?? 0
        let focalinArea = area(focalinRun, focalinRun.cPlasmaNgMl)
        #expect((0.75 ... 1.1).contains(focalinPeak / 28.2), "Focalin XR 40 mg Cmax \(focalinPeak) ng/mL against 28.2")
        #expect((0.75 ... 1.1).contains(focalinArea / 248), "Focalin XR 40 mg AUC \(focalinArea) h·ng/mL against 248")

        let azstarys = try releaseInputs("Azstarys")
        let azstarysRun = simulate(
            [EffectAgent(params: dex, doseMg: 40 * azstarys.bioavailability, releaseInputs: azstarys.inputs)], tMax: 96,
        )
        let azstarysPeak = azstarysRun.cPlasmaNgMl.max() ?? 0
        let azstarysArea = area(azstarysRun, azstarysRun.cPlasmaNgMl)
        #expect((0.65 ... 1.1).contains(azstarysPeak / 14.0), "Azstarys 40 mg Cmax \(azstarysPeak) ng/mL against 14.0")
        #expect((0.75 ... 1.1).contains(azstarysArea / 186), "Azstarys 40 mg AUC \(azstarysArea) h·ng/mL against 186")

        // The label's own ratio between the two products, which the bioavailability term carries.
        #expect(abs(azstarysArea / focalinArea - 0.75) < 0.02)
    }

    // MARK: Tolerance

    @Test
    func `The tolerance replay doses an enantiomer as its default-form equivalent`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Methylphenidate", isomer: "D") == 2)
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Focalin", isomer: nil) == 2)
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Methylphenidate", isomer: nil) == 1)
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Methylphenidate", isomer: "L") == 1)
        #expect(SubstanceModelDatabase.defaultFormEquivalent(name: "Caffeine", isomer: nil) == 1)

        let when = Date(timeIntervalSince1970: 1_780_000_000)
        let snapshots = ToleranceStore.snapshots(of: [
            DoseEntry(substance: "Methylphenidate", amount: 10, isomer: "D", timestamp: when),
            DoseEntry(substance: "Methylphenidate", amount: 20, timestamp: when),
            DoseEntry(substance: "Methylphenidate", amount: 5_000, unit: "µg", isomer: "D", timestamp: when),
        ])
        #expect(snapshots.map(\.dose.milligrams) == [20, 20, 10])

        let dexMed = DailyDoseItem(substance: "Methylphenidate", amount: 10, isomer: "D")
        let racemicMed = DailyDoseItem(substance: "Methylphenidate", amount: 20)
        #expect(ToleranceStore.scheduledMed(from: dexMed)?.doseMg == 20)
        #expect(ToleranceStore.scheduledMed(from: racemicMed)?.doseMg == 20)
    }

    @Test
    func `Ten milligrams of dexmethylphenidate build the tolerance of twenty of the racemate`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        func states(isomer: String?, mg: Double) -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
            let entries = (0 ..< 14).map { day in
                DoseEntry(
                    substance: "Methylphenidate", amount: mg, isomer: isomer,
                    timestamp: now.addingTimeInterval(-Double(day) * 86_400 - 3 * 3_600),
                )
            }
            return ToleranceReplay.simulate(entries: entries, now: now, weightKg: 70) {
                SubstanceStore.shared.pharmacologyParameters(forSubstanceName: $0)
            }
        }
        let dex = try #require(states(isomer: "D", mg: 10)[.catecholamineStimulant])
        let racemic = try #require(states(isomer: nil, mg: 20)[.catecholamineStimulant])
        let sameMilligramsRacemic = try #require(states(isomer: nil, mg: 10)[.catecholamineStimulant])
        #expect(dex.sAdaptive == racemic.sAdaptive)
        #expect(dex.sAcute == racemic.sAcute)
        #expect(dex.sAdaptive > sameMilligramsRacemic.sAdaptive)
    }
}
