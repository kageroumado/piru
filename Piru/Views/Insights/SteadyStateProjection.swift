import Charts
import SwiftData
import SwiftUI

// MARK: - Card

struct SteadyStateProjectionCard: View {
    let projection: SteadyStateProjection

    private var result: SteadyStateModel.Result {
        projection.result
    }
    /// Whether the substance meaningfully accumulates, or clears between doses.
    private var accumulates: Bool {
        result.accumulationRatio >= 1.15
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            header
            chart
            stats
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .themeCard()
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            LegendDot(color: projection.color, size: .large)
            Text(projection.displayName)
                .substanceTitle()
            Spacer()
            Text("\(projection.medianDose.doseFormatted) \(projection.unit.unitDisplay(for: projection.medianDose)) · \(cadenceText)")
                .captionSecondary()
        }
    }

    /// Use whole-hour ticks until the curve spans four full days.
    private var chart: some View {
        let useHours = result.totalMinutes < 4 * 1_440
        let scale = useHours ? 60.0 : 1_440.0
        let span = result.totalMinutes / scale
        let ticks = Array(stride(from: 0.0, through: span, by: max(1, ceil(span / 4))))
        return Chart {
            ForEach(Array(result.curve.enumerated()), id: \.offset) { _, point in
                AreaMark(
                    x: .value("Time", point.minutes / scale),
                    y: .value("Body content", point.amount),
                )
                .foregroundStyle(projection.color.opacity(Theme.Opacity.tintActive))
                LineMark(
                    x: .value("Time", point.minutes / scale),
                    y: .value("Body content", point.amount),
                )
                .foregroundStyle(projection.color)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            RuleMark(y: .value("Plateau", result.averageAmount))
                .foregroundStyle(projection.color.opacity(Theme.Opacity.dimmed))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            // Where the log stands today: on a settled schedule, the modeled amount
            // now across the plateau; on a younger one still dosed, how far along the climb it is.
            if accumulates, projection.isSettled {
                RuleMark(y: .value("Now", projection.currentAmount))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .annotation(position: .top, alignment: .leading, spacing: Spacing.xxs) {
                        Text("Now \(projection.currentAmount.doseFormatted) \(projection.unit.unitDisplay(for: projection.currentAmount))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
            } else if accumulates, projection.isOngoing {
                RuleMark(x: .value("Now", projection.elapsedMinutes / scale))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .annotation(position: .top, alignment: .center, spacing: Spacing.xxs) {
                        Text("Now")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
            }
        }
        .frame(height: 130)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.muted))
                AxisValueLabel().font(.caption2)
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.muted))
                AxisValueLabel {
                    if let tick = value.as(Double.self) {
                        if useHours {
                            Text("\(Int(tick))h").font(.caption2)
                        } else {
                            Text("\(Int(tick))d").font(.caption2)
                        }
                    }
                }
            }
        }
        .accessibilityLabel(Text("Accumulation curve for \(projection.displayName)"))
        .accessibilityValue(Text(summary))
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: 0) {
            stat("Plateau", "\(result.averageAmount.doseFormatted) \(projection.unit.unitDisplay(for: result.averageAmount))")
            stat("Peak", "\(result.peakAmount.doseFormatted) \(projection.unit.unitDisplay(for: result.peakAmount))")
            if accumulates {
                stat("Buildup", "\(result.accumulationRatio.formatted(.number.precision(.fractionLength(1))))×")
                if projection.isSettled {
                    stat("Reached", settledText)
                } else {
                    stat("Reaches", daysToSteadyText)
                }
            } else {
                stat("Between doses", clearsText)
            }
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
            Text(value)
                .sectionLabel()
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Copy

    private var cadenceText: String {
        let hours = projection.intervalHours
        if abs(hours - 24) < 3 { return String(localized: "about daily") }
        if hours >= 44, hours <= 52 { return String(localized: "about every 2 days") }
        if hours >= 156, hours <= 180 { return String(localized: "about weekly") }
        if hours < 36 { return String(localized: "every ~\(Int(hours.rounded())) h") }
        return String(localized: "every ~\((hours / 24).formatted(.number.precision(.fractionLength(0 ... 1)))) days")
    }

    private var daysToSteadyText: String {
        let days = projection.daysToSteady
        if days < 1 { return String(localized: "<1 day") }
        return String(localized: "~\(Int(days.rounded())) days")
    }

    /// The plateau was reached by this date at the latest: the log's cadence starts
    /// no later than its first dose in the lookback window.
    private var settledText: String {
        let date = projection.settledBy.formatted(.dateTime.month(.abbreviated).day())
        return String(localized: "by \(date)")
    }

    private var clearsText: String {
        String(localized: "clears, no buildup")
    }

    private var summary: String {
        let plateau = "\(result.averageAmount.doseFormatted) \(projection.unit.unitDisplay(for: result.averageAmount))"
        if accumulates {
            let ratio = result.accumulationRatio.formatted(.number.precision(.fractionLength(1)))
            if projection.isSettled {
                let now = "\(projection.currentAmount.doseFormatted) \(projection.unit.unitDisplay(for: projection.currentAmount))"
                return String(localized: "Plateaus around \(plateau), \(ratio)× one dose, reached \(settledText); now \(now)")
            }
            return String(localized: "Plateaus around \(plateau), \(ratio)× one dose, reached in \(daysToSteadyText)")
        }
        return String(localized: "Clears between doses; each peaks around \(plateau)")
    }
}

