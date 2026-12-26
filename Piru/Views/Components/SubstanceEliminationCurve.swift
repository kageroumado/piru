import SwiftUI

/// The per-substance elimination curve — multi-dose one-compartment decay with
/// 50%/25% milestone lines, a "now" dot, and adaptive time-axis labels. Shared
/// by ``InYourBodyView`` and the session detail's In Your Body section so both
/// render the identical curve.
///
/// When ``projection`` is set **and the substance meaningfully accumulates**
/// (ratio ≥ 1.15), the curve extends past "now" with dashed projected future
/// doses at the detected regular interval, showing the steady-state trajectory.
/// A stats row below the graph shows the detected cadence, plateau, peak,
/// buildup×, and time to reach steady state.
struct SubstanceEliminationCurve: View {
    let active: ActiveSubstance
    /// What the surrounding row calls this substance, when it names it differently
    /// from ``ActiveSubstance/displayName`` (a session row titled by its product).
    var displayName: String?
    var projection: SteadyStateProjection?
    /// Single-dose subjective effect profile to overlay on the PK time axis so
    /// plasma concentration and felt effect can be compared side by side.
    var effectState: ActiveSubstanceState?

    private var showsProjection: Bool {
        guard let projection else { return false }
        return projection.result.accumulationRatio >= 1.15
    }

    /// Holds the last curve built, so a `body` pass whose inputs match it
    /// reuses it instead of re-sampling every dose.
    @State private var memo = CurveMemo()
    @State private var showEffectOverlay = true

    /// Contrasting warm-amber stroke for the optional felt-effect overlay.
    private static let effectOverlayColor = Oklch(l: 0.72, c: 0.14, h: 70).displayP3.color

    /// All precomputed data the Canvas and stats need, rebuilt when the doses,
    /// the half-life, the projection, the effect state, or the wall-clock minute change.
    private var curve: EliminationCurveData {
        let projected = showsProjection ? projection : nil
        let now = DebugClock.now
        let key = CurveKey(active: active, projection: projected, effectState: effectState, now: now)
        return memo.data(for: key) {
            EliminationCurveData(active: active, projection: projected, effectState: effectState, now: now)
        }
    }

