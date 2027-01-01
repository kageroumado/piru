import Charts
import SwiftData
import SwiftUI

/// Insights → 7-Day Effects: rolling 3-axis Mood / Focus / Body curves with causal tolerance
/// replay, nightly Sleep Horizon drift, and optional check-in calibration.
struct EffectInsightsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model = EffectInsightsModel()
    @AppStorage(.showSessionVitals) private var showSessionVitals

    private var isUnlocked: Bool {
        EffectInsightsEntitlement.isUnlocked(.multiDayEffects)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                if !isUnlocked {
                    EffectInsightsLockedView()
                } else if model.emptyLog {
                    emptyView(
                        "No Logged Entries",
                        "Log CNS substances to see 7-day rolling Mood, Focus, Body, and Sleep Horizon estimates.",
                    )
                } else if !model.loaded {
                    EffectInsightsProgress(counts: model.dailyCounts)
                    EffectInsightsFooter(personalization: nil)
                } else if let snapshot = model.snapshot {
                    ForEach(EffectLens.mechanisticBase) { lens in
                        EffectInsightsChartCard(snapshot: snapshot, lens: lens)
                    }
                    EffectInsightsDailyCard(
                        days: snapshot.days,
                        moodBaseline: snapshot.moodBaseline,
                        focusBaseline: snapshot.focusBaseline,
                    )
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
            guard isUnlocked else { return }
            await model.load(
                context: modelContext,
                useHealthKitCalibration: HealthKitVitals.shared.isOn(overlay: showSessionVitals),
            )
        }
    }

    private var refreshToken: Int {
        var hasher = Hasher()
        hasher.combine(isUnlocked)
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(Calendar.current.startOfDay(for: .now))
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

private struct EffectInsightsLockedView: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(spacing: Spacing.sm) {
                Text("7-Day Effects")
                    .font(.headline)
                ClubMark()
                Spacer(minLength: 0)
                Text("Sample preview")
                    .captionSecondary()
            }

            EffectInsightsSamplePreview()
                .frame(height: 156)

            Text("See 7-day rolling Mood, Focus, and Body carryover calibrated to your check-ins and Apple Health sleep and heart rate.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)

            #if !os(Android)
                GlassPillButton(title: "Unlock with Piru Pro") {
                    navigator.present(.club(lead: .weekEffects))
                }
                .accessibilityIdentifier("effectInsights.unlockPro")
            #endif

            Text("Single-session curves, multi-day tolerance, and Sleep Horizon remain free.")
                .captionSecondary()
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.xxl)
        .themeCard()
        .accessibilityIdentifier("effectInsights.lockedPreview")
    }
}

