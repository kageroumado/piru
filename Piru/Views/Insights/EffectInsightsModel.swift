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
    }

    private(set) var snapshot: Snapshot?
    private(set) var loaded = false
    @ObservationIgnored private var lastToken: Int?

    func load(
        entries: [DoseEntry],
        notes: [SessionNote],
        now: Date = .now,
        bodyWeightKg: Double? = nil,
    ) async {
        let resolvedWeight = bodyWeightKg ?? UserProfileStore.shared.weightKg
        let token = computeToken(entries: entries, notes: notes, weightKg: resolvedWeight)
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

        let calibrationInputs = Self.buildCalibrationInputs(
            entries: relevant,
            notes: notes,
            pharmacology: pharmacology,
            bodyWeightKg: resolvedWeight,
        )

        let built = await Task.detached { () -> Snapshot in
            let personal = MechanisticSessionModel.fitPersonalization(
                sessions: calibrationInputs,
                pharmacology: pharmacology,
                bodyWeightKg: resolvedWeight,
            )
            let multi = EffectToleranceEngine.simulateMultiDay(
                history: historical,
                windowDays: 7,
                dt: 1.0 / 60.0,
                sampleStride: 15,
                wakeClockHour: 7.0,
                habitualBedClockHour: 23.0,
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

    private func computeToken(entries: [DoseEntry], notes: [SessionNote], weightKg: Double?) -> Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.revision)
        hasher.combine(entries.count)
        hasher.combine(notes.count)
        hasher.combine(weightKg)
        return hasher.finalize()
    }

    private static func buildCalibrationInputs(
        entries: [DoseEntry],
        notes: [SessionNote],
        pharmacology: [String: PharmacologyParameters],
        bodyWeightKg: Double?,
    ) -> [MechanisticSessionModel.CalibrationSessionInput] {
        let validNotes = notes.filter { $0.kind != .summary && ($0.mood != nil || $0.energy != nil) }
        guard validNotes.count >= 2 else { return [] }

        var bySession: [UUID: (startDate: Date, notes: [SessionNote], entries: [DoseEntry])] = [:]
        for note in validNotes {
            guard let session = note.session else { continue }
            var bucket = bySession[session.id] ?? (session.startDate, [], session.orderedDoses)
            bucket.notes.append(note)
            bySession[session.id] = bucket
        }

        let recent = bySession.values.sorted { $0.startDate > $1.startDate }.prefix(8).reversed()
        return recent.compactMap { bucket in
            let sessionDoses = SessionResolveModel.computeMechanisticDoses(bucket.entries, startDate: bucket.startDate)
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
            guard !checkIns.isEmpty else { return nil }
            let earlier = entries.filter { $0.timestamp < bucket.startDate.addingTimeInterval(-1.0) }
            let earlierInputs = SessionResolveModel.computeMechanisticDoses(earlier, startDate: bucket.startDate)
            let earlierHist = MechanisticSessionModel.historicalDoses(from: earlierInputs, pharmacology: pharmacology)
            let tol = EffectToleranceEngine.replayTolerance(
                history: earlierHist,
                evalAtHours: 0.0,
                bodyWeightKg: bodyWeightKg,
            ).tolerance
            return MechanisticSessionModel.CalibrationSessionInput(
                startDate: bucket.startDate,
                doses: sessionDoses,
                tolerance: tol,
                checkIns: checkIns,
            )
        }
    }
}