// MARK: - Data

struct SteadyStateProjection: Identifiable {
    let id: String
    let displayName: String
    let color: Color
    let unit: String
    /// Median logged dose (in `unit`) and scheduled or inferred hours between doses.
    let medianDose: Double
    let intervalHours: Double
    let result: SteadyStateModel.Result
    /// The first logged dose in the current run of the schedule.
    let firstDose: Date
    /// Minutes from ``firstDose`` to the moment the projection was built.
    let elapsedMinutes: Double
    /// Whether the schedule is still being kept: the last dose is no more than two
    /// dosing intervals old.
    let isOngoing: Bool
    /// The modeled amount in the body when the projection was built, in `unit`: the
    /// In Your Body card's figure for this substance (``ActiveSubstance/totalRemaining``).
    let currentAmount: Double

    /// Days to ~95% of steady state.
    var daysToSteady: Double {
        result.time95 / 1_440
    }

    /// Whether the logged schedule has reached ~95% of its plateau and is still being
    /// kept, so the plateau holds now. A schedule that stopped before or after that point
    /// reads as a projection.
    var isSettled: Bool {
        isOngoing && elapsedMinutes >= result.time95
    }

    /// The latest date the plateau was reached by, counting from ``firstDose``.
    var settledBy: Date {
        firstDose.addingTimeInterval(result.time95 * 60)
    }
}

// MARK: - Builder

enum SteadyStateProjectionBuilder {
    /// Window over which cadence is inferred — recent enough that a schedule the
    /// user has since abandoned doesn't project a phantom plateau.
    private static let lookbackDays: Double = 120
    /// Minimum doses before a cadence is trustworthy, and the interval CV above
    /// which a schedule is too irregular to project.
    private static let minimumDoses = 5
    private static let maximumIntervalCV = 0.25
    private static let minimumSpan: TimeInterval = 3 * 86_400
    /// A cadence outside human dosing rhythm (hours) is noise, not a schedule.
    /// Runs up to 16 days (384 h) to cover weekly (168 h) and biweekly (336 h)
    /// GLP-1 and depot regimens with realistic day-of-week jitter.
    private static let intervalBounds = 3.0 ... 384.0
    /// A schedule whose last dose is older than this many dosing intervals has stopped.
    private static let ongoingIntervals = 2.0

    private struct Group {
        let representative: DoseEntry
        var name: String
        var route: RouteOfAdministration
        var unit: String
        /// The group's first dose; every later one is expressed in its unit.
        var unitOf: DoseQuantity
        var amounts: [Double] = []
        var timestamps: [Date] = []
    }

    /// `active` is ``ActiveSubstanceCalculator/compute(from:colorMap:now:)`` over the same
    /// entries at `now`, when the caller already holds it; each projection's ``SteadyStateProjection/currentAmount``
    /// is read from it.
    @MainActor
    static func compute(
        entries: [DoseEntry], colorMap: [String: Color], active: [ActiveSubstance]? = nil, dailyItems: [DailyDoseItem] = [], now: Date = .now,
    ) -> [SteadyStateProjection] {
        let cutoff = now.addingTimeInterval(-lookbackDays * 86_400)
        let active = active ?? ActiveSubstanceCalculator.compute(from: entries, colorMap: colorMap, now: now)

        var groups: [String: Group] = [:]
        var substanceCache: [String: Substance?] = [:]
        func lookup(_ name: String) -> Substance? {
            let key = name.lowercased()
            if let hit = substanceCache[key] { return hit }
            let result = SubstanceLibrary.lookup(name)
            substanceCache[key] = result
            return result
        }

        for entry in entries where entry.timestamp >= cutoff && entry.timestamp <= now {
            if entry.route.isLocalOnly { continue }
            let substance = lookup(entry.substance)
            guard let dose = substance?.quantity(of: entry) ?? entry.quantity else { continue }
            if !entry.hasModeledRelease { continue }
            let name = substance?.name ?? entry.substance
            let key = name.lowercased()
            if var group = groups[key] {
                guard entry.route == group.route, let amount = dose.value(inUnitOf: group.unitOf) else { continue }
                group.amounts.append(amount)
                group.timestamps.append(entry.timestamp)
                groups[key] = group
            } else {
                groups[key] = Group(
                    representative: entry, name: name, route: entry.route, unit: entry.unit, unitOf: dose,
                    amounts: [entry.amount], timestamps: [entry.timestamp],
                )
            }
        }

        var out: [SteadyStateProjection] = []
        for group in groups.values {
            let entry = group.representative
            let uid = entry.substanceUID ?? SubstanceStore.shared.substanceUID(forNameOrAlias: entry.substance)
            guard DepotLevels.analyte(forSubstanceUID: uid) == nil else { continue }
            let matches = dailyItems.filter { AdherenceCalculator.entryMatches(entry: entry, item: $0) }
            let scheduled = matches.first { !$0.isAsNeeded && $0.startDate <= now }
            guard matches.isEmpty || scheduled != nil else { continue }
            guard let projection = build(
                group, scheduled: scheduled, colorMap: colorMap, substance: lookup(group.name), active: active, now: now,
            ) else { continue }
            out.append(projection)
        }
        // Most-accumulating first — the buildup is the headline.
        return out.sorted { $0.result.accumulationRatio > $1.result.accumulationRatio }
    }

