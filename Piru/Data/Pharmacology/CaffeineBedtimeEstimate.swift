import Foundation

/// Modeled caffeine remaining at the user's next bedtime, clearance milestones
/// (<50 mg and <25 mg), and elimination timeline points through bedtime + 6 h,
/// driven by the bundled database's resolved Caffeine half-life and kinetics.
nonisolated struct CaffeineBedtimeEstimate: Equatable, Sendable {
    /// One resolved caffeine intake in milligrams with its one-compartment kinetics.
    struct Dose: Equatable, Sendable {
        let amountMg: Double
        let timestamp: Date
        let kinetics: DoseKinetics
    }

    /// One sampled point on the bedtime elimination timeline.
    struct CurvePoint: Identifiable, Equatable, Sendable {
        let id: Int
        let date: Date
        let remainingMg: Double
    }

    /// Commonly cited thresholds where residual caffeine becomes mild (<50 mg) or minimal (<25 mg).
    static let lowThresholdMg: Double = 50
    static let minimalThresholdMg: Double = 25
    /// Floor below which residual caffeine is treated as cleared rather than active.
    static let activeFloorMg: Double = 1.0
    /// Hours plotted past the user's bedtime so overnight clearance remains visible.
    static let postBedtimeHorizonHours: Double = 6.0

    let now: Date
    let bedtime: Date
    let bedtimeMinutes: Int
    let halfLifeMinutes: Double
    /// Total caffeine logged on `now`'s calendar day up to `now` (mg).
    let todayIntakeMg: Double
    /// Modeled caffeine still in the body at `now` (mg).
    let currentRemainingMg: Double
    /// Modeled caffeine still in the body at `bedtime` (mg).
    let remainingAtBedtimeMg: Double
    /// `remainingAtBedtimeMg` as a percentage (`0...100`) of today's intake
    /// (falling back to contributing active intake when only pre-midnight doses remain).
    let percentRemainingAtBedtime: Double
    /// True when `currentRemainingMg` is already at or below 50 mg at `now`.
    let isAlreadyBelow50Mg: Bool
    /// Projected time after `now` when remaining caffeine crosses 50 mg (`nil` if already below).
    let timeBelow50Mg: Date?
    /// True when `currentRemainingMg` is already at or below 25 mg at `now`.
    let isAlreadyBelow25Mg: Bool
    /// Projected time after `now` when remaining caffeine crosses 25 mg (`nil` if already below).
    let timeBelow25Mg: Date?
    /// Sampled remaining-mg points spanning from the chart start through `bedtime + 6 h`.
    let curvePoints: [CurvePoint]

    /// Compute the next occurrence of `bedtimeMinutes` strictly after `now`
    /// (handling both evening bedtimes like 23:00 and post-midnight bedtimes like 01:00).
    static func nextBedtime(
        after now: Date,
        bedtimeMinutes: Int,
        calendar: Calendar = .current,
    ) -> Date {
        let clamped = ((bedtimeMinutes % 1_440) + 1_440) % 1_440
        let hour = clamped / 60
        let minute = clamped % 60
        let startOfDay = calendar.startOfDay(for: now)
        let todayCandidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: startOfDay)
            ?? startOfDay.addingTimeInterval(Double(clamped) * 60)
        if todayCandidate > now {
            return todayCandidate
        }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return todayCandidate.addingTimeInterval(86_400)
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: tomorrow)
            ?? tomorrow.addingTimeInterval(Double(clamped) * 60)
    }

    /// Format minutes from midnight (`0...1439`) as a locale-aware clock time (e.g. `"11:00 PM"` or `"23:00"`).
    static func formatClockMinutes(_ minutes: Int, calendar: Calendar = .current) -> String {
        let clamped = ((minutes % 1_440) + 1_440) % 1_440
        let base = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        let date = calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: base)
            ?? base.addingTimeInterval(Double(clamped) * 60)
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Pure computation over pre-resolved caffeine doses. Returns `nil` when no
    /// active caffeine remains at `now` (`< activeFloorMg`) or `halfLifeMinutes <= 0`.
    static func compute(
        doses: [Dose],
        halfLifeMinutes: Double,
        bedtimeMinutes: Int,
        now: Date,
        calendar: Calendar = .current,
    ) -> CaffeineBedtimeEstimate? {
        guard halfLifeMinutes > 0 else { return nil }
        let valid = doses.filter { $0.amountMg > 0 && $0.timestamp <= now }
        guard !valid.isEmpty else { return nil }

        func remainingMg(at date: Date) -> Double {
            valid.reduce(0) { sum, dose in
                let elapsed = date.timeIntervalSince(dose.timestamp) / 60
                guard elapsed >= 0 else { return sum }
                return sum + dose.amountMg * dose.kinetics.fractionRemaining(at: elapsed)
            }
        }

        let currentMg = remainingMg(at: now)
        guard currentMg >= activeFloorMg else { return nil }

        let bedtime = nextBedtime(after: now, bedtimeMinutes: bedtimeMinutes, calendar: calendar)
        let bedtimeMg = remainingMg(at: bedtime)

        let todayDoses = valid.filter { calendar.isDate($0.timestamp, inSameDayAs: now) }
        let todayIntake = todayDoses.reduce(0) { $0 + $1.amountMg }
        let contributingIntake = valid.reduce(0) { sum, dose in
            let elapsed = now.timeIntervalSince(dose.timestamp) / 60
            return dose.kinetics.fractionRemaining(at: elapsed) > 0.03 ? sum + dose.amountMg : sum
        }
        let denominator = todayIntake > 0 ? todayIntake : max(contributingIntake, currentMg)
        let percentAtBedtime = denominator > 0
            ? min(100, max(0, (bedtimeMg / denominator) * 100))
            : 0

        let alreadyBelow50 = currentMg <= lowThresholdMg
        let below50 = alreadyBelow50 ? nil : timeUntilRemaining(atOrBelow: lowThresholdMg, from: now, evaluate: remainingMg)
        let alreadyBelow25 = currentMg <= minimalThresholdMg
        let below25 = alreadyBelow25 ? nil : timeUntilRemaining(atOrBelow: minimalThresholdMg, from: now, evaluate: remainingMg)

        let horizonEnd = bedtime.addingTimeInterval(postBedtimeHorizonHours * 3_600)
        let earliestToday = todayDoses.map(\.timestamp).min()
        let maxLookbackStart = now.addingTimeInterval(-12 * 3_600)
        let curveStart = min(now, max(maxLookbackStart, earliestToday ?? now))
        let points = sampleCurve(from: curveStart, to: horizonEnd, anchors: [now, bedtime], evaluate: remainingMg)

        return CaffeineBedtimeEstimate(
            now: now,
            bedtime: bedtime,
            bedtimeMinutes: ((bedtimeMinutes % 1_440) + 1_440) % 1_440,
            halfLifeMinutes: halfLifeMinutes,
            todayIntakeMg: todayIntake,
            currentRemainingMg: currentMg,
            remainingAtBedtimeMg: bedtimeMg,
            percentRemainingAtBedtime: percentAtBedtime,
            isAlreadyBelow50Mg: alreadyBelow50,
            timeBelow50Mg: below50,
            isAlreadyBelow25Mg: alreadyBelow25,
            timeBelow25Mg: below25,
            curvePoints: points,
        )
    }

    /// Resolve Caffeine doses from `entries` using the bundled database's Caffeine PK
    /// (`PKResolver.halfLifeMinutes` + `PKResolver.kinetics`). Returns `nil` when the
    /// user has no active caffeine at `now`.
    @MainActor
    static func from(
        entries: [DoseEntry],
        bedtimeMinutes: Int = UserProfileStore.shared.effectiveBedtimeMinutes,
        now: Date = DebugClock.now,
        calendar: Calendar = .current,
    ) -> CaffeineBedtimeEstimate? {
        guard let caffeine = SubstanceLibrary.lookup("Caffeine"),
              let halfLife = PKResolver.halfLifeMinutes(substance: caffeine),
              halfLife > 0
        else { return nil }

        let lookbackCutoff = now.addingTimeInterval(-72 * 3_600)
        var resolvedDoses: [Dose] = []
        for entry in entries where entry.timestamp <= now && entry.timestamp >= lookbackCutoff {
            guard !entry.route.isLocalOnly, !entry.isUnknownDose else { continue }
            let resolved = SubstanceLibrary.lookup(entry.substance)
            let canonical = resolved?.name ?? entry.substance
            guard canonical.caseInsensitiveCompare("Caffeine") == .orderedSame else { continue }
            guard let quantity = (resolved ?? caffeine).quantity(of: entry) ?? entry.quantity,
                  let amountMg = quantity.milligrams,
                  amountMg > 0
            else { continue }
            let kinetics = PKResolver.kinetics(
                for: entry.releaseFields,
                substance: resolved ?? caffeine,
                halfLifeMinutes: halfLife,
                isDepot: false,
            )
            resolvedDoses.append(Dose(amountMg: amountMg, timestamp: entry.timestamp, kinetics: kinetics))
        }

        return compute(
            doses: resolvedDoses,
            halfLifeMinutes: halfLife,
            bedtimeMinutes: bedtimeMinutes,
            now: now,
            calendar: calendar,
        )
    }

    // MARK: - Private helpers

    /// Monotone bisection for the first date after `start` where `evaluate(date) <= target`.
    private static func timeUntilRemaining(
        atOrBelow target: Double,
        from start: Date,
        evaluate: (Date) -> Double,
    ) -> Date? {
        guard evaluate(start) > target else { return start }
        let maxSeconds: TimeInterval = 72 * 3_600
        var lo: TimeInterval = 0
        var hi: TimeInterval = 3_600
        while evaluate(start.addingTimeInterval(hi)) > target {
            lo = hi
            hi *= 2
            if hi > maxSeconds {
                if evaluate(start.addingTimeInterval(maxSeconds)) > target {
                    return nil
                }
                hi = maxSeconds
                break
            }
        }
        for _ in 0 ..< 48 where hi - lo > 30 {
            let mid = (lo + hi) / 2
            if evaluate(start.addingTimeInterval(mid)) > target {
                lo = mid
            } else {
                hi = mid
            }
        }
        return start.addingTimeInterval(hi)
    }

    private static func sampleCurve(
        from start: Date,
        to end: Date,
        anchors: [Date],
        evaluate: (Date) -> Double,
    ) -> [CurvePoint] {
        let span = max(60, end.timeIntervalSince(start))
        let steps = 60
        var dates: [Date] = []
        dates.reserveCapacity(steps + 1 + anchors.count)
        for i in 0 ... steps {
            dates.append(start.addingTimeInterval(Double(i) / Double(steps) * span))
        }
        for anchor in anchors where anchor >= start && anchor <= end {
            dates.append(anchor)
        }
        dates.sort()

        // Collapse timestamps within 30 s so anchor insertions don't create duplicate x points.
        var merged: [Date] = []
        merged.reserveCapacity(dates.count)
        for d in dates {
            if let last = merged.last, d.timeIntervalSince(last) < 30 {
                // Keep exact anchor timestamp over grid sample when very close.
                if anchors.contains(where: { abs($0.timeIntervalSince(d)) < 1 }) {
                    merged[merged.count - 1] = d
                }
            } else {
                merged.append(d)
            }
        }

        return merged.enumerated().map { index, date in
            CurvePoint(id: index, date: date, remainingMg: max(0, evaluate(date)))
        }
    }
}
