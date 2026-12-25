import Foundation
import SwiftData
import Testing
@testable import Piru

/// Verifies the `SessionDetailModel` past-session tolerance, pre-window (`t < 0`) dose,
/// multi-day carryover, and EB-MAP calibration reconstruction fix, plus `EffectInsightsModel`.
@Suite("SessionDetailModel past-session causality & EffectInsightsModel")
@MainActor
struct SessionDetailModelTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    private func pharmacologyMap(for names: [String]) async -> [String: PharmacologyParameters] {
        await SubstanceStore.shared.ensureAllLoaded()
        var out: [String: PharmacologyParameters] = [:]
        for name in names {
            let key = SubstanceModelDatabase.normalize(name)
            out[key] = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: name)
        }
        return out
    }

    @Test
    func `Past session stays naive even when heavy amphetamine doses occur later in the journal`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let pastStart = Date(timeIntervalSince1970: 1_700_000_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 40, unit: "mg", route: .oral, timestamp: pastStart)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: pastStart)

        // Heavy daily amphetamine sessions occurring AFTER `pastStart` (days +5...+14).
        let futureHeavy: [DoseEntry] = (5 ..< 15).map { day in
            DoseEntry(
                substance: "Amphetamine",
                amount: 60,
                unit: "mg",
                route: .oral,
                timestamp: pastStart.addingTimeInterval(Double(day) * 86_400),
            )
        }

        let cleanModel = SessionDetailModel()
        await cleanModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: pastStart,
            signature: 1,
            historyEntries: [],
            historyNotes: [],
            bodyWeightKg: 70,
        )
        let withFutureModel = SessionDetailModel()
        await withFutureModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: pastStart,
            signature: 2,
            historyEntries: futureHeavy,
            historyNotes: [],
            bodyWeightKg: 70,
        )

        let clean = try #require(cleanModel.mechanisticResult)
        let withFuture = try #require(withFutureModel.mechanisticResult)
        #expect(abs(withFuture.tolerance.sDAT - 1.0) < 1e-6)
        #expect(abs((withFuture.timeline.eu.max() ?? 0) - (clean.timeline.eu.max() ?? 0)) < 1e-6)
    }

    @Test
    func `Past session preceded by 10 days of daily amphetamine reconstructs historical tolerance`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let pastStart = Date(timeIntervalSince1970: 1_701_000_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 40, unit: "mg", route: .oral, timestamp: pastStart)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: pastStart)

        let priorDaily: [DoseEntry] = (1 ... 10).map { daysAgo in
            DoseEntry(
                substance: "Amphetamine",
                amount: 40,
                unit: "mg",
                route: .oral,
                timestamp: pastStart.addingTimeInterval(-Double(daysAgo) * 86_400),
            )
        }

        let naiveModel = SessionDetailModel()
        await naiveModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: pastStart,
            signature: 11,
            historyEntries: [],
            historyNotes: [],
            bodyWeightKg: 70,
        )
        let tolerantModel = SessionDetailModel()
        await tolerantModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: pastStart,
            signature: 12,
            historyEntries: priorDaily,
            historyNotes: [],
            bodyWeightKg: 70,
        )

        let naive = try #require(naiveModel.mechanisticResult)
        let tolerant = try #require(tolerantModel.mechanisticResult)
        #expect(tolerant.tolerance.sDAT > 1.30)
        #expect(tolerant.tolerance.sNET > 1.15)
        #expect((tolerant.timeline.eu.max() ?? 1) < (naive.timeline.eu.max() ?? 0) - 0.05)
    }

    @Test
    func `Pre-session t<0 dose (Fluoxetine at -12 h) enters pre-window PK/PD and blunts MDMA Mood`() async throws {
        let pharma = await pharmacologyMap(for: ["MDMA", "Fluoxetine"])
        let start = Date(timeIntervalSince1970: 1_702_000_000)
        let mdma = DoseEntry(substance: "MDMA", amount: 100, unit: "mg", route: .oral, timestamp: start)
        let fluoxPrior = DoseEntry(
            substance: "Fluoxetine",
            amount: 20,
            unit: "mg",
            route: .oral,
            timestamp: start.addingTimeInterval(-12.0 * 3_600),
        )
        let doses = SessionResolveModel.computeMechanisticDoses([mdma], startDate: start)

        let soloModel = SessionDetailModel()
        await soloModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: start,
            signature: 21,
            historyEntries: [],
            historyNotes: [],
            bodyWeightKg: 70,
        )
        let blockedModel = SessionDetailModel()
        await blockedModel.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: start,
            signature: 22,
            historyEntries: [fluoxPrior],
            historyNotes: [],
            bodyWeightKg: 70,
        )

        let solo = try #require(soloModel.mechanisticResult)
        let blocked = try #require(blockedModel.mechanisticResult)
        #expect((blocked.timeline.oSertBlock.first ?? 0) > 0.70)
        #expect((blocked.timeline.eu.max() ?? 1) < (solo.timeline.eu.max() ?? 0) * 0.40)
    }

    @Test
    func `Prior [-96 h, -24 h) heavy dosing feeds carryover state into the target session`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let start = Date(timeIntervalSince1970: 1_703_000_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 60, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: start)

        // Two prior heavy days in [-96 h, -24 h) outside the [-24 h, 0) pre-window.
        let priorHeavy = [
            DoseEntry(substance: "Amphetamine", amount: 60, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(-72 * 3_600)),
            DoseEntry(substance: "Amphetamine", amount: 60, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(-67 * 3_600)),
            DoseEntry(substance: "Amphetamine", amount: 60, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(-48 * 3_600)),
            DoseEntry(substance: "Amphetamine", amount: 60, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(-43 * 3_600)),
        ]
        let priorInputs = SessionResolveModel.computeMechanisticDoses(priorHeavy, startDate: start)
        let priorHist = MechanisticSessionModel.historicalDoses(from: priorInputs, pharmacology: pharma)
        let carryover = EffectToleranceEngine.reconstructPriorCarryover(history: priorHist, bodyWeightKg: 70)
        #expect(carryover.depFast > 0.001 || carryover.depSlow > 0.001 || carryover.cogWear > 0.001)

        let model = SessionDetailModel()
        await model.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: start,
            signature: 31,
            historyEntries: priorHeavy,
            historyNotes: [],
            bodyWeightKg: 70,
        )
        let res = try #require(model.mechanisticResult)
        #expect(res.tolerance.sDAT > 1.15)
        #expect((res.timeline.store.min() ?? 1) < 0.85)
    }

    @Test
    func `Prior check-in notes calibrate SessionDetailModel via EB-MAP`() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let targetStart = Date(timeIntervalSince1970: 1_704_000_000)

        var priorEntries: [DoseEntry] = []
        var priorNotes: [SessionNote] = []

        for idx in 1 ... 4 {
            let sStart = targetStart.addingTimeInterval(-Double(idx * 3) * 86_400)
            let session = Session(startDate: sStart)
            let dose = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: sStart)
            dose.session = session
            let note1 = SessionNote(
                timestamp: sStart.addingTimeInterval(2.0 * 3_600),
                mood: 0,
                energy: 0,
                kind: .checkIn,
                session: session,
            )
            let note2 = SessionNote(
                timestamp: sStart.addingTimeInterval(5.0 * 3_600),
                mood: -1,
                energy: 0,
                kind: .checkIn,
                session: session,
            )
            context.insert(session)
            context.insert(dose)
            context.insert(note1)
            context.insert(note2)
            priorEntries.append(dose)
            priorNotes.append(contentsOf: [note1, note2])
        }
        try context.save()

        let targetDose = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: targetStart)
        let doses = SessionResolveModel.computeMechanisticDoses([targetDose], startDate: targetStart)

        let model = SessionDetailModel()
        await model.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: targetStart,
            signature: 41,
            historyEntries: priorEntries,
            historyNotes: priorNotes,
            bodyWeightKg: 70,
        )

        let res = try #require(model.mechanisticResult)
        let personal = try #require(res.personalization)
        #expect(personal.converged)
        #expect(personal.observationsUsed >= 8)
        #expect(personal.individual.etaFocusBase < -0.1)
    }

    @Test
    func `EffectInsightsModel builds a 7-day rolling Mood/Focus/Body projection`() async throws {
        let now = Date(timeIntervalSince1970: 1_705_000_000)
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let entries: [DoseEntry] = (0 ..< 7).map { offset in
            let ts = cal.date(byAdding: .day, value: -offset, to: todayStart)!.addingTimeInterval(8.0 * 3_600)
            return DoseEntry(substance: "Amphetamine", amount: 30, unit: "mg", route: .oral, timestamp: ts)
        }

        let model = EffectInsightsModel()
        await model.load(entries: entries, notes: [], now: now, bodyWeightKg: 70)
        #expect(model.loaded)
        let snap = try #require(model.snapshot)
        #expect(snap.days.count == 7)
        #expect(!snap.points.isEmpty)
        #expect(snap.modeledDoseCount >= 7)
        #expect(snap.days.allSatisfy { $0.summary.bodyMax > 15 })
    }
}