    var body: some View {
        let data = curve
        let color = active.color
        let halfLife = active.halfLifeMinutes

        VStack(spacing: 0) {
            VStack(spacing: Spacing.sm) {
                curveCanvas(data: data, color: color, halfLife: halfLife)

                if data.effectOverlayPoints != nil {
                    overlayLegendRow(color: color)
                }
            }
            .padding(Spacing.xl)
            .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: Theme.CornerRadius.container, style: .continuous))
            .overlay(alignment: .topTrailing) {
                // A substance cleared at a fixed rate has no half-life to state.
                if let halfLife {
                    Text("t½ = \(Self.formatDuration(halfLife))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color)
                        .padding(Spacing.lg)
                }
            }

            if showsProjection, let proj = projection {
                projectionStats(proj, color: color)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func accessibilityValue(data: EliminationCurveData, halfLife: Double?) -> Text {
        let remaining = active.totalRemaining.doseFormatted
        let eliminated = Int((active.eliminatedFraction * 100).rounded())
        var parts: [String] = []
        if let halfLife {
            parts.append(String(localized: "\(remaining) \(active.unit) remaining, \(eliminated)% eliminated, half-life \(Self.formatDuration(halfLife))"))
        } else {
            parts.append(String(localized: "\(remaining) \(active.unit) remaining, \(eliminated)% eliminated"))
        }
        if let peak = data.peakMarker {
            let clock = peak.clockText(now: data.now)
            parts.append(String(localized: "Peak at \(clock), \(peak.elapsedText) after dose"))
        }
        let summary = parts.joined(separator: ". ")
        return Text(verbatim: summary)
    }

    // MARK: - Canvas

    private func curveCanvas(data: EliminationCurveData, color: Color, halfLife: Double?) -> some View {
        let hasPeak = data.peakMarker != nil
        let showEffect = showEffectOverlay && data.effectOverlayPoints != nil

        return Canvas { context, size in
            let inset: CGFloat = 4
            let topInset: CGFloat = hasPeak ? 24 : 4
            let graphWidth = size.width - inset * 2
            let labelAreaHeight: CGFloat = 18
            let graphHeight = size.height - labelAreaHeight - topInset
            guard graphHeight > 0 else { return }
            let baseline = topInset + graphHeight
            let steps = data.curvePoints.count - 1
            guard steps > 0 else { return }

            func pointAt(_ i: Int, values: [Double]) -> CGPoint {
                let x = inset + CGFloat(Double(i) / Double(steps)) * graphWidth
                let y = topInset + graphHeight - CGFloat(values[i]) * graphHeight * 0.9
                return CGPoint(x: x, y: y)
            }

            // Half-life milestone lines (50%, 25%)
            for fraction in [0.5, 0.25] as [Double] {
                let y = topInset + graphHeight - CGFloat(fraction) * graphHeight * 0.9
                var dash = Path()
                dash.move(to: CGPoint(x: inset, y: y))
                dash.addLine(to: CGPoint(x: inset + graphWidth, y: y))
                context.stroke(dash, with: .color(color.opacity(0.2)), style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))

                let label = Text("\(Int(fraction * 100))%")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(color.legibleOpacity(Theme.Opacity.muted))
                context.draw(context.resolve(label), at: CGPoint(x: inset + graphWidth - 2, y: y - 1), anchor: .bottomTrailing)
            }

            // Split at "now" only when a projection continues the curve past it;
            // otherwise the actual decay draws to its end like any other curve.
            let splitStep = (data.hasProjection ? data.nowStep : nil).map { min($0, steps) } ?? steps

            // --- Actual portion (solid) ---
            var actualFill = Path()
            actualFill.move(to: CGPoint(x: inset, y: baseline))
            for i in 0 ... splitStep {
                actualFill.addLine(to: pointAt(i, values: data.curvePoints))
            }
            let splitX = pointAt(splitStep, values: data.curvePoints).x
            actualFill.addLine(to: CGPoint(x: splitX, y: baseline))
            actualFill.closeSubpath()
            context.fill(actualFill, with: .color(color.opacity(0.2)))

            var actualStroke = Path()
            for i in 0 ... splitStep {
                let p = pointAt(i, values: data.curvePoints)
                if i == 0 { actualStroke.move(to: p) } else { actualStroke.addLine(to: p) }
            }
            context.stroke(actualStroke, with: .color(color), lineWidth: 2)

            // --- Optional felt-effect overlay (dashed) ---
            if showEffect, let effectPoints = data.effectOverlayPoints, effectPoints.count == data.curvePoints.count {
                var effectFill = Path()
                effectFill.move(to: CGPoint(x: inset, y: baseline))
                for i in 0 ... steps {
                    effectFill.addLine(to: pointAt(i, values: effectPoints))
                }
                effectFill.addLine(to: CGPoint(x: inset + graphWidth, y: baseline))
                effectFill.closeSubpath()
                context.fill(effectFill, with: .color(Self.effectOverlayColor.opacity(0.08)))

                var effectStroke = Path()
                for i in 0 ... steps {
                    let p = pointAt(i, values: effectPoints)
                    if i == 0 { effectStroke.move(to: p) } else { effectStroke.addLine(to: p) }
                }
                context.stroke(
                    effectStroke,
                    with: .color(Self.effectOverlayColor),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, dash: [5, 3]),
                )
            }

            // --- Projected portion (dashed) ---
            if data.hasProjection, let ns = data.nowStep, ns < steps {
                var projFill = Path()
                projFill.move(to: CGPoint(x: splitX, y: baseline))
                for i in ns ... steps {
                    projFill.addLine(to: pointAt(i, values: data.curvePoints))
                }
                projFill.addLine(to: CGPoint(x: inset + graphWidth, y: baseline))
                projFill.closeSubpath()
                context.fill(projFill, with: .color(color.opacity(Theme.Opacity.hairline)))

                var projStroke = Path()
                for i in ns ... steps {
                    let p = pointAt(i, values: data.curvePoints)
                    if i == ns { projStroke.move(to: p) } else { projStroke.addLine(to: p) }
                }
                context.stroke(projStroke, with: .color(color.opacity(Theme.Opacity.dimmed)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))

                var nowLine = Path()
                nowLine.move(to: CGPoint(x: splitX, y: topInset))
                nowLine.addLine(to: CGPoint(x: splitX, y: baseline))
                context.stroke(nowLine, with: .color(color.opacity(Theme.Opacity.emphasis)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            }

            // Single-dose PK peak marker + non-clipping Tmax label
            if let peak = data.peakMarker {
                let peakX = inset + CGFloat(peak.offsetMinutes / data.totalEndMinutes) * graphWidth
                let peakY = topInset + graphHeight - CGFloat(peak.normalizedHeight) * graphHeight * 0.9

                var guide = Path()
                guide.move(to: CGPoint(x: peakX, y: peakY))
                guide.addLine(to: CGPoint(x: peakX, y: baseline))
                context.stroke(guide, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))

                let ringSize: CGFloat = 6
                let peakDot = Path(ellipseIn: CGRect(x: peakX - ringSize / 2, y: peakY - ringSize / 2, width: ringSize, height: ringSize))
                context.fill(peakDot, with: .color(color))
                context.stroke(peakDot, with: .color(.white.opacity(0.9)), lineWidth: 1)

                let clockText = peak.clockText(now: data.now)
                let trailingReserve: CGFloat = halfLife != nil ? 86 : 4
                let availableWidth = max(40, graphWidth - trailingReserve)
                let fullResolved = context.resolve(
                    Text("Peak \(clockText) · Tmax \(peak.elapsedText)")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(color),
                )
                let fullSize = fullResolved.measure(in: CGSize(width: graphWidth, height: 20))
                let chosen: GraphicsContext.ResolvedText
                let chosenSize: CGSize
                if fullSize.width <= availableWidth {
                    chosen = fullResolved
                    chosenSize = fullSize
                } else {
                    let compact = context.resolve(
                        Text("Peak \(clockText)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(color),
                    )
                    chosen = compact
                    chosenSize = compact.measure(in: CGSize(width: graphWidth, height: 20))
                }
                let halfW = chosenSize.width / 2
                let minX = inset + halfW
                let maxX = max(minX, inset + graphWidth - trailingReserve - halfW)
                let labelX = min(max(peakX, minX), maxX)
                let labelY = max(9, peakY - 12)
                context.draw(chosen, at: CGPoint(x: labelX, y: labelY), anchor: .center)
            }

            // Current time dot
            if let c = data.currentNormalized {
                let x = inset + CGFloat(data.currentOffset / data.totalEndMinutes) * graphWidth
                let y = topInset + graphHeight - CGFloat(c) * graphHeight * 0.9
                let dotSize: CGFloat = 7
                let dot = Path(ellipseIn: CGRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize))
                context.fill(dot, with: .color(color))
                context.stroke(dot, with: .color(.white.opacity(Theme.Opacity.strong)), lineWidth: 1)
            }

            // Time labels
            let endMinutes = data.totalEndMinutes
            let interval: Double = if endMinutes <= 60 { 15 } else if endMinutes <= 180 { 30 } else if endMinutes <= 360 { 60 } else if endMinutes <= 720 { 120 } else if endMinutes <= 1_440 { 240 } else if endMinutes <= 2_880 { 480 } else if endMinutes <= 5_760 { 1_440 } else if endMinutes <= 11_520 { 2_880 } else if endMinutes <= 40_320 { 5_760 } else if endMinutes <= 80_640 { 10_080 } else { 20_160 }

            let labelY = topInset + graphHeight + labelAreaHeight / 2 + 1
            var t = 0.0
            while t <= endMinutes {
                let x = inset + CGFloat(t / endMinutes) * graphWidth
                let text = if t == 0 { "0" } else if interval < 60 { "\(Int(t.rounded()))m" } else if interval < 1_440 { "\(Int((t / 60).rounded()))h" } else { "\(Int((t / 1_440).rounded()))d" }

                let resolved = context.resolve(
                    Text(text).font(.system(size: 9, weight: .medium, design: .rounded)).foregroundStyle(.primary.legibleOpacity(Theme.Opacity.dimmed)),
                )
                context.draw(resolved, at: CGPoint(x: x, y: labelY), anchor: .center)
                t += interval
            }
        }
        .frame(height: hasPeak ? 148 : 132)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Elimination curve for \(displayName ?? active.displayName)"))
        .accessibilityValue(accessibilityValue(data: data, halfLife: halfLife))
    }

    private func overlayLegendRow(color: Color) -> some View {
        HStack(spacing: Spacing.md) {
            HStack(spacing: Spacing.xs) {
                Capsule()
                    .fill(color)
                    .frame(width: 12, height: 2.5)
                    .accessibilityHidden(true)
                Text("Blood level")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
            }

            if showEffectOverlay {
                HStack(spacing: Spacing.xs) {
                    DashedSwatch(color: Self.effectOverlayColor)
                        .frame(width: 14, height: 3)
                        .accessibilityHidden(true)
                    Text("Felt effect")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showEffectOverlay.toggle()
                }
            } label: {
                HStack(spacing: Spacing.xxs) {
                    Image(systemName: "waveform.path")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("Effect curve")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(showEffectOverlay ? Self.effectOverlayColor : Theme.secondaryLabel)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, 3)
                .background(
                    (showEffectOverlay ? Self.effectOverlayColor : Color.primary).opacity(showEffectOverlay ? 0.14 : 0.06),
                    in: skinChipShape(),
                )
            }
            .buttonStyle(.plain)
            .accessibilityValue(showEffectOverlay ? Text("On") : Text("Off"))
            .accessibilityHint(showEffectOverlay ? Text("Hides felt effect curve overlay") : Text("Shows felt effect curve overlay"))
        }
    }

    // MARK: - Projection stats

    private func projectionStats(_ proj: SteadyStateProjection, color: Color) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Projected · \(Self.cadenceText(proj.intervalHours))")
                .font(.caption2.weight(.medium))
                .foregroundStyle(color.legibleOpacity(Theme.Opacity.strong))

            HStack(spacing: 0) {
                stat("Plateau", "\(proj.result.averageAmount.doseFormatted) \(proj.unit.unitDisplay(for: proj.result.averageAmount))")
                stat("Peak", "\(proj.result.peakAmount.doseFormatted) \(proj.unit.unitDisplay(for: proj.result.peakAmount))")
                stat("Buildup", "\(proj.result.accumulationRatio.formatted(.number.precision(.fractionLength(1))))×")
                stat("Reaches", Self.daysToSteadyText(proj.daysToSteady))
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Theme.secondaryLabel)
            Text(value)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Helpers

    static func cadenceText(_ intervalHours: Double) -> String {
        if abs(intervalHours - 24) < 3 { return String(localized: "about daily") }
        if intervalHours >= 44, intervalHours <= 52 { return String(localized: "about every 2 days") }
        if intervalHours >= 156, intervalHours <= 180 { return String(localized: "about weekly") }
        if intervalHours < 36 { return String(localized: "every ~\(Int(intervalHours.rounded())) h") }
        return String(localized: "every ~\((intervalHours / 24).formatted(.number.precision(.fractionLength(0 ... 1)))) days")
    }

    static func daysToSteadyText(_ days: Double) -> String {
        if days < 1 { return String(localized: "<1 day") }
        return String(localized: "~\(Int(days.rounded())) days")
    }

    static func formatDuration(_ minutes: Double) -> String {
        if minutes < 60 {
            let m = Int(minutes)
            return String(localized: "\(m) min")
        }
        let hours = Int(round(minutes / 60))
        if hours < 24 { return String(localized: "\(hours) hours") }
        let days = Int(round(minutes / 1_440))
        return String(localized: "\(days) days")
    }
}

private struct DashedSwatch: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let midY = size.height / 2
            path.move(to: CGPoint(x: 0, y: midY))
            path.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 2.5]))
        }
    }
}

