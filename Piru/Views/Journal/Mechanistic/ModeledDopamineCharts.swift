import SwiftUI

// MARK: - Sections (Effect Estimates)

/// The two dopamine cards on Effect Estimates: modeled dopamine against the
/// level it adapts to, and the vesicle store releasers draw from. Both read
/// channels ``EffectEngine`` computes (``EffectTimeline/D``,
/// ``EffectTimeline/adaptedD``, ``EffectTimeline/store``) and frame the
/// session's hours on the lens charts' ``SessionHourAxis``, so a time lines
/// up with the Mood, Focus, and Body charts above them.
struct ModeledDopamineSections: View {
    let t: [Double]
    let dopamine: [Double]
    let adapted: [Double]
    let store: [Double]
    let extent: MechanisticSessionModel.DopamineExtent
    /// The session's content span, ``MechanisticSessionModel/Result/contentSpan``.
    let span: Double
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]
    /// The dose a tap has picked out, shared with the lens charts.
    let selectedDose: Binding<MechanisticSessionModel.DoseMark?>

    private enum Metric {
        static let chartHeight: CGFloat = 170
    }

    private var firstDose: Double {
        SessionHourAxis.content(span: span, doseHours: doseMarks.map(\.hours)).start
    }

    var body: some View {
        ModeledChartSection(
            symbol: "waveform.path",
            tint: DopaminePalette.dopamine,
            label: "Dopamine",
        ) {
            ModeledLevelChart(
                t: t,
                level: dopamine,
                adapted: adapted,
                axis: 1 ... max(1.1, extent.peak + (extent.peak - 1) * 0.06),
                baseline: 1,
                baselineLabel: "baseline",
                span: span,
                startDate: startDate,
                nowHours: nowHours,
                doseMarks: doseMarks,
                selectedDose: selectedDose,
                tint: DopaminePalette.dopamine,
            )
            .frame(height: Metric.chartHeight)
            .accessibilityElement()
            .accessibilityLabel(Text("Dopamine"))
            .accessibilityValue(dopamineSummary)
            DopamineLegend(tint: DopaminePalette.dopamine)
        }
        if extent.storeDips {
            ModeledChartSection(
                symbol: "drop.halffull",
                tint: DopaminePalette.store,
                label: "Dopamine stores",
            ) {
                ModeledLevelChart(
                    t: t,
                    level: store,
                    adapted: nil,
                    axis: 0 ... 1.04,
                    baseline: 1,
                    baselineLabel: "full",
                    span: span,
                    startDate: startDate,
                    nowHours: nowHours,
                    doseMarks: doseMarks,
                    selectedDose: selectedDose,
                    tint: DopaminePalette.store,
                )
                .frame(height: Metric.chartHeight)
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

/// The dopamine and store tints, shared with the story on "How this works".
enum DopaminePalette {
    static let dopamine = Oklch(l: 0.66, c: 0.17, h: 300).displayP3.color
    static let store = Oklch(l: 0.68, c: 0.12, h: 215).displayP3.color
}

/// What the dopamine chart's dashed line and shading stand for, under the plot.
private struct DopamineLegend: View {
    let tint: Color

    private nonisolated struct Dash: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }

    var body: some View {
        HStack(spacing: Spacing.xxl) {
            HStack(spacing: Spacing.sm) {
                Dash()
                    .stroke(Theme.secondaryLabel, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 20, height: 10)
                Text("what your brain is used to")
            }
            HStack(spacing: Spacing.sm) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(tint.opacity(0.3))
                    .frame(width: 14, height: 10)
                Text("the gap")
            }
        }
        .captionSecondary()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SessionHourAxis.edge)
        .padding(.bottom, Spacing.md)
        .accessibilityHidden(true)
    }
}

/// One card on Effect Estimates styled like the lens cards: a header with a
/// symbol and label, and the chart, with anything under it, as the row.
private struct ModeledChartSection<Chart: View>: View {
    let symbol: String
    let tint: Color
    let label: LocalizedStringKey
    @ViewBuilder let chart: Chart

