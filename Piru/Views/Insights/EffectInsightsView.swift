import Charts
import SwiftData
import SwiftUI

/// Insights → 7-Day Effects: rolling 3-axis Mood / Focus / Body curves with causal tolerance
/// replay, nightly Sleep Horizon drift, and optional check-in calibration.
struct EffectInsightsView: View {
    @Environment(\.modelContext) private var modelContext
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query(filter: #Predicate<SessionNote> { $0.mood != nil || $0.energy != nil })
    private var checkInNotes: [SessionNote]

    @State private var model = EffectInsightsModel()
    @State private var selectedLens: EffectLens = .mood
    @State private var selectedDate: Date?
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                if allEntries.isEmpty {
                    emptyView(
                        "No Logged Entries",
                        "Log CNS substances to see 7-day rolling Mood, Focus, Body, and Sleep Horizon estimates.",
                    )
                } else if !model.loaded {
                    ProgressView().padding(.top, 60)
                } else if let snapshot = model.snapshot {
                    EffectInsightsChartCard(
                        snapshot: snapshot,
                        selectedLens: $selectedLens,
                        selectedDate: $selectedDate,
                    )
                    EffectInsightsDailyCard(days: snapshot.days)
                    EffectInsightsFooter(personalization: snapshot.personalization)
                } else {
                    emptyView(
                        "Nothing Modeled This Week",
                        "None of the entries logged over the last 7 days map to a modeled CNS pharmacology profile.",
                    )
                }
            }
            .padding()
            .padding(.bottom, 40)
        }
        .skinBackdrop()
        .task(id: refreshToken) {
            guard EffectInsightsEntitlement.isUnlocked(.multiDayEffects) else { return }
            await model.load(
                entries: allEntries,
                notes: checkInNotes,
                useHealthKitCalibration: HealthKitVitals.shared.isOn(overlay: showSessionVitals),
            )
        }
    }

    private var refreshToken: Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.revision)
        hasher.combine(checkInNotes.count)
        hasher.combine(UserProfileStore.shared.weightKg)
        hasher.combine(UserProfileStore.shared.effectiveWakeMinutes)
        hasher.combine(UserProfileStore.shared.effectiveBedtimeMinutes)
        hasher.combine(showSessionVitals)
        return hasher.finalize()
    }

    private func emptyView(_ title: LocalizedStringKey, _ description: LocalizedStringKey) -> some View {
        ContentUnavailableView(title, systemImage: "chart.line.uptrend.xyaxis", description: Text(description))
            .padding(.top, 40)
    }
}

// MARK: - 7-day 3-axis chart card

private struct EffectInsightsChartCard: View {
    let snapshot: EffectInsightsModel.Snapshot
    @Binding var selectedLens: EffectLens
    @Binding var selectedDate: Date?

    var body: some View {
        UsageSectionCard(title: Text("Last 7 Days"), subtitle: "Rolling tolerance and carryover") {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Picker("Axis", selection: $selectedLens) {
                    ForEach(EffectLens.mechanisticBase) { lens in
                        Text(lens.label).tag(lens)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: selectedLens) { selectedDate = nil }

                EffectInsightsAxisChart(
                    points: snapshot.points,
                    lens: selectedLens,
                    domain: snapshot.windowStart ... snapshot.windowEnd,
                    selectedDate: $selectedDate,
                )

                if let selectedDate, let nearest = nearestPoint(to: selectedDate) {
                    EffectInsightsScrubBar(point: nearest, lens: selectedLens)
                }
            }
        }
    }

    private func nearestPoint(to date: Date) -> EffectInsightsModel.ChartPoint? {
        snapshot.points.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
    }
}

private struct EffectInsightsAxisChart: View {
    let points: [EffectInsightsModel.ChartPoint]
    let lens: EffectLens
    let domain: ClosedRange<Date>
    @Binding var selectedDate: Date?

    private func yValue(of pt: EffectInsightsModel.ChartPoint) -> Double {
        switch lens {
        case .mood: pt.mood
        case .focus: pt.focus
        case .body: pt.body
        case .timeline: 0
        }
    }

    private var yDomain: ClosedRange<Double> {
        if lens == .body { return 0 ... 100 }
        let vals = points.map(yValue)
        let anchor = lens.referenceScale
        let hi = max(anchor.hi, vals.max() ?? anchor.hi) * 1.06
        let minVal = vals.min() ?? 0
        let lo = minVal < -0.04 ? min(anchor.lo, minVal) * 1.08 : (minVal < -0.005 ? min(-0.08, minVal * 2.0) : 0.0)
        return lo ... hi
    }