    @MainActor
    private static func build(
        _ group: Group, scheduled: DailyDoseItem?, colorMap: [String: Color], substance: Substance?, active: [ActiveSubstance], now: Date,
    ) -> SteadyStateProjection? {
        let sorted = group.timestamps.sorted()
        guard let lastDose = sorted.last else { return nil }
        let firstDose: Date
        let medianDose: Double
        let intervalHours: Double
        if let scheduled {
            guard let hours = scheduledHours(scheduled, now: now) else { return nil }
            intervalHours = hours
            // A gap longer than the ongoing window starts a fresh run of the schedule.
            let start = Calendar.current.startOfDay(for: scheduled.startDate)
            guard lastDose >= start else { return nil }
            var first = lastDose
            for date in sorted.dropLast().reversed() {
                guard date >= start, first.timeIntervalSince(date) <= ongoingIntervals * hours * 3_600 else { break }
                first = date
            }
            firstDose = first
            let amounts = zip(group.timestamps, group.amounts).compactMap { $0 >= first ? $1 : nil }
            guard let dose = median(amounts), dose > 0 else { return nil }
            medianDose = dose
        } else {
            guard sorted.count >= minimumDoses, let first = sorted.first, lastDose.timeIntervalSince(first) >= minimumSpan,
                  let dose = median(group.amounts), dose > 0 else { return nil }
            firstDose = first
            medianDose = dose
            let intervals = zip(sorted, sorted.dropFirst()).map { $1.timeIntervalSince($0) / 3_600 }
            guard let hours = median(intervals), intervalBounds.contains(hours),
                  let cv = coefficientOfVariation(intervals), cv < maximumIntervalCV else { return nil }
            intervalHours = hours
        }

        guard let params = PKResolver.params(substance: substance, route: group.route),
              let result = SteadyStateModel.compute(
                  dose: medianDose, halfLifeMinutes: params.halfLifeMinutes,
                  intervalMinutes: intervalHours * 60, ke: params.ke, ka: params.ka,
              )
        else { return nil }

        // The Estimated Active card's own figure, with each dose's product, meal and
        // formulation, so the two print one number.
        let currentAmount = active
            .first { $0.name == group.name && $0.unitOf.family == group.unitOf.family }
            .flatMap { $0.unitOf.with(value: $0.totalRemaining).value(inUnitOf: group.unitOf) } ?? 0

        return SteadyStateProjection(
            id: group.name.lowercased(),
            displayName: CustomSubstanceStore.shared.displayName(for: group.name, fallback: substance?.displayTitle),
            color: SubstancePalette.color(for: group.name, colorMap: colorMap),
            unit: group.unit,
            medianDose: medianDose,
            intervalHours: intervalHours,
            result: result,
            firstDose: firstDose,
            elapsedMinutes: now.timeIntervalSince(firstDose) / 60,
            isOngoing: now.timeIntervalSince(lastDose) <= ongoingIntervals * intervalHours * 3_600,
            currentAmount: currentAmount,
        )
    }

    /// The fixed-interval model uses the mean spacing of a repeating calendar schedule.
    private static func scheduledHours(_ item: DailyDoseItem, now: Date) -> Double? {
        if let hours = item.intervalHours, hours > 0 { return Double(hours) }
        let slots = Double(max(1, item.reminderTimesMinutes.count))
        switch item.frequency {
        case .daily: return 24 / slots
        case .specificDays:
            let days = Set(item.frequencyDays).count
            guard days > 0 else { return nil }
            return 7 * 24 / (Double(days) * slots)
        case .monthly:
            guard let days = Calendar.current.range(of: .day, in: .month, for: now)?.count else { return nil }
            return Double(days * 24) / slots
        default: return item.effectiveIntervalSeconds.map { $0 / 3_600 / slots }
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    private static func coefficientOfVariation(_ values: [Double]) -> Double? {
        guard values.count >= 2 else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return nil }
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return variance.squareRoot() / mean
    }
}
