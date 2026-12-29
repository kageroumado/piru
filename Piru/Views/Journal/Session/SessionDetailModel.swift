import Foundation
import SwiftData
import SwiftUI

/// The session detail's async-loaded data — the substance color map, the Apple
/// Health vitals overlay, and the mechanistic simulation. Held in an `@Observable`
/// model (filled from the view's `.task`s) so a load lands on exactly the sections
/// that read it, and the view's own `@State` stays limited to edit/UI concerns.
@MainActor
@Observable
final class SessionDetailModel {
    /// The simulated mechanistic timeline — nil until computed or when the
    /// session contains nothing the engine models.
    var mechanisticResult: MechanisticSessionModel.Result?

    /// Apple Health vitals for this session's window (nil until fetched / when empty).
    var sessionVitals: SessionVitals?
    /// Per-dose heart-rate response, keyed by `DoseEntry.id`, for the row chips.
    var doseHR: [UUID: DoseHRResponse] = [:]
    /// Session-wide heart-rate summary for the Summary card.
    var hrSummary: HRSummary?

    /// Substance → color, rebuilt only when the color assignments change.
    var colorMap: [String: Color] = [:]
    /// Flips true once `colorMap` is first populated, so `resolvedColor` stops
    /// falling back to the per-call map build after the warm-up frame.
    var colorMapReady = false

    /// The other people in this session's shared experience; `nil` until
    /// read, empty when the session is not shared.
    var sharedParticipants: [SharedParticipant]?

    /// The same people as the session graph draws them when it shows
    /// everyone: built once per read, not per body pass.
    var sharedTimeline: [SharedTimelinePerson] = []

    /// The inputs of the last ``computeMechanistic`` pass that finished on the live journal. A
    /// pass that starts with the same ones returns at once: the screen's task can start again
    /// for a reason that leaves the answer as it is (the screen appearing again, a profile
    /// value written with the value it held).
    @ObservationIgnored private var builtMechanisticInputs: Int?

    /// Read the shared experience's other people, then again after every
    /// dose-log commit for as long as the screen is open.
    func followSharedExperience(_ experienceID: UUID?) async {
        guard let experienceID else {
            setParticipants([])
            return
        }
        let changes = DoseLogService.shared.changeStream()
        await setParticipants(SharedExperienceStore.shared.participants(for: experienceID))
        for await _ in changes {
            await setParticipants(SharedExperienceStore.shared.participants(for: experienceID))
        }
    }

    private func setParticipants(_ participants: [SharedParticipant]) {
        sharedParticipants = participants
        let timeline = participants.compactMap { participant -> SharedTimelinePerson? in
            guard let profile = ProfileDirectory.shared.profile(id: participant.id),
                  !participant.personStates.isEmpty || !participant.personMarkers.isEmpty
            else { return nil }
            return SharedTimelineMix.person(from: participant, name: profile.name, color: profile.color)
        }
        if timeline != sharedTimeline { sharedTimeline = timeline }
    }

    func loadColorMap(colors: [SubstanceColor]) {
        colorMap = Array(colors).colorMap
        colorMapReady = true
    }

    /// Fetch Health vitals for this session and derive the chart overlay, the
    /// per-dose row chips, and the summary — or clear them when disabled. Attempts
    /// the read unconditionally (iOS never reports read access); an empty result
    /// simply leaves everything nil, so nothing about vitals shows. Without `readsHealth` (a
    /// linked profile's session, the sharer's) everything clears.
    func loadVitals(session: Session, entries: [DoseEntry], windowEnd: Date, showSessionVitals: Bool, readsHealth: Bool) async {
        let start = session.startDate.addingTimeInterval(-VitalsAnalysis.baselineLookback)
        let end = windowEnd
        let fetched = readsHealth
            ? await fetchVitals(session: session, entries: entries, from: start, to: end, showSessionVitals: showSessionVitals)
            : .empty
        guard !Task.isCancelled else { return }

        sessionVitals = fetched.isEmpty ? nil : fetched
        doseHR = VitalsAnalysis.doseResponses(for: entries.map { Self.hrWindow(for: $0) }, in: fetched.heartRate)
        hrSummary = VitalsAnalysis.summary(
            from: session.startDate, to: end,
            heartRate: fetched.heartRate, restingHeartRate: fetched.restingHeartRate,
        )
    }

