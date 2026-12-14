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

    /// Resolve + simulate the session off the main actor, memoized. Connects `ToleranceStore`
    /// slow layers (`sAdaptive + sDeep`, never `sAcute`) and builds a `SleepHorizon.Profile`
    /// anchored to `startDate`.
    func computeMechanistic(
        supported: Bool,
        doses: [MechanisticSessionModel.DoseInput],
        pharmacology: [String: PharmacologyParameters],
        startDate: Date,
        signature: Int,
    ) async {
        guard supported else {
            mechanisticResult = nil
            return
        }
        let tolerance = MechanisticSessionModel.toleranceInput(from: ToleranceStore.shared.states)
        let sleepProfile = SleepHorizon.Profile(sessionStart: startDate)
        var hasher = Hasher()
        hasher.combine(signature)
        hasher.combine(tolerance)
        hasher.combine(sleepProfile)
        let cacheKey = hasher.finalize()

        if let cached = MechanisticModelCache.shared.cached(cacheKey) {
            mechanisticResult = cached
            return
        }
        let last = doses.map(\.hours).max() ?? 0
        let tMax = min(48, max(16, last + 16))
        let result = await Task.detached {
            MechanisticSessionModel.compute(
                doses: doses,
                pharmacology: pharmacology,
                tMax: tMax,
                tolerance: tolerance,
                sleepProfile: sleepProfile,
            )
        }.value
        guard !Task.isCancelled else { return }
        if let result { MechanisticModelCache.shared.insert(cacheKey, result) }
        mechanisticResult = result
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