/// Stylized illustrative 7-day preview curves for Mood, Focus, and Body.
private struct EffectInsightsSamplePreview: View {
    private static let moodSamples: [Double] = [0.46, 0.72, 0.56, 0.68, 0.42, 0.64, 0.76, 0.52, 0.48]
    private static let focusSamples: [Double] = [0.38, 0.64, 0.50, 0.78, 0.48, 0.58, 0.70, 0.44, 0.40]
    private static let bodySamples: [Double] = [0.22, 0.48, 0.30, 0.54, 0.28, 0.36, 0.50, 0.26, 0.20]

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Canvas { context, size in
                let baselineY = size.height * 0.56
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: baselineY))
                baseline.addLine(to: CGPoint(x: size.width, y: baselineY))
                context.stroke(
                    baseline,
                    with: .color(Theme.secondaryLabel.opacity(0.35)),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4]),
                )

                drawCurve(Self.bodySamples, color: EffectLens.body.color.opacity(0.85), in: size, context: &context)
                drawCurve(Self.focusSamples, color: EffectLens.focus.color.opacity(0.9), in: size, context: &context)
                drawCurve(Self.moodSamples, color: EffectLens.mood.color, in: size, context: &context)
            }
            .padding(Spacing.md)
            .background(Color.platformSecondarySystemFill.opacity(0.5), in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous))
            .accessibilityHidden(true)

            HStack(spacing: Spacing.xl) {
                legendDot(EffectLens.mood)
                legendDot(EffectLens.focus)
                legendDot(EffectLens.body)
                Spacer(minLength: 0)
            }
        }
    }

    private func legendDot(_ lens: EffectLens) -> some View {
        HStack(spacing: Spacing.xs) {
            Circle()
                .fill(lens.color)
                .frame(width: 7, height: 7)
            Text(lens.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
        }
        .accessibilityElement(children: .combine)
    }

    private func drawCurve(_ samples: [Double], color: Color, in size: CGSize, context: inout GraphicsContext) {
        guard samples.count > 1 else { return }
        let points = samples.enumerated().map { index, value in
            CGPoint(
                x: size.width * CGFloat(index) / CGFloat(samples.count - 1),
                y: size.height * (1 - CGFloat(value)),
            )
        }
        var path = Path()
        path.move(to: points[0])
        for index in 1 ..< points.count {
            let prev = points[index - 1]
            let curr = points[index]
            let midX = (prev.x + curr.x) / 2
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y),
            )
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

private struct EffectInsightsProgress: View {
    let counts: [EffectInsightsModel.DailyCount]?

    var body: some View {
        UsageSectionCard(title: Text("Last 7 Days"), subtitle: "Logged entries") {
            if let counts {
                ForEach(counts, id: \.date) { day in
                    HStack {
                        Text(day.date, format: .dateTime.weekday(.abbreviated).day())
                        Spacer()
                        Text(day.count, format: .number).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            ProgressView("Modeling effects…")
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 7-day 3-axis chart card

private struct EffectInsightsChartCard: View {
    let snapshot: EffectInsightsModel.Snapshot
    let lens: EffectLens
    @State private var selectedDate: Date?

    var body: some View {
        UsageSectionCard(title: Text(lens.label)) {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                EffectInsightsAxisChart(
                    points: snapshot.points,
                    lens: lens,
                    baselineValue: baseline(for: lens),
                    domain: snapshot.windowStart ... snapshot.windowEnd,
                    selectedDate: $selectedDate,
                )

                if let selectedDate, let nearest = nearestPoint(to: selectedDate) {
                    EffectInsightsScrubBar(
                        point: nearest,
                        lens: lens,
                        baselineValue: baseline(for: lens),
                    )
                }
            }
        }
    }

    private func baseline(for lens: EffectLens) -> Double {
        switch lens {
        case .mood: snapshot.moodBaseline
        case .focus: snapshot.focusBaseline
        case .body, .timeline: 0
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
    let baselineValue: Double
    let domain: ClosedRange<Date>
    @Binding var selectedDate: Date?

    /// One label column for the three stacked charts, so their days line up
    /// whatever each chart's longest axis word is ("Comedown", "100%").
    @ScaledMetric(relativeTo: .caption2) private var axisLabelWidth: CGFloat = 70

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
        let hi = max(anchor.hi + baselineValue, vals.max() ?? (anchor.hi + baselineValue)) * 1.06
        let minVal = vals.min() ?? baselineValue
        let minDelta = minVal - baselineValue
        let lo: Double = if minDelta < -0.04 {
            min(baselineValue + anchor.lo, minVal) * 1.08
        } else if minDelta < -0.005 {
            min(baselineValue - 0.08, minVal - 0.04)
        } else {
            min(0.0, baselineValue)
        }
        return lo ... hi
    }

    /// Reference Y-axis tick values for Mood and Focus so the baseline and
    /// peak states read on an anchored scale like Body's 0–100% axis.
    private var signedAxisAnchors: [(value: Double, label: LocalizedStringKey)] {
        let domain = yDomain
        let candidates: [(Double, LocalizedStringKey)] = switch lens {
        case .mood:
            [
                (baselineValue - 0.22, "Comedown"),
                (baselineValue, "Baseline"),
                (baselineValue + 0.55, "Good"),
                (baselineValue + 1.05, "Euphoric"),
            ]
        case .focus:
            [
                (baselineValue - 0.30, "Foggy"),
                (baselineValue, "Baseline"),
                (baselineValue + 1.00, "Sharp"),
                (baselineValue + 2.00, "Driven"),
            ]
        case .body, .timeline:
            []
        }
        // Caption labels closer than about a tenth of the plot's height overlap, so
        // Baseline is kept and a word too near one already kept is dropped.
        let minimumGap = (domain.upperBound - domain.lowerBound) * 0.1
        var kept: [(value: Double, label: LocalizedStringKey)] = []
        for candidate in candidates.sorted(by: { abs($0.0 - baselineValue) < abs($1.0 - baselineValue) })
            where domain.contains(candidate.0) && kept.allSatisfy({ abs($0.value - candidate.0) >= minimumGap }) {
            kept.append((value: candidate.0, label: candidate.1))
        }
        return kept.sorted { $0.value < $1.value }
    }

    var body: some View {
        let anchors = signedAxisAnchors
        Chart {
            if lens.isSigned {
                RuleMark(y: .value("Baseline", baselineValue))
                    .foregroundStyle(Theme.secondaryLabel.opacity(0.45))
                    // No inline "baseline" label: the axis names this line, and the curve crosses an inline one.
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
                                .frame(width: axisLabelWidth, alignment: .trailing)
                        }
                    }
                }
            } else {
                AxisMarks(position: .leading, values: anchors.map(\.value)) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                    AxisValueLabel {
                        if let numeric = val.as(Double.self),
                           let match = anchors.min(by: { abs($0.value - numeric) < abs($1.value - numeric) }) {
                            Text(match.label)
                                .font(.caption2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: axisLabelWidth, alignment: .trailing)
                        }
                    }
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
    let baselineValue: Double

    private var value: Double {
        switch lens {
        case .mood: point.mood - baselineValue
        case .focus: point.focus - baselineValue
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
    let moodBaseline: Double
    let focusBaseline: Double

    var body: some View {
        UsageSectionCard(title: Text("Daily Summary"), subtitle: "Estimated sleep onset vs. usual bedtime (hours)") {
            VStack(spacing: Spacing.md) {
                ForEach(days) { row in
                    EffectInsightsDayRowView(
                        row: row,
                        moodBaseline: moodBaseline,
                        focusBaseline: focusBaseline,
                    )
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
    let moodBaseline: Double
    let focusBaseline: Double

    /// Relative-to-baseline peak for Mood; neutral on sober baseline-only days.
    private var moodDelta: Double {
        row.summary.moodMax - moodBaseline
    }

    /// Relative-to-baseline peak for Focus; neutral on sober baseline-only days.
    private var focusDelta: Double {
        row.summary.focusMax - focusBaseline
    }

    private var isMoodBaseline: Bool {
        moodDelta > -0.15 && moodDelta < 0.06
    }

    private var isFocusBaseline: Bool {
        focusDelta > -0.15 && focusDelta < 0.15
    }

    var body: some View {
        let s = row.summary
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.date, format: .dateTime.weekday(.abbreviated).day())
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if s.sDAT > 1.05 {
                    Text("Tolerance \(s.sDAT.formatted(.number.precision(.fractionLength(2))))×")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(minWidth: 96, alignment: .leading)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if !s.hasActiveEffect {
                    Text("Baseline")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    HStack(spacing: Spacing.sm) {
                        Text(EffectLens.mood.readout(moodDelta))
                            .foregroundStyle(isMoodBaseline ? Theme.secondaryLabel : EffectLens.mood.color(for: moodDelta))
                        Text("·")
                            .foregroundStyle(Theme.secondaryLabel)
                            .accessibilityHidden(true)
                        Text(EffectLens.focus.readout(focusDelta))
                            .foregroundStyle(isFocusBaseline ? Theme.secondaryLabel : EffectLens.focus.color(for: focusDelta))
                    }
                    .font(.caption.weight(.semibold))
                }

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

    private func sleepBadge(delay: Double, censored: Bool) -> some View {
        let hours = (delay * 10).rounded(censored ? .down : .toNearestOrAwayFromZero) / 10
        let formatted = (hours == 0 ? 0 : hours).formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
        return Group {
            if censored {
                Text("≥\(formatted) h")
            } else {
                Text("\(formatted) h")
            }
        }
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(censored || delay >= 3 ? Color.cautionAccent : Color.primary)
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
            Text("Calibrated from \(post.displayCheckInCount) check-ins")
        }
    }
}
