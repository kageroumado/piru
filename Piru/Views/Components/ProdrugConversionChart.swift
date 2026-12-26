import SwiftUI

/// Dual-curve prodrug → active metabolite chart: parent prodrug (dashed),
/// active metabolite Bateman curve (solid), cumulative converted-% line (dotted),
/// live converted-% readout, and half-lives legend.
struct ProdrugConversionChart: View {
    let kinetics: ProdrugKinetics
    let doseTimestamp: Date
    let parentColor: Color
    var now: Date = DebugClock.now

    /// Warm coral/amber accent for the active metabolite curve, visually distinct
    /// from the parent prodrug curve.
    private static let metaboliteColor = Oklch(l: 0.70, c: 0.16, h: 48).displayP3.color

    private var elapsedMinutes: Double? {
        let elapsed = now.timeIntervalSince(doseTimestamp) / 60
        guard elapsed >= 0 else { return nil }
        return elapsed
    }

    private var convertedPercent: Int? {
        guard let elapsed = elapsedMinutes else { return nil }
        return Int((kinetics.convertedFraction(at: elapsed) * 100).rounded())
    }

    var body: some View {
        let samples = kinetics.sample(steps: 120)
        let horizon = kinetics.chartHorizonMinutes

        VStack(alignment: .leading, spacing: Spacing.sm) {
            headerRow

            chartCanvas(samples: samples, horizon: horizon)

            legendRow
        }
        .padding(Spacing.xl)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: Theme.CornerRadius.container, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Prodrug conversion curve for \(kinetics.parentName) to \(kinetics.metaboliteDisplayName)"))
        .accessibilityValue(accessibilitySummary)
    }