    /// One dose described for the heart-rate analysis. The window comes from the same
    /// duration profile the timeline curve draws, so a dose's response is read over the
    /// stretch the app already says its effects arrive in — an insufflated line over
    /// minutes, an oral tablet over hours — rather than one fixed 45 minutes for both.
    /// A substance with no modeled duration (or a form we decline to model) carries nils
    /// and falls back to the default window.
    private static func hrWindow(for entry: DoseEntry) -> HRDoseWindow {
        let state = ActiveSubstanceState.from(entry: entry, tint: .neutral)
        return HRDoseWindow(
            id: entry.id,
            at: entry.timestamp,
            substance: entry.substance,
            peakEndMinutes: state?.peakEndMinutes,
            comeUpEndMinutes: state?.comeupEndMinutes,
        )
    }

    private func fetchVitals(session: Session, entries: [DoseEntry], from start: Date, to end: Date, showSessionVitals: Bool) async -> SessionVitals {
        #if DEBUG
            // On-simulator visual verification without Health data. Never ships.
            if HealthKitVitals.usesFakeVitals {
                return DebugVitals.synthetic(doses: entries.map(\.timestamp), start: session.startDate, end: end)
            }
        #endif
        guard HealthKitVitals.shared.isOn(overlay: showSessionVitals) else { return .empty }
        // Pure read — authorization is requested only at the opt-in points (the
        // Apple Health onboarding step, the Apple Health settings screen, and the
        // discovery banner), never here. Presenting the HealthKit system sheet from
        // inside this already-presented session sheet is a double-presentation
        // conflict: the prompt flashes up and is instantly dismissed, so the
        // request never completes and re-fires on every open. Reading with no
        // access simply returns empty (iOS never reports read status), which
        // renders as nothing on the timeline.
        return await HealthKitVitals.shared.vitals(from: start, to: end)
    }

    /// Resolve + simulate the session off the main actor, memoized. Reconstructs strictly causal
    /// historical tolerance at `startDate`, pre-session (`t < 0`) dose carryover in `[-24 h, 0)`,
    /// multi-day reserve/wear carryover from `[-96 h, -24 h)`, and on-device EB-MAP calibration
    /// from prior check-ins and (when enabled) Apple Health heart rate and sleep onset.
    func computeMechanistic(
        supported: Bool,
        doses: [MechanisticSessionModel.DoseInput],
        pharmacology: [String: PharmacologyParameters],
        startDate: Date,
        signature: Int,
        historyEntries: [DoseEntry]? = nil,
        historyNotes: [SessionNote]? = nil,
        bodyWeightKg: Double? = nil,
        wakeClockHour: Double? = nil,
        habitualBedClockHour: Double? = nil,
        useHealthKitCalibration: Bool = false,
        healthKitObservations: [UUID: HealthKitCalibrationObservation]? = nil,
        profileStore: UserProfileStore = .shared,
    ) async {
        guard supported else {
            mechanisticResult = nil
            builtMechanisticInputs = nil
            return
        }

        let resolvedWake = wakeClockHour ?? profileStore.effectiveWakeClockHour
        let resolvedBed = habitualBedClockHour ?? profileStore.effectiveBedtimeClockHour
        let sleepProfile = SleepHorizon.Profile(
            sessionStart: startDate,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
        )
        let resolvedWeightKg = bodyWeightKg ?? profileStore.weightKg
        let canPersonalize = EffectInsightsEntitlement.isUnlocked(.personalCalibration)
        let canUseHealthKit = canPersonalize
            && (useHealthKitCalibration || healthKitObservations != nil)
            && EffectInsightsEntitlement.isUnlocked(.healthKitCalibration)

        // Only a pass over the live journal is remembered; one handed its history is a test's.
        let passInputs: Int? = if historyEntries == nil, historyNotes == nil, healthKitObservations == nil {
            Self.passInputs(
                signature: signature,
                startDate: startDate,
                sleepProfile: sleepProfile,
                weightKg: resolvedWeightKg,
                canPersonalize: canPersonalize,
                canUseHealthKit: canUseHealthKit,
            )
        } else {
            nil
        }
        if let passInputs, passInputs == builtMechanisticInputs { return }

        // Gather prior journal entries strictly before this session (never today's ToleranceStore,
        // and never doses from the current session or future sessions).
        let sourceContext = DoseLogEntries.shared.activeContext
            ?? ToleranceStore.shared.activeContainer?.mainContext
        let allEntries: [DoseEntry] = if let historyEntries {
            historyEntries
        } else if let sourceContext {
            DoseLogEntries.shared.entries(in: sourceContext)
        } else {
            []
        }

        let minSessionHour = min(0.0, doses.map(\.hours).min() ?? 0.0)
        let cutoffDate = startDate.addingTimeInterval(minSessionHour * 3_600 - 1.0)
        let lookbackStart = startDate.addingTimeInterval(-90.0 * 86_400)

        let priorEntries = allEntries.filter {
            let timestamp = $0.timestamp
            return timestamp >= lookbackStart && timestamp < cutoffDate
        }
        let priorResolved = SessionResolveModel.resolvedMechanisticDoses(priorEntries)
        let priorDoses = priorResolved.map { $0.input(startDate: startDate) }
        let preWindowDoses = priorDoses.filter { $0.hours >= -24.0 && $0.hours < 0.0 }

        var combinedPharmacology = pharmacology
        for dose in priorDoses {
            let key = SubstanceModelDatabase.normalize(dose.name)
            if combinedPharmacology[key] == nil {
                combinedPharmacology[key] = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: dose.name)
            }
        }