    var body: some View {
        Chart {
            if lens.isSigned {
                RuleMark(y: .value("Baseline", 0))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.muted))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(points) { pt in
                LineMark(
                    x: .value("Time", pt.date),
                    y: .value("Level", yValue(of: pt)),
                )
                .foregroundStyle(lens.color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
            if let selectedDate {
                RuleMark(x: .value("Selected", selectedDate))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.muted))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(height: 190)
        .chartXSelection(value: $selectedDate)
        .chartXScale(domain: domain)
        .chartYScale(domain: yDomain)
        .chartYAxis {
            if lens == .body {
                AxisMarks(position: .leading, values: [0, 35, 65, 100]) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                    AxisValueLabel {
                        if let pct = val.as(Double.self) {
                            Text("\(Int(pct))%").font(.caption2).monospacedDigit()
                        }
                    }
                }
            } else {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.weekday(.abbreviated)).font(.caption2)
                    }
                }
            }
        }
        .accessibilityLabel(Text(lens.label))
    }
}

private struct EffectInsightsScrubBar: View {
    let point: EffectInsightsModel.ChartPoint
    let lens: EffectLens

    private var value: Double {
        switch lens {
        case .mood: point.mood
        case .focus: point.focus
        case .body: point.body
        case .timeline: 0
        }
    }

    var body: some View {
        HStack {
            Text(point.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryLabel)
            Spacer()
            if lens == .body {
                Text("\(Text(lens.readout(value))) · \(Int(value.rounded()))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(lens.color)
            } else {
                Text(lens.readout(value))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(lens.color(for: value))
            }
            if point.sDAT > 1.05 {
                Text("DAT \(point.sDAT.formatted(.number.precision(.fractionLength(2))))×")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.platformSecondarySystemFill, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous))
    }
}

// MARK: - Per-day breakdown

private struct EffectInsightsDailyCard: View {
    let days: [EffectInsightsModel.DayRow]

    var body: some View {
        UsageSectionCard(title: Text("Daily Summary"), subtitle: "Peak states and Sleep Horizon shift") {
            VStack(spacing: Spacing.md) {
                ForEach(days) { row in
                    EffectInsightsDayRowView(row: row)
                    if row.id != days.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

private struct EffectInsightsDayRowView: View {
    let row: EffectInsightsModel.DayRow

    var body: some View {
        let s = row.summary
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.date, format: .dateTime.weekday(.abbreviated).day())
                    .font(.subheadline.weight(.semibold))
                if s.sDAT > 1.05 {
                    Text("Tolerance \(s.sDAT.formatted(.number.precision(.fractionLength(2))))×")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .frame(width: 82, alignment: .leading)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text(EffectLens.mood.readout(s.moodMax))
                        .foregroundStyle(EffectLens.mood.color(for: s.moodMax))
                    Text("·")
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(EffectLens.focus.readout(s.focusMax))
                        .foregroundStyle(EffectLens.focus.color(for: s.focusMax))
                }
                .font(.caption.weight(.semibold))

                Text("Body \(Text(EffectLens.body.readout(s.bodyMax))) (\(Int(s.bodyMax.rounded()))%)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }

            Spacer(minLength: Spacing.sm)

            VStack(alignment: .trailing, spacing: Spacing.xxs) {
                sleepBadge(delay: s.sleepDelayHours, censored: s.sleepCensored)
                if s.depressantSafetyFlag {
                    Label("Respiratory", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cautionAccent)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func sleepBadge(delay: Double, censored: Bool) -> some View {
        if censored {
            Text("06:00+")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.cautionAccent)
        } else if delay >= 0.25 {
            let formatted = DosePK.shortDuration(minutes: delay * 60)
            Text("+\(formatted)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(delay >= 3.0 ? Color.cautionAccent : Color.primary)
        } else {
            Text("On time")
                .font(.caption)
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

// MARK: - Footer

private struct EffectInsightsFooter: View {
    let personalization: PersonalPKUpdater.Posterior?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                ExperimentalTag()
                if let post = personalization, post.converged, post.observationsUsed >= 2 {
                    calibrationLabel(for: post)
                        .captionSecondary()
                }
            }
            Text("Model estimates illustrate rolling pharmacology from your log. Not medical advice.")
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.xs)
    }

    private func calibrationLabel(for post: PersonalPKUpdater.Posterior) -> Text {
        switch (post.usesCheckIns, post.usesHeartRate, post.usesSleep) {
        case (true, true, true):
            Text("Calibrated from check-ins, Apple Health heart rate, and sleep")
        case (true, true, false):
            Text("Calibrated from check-ins and Apple Health heart rate")
        case (true, false, true):
            Text("Calibrated from check-ins and Apple Health sleep")
        case (false, true, true):
            Text("Calibrated from Apple Health heart rate and sleep")
        case (false, true, false):
            Text("Calibrated from Apple Health heart rate")
        case (false, false, true):
            Text("Calibrated from Apple Health sleep")
        default:
            Text("Calibrated from \(post.observationsUsed) check-ins")
        }
    }
}