// MARK: - Precomputed curve data

/// Everything ``EliminationCurveData`` reads. The clock enters at minute resolution,
/// so the "now" dot advances on the first `body` pass of each new minute.
private struct CurveKey: Equatable {
    struct Dose: Equatable {
        let amount: Double
        let timestamp: Date
        let kinetics: DoseKinetics
    }

    let name: String
    let halfLifeMinutes: Double?
    let doses: [Dose]
    let zeroOrderCourse: PKModel.ZeroOrderCourse?
    let projectionIntervalHours: Double?
    let projectionMedianDose: Double?
    let effectState: ActiveSubstanceState?
    let minute: Int

    init(
        active: ActiveSubstance,
        projection: SteadyStateProjection?,
        effectState: ActiveSubstanceState?,
        now: Date,
    ) {
        name = active.name
        halfLifeMinutes = active.halfLifeMinutes
        doses = active.doses.map { Dose(amount: $0.amount, timestamp: $0.timestamp, kinetics: $0.kinetics) }
        zeroOrderCourse = active.zeroOrderCourse
        projectionIntervalHours = projection?.intervalHours
        projectionMedianDose = projection?.medianDose
        self.effectState = effectState
        minute = Int(now.timeIntervalSinceReferenceDate / 60)
    }
}

/// A one-slot cache for the curve. A reference type held in `@State`, so
/// filling it from `body` invalidates nothing.
private final class CurveMemo {
    private var key: CurveKey?
    private var data: EliminationCurveData?