        // Gather prior sessions with check-ins (and, when enabled, Apple Health HR/sleep) for EB-MAP calibration.
        let allNotes: [SessionNote] = if !canPersonalize {
            []
        } else if let historyNotes {
            historyNotes
        } else if let sourceContext {
            Self.fetchRatedCheckIns(before: cutoffDate, in: sourceContext)
        } else {
            []
        }
        let calibrationContext = CalibrationBuildContext(
            bodyWeightKg: resolvedWeightKg,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
            useHealthKit: canUseHealthKit,
            healthKitObservations: healthKitObservations,
        )
        let calibrationSessions: [MechanisticSessionModel.CalibrationSessionInput] = if canPersonalize {
            await Self.buildCalibrationSessions(
                priorEntries: priorEntries,
                priorDoses: priorResolved,
                notes: allNotes,
                cutoffDate: cutoffDate,
                pharmacology: combinedPharmacology,
                context: calibrationContext,
            )
        } else {
            []
        }
        // Converted off the main actor, and only after the last model read above: a dose deleted
        // while the task is suspended traps when its route is read.
        let priorHistorical = await Self.historicalDoses(from: priorDoses, pharmacology: combinedPharmacology)
        guard !Task.isCancelled else { return }

        var hasher = Hasher()
        hasher.combine(signature)
        // The doses' pharmacology was resolved from these: a source reorder, a database update
        // or a custom-substance edit moves a dose's parameters without moving the session.
        hasher.combine(SubstanceStore.shared.dataSignature)
        hasher.combine(CustomSubstanceStore.shared.revision)
        hasher.combine(startDate)
        hasher.combine(sleepProfile)
        hasher.combine(resolvedWeightKg)
        hasher.combine(canPersonalize)
        hasher.combine(canUseHealthKit)
        hasher.combine(priorHistorical)
        hasher.combine(calibrationSessions)
        let cacheKey = hasher.finalize()

        if let cached = MechanisticModelCache.shared.cached(cacheKey) {
            mechanisticResult = cached
            builtMechanisticInputs = passInputs
            return
        }

