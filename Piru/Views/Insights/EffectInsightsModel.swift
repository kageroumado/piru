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

    struct DailyCount: Sendable {
        let date: Date
        let count: Int
    }

    private(set) var dailyCounts: [DailyCount]?
    private(set) var emptyLog = false
    private(set) var snapshot: Snapshot?
    private(set) var loaded = false
    @ObservationIgnored private var lastToken: Int?

    private static let historyDuration: TimeInterval = 90 * 86_400

    func load(context: ModelContext, useHealthKitCalibration: Bool) async {
        let now = Date.now
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -6, to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return }
        let cutoff = start.addingTimeInterval(-Self.historyDuration)
        let carryoverStart = start.addingTimeInterval(-86_400)
        let order = [SortDescriptor(\DoseEntry.timestamp, order: .reverse)]
        var recent = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= carryoverStart && $0.timestamp <= end },
            sortBy: order,
        )
        recent.relationshipKeyPathsForPrefetching = [\.session]
        var entries = (try? context.fetch(recent)) ?? []
        emptyLog = entries.isEmpty && (try? context.fetchCount(FetchDescriptor<DoseEntry>())) == 0
        guard !entries.isEmpty else {
            snapshot = nil
            lastToken = nil
            dailyCounts = nil
            loaded = true
            return
        }

        let counts = Dictionary(grouping: entries, by: { calendar.startOfDay(for: $0.timestamp) })
        dailyCounts = (0 ..< 7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return DailyCount(date: date, count: counts[date]?.count ?? 0)
        }
        await Task.yield()
        guard !Task.isCancelled else { return }

        var history = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= cutoff && $0.timestamp < carryoverStart },
            sortBy: order,
        )
        history.relationshipKeyPathsForPrefetching = [\.session]
        entries += (try? context.fetch(history)) ?? []
        let notes = FetchDescriptor<SessionNote>(predicate: #Predicate { $0.mood != nil || $0.energy != nil })
        await load(
            entries: entries, notes: (try? context.fetch(notes)) ?? [], now: now,
            useHealthKitCalibration: useHealthKitCalibration,
        )
    }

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

        let calibrationContext = SessionDetailModel.CalibrationBuildContext(
            bodyWeightKg: resolvedWeight,
            wakeClockHour: resolvedWake,
            habitualBedClockHour: resolvedBed,
            useHealthKit: canUseHealthKit,
            healthKitObservations: healthKitObservations,
        )
        let token = computeToken(
            day: Calendar.current.startOfDay(for: now), entries: entries, notes: notes,
            canPersonalize: canPersonalize, context: calibrationContext,
        )
        if lastToken == token, loaded { return }

        loaded = false
        snapshot = nil
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        guard let windowStart = cal.date(byAdding: .day, value: -6, to: todayStart),
              let windowEnd = cal.date(byAdding: .day, value: 7, to: windowStart)
        else {
            snapshot = nil
            loaded = true
            return
        }

        let lookbackStart = windowStart.addingTimeInterval(-Self.historyDuration)
        var relevant: [DoseEntry] = []
        for (index, entry) in entries.enumerated() {
            if index.isMultiple(of: 128) {
                await Task.yield()
                guard !Task.isCancelled else { return }
            }
            let timestamp = entry.timestamp
            guard timestamp >= lookbackStart, timestamp <= windowEnd else { continue }
            relevant.append(entry)
        }

        await SubstanceStore.shared.ensureAllLoaded()
        guard !Task.isCancelled else { return }
        let resolved = SessionResolveModel.resolvedMechanisticDoses(relevant)
        let names = await Self.distinctNames(resolved)
        guard !Task.isCancelled else { return }
        let batch = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: Array(names.values))
        guard !Task.isCancelled else { return }
        let pharmacology = names.compactMapValues { batch[$0] }
        let historical = await Self.history(resolved, start: windowStart, pharmacology: pharmacology)
        guard !Task.isCancelled else { return }
        let inWindowCount = historical.count { $0.hours >= -24 && $0.hours <= 168 }
        guard inWindowCount > 0 else {
            snapshot = nil
            loaded = true
            lastToken = token
            return
        }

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

        let built = await Self.simulate(
            historical: historical, pharmacology: pharmacology, calibrationInputs: calibrationInputs,
            resolvedWeight: resolvedWeight, resolvedWake: resolvedWake, resolvedBed: resolvedBed,
            window: DateInterval(start: windowStart, end: windowEnd), inWindowCount: inWindowCount,
        )
        guard !Task.isCancelled else { return }
        snapshot = built
        loaded = true
        lastToken = token
    }

    @concurrent
    private nonisolated static func distinctNames(_ doses: [ResolvedMechanisticDose]) async -> [String: String] {
        var names: [String: String] = [:]
        var seen: Set<String> = []
        for dose in doses where seen.insert(dose.name).inserted {
            let key = SubstanceModelDatabase.normalize(dose.name)
            if names[key] == nil { names[key] = dose.name }
        }
        return names
    }

    @concurrent
    private nonisolated static func history(
        _ resolved: [ResolvedMechanisticDose], start: Date, pharmacology: [String: PharmacologyParameters],
    ) async -> [EffectToleranceEngine.HistoricalDose] {
        MechanisticSessionModel.historicalDoses(from: resolved.map { $0.input(startDate: start) }, pharmacology: pharmacology)
    }

    @concurrent
    private nonisolated static func simulate(
        historical: [EffectToleranceEngine.HistoricalDose], pharmacology: [String: PharmacologyParameters],
        calibrationInputs: [MechanisticSessionModel.CalibrationSessionInput],
        resolvedWeight: Double?, resolvedWake: Double, resolvedBed: Double,
        window: DateInterval, inWindowCount: Int,
    ) async -> Snapshot? {
        let personal = !calibrationInputs.isEmpty
            ? MechanisticSessionModel.fitPersonalization(
                sessions: calibrationInputs,
                pharmacology: pharmacology,
                bodyWeightKg: resolvedWeight,
                wakeClockHour: resolvedWake,
                habitualBedClockHour: resolvedBed,
            )
            : nil
        guard !Task.isCancelled else { return nil }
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
                date: window.start.addingTimeInterval(tl.t[i] * 3_600),
                mood: tl.eu[i],
                focus: tl.drive[i],
                body: tl.body[i],
                sDAT: i < multi.sDATSeries.count ? multi.sDATSeries[i] : 1.0,
            ))
        }
        let dayRows = multi.days.map { summary in
            DayRow(
                id: summary.day,
                date: window.start.addingTimeInterval(Double(summary.day - 1) * 86_400),
                summary: summary,
            )
        }
        return Snapshot(
            windowStart: window.start,
            windowEnd: window.end,
            points: pts,
            days: dayRows,
            modeledDoseCount: inWindowCount,
            personalization: personal,
        )
    }

    private func computeToken(
        day: Date,
        entries: [DoseEntry],
        notes: [SessionNote],
        canPersonalize: Bool,
        context: SessionDetailModel.CalibrationBuildContext,
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(day)
        hasher.combine(entries.count)
        hasher.combine(notes.count)
        hasher.combine(context.bodyWeightKg)
        hasher.combine(context.wakeClockHour)
        hasher.combine(context.habitualBedClockHour)
        hasher.combine(canPersonalize)
        hasher.combine(context.useHealthKit)
        hasher.combine(context.healthKitObservations)
        return hasher.finalize()
    }
}