    func data(for key: CurveKey, build: () -> EliminationCurveData) -> EliminationCurveData {
        if let data, self.key == key { return data }
        let built = build()
        self.key = key
        data = built
        return built
    }
}

/// Pure, precomputed geometry for ``SubstanceEliminationCurve``: normalized PK
/// samples, optional single-dose peak (`Tmax`) marker, and optional single-dose
/// felt-effect overlay aligned on the exact same time axis.
struct EliminationCurveData {
    /// Modeled peak plasma concentration (`Tmax`) for a single logged dose.
    struct PeakMarker: Equatable {
        /// Elapsed minutes from the dose timestamp to peak concentration.
        let offsetMinutes: Double
        /// Modeled clock time of peak concentration (`dose.timestamp + Tmax`).
        let clockTime: Date
        /// Normalized curve height at `offsetMinutes` in `0...1`.
        let normalizedHeight: Double

        /// Compact elapsed offset label (e.g. `"45m"`, `"2.5h"`).
        var elapsedText: String {
            DosePK.shortDuration(minutes: offsetMinutes)
        }

        /// Clock time formatted for the user's locale, adding weekday when it crosses midnight.
        func clockText(now: Date, calendar: Calendar = .current) -> String {
            if calendar.isDate(clockTime, inSameDayAs: now) {
                return clockTime.formatted(date: .omitted, time: .shortened)
            }
            return clockTime.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
    }