        let result = await Self.simulate(SimulationInputs(
            doses: preWindowDoses + doses,
            history: priorHistorical,
            calibrationSessions: canPersonalize ? calibrationSessions : nil,
            pharmacology: combinedPharmacology,
            tMax: min(48, max(16, (doses.map(\.hours).max() ?? 0) + 16)),
            sleepProfile: sleepProfile,
            bodyWeightKg: resolvedWeightKg,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
        ))
        guard !Task.isCancelled else { return }
        if let result { MechanisticModelCache.shared.insert(cacheKey, result) }
        mechanisticResult = result
        builtMechanisticInputs = passInputs
    }

    /// What one simulation reads, gathered on the main actor.
    private nonisolated struct SimulationInputs: Sendable {
        let doses: [MechanisticSessionModel.DoseInput]
        let history: [EffectToleranceEngine.HistoricalDose]
        /// The prior sessions to fit the personal posterior on, or `nil` when the pass is
        /// not personalized.
        let calibrationSessions: [MechanisticSessionModel.CalibrationSessionInput]?
        let pharmacology: [String: PharmacologyParameters]
        let tMax: Double
        let sleepProfile: SleepHorizon.Profile
        let bodyWeightKg: Double?
        let wakeClockHour: Double
        let habitualBedClockHour: Double
    }

    /// The tolerance replay, the personal fit, the carryover and the session model, off the
    /// main actor. A superseded pass stops between its stages.
    @concurrent
    private nonisolated static func simulate(_ inputs: SimulationInputs) async -> MechanisticSessionModel.Result? {
        let tolerance = EffectToleranceEngine.replayTolerance(
            history: inputs.history,
            evalAtHours: 0.0,
            bodyWeightKg: inputs.bodyWeightKg,
        ).tolerance
        guard !Task.isCancelled else { return nil }
        let personal = inputs.calibrationSessions.flatMap { sessions in
            MechanisticSessionModel.fitPersonalization(
                sessions: sessions,
                pharmacology: inputs.pharmacology,
                bodyWeightKg: inputs.bodyWeightKg,
                wakeClockHour: inputs.wakeClockHour,
                habitualBedClockHour: inputs.habitualBedClockHour,
            )
        }
        let individual = personal?.individual ?? .population
        guard !Task.isCancelled else { return nil }
        let carryover = EffectToleranceEngine.reconstructPriorCarryover(
            history: inputs.history,
            individual: individual,
            bodyWeightKg: inputs.bodyWeightKg,
        )
        guard !Task.isCancelled else { return nil }
        return MechanisticSessionModel.compute(
            doses: inputs.doses,
            pharmacology: inputs.pharmacology,
            tMax: inputs.tMax,
            tolerance: tolerance,
            sleepProfile: inputs.sleepProfile,
            individual: individual,
            posteriorSD: personal?.posteriorSD,
            bodyWeightKg: inputs.bodyWeightKg,
            carryover: carryover,
            personalization: personal,
        )
    }

    /// Everything a live pass reads: the session's doses and start, the profile values the model
    /// takes, the entitlements, the journal's commits (which move with every dose and check-in
    /// before the session) and the substance data the doses were resolved from.
    private static func passInputs(
        signature: Int,
        startDate: Date,
        sleepProfile: SleepHorizon.Profile,
        weightKg: Double?,
        canPersonalize: Bool,
        canUseHealthKit: Bool,
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(signature)
        hasher.combine(startDate)
        hasher.combine(sleepProfile)
        hasher.combine(weightKg)
        hasher.combine(canPersonalize)
        hasher.combine(canUseHealthKit)
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(SubstanceStore.shared.dataSignature)
        hasher.combine(CustomSubstanceStore.shared.revision)
        return hasher.finalize()
    }

    /// ``MechanisticSessionModel/historicalDoses(from:pharmacology:)`` over a whole lookback of
    /// doses, off the main actor.
    @concurrent
    private nonisolated static func historicalDoses(
        from doses: [MechanisticSessionModel.DoseInput],
        pharmacology: [String: PharmacologyParameters],
    ) async -> [EffectToleranceEngine.HistoricalDose] {
        MechanisticSessionModel.historicalDoses(from: doses, pharmacology: pharmacology)
    }

    private static func fetchRatedCheckIns(before cutoffDate: Date, in context: ModelContext) -> [SessionNote] {
        let lowerBound = cutoffDate.addingTimeInterval(-90.0 * 86_400)
        let descriptor = FetchDescriptor<SessionNote>(
            predicate: #Predicate<SessionNote> {
                $0.timestamp >= lowerBound && $0.timestamp < cutoffDate && ($0.mood != nil || $0.energy != nil)
            },
            sortBy: [SortDescriptor(\.timestamp)],
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    struct CalibrationBuildContext {
        let bodyWeightKg: Double?
        let wakeClockHour: Double
        let habitualBedClockHour: Double
        let useHealthKit: Bool
        let healthKitObservations: [UUID: HealthKitCalibrationObservation]?
    }

    /// A prior session read out of its models: a calibration input short of the tolerance
    /// its history had built by its start.
    private nonisolated struct PreparedCalibrationSession: Sendable {
        let id: UUID
        let startDate: Date
        let doses: [MechanisticSessionModel.DoseInput]
        let checkIns: [MechanisticSessionModel.CheckInSnapshot]
        let windowHours: Double
    }

    /// Group prior check-in notes (and, when Apple Health calibration is active, recent prior
    /// modeled sessions) into `CalibrationSessionInput`s for Empirical Bayes MAP fitting. Keeps
    /// at most 8 recent sessions, which bounds the fit.
    ///
    /// A session screen passes the second before its own doses as `cutoffDate`: only notes and
    /// sessions before it count. Effect Insights has no session open and passes `nil`, with the
    /// doses of its week and lookback as the prior ones.
    ///
    /// `priorDoses` is `priorEntries` through ``SessionResolveModel/resolvedMechanisticDoses(_:)``.
    /// The notes, sessions and doses are read here, on the main actor; the tolerance replay of
    /// each session's whole earlier history runs off it.
    static func buildCalibrationSessions(
        priorEntries: [DoseEntry],
        priorDoses: [ResolvedMechanisticDose],
        notes: [SessionNote],
        cutoffDate: Date?,
        pharmacology: [String: PharmacologyParameters],
        context: CalibrationBuildContext,
    ) async -> [MechanisticSessionModel.CalibrationSessionInput] {
        let validNotes = notes.filter { note in
            if let cutoffDate, !(note.timestamp < cutoffDate) { return false }
            return note.kind != .summary && (note.mood != nil || note.energy != nil)
        }
        guard context.useHealthKit || validNotes.count >= 2 else { return [] }

        // A bucket keeps its session; the doses are read for the sessions selected below.
        var bySession: [UUID: (id: UUID, startDate: Date, notes: [SessionNote], session: Session)] = [:]
        for note in validNotes {
            guard let session = note.session else { continue }
            if let cutoffDate, !(session.startDate < cutoffDate) { continue }
            let id = session.id
            var bucket = bySession[id] ?? (id, session.startDate, [], session)
            bucket.notes.append(note)
            bySession[id] = bucket
        }

        if context.useHealthKit {
            for entry in priorEntries {
                guard let session = entry.session else { continue }
                if let cutoffDate, !(session.startDate < cutoffDate) { continue }
                let id = session.id
                if bySession[id] == nil {
                    bySession[id] = (id, session.startDate, [], session)
                }
            }
        }

        guard !bySession.isEmpty else { return [] }

        // Keep sessions with check-ins first, then fill up to 8 with most recent prior sessions.
        let withNotes = bySession.values.filter { !$0.notes.isEmpty }.sorted { $0.startDate > $1.startDate }
        let withoutNotes = bySession.values.filter(\.notes.isEmpty).sorted { $0.startDate > $1.startDate }
        let selected = Array((withNotes + withoutNotes).prefix(8)).sorted { $0.startDate < $1.startDate }

        let prepared: [PreparedCalibrationSession] = selected.compactMap { bucket in
            let sessionDoses = SessionResolveModel.computeMechanisticDoses(
                bucket.session.orderedDoses,
                startDate: bucket.startDate,
            )
            guard !MechanisticSessionModel.effectAgents(doses: sessionDoses, pharmacology: pharmacology).isEmpty else {
                return nil
            }
            let checkIns = bucket.notes.map { note in
                MechanisticSessionModel.CheckInSnapshot(
                    sessionStartDate: bucket.startDate,
                    timestamp: note.timestamp,
                    moodRating: note.mood,
                    energyRating: note.energy,
                    heartRateBpm: note.heartRate,
                    prompted: note.kind == .checkIn,
                )
            }
            let lastHour = sessionDoses.map(\.hours).max() ?? 0.0
            let windowHours = min(24.0, max(12.0, lastHour + 12.0))
            return PreparedCalibrationSession(
                id: bucket.id,
                startDate: bucket.startDate,
                doses: sessionDoses,
                checkIns: checkIns,
                windowHours: windowHours,
            )
        }

        guard !prepared.isEmpty else { return [] }

        let hkMap: [UUID: HealthKitCalibrationObservation] = if let healthKitObservations = context.healthKitObservations {
            healthKitObservations
        } else if context.useHealthKit {
            await HealthKitVitals.shared.calibrationObservations(
                for: prepared.map { ($0.id, $0.startDate, $0.windowHours) },
                wakeClockHour: context.wakeClockHour,
                habitualBedClockHour: context.habitualBedClockHour,
            )
        } else {
            [:]
        }

        return await calibrationInputs(
            prepared: prepared,
            observations: hkMap,
            priorDoses: priorDoses,
            pharmacology: pharmacology,
            bodyWeightKg: context.bodyWeightKg,
        )
    }

    /// Each prepared session that has a check-in or an Apple Health observation, with the
    /// tolerance replayed from the doses logged more than a second before it starts. Arithmetic
    /// over values, run off the main actor. A canceled task stops between sessions; its caller
    /// drops the build.
    @concurrent
    private nonisolated static func calibrationInputs(
        prepared: [PreparedCalibrationSession],
        observations: [UUID: HealthKitCalibrationObservation],
        priorDoses: [ResolvedMechanisticDose],
        pharmacology: [String: PharmacologyParameters],
        bodyWeightKg: Double?,
    ) async -> [MechanisticSessionModel.CalibrationSessionInput] {
        var inputs: [MechanisticSessionModel.CalibrationSessionInput] = []
        for item in prepared {
            guard !Task.isCancelled else { break }
            let obs = observations[item.id] ?? .empty
            guard !item.checkIns.isEmpty || !obs.isEmpty else { continue }
            let earlierCutoff = item.startDate.addingTimeInterval(-1.0)
            let earlierDoses = priorDoses
                .filter { $0.timestamp < earlierCutoff }
                .map { $0.input(startDate: item.startDate) }
            let earlierHist = MechanisticSessionModel.historicalDoses(from: earlierDoses, pharmacology: pharmacology)
            let tol = EffectToleranceEngine.replayTolerance(
                history: earlierHist,
                evalAtHours: 0.0,
                bodyWeightKg: bodyWeightKg,
            ).tolerance
            inputs.append(MechanisticSessionModel.CalibrationSessionInput(
                startDate: item.startDate,
                doses: item.doses,
                tolerance: tol,
                checkIns: item.checkIns,
                deltaHR: obs.deltaHR,
                sleepOnsetClockContinuousHour: obs.sleepOnsetClockContinuousHour,
            ))
        }
        return inputs
    }
}