    var body: some View {
        Section {
            VStack(spacing: 0) {
                chart
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0.5, bottom: 4, trailing: 0.5))
            .listRowSeparator(.hidden)
            .listRowBackground(CardBackground())
        } header: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(label)
                    .sectionLabel()
                    .foregroundStyle(.primary)
            }
            .textCase(nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - Chart

/// A modeled level over the session on a fixed axis, framed whole on the
/// lens charts' ``SessionHourAxis``: one solid line, an optional dashed level
/// it is compared against with the positive reward gap shaded in the channel
/// tint, a labeled baseline, clock hours and the doses.
struct ModeledLevelChart: View {
    let t: [Double]
    let level: [Double]
    let adapted: [Double]?
    let axis: ClosedRange<Double>
    let baseline: Double
    let baselineLabel: LocalizedStringKey
    /// The session's content span; the chart frames from the first dose to it.
    let span: Double
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]
    /// The dose a tap has picked out, shared by the charts on one screen.
    let selectedDose: Binding<MechanisticSessionModel.DoseMark?>
    let tint: Color

    /// The canvas's measured size, for placing a tap on the time axis.
    @State private var canvasSize = CGSize(width: 320, height: 170)

    private enum Metric {
        static let top: CGFloat = 12
        static let doseDot: CGFloat = 7
    }

    /// The time axis for a canvas of `size`: the session framed whole.
    private func hourAxis(for size: CGSize) -> SessionHourAxis {
        let content = SessionHourAxis.content(span: span, doseHours: doseMarks.map(\.hours))
        let window = SessionHourAxis.framedWindow(contentStart: content.start, contentLength: content.length, chartWidth: size.width)
        return SessionHourAxis(
            rect: CGRect(
                x: SessionHourAxis.edge, y: Metric.top,
                width: max(1, size.width - SessionHourAxis.edge * 2),
                height: max(1, size.height - Metric.top - SessionHourAxis.labelBand),
            ),
            start: window.start,
            width: window.width,
            startDate: startDate,
        )
    }

    var body: some View {
        canvas
            .contentShape(.rect)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
            .onTapGesture { location in
                let hit = SessionDoseCallout.mark(at: location.x, in: doseMarks, axis: hourAxis(for: canvasSize))
                selectedDose.wrappedValue = hit == selectedDose.wrappedValue ? nil : hit
            }
    }

    private var canvas: some View {
        Canvas { context, size in
            let frame = Frame(hours: hourAxis(for: size), axis: axis)
            guard t.count > 1, level.count == t.count else { return }
            let (first, last) = indexRange(frame.hours)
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
            drawBaselineLabel(&context, frame)
            drawDoses(&context, frame)
            drawNow(&context, frame)
            if let selected = selectedDose.wrappedValue, doseMarks.contains(selected) {
                SessionDoseCallout.draw(selected, axis: frame.hours, in: &context)
            }
        }
    }

    private struct Frame {
        /// The time axis, shared with the lens charts.
        let hours: SessionHourAxis
        /// The value axis.
        let axis: ClosedRange<Double>

        var rect: CGRect {
            hours.rect
        }

        func x(_ hour: Double) -> CGFloat {
            hours.x(hour)
        }

        func y(_ value: Double) -> CGFloat {
            let clamped = min(max(value, axis.lowerBound), axis.upperBound)
            return rect.minY + CGFloat((axis.upperBound - clamped) / max(axis.upperBound - axis.lowerBound, 0.0001)) * rect.height
        }
    }

    /// The samples covering the window, one either side so the line meets the edges.
    private func indexRange(_ hours: SessionHourAxis) -> (Int, Int) {
        var first = 0, last = t.count - 1
        for (i, hour) in t.enumerated() {
            if hour <= hours.start { first = i }
            if hour <= hours.start + hours.width { last = i }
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

    /// Shades only the positive reward gap where dopamine runs above its adapted
    /// set-point (`level > adapted`). Normal return to baseline below `adapted`
    /// is unshaded so single-dose curves never paint a false red crash.
    private func drawGap(_ context: inout GraphicsContext, _ frame: Frame, adapted: [Double], first: Int, last: Int) {
        var above = Path()
        for i in first ..< last {
            let x0 = frame.x(t[i]), x1 = frame.x(t[i + 1])
            let gap = (level[i] - adapted[i]) + (level[i + 1] - adapted[i + 1])
            guard gap > 0 else { continue }
            above.move(to: CGPoint(x: x0, y: frame.y(max(level[i], adapted[i]))))
            above.addLine(to: CGPoint(x: x1, y: frame.y(max(level[i + 1], adapted[i + 1]))))
            above.addLine(to: CGPoint(x: x1, y: frame.y(adapted[i + 1])))
            above.addLine(to: CGPoint(x: x0, y: frame.y(adapted[i])))
            above.closeSubpath()
        }
        context.fill(above, with: .color(tint.opacity(0.28)))
    }

    private func drawGrid(_ context: inout GraphicsContext, _ frame: Frame) {
        frame.hours.draw(in: &context)
        let y = frame.y(baseline)
        var base = Path()
        base.move(to: CGPoint(x: frame.rect.minX, y: y))
        base.addLine(to: CGPoint(x: frame.rect.maxX, y: y))
        context.stroke(base, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }

    /// Drawn after the curves on a subtle backdrop plate so neither the line
    /// nor the dashed rule slices through "baseline" or "full". When the
    /// baseline sits near the top (e.g. `full` at 1.0 on Dopamine stores),
    /// placing it above the dashed line keeps it completely clear of the curve.
    private func drawBaselineLabel(_ context: inout GraphicsContext, _ frame: Frame) {
        let y = frame.y(baseline)
        var label = context.resolve(Text(baselineLabel).font(.system(size: 8, weight: .medium)))
        label.shading = .color(.secondary)
        let size = label.measure(in: frame.rect.size)
        let padX: CGFloat = 3
        let padY: CGFloat = 1
        let halfH = size.height / 2 + padY
        let fitsAbove = y - halfH - 2 >= 1
        let cy: CGFloat = if y > frame.rect.midY || fitsAbove {
            max(halfH + 1, y - halfH - 2)
        } else {
            min(frame.rect.maxY - halfH - 1, y + halfH + 3)
        }
        let rightX = frame.rect.maxX - 2
        let plateRect = CGRect(
            x: rightX - size.width - padX * 2,
            y: cy - halfH,
            width: size.width + padX * 2,
            height: size.height + padY * 2,
        )
        context.fill(
            Path(roundedRect: plateRect, cornerRadius: 3),
            with: .color(Color.platformSystemBackground.opacity(0.85)),
        )
        context.draw(label, at: CGPoint(x: rightX - padX, y: cy), anchor: .trailing)
    }

    private func drawDoses(_ context: inout GraphicsContext, _ frame: Frame) {
        for mark in doseMarks where frame.hours.contains(mark.hours) {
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
        guard nowHours > frame.hours.start, nowHours < frame.hours.start + frame.hours.width - 0.05 else { return }
        let x = frame.x(nowHours)
        var now = Path()
        now.move(to: CGPoint(x: x, y: frame.rect.minY - 2))
        now.addLine(to: CGPoint(x: x, y: frame.rect.maxY))
        context.stroke(now, with: .color(.primary.opacity(Theme.Opacity.dimmed)), lineWidth: 1.5)
    }
}
