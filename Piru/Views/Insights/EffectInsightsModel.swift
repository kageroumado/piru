import Foundation
import SwiftData
import SwiftUI

/// Drives the 7-day rolling multi-day Effect Insights screen using ``EffectToleranceEngine/simulateMultiDay``
/// across all 63 v3.2 CNS substances with causal 3-hour rolling tolerance, carryover warm-up,
/// nightly Sleep Horizon drift, and optional EB-MAP check-in calibration.
@Observable
@MainActor
final class EffectInsightsModel {
    struct ChartPoint: Identifiable, Sendable {
        let id: Int
        let date: Date
        let mood: Double
        let focus: Double
        let body: Double
        let sDAT: Double
    }

    struct DayRow: Identifiable, Sendable {
        let id: Int
        let date: Date
        let summary: EffectToleranceEngine.MultiDaySummary
    }

    struct Snapshot: Sendable {
        let windowStart: Date
        let windowEnd: Date
        let points: [ChartPoint]
        let days: [DayRow]
        let modeledDoseCount: Int
        let personalization: PersonalPKUpdater.Posterior?

        /// Calibrated personal baseline offset for Mood (`0` when uncalibrated).
        var moodBaseline: Double {
            personalization?.individual.etaMoodBase ?? 0
        }

        /// Calibrated personal baseline offset for Focus (`0` when uncalibrated).
        var focusBaseline: Double {
            personalization?.individual.etaFocusBase ?? 0
        }
    }

    private(set) var snapshot: Snapshot?
    private(set) var loaded = false
    @ObservationIgnored private var lastToken: Int?

    func load(
        entries: [DoseEntry],
        notes: [SessionNote],
        now: Date = .now,
        bodyWeightKg: Double? = nil,
        wakeClockHour: Double? = nil,
        habitualBedClockHour: Double? = nil,
        useHealthKitCalibration: Bool? = nil,
        healthKitObservations: [UUID: HealthKitCalibrationObservation]? = nil,
        profileStore: UserProfileStore = .shared,
    ) async {
        let resolvedWeight = bodyWeightKg ?? profileStore.weightKg
        let resolvedWake = wakeClockHour ?? profileStore.effectiveWakeClockHour
        let resolvedBed = habitualBedClockHour ?? profileStore.effectiveBedtimeClockHour
        let canPersonalize = EffectInsightsEntitlement.isUnlocked(.personalCalibration)
        let defaultHealthOn = HealthKitVitals.shared.isOn(
            overlay: HealthKitVitals.settingsStore?.bool(forKey: HealthKitVitals.overlayKey) ?? false,
        )
        let canUseHealthKit = canPersonalize
            && ((useHealthKitCalibration ?? defaultHealthOn) || healthKitObservations != nil)
            && EffectInsightsEntitlement.isUnlocked(.healthKitCalibration)

        let token = computeToken(
            entries: entries,
            notes: notes,
            weightKg: resolvedWeight,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
            canPersonalize: canPersonalize,
            useHealthKit: canUseHealthKit,
            healthKitObservations: healthKitObservations,
        )
        if lastToken == token, loaded { return }

        await SubstanceStore.shared.ensureAllLoaded()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        guard let windowStart = cal.date(byAdding: .day, value: -6, to: todayStart),
              let windowEnd = cal.date(byAdding: .day, value: 7, to: windowStart)
        else {
            snapshot = nil
            loaded = true
            return
        }

        let lookbackStart = windowStart.addingTimeInterval(-90.0 * 86_400)
        let relevant = entries.filter { $0.timestamp >= lookbackStart && $0.timestamp <= windowEnd }
        let doseInputs = SessionResolveModel.computeMechanisticDoses(relevant, startDate: windowStart)

        var pharmacology: [String: PharmacologyParameters] = [:]
        for d in doseInputs {
            let key = SubstanceModelDatabase.normalize(d.name)
            if pharmacology[key] == nil {
                pharmacology[key] = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: d.name)
            }
        }

        let historical = MechanisticSessionModel.historicalDoses(from: doseInputs, pharmacology: pharmacology)
        let inWindowCount = historical.count(where: { $0.hours >= -24.0 && $0.hours <= 168.0 })
        guard inWindowCount > 0 else {
            snapshot = nil
            loaded = true
            lastToken = token
            return
        }

        let calibrationContext = CalibrationBuildContext(
            bodyWeightKg: resolvedWeight,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
            useHealthKit: canUseHealthKit,
            healthKitObservations: healthKitObservations,
        )
        let calibrationInputs: [MechanisticSessionModel.CalibrationSessionInput] = if canPersonalize {
            await Self.buildCalibrationInputs(
                entries: relevant,
                notes: notes,
                pharmacology: pharmacology,
                context: calibrationContext,
            )
        } else {
            []
        }
        guard !Task.isCancelled else { return }

