import SwiftUI

// MARK: - Sections (Effect Estimates)

/// The two dopamine cards on Effect Estimates: modeled dopamine against the
/// level it adapts to, and the vesicle store releasers draw from. Both read
/// channels ``EffectEngine`` computes (``EffectTimeline/D``,
/// ``EffectTimeline/adaptedD``, ``EffectTimeline/store``) and frame the same
/// hours, so a dip in one lines up with the other.
struct ModeledDopamineSections: View {
    let t: [Double]
    let dopamine: [Double]
    let adapted: [Double]
    let store: [Double]
    let extent: MechanisticSessionModel.DopamineExtent
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]

    private var firstDose: Double {
        min(max(0, doseMarks.map(\.hours).min() ?? 0), extent.span)
    }

    private var window: ClosedRange<Double> {
        max(0, firstDose - 0.25) ... max(firstDose + 0.75, extent.span)
    }

    var body: some View {
        ModeledChartSection(
            symbol: "waveform.path",
            tint: DopaminePalette.dopamine,
            label: "Dopamine",
            caption: "Modeled dopamine (solid) and the level it adapts to (dashed). Above that level the model reads reward; below it, comedown once the stores run low.",
        ) {
            ModeledLevelChart(
                t: t,
                level: dopamine,
                adapted: adapted,
                axis: 1 ... max(1.1, extent.peak + (extent.peak - 1) * 0.06),
                baseline: 1,
                baselineLabel: "resting",
                window: window,
                startDate: startDate,
                nowHours: nowHours,
                doseMarks: doseMarks,
                tint: DopaminePalette.dopamine,
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Dopamine"))
            .accessibilityValue(dopamineSummary)
        }
        if extent.storeDips {
            ModeledChartSection(
                symbol: "drop.halffull",
                tint: DopaminePalette.store,
                label: "Dopamine stores",
                caption: "How full the modeled vesicle stores are. Releasers draw them down; synthesis refills them, slower while dopamine is still high.",
            ) {
                ModeledLevelChart(
                    t: t,
                    level: store,
                    adapted: nil,
                    axis: 0 ... 1.04,
                    baseline: 1,
                    baselineLabel: "full",
                    window: window,
                    startDate: startDate,
                    nowHours: nowHours,
                    doseMarks: doseMarks,
                    tint: DopaminePalette.store,
                )
                .accessibilityElement()
                .accessibilityLabel(Text("Dopamine stores"))
                .accessibilityValue(storeSummary)
            }
        }
    }

    private func offsetText(atHour hour: Double) -> String {
        DosePK.shortDuration(minutes: max(0, hour - firstDose) * 60)
    }

    /// When modeled dopamine peaks, since VoiceOver can't read the curve.
    private var dopamineSummary: Text {
        guard let peak = dopamine.indices.max(by: { dopamine[$0] < dopamine[$1] }), peak < t.count else {
            return Text(verbatim: "")
        }
        return Text("Peaks about \(offsetText(atHour: t[peak])) after the first dose")
    }

    /// How empty the store gets and when.
    private var storeSummary: Text {
        guard let low = store.indices.min(by: { store[$0] < store[$1] }), low < t.count else {
            return Text(verbatim: "")
        }
        let fraction = store[low].formatted(.percent.precision(.fractionLength(0)))
        return Text("Lowest at \(fraction) full, about \(offsetText(atHour: t[low])) after the first dose")
    }
}

private enum DopaminePalette {
    static let dopamine = Oklch(l: 0.66, c: 0.17, h: 300).displayP3.color
    static let store = Oklch(l: 0.68, c: 0.12, h: 215).displayP3.color
}

/// One card on Effect Estimates styled like the lens cards: a header with a
/// symbol, label and caption, and the chart as the row.
private struct ModeledChartSection<Chart: View>: View {
    let symbol: String
    let tint: Color
    let label: LocalizedStringKey
    let caption: LocalizedStringKey
    @ViewBuilder let chart: Chart