    private var headerRow: some View {
        HStack(spacing: Spacing.sm) {
            Text("Prodrug Conversion")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            if let pct = convertedPercent {
                Text("\(pct)% converted")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Self.metaboliteColor)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 2)
                    .background(Self.metaboliteColor.opacity(0.14), in: skinChipShape())
            }
        }
    }

    private func chartCanvas(samples: [ProdrugKinetics.SamplePoint], horizon: Double) -> some View {
        Canvas { context, size in
            let inset: CGFloat = 4
            let topInset: CGFloat = 8
            let labelAreaHeight: CGFloat = 18
            let graphWidth = size.width - inset * 2
            let graphHeight = size.height - labelAreaHeight - topInset
            guard graphHeight > 0, samples.count > 1 else { return }
            let baseline = topInset + graphHeight
            let steps = samples.count - 1

            func point(index: Int, value: Double) -> CGPoint {
                let x = inset + CGFloat(Double(index) / Double(steps)) * graphWidth
                let y = topInset + graphHeight - CGFloat(value) * graphHeight * 0.9
                return CGPoint(x: x, y: y)
            }

            // 50% / 25% reference lines
            for fraction in [0.5, 0.25] as [Double] {
                let y = topInset + graphHeight - CGFloat(fraction) * graphHeight * 0.9
                var dash = Path()
                dash.move(to: CGPoint(x: inset, y: y))
                dash.addLine(to: CGPoint(x: inset + graphWidth, y: y))
                context.stroke(dash, with: .color(.primary.opacity(0.12)), style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))

                let label = Text("\(Int(fraction * 100))%")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.legibleOpacity(Theme.Opacity.muted))
                context.draw(context.resolve(label), at: CGPoint(x: inset + graphWidth - 2, y: y - 1), anchor: .bottomTrailing)
            }

            // Cumulative converted-% line (subtle dotted curve)
            var convertedStroke = Path()
            for i in 0 ... steps {
                let p = point(index: i, value: samples[i].convertedFraction)
                if i == 0 { convertedStroke.move(to: p) } else { convertedStroke.addLine(to: p) }
            }
            context.stroke(
                convertedStroke,
                with: .color(.primary.opacity(0.28)),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 3]),
            )

            // Active metabolite curve (solid + gradient fill)
            var metFill = Path()
            metFill.move(to: CGPoint(x: inset, y: baseline))
            for i in 0 ... steps {
                metFill.addLine(to: point(index: i, value: samples[i].metaboliteNormalized))
            }
            metFill.addLine(to: CGPoint(x: inset + graphWidth, y: baseline))
            metFill.closeSubpath()
            context.fill(metFill, with: .color(Self.metaboliteColor.opacity(0.18)))

            var metStroke = Path()
            for i in 0 ... steps {
                let p = point(index: i, value: samples[i].metaboliteNormalized)
                if i == 0 { metStroke.move(to: p) } else { metStroke.addLine(to: p) }
            }
            context.stroke(metStroke, with: .color(Self.metaboliteColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))

            // Parent prodrug curve (dashed)
            var parentStroke = Path()
            for i in 0 ... steps {
                let p = point(index: i, value: samples[i].parentFraction)
                if i == 0 { parentStroke.move(to: p) } else { parentStroke.addLine(to: p) }
            }
            context.stroke(
                parentStroke,
                with: .color(parentColor),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, dash: [5, 3]),
            )

            // Current elapsed time marker
            if let elapsed = elapsedMinutes, elapsed <= horizon {
                let x = inset + CGFloat(elapsed / horizon) * graphWidth
                var nowLine = Path()
                nowLine.move(to: CGPoint(x: x, y: topInset))
                nowLine.addLine(to: CGPoint(x: x, y: baseline))
                context.stroke(nowLine, with: .color(.primary.opacity(0.25)), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))

                let metY = topInset + graphHeight - CGFloat(kinetics.metaboliteNormalized(at: elapsed)) * graphHeight * 0.9
                let dotSize: CGFloat = 7
                let metDot = Path(ellipseIn: CGRect(x: x - dotSize / 2, y: metY - dotSize / 2, width: dotSize, height: dotSize))
                context.fill(metDot, with: .color(Self.metaboliteColor))
                context.stroke(metDot, with: .color(.white.opacity(Theme.Opacity.strong)), lineWidth: 1)

                let parentVal = kinetics.parentFraction(at: elapsed)
                if parentVal >= 0.02 {
                    let parentY = topInset + graphHeight - CGFloat(parentVal) * graphHeight * 0.9
                    let smallSize: CGFloat = 5.5
                    let parentDot = Path(ellipseIn: CGRect(x: x - smallSize / 2, y: parentY - smallSize / 2, width: smallSize, height: smallSize))
                    context.fill(parentDot, with: .color(parentColor))
                    context.stroke(parentDot, with: .color(.white.opacity(0.85)), lineWidth: 1)
                }
            }

            // Adaptive time axis labels
            let interval: Double = if horizon <= 60 { 15 } else if horizon <= 180 { 30 } else if horizon <= 360 { 60 } else if horizon <= 720 { 120 } else if horizon <= 1_440 { 240 } else if horizon <= 2_880 { 480 } else if horizon <= 5_760 { 1_440 } else { 2_880 }
            let labelY = topInset + graphHeight + labelAreaHeight / 2 + 1
            var t = 0.0
            while t <= horizon {
                let x = inset + CGFloat(t / horizon) * graphWidth
                let text = if t == 0 { "0" } else if interval < 60 { "\(Int(t.rounded()))m" } else if interval < 1_440 { "\(Int((t / 60).rounded()))h" } else { "\(Int((t / 1_440).rounded()))d" }
                let resolved = context.resolve(
                    Text(text)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary.legibleOpacity(Theme.Opacity.dimmed)),
                )
                context.draw(resolved, at: CGPoint(x: x, y: labelY), anchor: .center)
                t += interval
            }
        }
        .frame(height: 136)
    }

    private var legendRow: some View {
        FlowLayout(spacing: Spacing.md) {
            HStack(spacing: Spacing.xs) {
                ProdrugLineSwatch(color: Self.metaboliteColor, dash: [])
                    .frame(width: 14, height: 3)
                    .accessibilityHidden(true)
                Text(verbatim: "\(kinetics.metaboliteDisplayName) · t½ \(SubstanceEliminationCurve.formatDuration(kinetics.metaboliteHalfLifeMinutes))")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Self.metaboliteColor)
            }

            HStack(spacing: Spacing.xs) {
                ProdrugLineSwatch(color: parentColor, dash: [4, 2.5])
                    .frame(width: 14, height: 3)
                    .accessibilityHidden(true)
                Text(verbatim: "\(kinetics.parentName) · t½ \(SubstanceEliminationCurve.formatDuration(kinetics.parentHalfLifeMinutes))")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
            }

            HStack(spacing: Spacing.xs) {
                ProdrugLineSwatch(color: .primary.opacity(0.45), dash: [2, 2.5])
                    .frame(width: 14, height: 3)
                    .accessibilityHidden(true)
                if kinetics.metabolitePeakMinutes > 0 {
                    Text("Converted · Peak ~\(DosePK.shortDuration(minutes: kinetics.metabolitePeakMinutes))")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("Converted")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
    }

    private var accessibilitySummary: Text {
        let parentHL = SubstanceEliminationCurve.formatDuration(kinetics.parentHalfLifeMinutes)
        let metHL = SubstanceEliminationCurve.formatDuration(kinetics.metaboliteHalfLifeMinutes)
        var parts = [
            String(localized: "\(kinetics.parentName) half-life \(parentHL), \(kinetics.metaboliteDisplayName) half-life \(metHL)"),
        ]
        if let pct = convertedPercent {
            parts.append(String(localized: "\(pct)% converted"))
        }
        let summary = parts.joined(separator: ". ")
        return Text(verbatim: summary)
    }
}

private struct ProdrugLineSwatch: View {
    let color: Color
    let dash: [CGFloat]

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let midY = size.height / 2
            path.move(to: CGPoint(x: 0, y: midY))
            path.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dash))
        }
    }
}
