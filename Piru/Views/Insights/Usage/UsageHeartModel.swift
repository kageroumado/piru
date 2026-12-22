import Foundation
import Observation

/// Loads Heart rate after a dose: the one Usage statistic that reads Apple
/// Health, so it is loaded apart from the journal's own pass and only while
/// its section is shown and Health is on.
///
/// Heart rate is read once for the latest ``UsageAnalytics/heartDays`` days of
/// the range, then each cluster of doses is read against the samples around
/// it off the main actor.
@Observable @MainActor
final class UsageHeartModel {
    /// A row per substance with enough clean readings, most readings first.
    /// Empty until a load finds some.
    private(set) var rows: [UsageHeartRow] = []
    /// The days the readings come from.
    private(set) var days = 0

    @ObservationIgnored private var loadedKey: Int?

    /// Reads heart rate around the doses of `entries` (newest first) that fall
    /// in `bounds`. `rowIndices` maps a dose to its substance row on the Usage
    /// screen; `key` covers everything the result depends on, so a repeat
    /// call with the same key reads nothing.
    func load(
        entries: [DoseEntry], rowIndices: [UUID: Int], bounds: ClosedRange<Date>,
        isOn: Bool, key: Int,
    ) async {
        guard key != loadedKey else { return }
        guard isOn else {
            loadedKey = key
            if !rows.isEmpty { rows = [] }
            return
        }
        let ceiling = Double(UsageAnalytics.heartDays) * 86_400
        let start = max(bounds.lowerBound, bounds.upperBound.addingTimeInterval(-ceiling))
        let end = bounds.upperBound

        var doses: [(window: HRDoseWindow, substanceIndex: Int)] = []
        var substances: [String: Substance?] = [:]
        for (position, entry) in entries.enumerated() {
            let at = entry.timestamp
            if at < start { break }
            guard at <= end, let row = rowIndices[entry.id] else { continue }
            let key = entry.substance.lowercased()
            let substance: Substance?
            if let cached = substances[key] {
                substance = cached
            } else {
                substance = SubstanceLibrary.lookup(entry.substance)
                substances[key] = substance
            }
            let state = ActiveSubstanceState.from(entry: entry, substance: substance, tint: .neutral)
            doses.append((
                HRDoseWindow(
                    id: entry.id, at: at, substance: entry.substance,
                    peakEndMinutes: state?.peakEndMinutes, comeUpEndMinutes: state?.comeupEndMinutes,
                ),
                row,
            ))
            if position % 200 == 199 {
                await Task.yield()
                if Task.isCancelled { return }
            }
        }
        guard !doses.isEmpty else {
            loadedKey = key
            if !rows.isEmpty { rows = [] }
            return
        }

        let samples = await heartRate(around: doses.map(\.window.at), from: start, to: end)
        if Task.isCancelled { return }
        let windows = doses
        let loaded = await Task.detached(priority: .utility) {
            UsageAnalytics.heartRows(UsageAnalytics.heartReadings(doses: windows, samples: samples))
        }.value
        if Task.isCancelled { return }
        loadedKey = key
        days = max(1, Int((end.timeIntervalSince(start) / 86_400).rounded()))
        rows = loaded
    }

    private func heartRate(around doses: [Date], from start: Date, to end: Date) async -> [HeartRateSample] {
        #if DEBUG
            if HealthKitVitals.usesFakeVitals {
                return Self.syntheticHeartRate(around: doses)
            }
        #endif
        return await HealthKitVitals.shared.vitals(
            from: start.addingTimeInterval(-VitalsAnalysis.baselineLookback),
            to: end.addingTimeInterval(VitalsAnalysis.maximumWindow),
        ).heartRate
    }

    #if DEBUG
        /// `-piruFakeVitals`: the session screen's synthetic series, made per
        /// cluster of doses so a long range stays a few thousand samples.
        private static func syntheticHeartRate(around doses: [Date]) -> [HeartRateSample] {
            let ordered = doses.sorted()
            var samples: [HeartRateSample] = []
            var cluster: [Date] = []
            func flush() {
                guard let first = cluster.first, let last = cluster.last else { return }
                samples += DebugVitals.synthetic(
                    doses: cluster, start: first, end: last.addingTimeInterval(VitalsAnalysis.maximumWindow),
                ).heartRate
                cluster = []
            }
            for dose in ordered {
                if let last = cluster.last,
                   dose.timeIntervalSince(last) > Double(UsageAnalytics.heartClusterGapHours) * 3_600 {
                    flush()
                }
                cluster.append(dose)
            }
            flush()
            return samples.sorted { $0.date < $1.date }
        }
    #endif
}