    var body: some View {
        Section {
            chart
                .frame(height: 170)
                .listRowInsets(EdgeInsets(top: 4, leading: 0.5, bottom: 4, trailing: 0.5))
                .listRowSeparator(.hidden)
                .listRowBackground(CardBackground())
        } header: {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: symbol)
                        .foregroundStyle(tint)
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(label)
                        .sectionLabel()
                        .foregroundStyle(.primary)
                }
                Text(caption)
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textCase(nil)
        }
    }
}

// MARK: - Chart

/// A modeled level over the session on a fixed axis, framed whole: one solid
/// line, an optional dashed level it is compared against with the gap between
/// them shaded (the tint where the level runs above, the crash red where it
/// falls below), a labeled baseline, clock hours and the doses.
struct ModeledLevelChart: View {
    let t: [Double]
    let level: [Double]
    let adapted: [Double]?
    let axis: ClosedRange<Double>
    let baseline: Double
    let baselineLabel: LocalizedStringKey
    let window: ClosedRange<Double>
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]
    let tint: Color

    private enum Metric {
        /// Keeps strokes and labels clear of the card's rounded corners.
        static let edge: CGFloat = 14
        static let top: CGFloat = 12
        static let labelBand: CGFloat = 18
        static let doseDot: CGFloat = 7
    }

    var body: some View {
        Canvas { context, size in
            let frame = Frame(
                rect: CGRect(
                    x: Metric.edge, y: Metric.top,
                    width: max(1, size.width - Metric.edge * 2),
                    height: max(1, size.height - Metric.top - Metric.labelBand),
                ),
                window: window,
                axis: axis,
            )
            guard t.count > 1, level.count == t.count else { return }
            let (first, last) = indexRange()
            guard last > first else { return }
            drawGrid(&context, frame)
            if let adapted, adapted.count == t.count {
                drawGap(&context, frame, adapted: adapted, first: first, last: last)
                context.stroke(
                    line(adapted, frame, first: first, last: last),
                    with: .color(.secondary),
                    style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3]),
                )
            } else {
                drawFill(&context, frame, first: first, last: last)
            }
            context.stroke(line(level, frame, first: first, last: last), with: .color(tint), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
            drawDoses(&context, frame)
            drawNow(&context, frame)
        }
    }

    private struct Frame {
        let rect: CGRect
        let window: ClosedRange<Double>
        let axis: ClosedRange<Double>

        func x(_ hour: Double) -> CGFloat {
            rect.minX + CGFloat((hour - window.lowerBound) / max(window.upperBound - window.lowerBound, 0.0001)) * rect.width
        }

        func y(_ value: Double) -> CGFloat {
            let clamped = min(max(value, axis.lowerBound), axis.upperBound)
            return rect.minY + CGFloat((axis.upperBound - clamped) / max(axis.upperBound - axis.lowerBound, 0.0001)) * rect.height
        }
    }

    /// The samples covering the window, one either side so the line meets the edges.
    private func indexRange() -> (Int, Int) {
        var first = 0, last = t.count - 1
        for (i, hour) in t.enumerated() {
            if hour <= window.lowerBound { first = i }
            if hour <= window.upperBound { last = i }
        }
        return (first, min(last + 1, t.count - 1))
    }

    private func line(_ series: [Double], _ frame: Frame, first: Int, last: Int) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: frame.x(t[first]), y: frame.y(series[first])))
        for i in (first + 1) ... last {
            path.addLine(to: CGPoint(x: frame.x(t[i]), y: frame.y(series[i])))
        }
        return path
    }

    private func drawFill(_ context: inout GraphicsContext, _ frame: Frame, first: Int, last: Int) {
        var area = line(level, frame, first: first, last: last)
        area.addLine(to: CGPoint(x: frame.x(t[last]), y: frame.rect.maxY))
        area.addLine(to: CGPoint(x: frame.x(t[first]), y: frame.rect.maxY))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(
            Gradient(colors: [tint.opacity(0.3), tint.opacity(0.05)]),
            startPoint: CGPoint(x: 0, y: frame.rect.minY),
            endPoint: CGPoint(x: 0, y: frame.rect.maxY),
        ))
    }

    /// Shades each sample step between the level and `adapted`, gathered into
    /// one path per side so the canvas fills twice.
    private func drawGap(_ context: inout GraphicsContext, _ frame: Frame, adapted: [Double], first: Int, last: Int) {
        var above = Path(), below = Path()
        for i in first ..< last {
            let x0 = frame.x(t[i]), x1 = frame.x(t[i + 1])
            let gap = (level[i] - adapted[i]) + (level[i + 1] - adapted[i + 1])
            func addStep(to path: inout Path) {
                path.move(to: CGPoint(x: x0, y: frame.y(level[i])))
                path.addLine(to: CGPoint(x: x1, y: frame.y(level[i + 1])))
                path.addLine(to: CGPoint(x: x1, y: frame.y(adapted[i + 1])))
                path.addLine(to: CGPoint(x: x0, y: frame.y(adapted[i])))
                path.closeSubpath()
            }
            if gap >= 0 { addStep(to: &above) } else { addStep(to: &below) }
        }
        context.fill(above, with: .color(tint.opacity(0.3)))
        context.fill(below, with: .color(EffectLens.crash.opacity(0.25)))
    }

    private func drawGrid(_ context: inout GraphicsContext, _ frame: Frame) {
        let width = window.upperBound - window.lowerBound
        let step: Double = width > 16 ? 6 : width > 8 ? 4 : width > 4 ? 2 : 1
        var hour = (window.lowerBound / step).rounded(.up) * step
        while hour <= window.upperBound {
            let x = frame.x(hour)
            var grid = Path()
            grid.move(to: CGPoint(x: x, y: frame.rect.minY))
            grid.addLine(to: CGPoint(x: x, y: frame.rect.maxY))
            context.stroke(grid, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            if x >= frame.rect.minX + 8, x <= frame.rect.maxX - 8 {
                var label = context.resolve(Text(Self.hourFormatter.string(from: startDate.addingTimeInterval(hour * 3_600))).font(.system(size: 10)))
                label.shading = .color(.secondary)
                context.draw(label, at: CGPoint(x: x, y: frame.rect.maxY + 10))
            }
            hour += step
        }
        let y = frame.y(baseline)
        var base = Path()
        base.move(to: CGPoint(x: frame.rect.minX, y: y))
        base.addLine(to: CGPoint(x: frame.rect.maxX, y: y))
        context.stroke(base, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        var label = context.resolve(Text(baselineLabel).font(.system(size: 8, weight: .medium)))
        label.shading = .color(.secondary)
        // Inside the plot on the side away from the chart edge, so it never clips.
        let above = y > frame.rect.midY
        context.draw(label, at: CGPoint(x: frame.rect.maxX - 2, y: above ? y - 7 : y + 7), anchor: .trailing)
    }

    private func drawDoses(_ context: inout GraphicsContext, _ frame: Frame) {
        for mark in doseMarks where window.contains(mark.hours) {
            let x = frame.x(mark.hours)
            let color = mark.tint.color
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: frame.rect.minY))
            guide.addLine(to: CGPoint(x: x, y: frame.rect.maxY))
            context.stroke(guide, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
            let r = Metric.doseDot / 2
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: frame.rect.maxY - r, width: Metric.doseDot, height: Metric.doseDot)), with: .color(color))
        }
    }

    private func drawNow(_ context: inout GraphicsContext, _ frame: Frame) {
        guard nowHours > window.lowerBound, nowHours < window.upperBound - 0.05 else { return }
        let x = frame.x(nowHours)
        var now = Path()
        now.move(to: CGPoint(x: x, y: frame.rect.minY - 2))
        now.addLine(to: CGPoint(x: x, y: frame.rect.maxY))
        context.stroke(now, with: .color(.primary.opacity(0.5)), lineWidth: 1.5)
    }

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter
    }()
}
