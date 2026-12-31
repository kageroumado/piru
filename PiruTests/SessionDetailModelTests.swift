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
        await PiruClub.$testingStanding.withValue(.member) {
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
        }

        let res = try #require(model.mechanisticResult)
        let personal = try #require(res.personalization)
        #expect(personal.converged)
        #expect(personal.observationsUsed >= 8)
        #expect(personal.individual.etaFocusBase < -0.1)
    }

    // MARK: - Dose resolve & calibration history

    /// `entries` as the effect engine takes them for a session at `startDate`, each field read
    /// straight off its `DoseEntry`: what a dose resolved once and placed later has to equal.
    private func referenceDoseInputs(
        _ entries: [DoseEntry],
        startDate: Date,
    ) -> [MechanisticSessionModel.DoseInput] {
        entries.compactMap { entry in
            guard !entry.route.isLocalOnly, SubstanceLibrary.lookup(entry.substance) != nil else { return nil }
            let release = entry.productRelease
            guard !entry.namesUnmodeledForm || release != nil else { return nil }
            guard case let .mass(dose)? = entry.quantity else { return nil }
            return MechanisticSessionModel.DoseInput(
                name: entry.substance,
                isomer: entry.isomer,
                dose: dose,
                route: entry.route,
                hours: entry.timestamp.timeIntervalSince(startDate) / 3_600,
                productName: entry.productName,
                releaseInputs: MechanisticSessionModel.releaseInputs(from: release, productName: entry.productName),
                relativeBioavailability: release?.relativeBioavailability ?? 1,
                mealLagHours: (entry.meal?.fedFraction ?? 0) * 0.9,
                consumptionDurationHours: (entry.consumptionDurationMinutes ?? 0) / 60,
            )
        }
    }

    @Test
    func `A dose resolved once gives the engine input for any session start`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let logged = Date(timeIntervalSince1970: 1_706_000_000)
        let entries = [
            DoseEntry(
                substance: "Amphetamine",
                amount: 0.02,
                unit: "g",
                route: .oral,
                isomer: "D",
                timestamp: logged,
                endTime: logged.addingTimeInterval(45 * 60),
                meal: .light,
            ),
            DoseEntry(
                substance: "Methylphenidate",
                amount: 36,
                unit: "mg",
                route: .oral,
                releaseForm: "OROS",
                productName: "Concerta",
                timestamp: logged.addingTimeInterval(-26 * 3_600),
                meal: .full,
            ),
            // Left out: a topical route, a volume, a name the library lacks, a release nobody authored.
            DoseEntry(substance: "Caffeine", amount: 50, unit: "mg", route: .topical, timestamp: logged),
            DoseEntry(substance: "3-MMC", amount: 80, unit: "mL", route: .oral, timestamp: logged),
            DoseEntry(substance: "Not A Substance 9000", amount: 5, unit: "mg", route: .oral, timestamp: logged),
            DoseEntry(substance: "Amphetamine", amount: 10, unit: "mg", route: .oral, releaseForm: "ER", timestamp: logged),
            DoseEntry(
                substance: "amphetamine",
                amount: 15,
                unit: "mg",
                route: .insufflation,
                timestamp: logged.addingTimeInterval(2 * 3_600),
            ),
        ]

        let resolved = SessionResolveModel.resolvedMechanisticDoses(entries)
        try #require(resolved.count == 3)
        #expect(resolved.map(\.name) == ["Amphetamine", "Methylphenidate", "amphetamine"])
        #expect(resolved.map(\.timestamp) == [entries[0].timestamp, entries[1].timestamp, entries[6].timestamp])

        for start in [logged, logged.addingTimeInterval(40 * 3_600), logged.addingTimeInterval(-9.5 * 86_400)] {
            let reference = referenceDoseInputs(entries, startDate: start)
            #expect(resolved.map { $0.input(startDate: start) } == reference)
            #expect(SessionResolveModel.computeMechanisticDoses(entries, startDate: start) == reference)
        }

        let later = resolved[0].input(startDate: logged.addingTimeInterval(40 * 3_600))
        #expect(later.hours == -40)
        #expect(later.isomer == "D")
        #expect(later.mealLagHours == MealState.light.fedFraction * 0.9)
        #expect(later.consumptionDurationHours == 0.75)
        #expect(resolved[1].releaseInputs?.count == 2)
    }

    /// A journal for the calibration builder: sessions 12, 9, 6 and 3 days before `targetStart`,
    /// each with two modeled doses, a topical one the engine leaves out and two rated check-ins,
    /// behind 18 days of a daily dose outside any session.
    @MainActor
    private struct CalibrationHistory {
        static let sessionDays = [12, 9, 6, 3]

        /// Held for as long as the models are read: a `ModelContext` keeps its container weakly.
        let container: ModelContainer
        let targetStart: Date
        /// Newest first, the order the dose log hands out.
        var entries: [DoseEntry] = []
        var notes: [SessionNote] = []
        var dosesBySessionStart: [Date: [DoseEntry]] = [:]

        func sessionStart(daysBefore day: Int) -> Date {
            targetStart.addingTimeInterval(-Double(day) * 86_400)
        }

        init(before targetStart: Date, in container: ModelContainer) throws {
            self.container = container
            self.targetStart = targetStart
            let context = container.mainContext
            // The tolerance the earliest session starts with.
            for day in 13 ... 30 {
                let dose = DoseEntry(
                    substance: "Amphetamine",
                    amount: 40,
                    unit: "mg",
                    route: .oral,
                    timestamp: sessionStart(daysBefore: day),
                )
                context.insert(dose)
                entries.append(dose)
            }
            for day in Self.sessionDays {
                let sStart = sessionStart(daysBefore: day)
                let session = Session(startDate: sStart)
                let first = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: sStart)
                let second = DoseEntry(
                    substance: "amphetamine",
                    amount: 10,
                    unit: "mg",
                    route: .oral,
                    timestamp: sStart.addingTimeInterval(3 * 3_600),
                    meal: .full,
                )
                let topical = DoseEntry(
                    substance: "Caffeine",
                    amount: 50,
                    unit: "mg",
                    route: .topical,
                    timestamp: sStart.addingTimeInterval(3_600),
                )
                context.insert(session)
                for dose in [first, second, topical] {
                    dose.session = session
                    context.insert(dose)
                    entries.append(dose)
                }
                dosesBySessionStart[sStart] = [first, topical, second]
                for hours in [2.0, 5.0] {
                    let note = SessionNote(
                        timestamp: sStart.addingTimeInterval(hours * 3_600),
                        mood: 0,
                        energy: -1,
                        kind: .checkIn,
                        session: session,
                    )
                    context.insert(note)
                    notes.append(note)
                }
            }
            try context.save()
            entries.sort { $0.timestamp > $1.timestamp }
        }
    }

    private func calibrationSessions(
        from history: CalibrationHistory,
        cutoffDate: Date?,
        pharmacology: [String: PharmacologyParameters],
    ) async -> [MechanisticSessionModel.CalibrationSessionInput] {
        await SessionDetailModel.buildCalibrationSessions(
            priorEntries: history.entries,
            priorDoses: SessionResolveModel.resolvedMechanisticDoses(history.entries),
            notes: history.notes,
            cutoffDate: cutoffDate,
            pharmacology: pharmacology,
            context: SessionDetailModel.CalibrationBuildContext(
                bodyWeightKg: 70,
                wakeClockHour: 7,
                habitualBedClockHour: 23,
                useHealthKit: false,
                healthKitObservations: nil,
            ),
        )
    }

    /// Expects `sessions` to be the ones `days` before the target, each with its own doses and
    /// check-ins and with the tolerance its history is defined to give: the entries logged more
    /// than a second before it, resolved for its own start and replayed.
    private func expectCalibrationSessions(
        _ sessions: [MechanisticSessionModel.CalibrationSessionInput],
        daysBefore days: [Int],
        of history: CalibrationHistory,
        pharmacology: [String: PharmacologyParameters],
    ) {
        #expect(sessions.map(\.startDate) == days.map { history.sessionStart(daysBefore: $0) })
        for session in sessions {
            let earlier = history.entries.filter { $0.timestamp < session.startDate.addingTimeInterval(-1.0) }
            let replayed = EffectToleranceEngine.replayTolerance(
                history: MechanisticSessionModel.historicalDoses(
                    from: referenceDoseInputs(earlier, startDate: session.startDate),
                    pharmacology: pharmacology,
                ),
                evalAtHours: 0.0,
                bodyWeightKg: 70,
            ).tolerance
            #expect(session.tolerance == replayed)
            #expect(session.doses == referenceDoseInputs(
                history.dosesBySessionStart[session.startDate] ?? [],
                startDate: session.startDate,
            ))
            #expect(session.checkIns.map(\.timestamp) == [2.0, 5.0].map { session.startDate.addingTimeInterval($0 * 3_600) })
        }
        #expect((sessions.first?.tolerance.sDAT ?? 1) > 1.05)
    }

    @Test
    func `Calibration sessions carry the tolerance replayed from the doses before each one`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let targetStart = Date(timeIntervalSince1970: 1_707_000_000)
        let history = try CalibrationHistory(before: targetStart, in: makeContainer())

        let sessions = await calibrationSessions(
            from: history,
            cutoffDate: targetStart.addingTimeInterval(-1),
            pharmacology: pharma,
        )
        expectCalibrationSessions(sessions, daysBefore: [12, 9, 6, 3], of: history, pharmacology: pharma)
    }

    @Test
    func `Calibration sessions end at a cutoff, and a build without one keeps every rated session`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let targetStart = Date(timeIntervalSince1970: 1_708_000_000)
        let history = try CalibrationHistory(before: targetStart, in: makeContainer())

        // A session opened between the second and third: the later two and their check-ins are its future.
        let cut = await calibrationSessions(
            from: history,
            cutoffDate: targetStart.addingTimeInterval(-7.5 * 86_400),
            pharmacology: pharma,
        )
        expectCalibrationSessions(cut, daysBefore: [12, 9], of: history, pharmacology: pharma)

        // Effect Insights, with no session open.
        let all = await calibrationSessions(from: history, cutoffDate: nil, pharmacology: pharma)
        expectCalibrationSessions(all, daysBefore: [12, 9, 6, 3], of: history, pharmacology: pharma)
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

    @Test
    func `Effect Insights counts the week's modeled doses as the whole converted history does`() async throws {
        let now = Date(timeIntervalSince1970: 1_709_000_000)
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        func logged(daysAgo: Int, hour: Double) -> Date {
            cal.date(byAdding: .day, value: -daysAgo, to: todayStart)!.addingTimeInterval(hour * 3_600)
        }
        func amphetamine(_ amount: Double, daysAgo: Int, hour: Double) -> DoseEntry {
            DoseEntry(
                substance: "Amphetamine",
                amount: amount,
                unit: "mg",
                route: .oral,
                timestamp: logged(daysAgo: daysAgo, hour: hour),
            )
        }
        let entries = [
            amphetamine(30, daysAgo: 0, hour: 8),
            amphetamine(30, daysAgo: 3, hour: 8),
            // Left out of the model: a topical route and a name the library lacks.
            DoseEntry(substance: "Caffeine", amount: 50, unit: "mg", route: .topical, timestamp: logged(daysAgo: 2, hour: 9)),
            DoseEntry(
                substance: "Not A Substance 9000",
                amount: 5,
                unit: "mg",
                route: .oral,
                timestamp: logged(daysAgo: 1, hour: 9),
            ),
            // The evening before the week, inside the 24 hours that carry into it.
            amphetamine(20, daysAgo: 7, hour: 20),
            // Lookback only.
            amphetamine(40, daysAgo: 8, hour: 8),
            amphetamine(40, daysAgo: 30, hour: 8),
        ]

        let model = EffectInsightsModel()
        await model.load(entries: entries, notes: [], now: now, bodyWeightKg: 70)
        let snap = try #require(model.snapshot)

        let doseInputs = SessionResolveModel.computeMechanisticDoses(entries, startDate: snap.windowStart)
        let pharma = await pharmacologyMap(for: doseInputs.map(\.name))
        let wholeHistory = MechanisticSessionModel.historicalDoses(from: doseInputs, pharmacology: pharma)
        #expect(wholeHistory.count == 5)
        #expect(snap.modeledDoseCount == wholeHistory.count(where: { $0.hours >= -24.0 && $0.hours <= 168.0 }))
        #expect(snap.modeledDoseCount == 3)
    }

    // MARK: - User sleep schedule propagation & cache invalidation

    @Test
    func `Night-shift and custom sleep schedules flow from UserProfileStore into SessionDetailModel and invalidate cache`() async throws {
        let container = try makeContainer()
        let profileStore = UserProfileStore()
        profileStore.configure(container: container)

        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: Date(timeIntervalSince1970: 1_706_000_000))
        // Session at 16:00 local time.
        let start = cal.date(bySettingHour: 16, minute: 0, second: 0, of: dayStart) ?? dayStart.addingTimeInterval(16 * 3_600)
        let dose = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([dose], startDate: start)

        // Default 07:00 / 23:00 schedule: taking 20 mg amphetamine at 16:00 causes major sleep delay past 23:00.
        let model = SessionDetailModel()
        await model.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: start,
            signature: 501,
            historyEntries: [],
            historyNotes: [],
            bodyWeightKg: 70,
            profileStore: profileStore,
        )
        let defaultResult = try #require(model.mechanisticResult)
        let defaultHorizon = try #require(defaultResult.sleepHorizon)
        #expect(abs(defaultHorizon.median.habitualBedClockHour - 23.0) < 1e-6)

        // Switch the SAME UserProfileStore to night-shift (15:00 wake / 07:00 bed) and re-run with the SAME signature.
        profileStore.setWakeMinutes(15 * 60)
        profileStore.setBedtimeMinutes(7 * 60)
        await model.computeMechanistic(
            supported: true,
            doses: doses,
            pharmacology: pharma,
            startDate: start,
            signature: 501,
            historyEntries: [],
            historyNotes: [],
            bodyWeightKg: 70,
            profileStore: profileStore,
        )
        let nightResult = try #require(model.mechanisticResult)
        let nightHorizon = try #require(nightResult.sleepHorizon)

        // Cache must invalidate and Sleep Horizon must align to the 07:00 habitual bedtime (near on-time vs delayed evening).
        #expect(abs(nightHorizon.median.habitualBedClockHour - 7.0) < 1e-6)
        #expect(nightHorizon.onsetP50ContinuousHour > defaultHorizon.onsetP50ContinuousHour + 4.0)
        #expect(nightHorizon.delayP50Hours < defaultHorizon.delayP50Hours - 1.5)
    }

    @Test
    func `Custom wake/bed schedule flows from UserProfileStore into EffectInsightsModel and invalidates token`() async throws {
        let container = try makeContainer()
        let profileStore = UserProfileStore()
        profileStore.configure(container: container)

        let cal = Calendar.current
        let now = Date(timeIntervalSince1970: 1_706_500_000)
        let todayStart = cal.startOfDay(for: now)
        // Dose at 16:00 each day: late afternoon for a day sleeper (delays 23:00 bed), morning for a 15:00/07:00 night-shifter.
        let entries: [DoseEntry] = (0 ..< 7).map { offset in
            let day = cal.date(byAdding: .day, value: -offset, to: todayStart)!
            let ts = cal.date(bySettingHour: 16, minute: 0, second: 0, of: day) ?? day.addingTimeInterval(16 * 3_600)
            return DoseEntry(substance: "Amphetamine", amount: 25, unit: "mg", route: .oral, timestamp: ts)
        }

        let model = EffectInsightsModel()
        await model.load(entries: entries, notes: [], now: now, bodyWeightKg: 70, profileStore: profileStore)
        let daySnap = try #require(model.snapshot)
        let dayAvgDelay = daySnap.days.map(\.summary.sleepDelayHours).reduce(0, +) / Double(daySnap.days.count)

        // Mutate schedule on UserProfileStore without changing entries or notes — token must invalidate and recompute.
        profileStore.setWakeMinutes(15 * 60)
        profileStore.setBedtimeMinutes(7 * 60)
        await model.load(entries: entries, notes: [], now: now, bodyWeightKg: 70, profileStore: profileStore)
        let nightSnap = try #require(model.snapshot)
        let nightAvgDelay = nightSnap.days.map(\.summary.sleepDelayHours).reduce(0, +) / Double(nightSnap.days.count)

        #expect(dayAvgDelay > 2.0)
        #expect(nightAvgDelay < dayAvgDelay - 1.5)
    }

    // MARK: - Apple Health HR & sleep calibration

    @Test
    func `VitalsAnalysis calibrationDeltaHR filters workout spikes and requires reliable resting baseline`() {
        let start = Date(timeIntervalSince1970: 1_707_000_000)
        let normalSamples = [
            HeartRateSample(date: start.addingTimeInterval(1.0 * 3_600), bpm: 78, isWorkout: false),
            HeartRateSample(date: start.addingTimeInterval(1.1 * 3_600), bpm: 80, isWorkout: false),
            HeartRateSample(date: start.addingTimeInterval(2.0 * 3_600), bpm: 88, isWorkout: false),
            HeartRateSample(date: start.addingTimeInterval(2.2 * 3_600), bpm: 86, isWorkout: false),
            HeartRateSample(date: start.addingTimeInterval(4.0 * 3_600), bpm: 74, isWorkout: false),
        ]
        let workoutSpikes = [
            HeartRateSample(date: start.addingTimeInterval(1.15 * 3_600), bpm: 175, isWorkout: true),
            HeartRateSample(date: start.addingTimeInterval(2.1 * 3_600), bpm: 182, isWorkout: true),
            HeartRateSample(date: start.addingTimeInterval(3.0 * 3_600), bpm: 168, isWorkout: true),
        ]

        let clean = VitalsAnalysis.calibrationDeltaHR(
            from: normalSamples,
            restingHeartRate: 62,
            sessionStart: start,
            windowHours: 12,
        )
        let withWorkouts = VitalsAnalysis.calibrationDeltaHR(
            from: normalSamples + workoutSpikes,
            restingHeartRate: 62,
            sessionStart: start,
            windowHours: 12,
        )

        #expect(clean.count == 3)
        #expect(withWorkouts == clean)
        #expect(abs(clean[0].deltaBpm - 17.0) < 0.01)
        #expect(abs(clean[1].deltaBpm - 25.0) < 0.01)
        #expect(abs(clean[2].deltaBpm - 12.0) < 0.01)

        // Missing or implausible resting HR skips HR calibration cleanly.
        #expect(VitalsAnalysis.calibrationDeltaHR(from: normalSamples, restingHeartRate: nil, sessionStart: start).isEmpty)
        #expect(VitalsAnalysis.calibrationDeltaHR(from: normalSamples, restingHeartRate: 15, sessionStart: start).isEmpty)
        #expect(VitalsAnalysis.calibrationDeltaHR(from: normalSamples, restingHeartRate: 160, sessionStart: start).isEmpty)
    }

    @Test
    func `VitalsSleepAnalysis handles midnight wraparound, filters naps, resists outliers, and extracts post-session onset`() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }

        // 4 main nights wrapping around midnight (23:30–07:30, 00:30–08:30, 23:45–07:45, 00:15–08:15)
        // plus 1 short daytime nap (14:00–15:00) and 1 brief mid-night awakening gap (15 min).
        let intervals: [SleepInterval] = [
            SleepInterval(start: date(1, 23, 30), end: date(2, 3, 0)),
            SleepInterval(start: date(2, 3, 15), end: date(2, 7, 30)), // 15m awakening merges into 1 bout
            SleepInterval(start: date(2, 14, 0), end: date(2, 15, 0)), // 1h nap filtered out
            SleepInterval(start: date(3, 0, 30), end: date(3, 8, 30)),
            SleepInterval(start: date(3, 23, 45), end: date(4, 7, 45)),
            SleepInterval(start: date(5, 0, 15), end: date(5, 8, 15)),
        ]

        let schedule = try #require(VitalsSleepAnalysis.habitualSchedule(from: intervals, calendar: utc))
        #expect(schedule.nightsUsed == 4)
        // Circular mean around midnight must land near 00:00 (NOT 12:00 noon!) and wake near 08:00.
        let bedDistFromMidnight = min(schedule.bedtimeMinutes, 1_440 - schedule.bedtimeMinutes)
        #expect(bedDistFromMidnight <= 15)
        #expect(abs(schedule.wakeMinutes - 8 * 60) <= 15)

        // Post-session onset: session starts day 3 at 09:00, daytime nap at 14:00 ignored, real sleep at 01:30 next day → 25.5.
        let sessionStart = date(3, 9, 0)
        let sessionIntervals = [
            SleepInterval(start: date(3, 14, 0), end: date(3, 15, 15)),
            SleepInterval(start: date(4, 1, 30), end: date(4, 8, 0)),
        ]
        let onset = try #require(VitalsSleepAnalysis.postSessionSleepOnsetClockHour(
            from: sessionIntervals,
            sessionStart: sessionStart,
            wakeClockHour: 7.0,
            habitualBedClockHour: 23.0,
            calendar: utc,
        ))
        #expect(abs(onset - 25.5) < 1e-6)
    }

    @Test
    func `fitPersonalization accepts workout-filtered deltaHR and sleep onset, ignores workout spikes, and degrades cleanly when empty`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let start = Date(timeIntervalSince1970: 1_708_000_000)
        let dose = DoseEntry(substance: "Amphetamine", amount: 30, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([dose], startDate: start)
        let agents = MechanisticSessionModel.effectAgents(doses: doses, pharmacology: pharma)

        // Generate synthetic slow-metabolizer HR + sleep onset from known etaCL = -0.35.
        let slowInd = EffectIndividualParams(etaCL: -0.35, etaLag: 0.0, etaEC50: 0.0)
        let truthTl = EffectEngine.simulate(
            agents: agents,
            options: EffectSimulationOptions(tMax: 34, individual: slowInd, bodyWeightKg: 70),
        )
        let sleepProfile = SleepHorizon.Profile(sessionStart: start, wakeClockHour: 7.0, habitualBedClockHour: 23.0)
        let truthSleep = SleepHorizon.compute(timeline: truthTl, profile: sleepProfile)
        let resting = 60.0

        func interpHR(at hour: Double) -> Double {
            guard let idx = truthTl.t.firstIndex(where: { $0 >= hour }) else { return 0 }
            return truthTl.deltaHR[idx]
        }

        let cleanHR: [HeartRateSample] = [1.5, 3.0, 5.0, 8.0, 11.0].map { h in
            HeartRateSample(date: start.addingTimeInterval(h * 3_600), bpm: resting + interpHR(at: h), isWorkout: false)
        }
        let spikedHR = cleanHR + [
            HeartRateSample(date: start.addingTimeInterval(2.0 * 3_600), bpm: 185, isWorkout: true),
            HeartRateSample(date: start.addingTimeInterval(4.0 * 3_600), bpm: 178, isWorkout: true),
        ]

        let cleanDelta = VitalsAnalysis.calibrationDeltaHR(from: cleanHR, restingHeartRate: resting, sessionStart: start)
        let spikedDelta = VitalsAnalysis.calibrationDeltaHR(from: spikedHR, restingHeartRate: resting, sessionStart: start)

        let cleanSessions = (0 ..< 3).map { i in
            MechanisticSessionModel.CalibrationSessionInput(
                startDate: start.addingTimeInterval(-Double(i * 4) * 86_400),
                doses: doses,
                tolerance: .naive,
                deltaHR: cleanDelta,
                sleepOnsetClockContinuousHour: truthSleep.onsetClockContinuousHour,
            )
        }
        let spikedSessions = (0 ..< 3).map { i in
            MechanisticSessionModel.CalibrationSessionInput(
                startDate: start.addingTimeInterval(-Double(i * 4) * 86_400),
                doses: doses,
                tolerance: .naive,
                deltaHR: spikedDelta,
                sleepOnsetClockContinuousHour: truthSleep.onsetClockContinuousHour,
            )
        }

        let cleanPost = try #require(MechanisticSessionModel.fitPersonalization(
            sessions: cleanSessions,
            pharmacology: pharma,
            bodyWeightKg: 70,
            wakeClockHour: 7.0,
            habitualBedClockHour: 23.0,
        ))
        let spikedPost = try #require(MechanisticSessionModel.fitPersonalization(
            sessions: spikedSessions,
            pharmacology: pharma,
            bodyWeightKg: 70,
            wakeClockHour: 7.0,
            habitualBedClockHour: 23.0,
        ))

        #expect(cleanPost.converged)
        #expect(cleanPost.usesHeartRate)
        #expect(cleanPost.usesSleep)
        #expect(!cleanPost.usesCheckIns)
        #expect(cleanPost.individual.etaCL < -0.10)
        #expect(spikedPost == cleanPost)

        // Empty HealthKit observations with no check-ins degrade cleanly to nil.
        let emptyPost = MechanisticSessionModel.fitPersonalization(
            sessions: [
                MechanisticSessionModel.CalibrationSessionInput(
                    startDate: start,
                    doses: doses,
                    tolerance: .naive,
                ),
            ],
            pharmacology: pharma,
            bodyWeightKg: 70,
        )
        #expect(emptyPost == nil)
    }

    @Test
    func `SessionDetailModel and EffectInsightsModel wire HealthKit calibration and invalidate cache on toggle`() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let targetStart = Date(timeIntervalSince1970: 1_709_000_000)

        var priorEntries: [DoseEntry] = []
        var hkMap: [UUID: HealthKitCalibrationObservation] = [:]

        for idx in 1 ... 3 {
            let sStart = targetStart.addingTimeInterval(-Double(idx * 2) * 86_400)
            let session = Session(startDate: sStart)
            let dose = DoseEntry(substance: "Amphetamine", amount: 30, unit: "mg", route: .oral, timestamp: sStart)
            dose.session = session
            context.insert(session)
            context.insert(dose)
            priorEntries.append(dose)
            hkMap[session.id] = HealthKitCalibrationObservation(
                deltaHR: [
                    PersonalPKUpdater.HeartRatePoint(hoursSinceStart: 2.0, deltaBpm: 24),
                    PersonalPKUpdater.HeartRatePoint(hoursSinceStart: 5.0, deltaBpm: 20),
                    PersonalPKUpdater.HeartRatePoint(hoursSinceStart: 9.0, deltaBpm: 14),
                ],
                sleepOnsetClockContinuousHour: 26.5,
            )
        }
        try context.save()

        let targetDose = DoseEntry(substance: "Amphetamine", amount: 30, unit: "mg", route: .oral, timestamp: targetStart)
        let targetDoses = SessionResolveModel.computeMechanisticDoses([targetDose], startDate: targetStart)

        try await PiruClub.$testingStanding.withValue(.member) {
            let detailModel = SessionDetailModel()
            // First run with HealthKit calibration off → uncalibrated.
            await detailModel.computeMechanistic(
                supported: true,
                doses: targetDoses,
                pharmacology: pharma,
                startDate: targetStart,
                signature: 601,
                historyEntries: priorEntries,
                historyNotes: [],
                bodyWeightKg: 70,
                useHealthKitCalibration: false,
            )
            let uncalibrated = try #require(detailModel.mechanisticResult)
            #expect(uncalibrated.personalization == nil)

            // Toggle HealthKit calibration on with the SAME signature → cache invalidates and HR + sleep calibrate the model.
            await detailModel.computeMechanistic(
                supported: true,
                doses: targetDoses,
                pharmacology: pharma,
                startDate: targetStart,
                signature: 601,
                historyEntries: priorEntries,
                historyNotes: [],
                bodyWeightKg: 70,
                useHealthKitCalibration: true,
                healthKitObservations: hkMap,
            )
            let calibrated = try #require(detailModel.mechanisticResult)
            let post = try #require(calibrated.personalization)
            #expect(post.converged)
            #expect(post.usesHeartRate)
            #expect(post.usesSleep)

            // Same toggle works on EffectInsightsModel without stale token reuse.
            let insights = EffectInsightsModel()
            let allEntries = priorEntries + [targetDose]
            await insights.load(
                entries: allEntries,
                notes: [],
                now: targetStart.addingTimeInterval(3_600),
                bodyWeightKg: 70,
                useHealthKitCalibration: false,
            )
            #expect(insights.snapshot?.personalization == nil)

            await insights.load(
                entries: allEntries,
                notes: [],
                now: targetStart.addingTimeInterval(3_600),
                bodyWeightKg: 70,
                useHealthKitCalibration: true,
                healthKitObservations: hkMap,
            )
            let insightsPost = try #require(insights.snapshot?.personalization)
            #expect(insightsPost.converged)
            #expect(insightsPost.usesHeartRate)
            #expect(insightsPost.usesSleep)
        }
    }

    @Test
    func `EffectInsightsEntitlement gates multi-day and calibration behind Piru Pro while Sleep Horizon stays free`() async throws {
        #expect(PiruClub.isOnSale)
        #expect(EffectInsightsEntitlement.enforcesGate)

        PiruClub.$testingStanding.withValue(.visitor) {
            #expect(EffectInsightsEntitlement.isUnlocked(.sleepHorizon))
            #expect(!EffectInsightsEntitlement.isUnlocked(.multiDayEffects))
            #expect(!EffectInsightsEntitlement.isUnlocked(.personalCalibration))
            #expect(!EffectInsightsEntitlement.isUnlocked(.healthKitCalibration))
        }

        for openStanding: PiruClub.Standing in [.member, .grace(daysLeft: 10), .open] {
            PiruClub.$testingStanding.withValue(openStanding) {
                for capability in EffectInsightsEntitlement.Capability.allCases {
                    #expect(EffectInsightsEntitlement.isUnlocked(capability))
                }
            }
        }

        // Visitors still receive population Sleep Horizon while personalization stays off.
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let start = Date(timeIntervalSince1970: 1_709_500_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: start)
        let model = SessionDetailModel()
        await PiruClub.$testingStanding.withValue(.visitor) {
            await model.computeMechanistic(
                supported: true,
                doses: doses,
                pharmacology: pharma,
                startDate: start,
                signature: 602,
                historyEntries: [],
                historyNotes: [],
                bodyWeightKg: 70,
                useHealthKitCalibration: true,
            )
        }
        let result = try #require(model.mechanisticResult)
        #expect(result.sleepHorizon != nil)
        #expect(result.personalization == nil)
    }

    // MARK: - Cancellation

    @Test
    func `A canceled task stops the session simulation and gets no result`() async {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let start = Date(timeIntervalSince1970: 1_706_000_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: start)

        let live = Task.detached { MechanisticSessionModel.compute(doses: doses, pharmacology: pharma, tMax: 16) != nil }
        #expect(await live.value)

        let canceled = Task.detached { () -> Bool in
            while !Task.isCancelled {
                await Task.yield()
            }
            return MechanisticSessionModel.compute(doses: doses, pharmacology: pharma, tMax: 16) == nil
        }
        canceled.cancel()
        #expect(await canceled.value)
    }

    @Test
    func `A live pass that starts again with the inputs it built from returns at once`() async throws {
        let pharma = await pharmacologyMap(for: ["Amphetamine"])
        let start = Date(timeIntervalSince1970: 1_706_000_000)
        let entry = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: start)
        let doses = SessionResolveModel.computeMechanisticDoses([entry], startDate: start)

        try await PiruClub.$testingStanding.withValue(.member) {
            let model = SessionDetailModel()
            func pass(signature: Int) async {
                await model.computeMechanistic(
                    supported: true, doses: doses, pharmacology: pharma, startDate: start,
                    signature: signature, bodyWeightKg: 70,
                    wakeClockHour: 7.0, habitualBedClockHour: 23.0,
                )
            }
            await pass(signature: 701)
            _ = try #require(model.mechanisticResult)

            // A result cleared behind the model's back stays cleared: the second pass built nothing.
            model.mechanisticResult = nil
            await pass(signature: 701)
            #expect(model.mechanisticResult == nil)

            await pass(signature: 702)
            #expect(model.mechanisticResult != nil)
        }
    }
}
