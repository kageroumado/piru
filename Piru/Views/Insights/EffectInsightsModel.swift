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
        let relevant = entries.filter {
            let timestamp = $0.timestamp
            return timestamp >= lookbackStart && timestamp <= windowEnd
        }
        let resolved = SessionResolveModel.resolvedMechanisticDoses(relevant)
        let doseInputs = resolved.map { $0.input(startDate: windowStart) }

        var pharmacology: [String: PharmacologyParameters] = [:]
        for d in doseInputs {
            let key = SubstanceModelDatabase.normalize(d.name)
            if pharmacology[key] == nil {
                pharmacology[key] = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: d.name)
            }
        }

        // Whether there is anything to show takes the week's own doses; the whole lookback is
        // converted for the engine with the simulation, off the main actor.
        let inWindowCount = MechanisticSessionModel.historicalDoses(
            from: doseInputs.filter { $0.hours >= -24.0 && $0.hours <= 168.0 },
            pharmacology: pharmacology,
        ).count
        guard inWindowCount > 0 else {
            snapshot = nil
            loaded = true
            lastToken = token
            return
        }

        let calibrationContext = SessionDetailModel.CalibrationBuildContext(
            bodyWeightKg: resolvedWeight,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
            useHealthKit: canUseHealthKit,
            healthKitObservations: healthKitObservations,
        )
        let calibrationInputs: [MechanisticSessionModel.CalibrationSessionInput] = if canPersonalize {
            await SessionDetailModel.buildCalibrationSessions(
                priorEntries: relevant,
                priorDoses: resolved,
                notes: notes,
                cutoffDate: nil,
                pharmacology: pharmacology,
                context: calibrationContext,
            )
        } else {
            []
        }
        guard !Task.isCancelled else { return }

        let built = await Task.detached { () -> Snapshot in
            let historical = MechanisticSessionModel.historicalDoses(from: doseInputs, pharmacology: pharmacology)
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
        hasher.combine(DoseLogService.shared.shownRevision)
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
}