        let built = await Task.detached { () -> Snapshot in
            let personal = canPersonalize
                ? MechanisticSessionModel.fitPersonalization(
                    sessions: calibrationInputs,
                    pharmacology: pharmacology,
                    bodyWeightKg: resolvedWeight,
                    wakeClockHour: resolvedWake,
                    habitualBedClockHour: resolvedBed,
                )
                : nil
            let multi = EffectToleranceEngine.simulateMultiDay(
                history: historical,
                windowDays: 7,
                dt: 1.0 / 60.0,
                sampleStride: 15,
                wakeClockHour: resolvedWake,
                habitualBedClockHour: resolvedBed,
                windowStartClockHour: 0.0,
                individual: personal?.individual ?? .population,
                bodyWeightKg: resolvedWeight,
            )
            let tl = multi.timeline
            var pts: [ChartPoint] = []
            pts.reserveCapacity(tl.t.count)
            for i in 0 ..< tl.t.count {
                pts.append(ChartPoint(
                    id: i,
                    date: windowStart.addingTimeInterval(tl.t[i] * 3_600),
                    mood: tl.eu[i],
                    focus: tl.drive[i],
                    body: tl.body[i],
                    sDAT: i < multi.sDATSeries.count ? multi.sDATSeries[i] : 1.0,
                ))
            }
            let dayRows = multi.days.map { summary in
                DayRow(
                    id: summary.day,
                    date: windowStart.addingTimeInterval(Double(summary.day - 1) * 86_400),
                    summary: summary,
                )
            }
            return Snapshot(
                windowStart: windowStart,
                windowEnd: windowEnd,
                points: pts,
                days: dayRows,
                modeledDoseCount: inWindowCount,
                personalization: personal,
            )
        }.value

        guard !Task.isCancelled else { return }
        snapshot = built
        loaded = true
        lastToken = token
    }

    private func computeToken(
        entries: [DoseEntry],
        notes: [SessionNote],
        weightKg: Double?,
        wakeClockHour: Double,
        habitualBedClockHour: Double,
        canPersonalize: Bool,
        useHealthKit: Bool,
        healthKitObservations: [UUID: HealthKitCalibrationObservation]?,
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.revision)
        hasher.combine(entries.count)
        hasher.combine(notes.count)
        hasher.combine(weightKg)
        hasher.combine(wakeClockHour)
        hasher.combine(habitualBedClockHour)
        hasher.combine(canPersonalize)
        hasher.combine(useHealthKit)
        hasher.combine(healthKitObservations)
        return hasher.finalize()
    }

    private struct CalibrationBuildContext {
        let bodyWeightKg: Double?
        let wakeClockHour: Double
        let habitualBedClockHour: Double
        let useHealthKit: Bool
        let healthKitObservations: [UUID: HealthKitCalibrationObservation]?
    }

    private static func buildCalibrationInputs(
        entries: [DoseEntry],
        notes: [SessionNote],
        pharmacology: [String: PharmacologyParameters],
        context: CalibrationBuildContext,
    ) async -> [MechanisticSessionModel.CalibrationSessionInput] {
        let validNotes = notes.filter { $0.kind != .summary && ($0.mood != nil || $0.energy != nil) }
        guard context.useHealthKit || validNotes.count >= 2 else { return [] }

        var bySession: [UUID: (id: UUID, startDate: Date, notes: [SessionNote], entries: [DoseEntry])] = [:]
        for note in validNotes {
            guard let session = note.session else { continue }
            var bucket = bySession[session.id] ?? (session.id, session.startDate, [], session.orderedDoses)
            bucket.notes.append(note)
            bySession[session.id] = bucket
        }

        if context.useHealthKit {
            for entry in entries {
                guard let session = entry.session else { continue }
                if bySession[session.id] == nil {
                    bySession[session.id] = (session.id, session.startDate, [], session.orderedDoses)
                }
            }
        }

        guard !bySession.isEmpty else { return [] }

        let withNotes = bySession.values.filter { !$0.notes.isEmpty }.sorted { $0.startDate > $1.startDate }
        let withoutNotes = bySession.values.filter(\.notes.isEmpty).sorted { $0.startDate > $1.startDate }
        let selected = Array((withNotes + withoutNotes).prefix(8)).sorted { $0.startDate < $1.startDate }

        let prepared: [(
            id: UUID,
            startDate: Date,
            doses: [MechanisticSessionModel.DoseInput],
            checkIns: [MechanisticSessionModel.CheckInSnapshot],
            windowHours: Double,
        )] = selected.compactMap { bucket in
            let sessionDoses = SessionResolveModel.computeMechanisticDoses(bucket.entries, startDate: bucket.startDate)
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
            return (bucket.id, bucket.startDate, sessionDoses, checkIns, windowHours)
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

        return prepared.compactMap { item in
            let obs = hkMap[item.id] ?? .empty
            guard !item.checkIns.isEmpty || !obs.isEmpty else { return nil }
            let earlier = entries.filter { $0.timestamp < item.startDate.addingTimeInterval(-1.0) }
            let earlierInputs = SessionResolveModel.computeMechanisticDoses(earlier, startDate: item.startDate)
            let earlierHist = MechanisticSessionModel.historicalDoses(from: earlierInputs, pharmacology: pharmacology)
            let tol = EffectToleranceEngine.replayTolerance(
                history: earlierHist,
                evalAtHours: 0.0,
                bodyWeightKg: context.bodyWeightKg,
            ).tolerance
            return MechanisticSessionModel.CalibrationSessionInput(
                startDate: item.startDate,
                doses: item.doses,
                tolerance: tol,
                checkIns: item.checkIns,
                deltaHR: obs.deltaHR,
                sleepOnsetClockContinuousHour: obs.sleepOnsetClockContinuousHour,
            )
        }
    }
}