#if DEBUG
    /// Synthetic vitals for on-simulator visual verification, gated behind the
    /// `-piruFakeVitals` launch argument. Never compiled into release builds. HR
    /// rises after each dose (stimulant/alcohol tachycardia) with a little wobble,
    /// plus a couple of blood-pressure spot checks. The doses' responses add up to a
    /// drive that saturates, so a session of twenty doses still peaks in a human
    /// range (~110 bpm) rather than summing one rise per dose.
    enum DebugVitals {
        /// Resting rate the series starts from, and the most the doses can add to it.
        static let restingBpm: Double = 64
        static let maximumRiseBpm: Double = 46

        /// Heart rate for a summed dose `drive` (one dose at its peak is 1).
        static func bpm(drive: Double) -> Double {
            restingBpm + maximumRiseBpm * (1 - exp(-max(0, drive) / 2.5))
        }

        static func synthetic(doses: [Date], start: Date, end: Date) -> SessionVitals {
            let totalMinutes = end.timeIntervalSince(start) / 60
            guard totalMinutes > 0 else { return .empty }

            func smoothstep(_ x: Double) -> Double {
                let c = max(0, min(1, x))
                return c * c * (3 - 2 * c)
            }
            func bump(_ t: Double, at t0: Double, rise: Double, fall: Double) -> Double {
                guard t >= t0 else { return 0 }
                let x = t - t0
                return x < rise ? smoothstep(x / rise) : exp(-(x - rise) / fall)
            }

            let doseMinutes = doses.map { $0.timeIntervalSince(start) / 60 }
            // A workout landing inside the first dose's response window — where it would be
            // read as that dose's response if it weren't set aside, which is the thing to look at.
            let workout = doses.first.map { first -> (start: Double, end: Double) in
                let at = first.timeIntervalSince(start) / 60 + 25
                return (start: at, end: at + 35)
            }
            var heartRate: [HeartRateSample] = []
            var minute = -VitalsAnalysis.baselineLookback / 60
            var index = 0
            while minute <= totalMinutes {
                let drive = doseMinutes.reduce(0) { $0 + bump(minute, at: $1, rise: 30, fall: 160) }
                var bpm = Self.bpm(drive: drive) - min(8, 0.01 * max(0, minute))
                bpm += 2.4 * sin(Double(index) * 1.7) + 1.6 * sin(Double(index) * 0.9)
                let running = workout.map { minute >= $0.start && minute <= $0.end } ?? false
                if running { bpm += 52 }
                heartRate.append(HeartRateSample(
                    date: start.addingTimeInterval(minute * 60), bpm: bpm, isWorkout: running,
                ))
                minute += 5
                index += 1
            }

            var bloodPressure: [BloodPressureReading] = []
            if let first = doseMinutes.first {
                bloodPressure.append(BloodPressureReading(date: start.addingTimeInterval((first + 8) * 60), systolic: 118, diastolic: 76))
            }
            if totalMinutes > 90 {
                bloodPressure.append(BloodPressureReading(date: start.addingTimeInterval(totalMinutes * 0.5 * 60), systolic: 129, diastolic: 83))
            }
            return SessionVitals(heartRate: heartRate, bloodPressure: bloodPressure, restingHeartRate: 62)
        }
    }
#endif