    let curvePoints: [Double]
    let totalEndMinutes: Double
    let currentOffset: Double
    let currentNormalized: Double?
    let nowStep: Int?
    let hasProjection: Bool
    let now: Date
    /// Modeled peak dot and clock time for a single non-projected dose.
    let peakMarker: PeakMarker?
    /// Optional single-dose subjective effect curve sampled on the exact same
    /// `0...totalEndMinutes` grid as ``curvePoints``, normalized to peak `1.0`.
    let effectOverlayPoints: [Double]?
    /// Elapsed minutes at which the sampled effect overlay peaks, when present.
    let effectPeakMinutes: Double?

    init(
        active: ActiveSubstance,
        projection: SteadyStateProjection?,
        effectState: ActiveSubstanceState? = nil,
        now: Date = DebugClock.now,
    ) {
        self.now = now
        let halfLife = active.halfLifeMinutes

        let sortedDoses = active.doses.sorted { $0.timestamp < $1.timestamp }
        let earliest = sortedDoses.first?.timestamp ?? now
        let latestOffset = (sortedDoses.last?.timestamp.timeIntervalSince(earliest) ?? 0) / 60
        // Each dose follows its own release (a Concerta beside a Ritalin), so the
        // tail is the longest of theirs, and a projected dose repeats the latest one.
        let releases = Set(sortedDoses.map(\.kinetics))
        let tailMinutes = releases.map {
            $0.minutesUntilConcentration(0.03, maxMinutes: $0.tailMinutes(halfLives: 8))
        }.max() ?? 0
        let pooledEnd = active.zeroOrderCourse?.circulationEnd.map { $0.timeIntervalSince(earliest) / 60 }
        let actualEndMinutes = max(1, pooledEnd ?? (latestOffset + tailMinutes))

        let realDoses: [(amount: Double, offset: Double, kinetics: DoseKinetics)] = sortedDoses.map {
            ($0.amount, $0.timestamp.timeIntervalSince(earliest) / 60, $0.kinetics)
        }

        let currentOff = now.timeIntervalSince(earliest) / 60
        currentOffset = currentOff

        // Build dose offsets including projected future doses
        var allDoses = realDoses
        let endMinutes: Double
        if let proj = projection, currentOff > 0, let repeated = sortedDoses.last?.kinetics {
            hasProjection = true
            let intervalMin = proj.intervalHours * 60
            var nextDose = latestOffset + intervalMin
            while nextDose <= currentOff {
                nextDose += intervalMin
            }
            let projectionExtension = min(halfLife.map { $0 * 5 } ?? tailMinutes, intervalMin * 8)
            let projEnd = currentOff + projectionExtension
            while nextDose <= projEnd {
                allDoses.append((proj.medianDose, nextDose, repeated))
                nextDose += intervalMin
            }
            endMinutes = max(actualEndMinutes, projEnd + tailMinutes * 0.3)
        } else {
            hasProjection = false
            endMinutes = actualEndMinutes
        }
        totalEndMinutes = endMinutes

        /// The amount in circulation at `t`, summed over `doses`.
        func circulating(at t: Double, _ doses: [(amount: Double, offset: Double, kinetics: DoseKinetics)]) -> Double {
            if active.zeroOrderCourse != nil {
                return active.circulating(at: earliest.addingTimeInterval(t * 60))
            }
            return doses.reduce(0) { sum, dose in
                let elapsed = t - dose.offset
                return elapsed >= 0 ? sum + dose.amount * dose.kinetics.concentration(at: elapsed) : sum
            }
        }

        // Curve points
        let steps = hasProjection ? 180 : 120
        var rawPoints: [Double] = []
        rawPoints.reserveCapacity(steps + 1)
        var maxConc = 0.0
        for i in 0 ... steps {
            let t = Double(i) / Double(steps) * endMinutes
            let c = circulating(at: t, allDoses)
            rawPoints.append(c)
            maxConc = max(maxConc, c)
        }
        curvePoints = maxConc > 0 ? rawPoints.map { $0 / maxConc } : rawPoints

        // Single-dose peak marker (exact modeled Tmax)
        if !hasProjection, sortedDoses.count == 1, let only = sortedDoses.first, maxConc > 0 {
            let peakOffset = only.kinetics.peakMinutes
            if peakOffset > 0, peakOffset <= endMinutes {
                let peakConc = circulating(at: peakOffset, realDoses)
                let height = min(1, max(0, peakConc / maxConc))
                peakMarker = PeakMarker(
                    offsetMinutes: peakOffset,
                    clockTime: only.timestamp.addingTimeInterval(peakOffset * 60),
                    normalizedHeight: height,
                )
            } else {
                peakMarker = nil
            }
        } else {
            peakMarker = nil
        }

        // Single-dose felt-effect overlay on the same 0...endMinutes axis
        if !hasProjection, sortedDoses.count == 1, let effectState {
            let sampled = Self.sampleEffectOverlay(state: effectState, steps: steps, endMinutes: endMinutes)
            effectOverlayPoints = sampled?.points
            effectPeakMinutes = sampled?.peakMinutes
        } else {
            effectOverlayPoints = nil
            effectPeakMinutes = nil
        }

        // Now position
        if currentOff >= 0, currentOff <= endMinutes {
            nowStep = min(Int((currentOff / endMinutes) * Double(steps)), steps)
            if maxConc > 0 {
                currentNormalized = circulating(at: currentOff, realDoses) / maxConc
            } else {
                currentNormalized = nil
            }
        } else {
            nowStep = nil
            currentNormalized = nil
        }
    }

    /// Sample ``TimelineCurveModel/intensity(at:for:)`` across `0...endMinutes` in
    /// `steps` intervals, normalized to peak `1.0`. Returns `nil` if the effect
    /// profile produces zero signal over the window.
    nonisolated static func sampleEffectOverlay(
        state: ActiveSubstanceState,
        steps: Int,
        endMinutes: Double,
    ) -> (points: [Double], peakMinutes: Double)? {
        guard steps > 0, endMinutes > 0 else { return nil }
        var raw: [Double] = []
        raw.reserveCapacity(steps + 1)
        var peakVal = 0.0
        var peakT = 0.0
        for i in 0 ... steps {
            let t = Double(i) / Double(steps) * endMinutes
            let value = TimelineCurveModel.intensity(at: t, for: state)
            raw.append(value)
            if value > peakVal {
                peakVal = value
                peakT = t
            }
        }
        guard peakVal > 0 else { return nil }
        return (raw.map { min(1, max(0, $0 / peakVal)) }, peakT)
    }
}
