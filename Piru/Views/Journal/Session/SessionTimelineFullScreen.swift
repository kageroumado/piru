import SwiftUI

/// What the full-screen session timeline draws: the session screen's graph as
/// it stood when it was opened.
struct SessionTimelineContent: Identifiable {
    let id = UUID()
    let title: String
    let states: [ActiveSubstanceState]
    let markers: [DoseMarker]
    let noteMarkers: [NoteMarker]
    let vitals: SessionVitals?
    let showsMilestones: Bool

    /// Every dose the graph marks, curve or marker, oldest first, for the
    /// lane of labels under it.
    var laneDoses: [SessionLaneDose] {
        let curveDoses = states.map { (timestamp: $0.doseTimestamp, name: $0.substanceName, amount: $0.amount, unit: $0.unit, tint: $0.tint) }
        let markerDoses = markers.map { (timestamp: $0.timestamp, name: $0.substanceName, amount: $0.amount, unit: $0.unit, tint: $0.tint) }
        return (curveDoses + markerDoses)
            .sorted { $0.timestamp < $1.timestamp }
            .enumerated()
            .map { index, dose in
                SessionLaneDose(
                    id: index, timestamp: dose.timestamp, name: dose.name,
                    amountText: dose.amount > 0 ? "\(dose.amount.doseFormatted) \(dose.unit)" : nil,
                    color: dose.tint.color,
                )
            }
    }
}

/// One dose's label in the lane under the full-screen graph.
struct SessionLaneDose: Identifiable, Equatable {
    let id: Int
    let timestamp: Date
    let name: String
    let amountText: String?
    let color: Color
}

/// The session timeline with room to read it: what the graph shows at the
/// inspected moment across the top, the graph, a lane of dose labels each
/// tied by a hairline to its dot on the curve, and zoom and position controls
/// within a thumb's reach. A touch on the graph reads it there and the
/// reading stays when the finger lifts; a pinch zooms. On a partly open iPhone
/// Duo held like a laptop the graph fills the upper half and the lane and
/// controls the lower; held like a book, the two controls sit either side of
/// the fold.
struct SessionTimelineFullScreen: View {
    let content: SessionTimelineContent

    @Environment(\.dismiss) private var dismiss
    @State private var viewport = TimelineGraphViewport()
    @State private var space = FullScreenTimelineSpace()
    @AppStorage(.stackRedoses) private var stackRedoses
    @AppStorage(.sessionCurveHeight) private var curveHeight

    var body: some View {
        NavigationStack {
            let doses = content.laneDoses
            let layout = FullScreenTimelineLayout(space: space, bandExtra: bandExtra)
            VStack(spacing: 0) {
                SessionTimelineReadout(viewport: viewport)
                    .frame(height: FullScreenTimelineLayout.readoutHeight)
                    .padding(.horizontal, Spacing.xs)
                graph
                    .frame(height: layout.chartHeight)
                if layout.foldGap > 0 {
                    Color.clear.frame(height: layout.foldGap)
                }
                SessionDoseLane(doses: doses, viewport: viewport)
                    .frame(maxHeight: .infinity)
                SessionTimelineControls(
                    viewport: viewport, doses: doses, wide: layout.wide, foldSplit: layout.controlsFold,
                )
                .padding(.bottom, Spacing.md)
            }
            .padding(.horizontal, FullScreenTimelineLayout.horizontalPadding)
            .onGeometryChange(for: FullScreenTimelineSpace.self) { proxy in
                FullScreenTimelineSpace(proxy)
            } action: { space = $0 }
            // Opens on the whole session, every dose in the lane; the sliders
            // and a pinch go in from there.
            .onChange(of: viewport.extent != nil) { _, framed in
                if framed { viewport.fitAll() }
            }
            .navigationTitle(content.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .platformTopBarLeading) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Button("Show All", systemImage: "arrow.left.and.right") {
                        viewport.fitAll()
                    }
                }
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Menu("Graph Options", systemImage: "slider.horizontal.3") {
                        Section("Repeated Doses") {
                            Picker("Repeated Doses", selection: $stackRedoses) {
                                Text("Each Dose").tag(false)
                                Text("Combined").tag(true)
                            }
                            .pickerStyle(.inline)
                        }
                        Section("Heights") {
                            Picker("Heights", selection: $curveHeight) {
                                ForEach(TimelineCurveHeight.allCases, id: \.self) { height in
                                    Text(height.title).tag(height)
                                }
                            }
                            .pickerStyle(.inline)
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 620)
        #endif
    }

    /// The vitals and Shulgin lanes the graph draws under its curves, added to
    /// its height so the curves keep theirs.
    private var bandExtra: CGFloat {
        let vitals = content.vitals?.hasHeartRate == true
            ? GraphMetrics.vitalsBandTotal(enlarged: true, bloodPressure: content.vitals?.hasBloodPressure == true)
            : 0
        let shulgin = content.noteMarkers.contains { $0.shulgin != nil } ? GraphMetrics.shulginLaneTotal : 0
        return vitals + shulgin
    }

    private var graph: some View {
        // Minute ticks move the now-line of a session still under way.
        TimelineView(.everyMinute) { _ in
            TimelineGraphView(
                substances: content.states,
                currentTime: DebugClock.now,
                compact: false,
                markers: content.markers,
                noteMarkers: content.noteMarkers,
                stackRedoses: stackRedoses,
                curveHeight: curveHeight,
                dayBounded: true,
                vitals: content.vitals,
                vitalsBandEnlarged: true,
                chartFrame: true,
                showsMilestones: content.showsMilestones,
                viewport: viewport,
                doseStems: true,
                synchronous: true,
            )
        }
    }
}

/// The room the full-screen timeline has, and the fold of a partly open
/// device, if any.
nonisolated struct FullScreenTimelineSpace: Equatable {
    var size: CGSize = .zero
    /// An active fold running across the screen (a laptop pose).
    var horizontalFold: CGRect?
    /// An active fold running down the screen (a book pose).
    var verticalFold: CGRect?

    init() {}

    init(_ proxy: GeometryProxy) {
        size = proxy.size
        #if os(iOS)
            if #available(iOS 27.1, *) {
                let folds = proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame)
                horizontalFold = folds.first { $0.width > $0.height }
                verticalFold = folds.first { $0.height > $0.width }
            }
        #endif
    }
}

/// How the full-screen timeline divides its height: the graph gets enough to
/// read curves without crowding out the lane, more on a large screen, and on
/// a laptop-posed Duo everything above the fold.
struct FullScreenTimelineLayout {
    static let readoutHeight: CGFloat = 52
    static let horizontalPadding: CGFloat = Spacing.xxl
    /// The controls' height on one row, for a screen too short for the graph
    /// to take its usual share.
    private static let controlsRowEstimate: CGFloat = 76
    private static let laneMinimum: CGFloat = 64

    let chartHeight: CGFloat
    /// Empty space that keeps the lane off a horizontal fold.
    let foldGap: CGFloat
    /// The zoom and position controls go side by side.
    let wide: Bool
    /// Where a vertical fold crosses the controls, in their own coordinates.
    let controlsFold: ClosedRange<CGFloat>?

    init(space: FullScreenTimelineSpace, bandExtra: CGFloat) {
        let size = space.size
        wide = size.width >= 600
        if let fold = space.horizontalFold, fold.minY > Self.readoutHeight + 160 {
            chartHeight = fold.minY - Self.readoutHeight
            foldGap = fold.height
        } else if size.height < 500 {
            chartHeight = max(140, size.height - Self.readoutHeight - Self.controlsRowEstimate - Self.laneMinimum)
            foldGap = 0
        } else {
            let share: CGFloat = wide ? 0.46 : 0.4
            chartHeight = min(max(size.height * share, 220), 520) + bandExtra
            foldGap = 0
        }
        if let fold = space.verticalFold {
            let lower = fold.minX - Self.horizontalPadding
            let upper = fold.maxX - Self.horizontalPadding
            controlsFold = lower < upper ? lower ... upper : nil
        } else {
            controlsFold = nil
        }
    }
}

// MARK: - Readout

/// What the graph shows at the inspected moment: the clock time and time
/// since the first dose, then each curve there, strongest first, with how far
/// up its own peak it stands and its phase, and the heart rate.
private struct SessionTimelineReadout: View {
    let viewport: TimelineGraphViewport

    var body: some View {
        if let readout = viewport.readout {
            HStack(spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: readout.clockTime)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    Text(verbatim: readout.elapsed)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
                ScrollView(.horizontal) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(readout.samples) { sample in
                            ReadoutChip(sample: sample)
                        }
                        if let heartRate = readout.heartRate {
                            HStack(spacing: Spacing.xs) {
                                Image(systemName: "heart.fill")
                                    .font(.caption2)
                                    .foregroundStyle(VitalsPalette.heart)
                                    .accessibilityHidden(true)
                                Text("\(heartRate) bpm")
                                    .font(.caption.weight(.medium).monospacedDigit())
                            }
                            .padding(.horizontal, Spacing.md)
                            .frame(height: 30)
                            .background(VitalsPalette.heart.opacity(0.12), in: .capsule)
                        }
                        if readout.samples.isEmpty, readout.heartRate == nil {
                            Text("Nothing active")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                Button("Clear Reading", systemImage: "xmark.circle.fill") {
                    viewport.inspectedMinute = nil
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .accessibilityElement(children: .contain)
        } else {
            Text("Touch the graph to read it at that moment. Pinch to zoom.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One curve in the readout: its color, name, share of its own peak and phase.
private struct ReadoutChip: View {
    let sample: TimelineGraphCurves.ScrubSample

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Circle()
                .fill(sample.color)
                .frame(width: 7, height: 7)
            Text(sample.name)
                .font(.caption)
                .lineLimit(1)
            if let detail = sample.detail {
                Text(verbatim: detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: "\(Int((sample.shareOfPeak * 100).rounded()))%")
                .font(.caption.weight(.semibold).monospacedDigit())
            if let phase = sample.phase {
                Text(phase)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 30)
        .background(sample.color.opacity(0.12), in: .capsule)
    }
}

// MARK: - Dose lane

/// A label for every dose in the visible window, each hung from a hairline
/// that continues its dot's stem down from the graph. Labels hang beside
/// their line, so a line never runs behind another dose's label; doses
/// too close to label side by side step down a row. Tapping a label reads the
/// graph at that dose.
private struct SessionDoseLane: View {
    let doses: [SessionLaneDose]
    let viewport: TimelineGraphViewport

    @ScaledMetric(relativeTo: .caption) private var pillWidth: CGFloat = 132
    @ScaledMetric(relativeTo: .caption) private var pillHeight: CGFloat = 36
    @State private var laneWidth: CGFloat = 0

    private static let topClearance: CGFloat = 10
    private static let rowGap: CGFloat = 8

    var body: some View {
        let shown = shownDoses
        let placements = DoseLanePacking.place(
            lineXs: shown.map(\.x), pillWidth: pillWidth, laneWidth: laneWidth,
        )
        let rowCount = (placements.map(\.row).max() ?? -1) + 1
        let height = Self.topClearance + CGFloat(rowCount) * (pillHeight + Self.rowGap)
        let inspected = viewport.inspectedMinute
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for placement in placements {
                        let dose = shown[placement.index].dose
                        let y = rowCenter(placement.row)
                        var line = Path()
                        line.move(to: CGPoint(x: placement.lineX, y: 0))
                        line.addLine(to: CGPoint(x: placement.lineX, y: y))
                        context.stroke(line, with: .color(dose.color.opacity(0.45)), lineWidth: 1)
                        let dot = CGRect(x: placement.lineX - 2.5, y: y - 2.5, width: 5, height: 5)
                        context.fill(Path(ellipseIn: dot), with: .color(dose.color))
                    }
                }
                .allowsHitTesting(false)
                ForEach(placements, id: \.index) { placement in
                    let item = shown[placement.index]
                    DoseLanePill(
                        dose: item.dose,
                        flipped: placement.flipped,
                        selected: inspected.map { abs($0 - item.minute) < 0.5 } ?? false,
                        width: pillWidth, height: pillHeight,
                    ) {
                        viewport.inspectedMinute = item.minute
                        viewport.reveal(minute: item.minute)
                    }
                    .offset(x: placement.pillX, y: rowCenter(placement.row) - pillHeight / 2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { laneWidth = $0 }
    }

    private func rowCenter(_ row: Int) -> CGFloat {
        Self.topClearance + CGFloat(row) * (pillHeight + Self.rowGap) + pillHeight / 2
    }

    /// The doses inside the visible window, with their minute and their x.
    private var shownDoses: [(dose: SessionLaneDose, minute: Double, x: CGFloat)] {
        guard laneWidth > 0, viewport.visibleSpan > 0 else { return [] }
        let low = viewport.plotInset - 1
        let high = laneWidth - viewport.plotInset + 1
        return doses.compactMap { dose in
            guard let minute = viewport.minute(of: dose.timestamp) else { return nil }
            let x = viewport.x(ofMinute: minute, width: laneWidth)
            guard x >= low, x <= high else { return nil }
            return (dose, minute, x)
        }
    }
}

/// A dose's label: the time it was taken over its name and amount, on glass
/// tinted with its color, with a bar on the side its line comes in.
private struct DoseLanePill: View {
    let dose: SessionLaneDose
    let flipped: Bool
    let selected: Bool
    let width: CGFloat
    let height: CGFloat
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let time = dose.timestamp.formatted(date: .omitted, time: .shortened)
        let what = dose.amountText.map { "\(dose.name) \($0)" } ?? dose.name
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Spacing.xs) {
                    Text(verbatim: time)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .layoutPriority(1)
                    if let amount = dose.amountText {
                        Text(verbatim: amount)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: dose.name)
                    .font(.caption2)
            }
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.leading, flipped ? Spacing.md : Spacing.lg + 2)
            .padding(.trailing, flipped ? Spacing.lg + 2 : Spacing.md)
            .frame(width: width, height: height, alignment: .leading)
            .overlay(alignment: flipped ? .trailing : .leading) {
                Capsule()
                    .fill(dose.color)
                    .frame(width: 3, height: height * 0.5)
                    .padding(.horizontal, Spacing.xs)
            }
            .glassEffect(.regular.tint(dose.color.opacity(TimelineGlass.tintOpacity)).interactive(), in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(TimelineGlass.edgeHighlight(colorScheme: colorScheme)),
                        lineWidth: selected ? 1.5 : 0.5,
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(what) at \(time)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Where each label in the dose lane goes. Labels hang to the right of their
/// line (to the left when that would run off the lane) and are placed latest
/// first. Each takes the highest row that is below every line its label
/// would cover, holds it without touching a neighbor, and is above any label
/// already over its own line; so each line runs to its label in the clear.
/// When no row is free of a label over the line, which only a left-hung
/// label at the right edge can cause, the label takes the highest row that
/// holds it.
nonisolated enum DoseLanePacking {
    struct Placement: Equatable {
        /// Index into the `lineXs` the placement was made from.
        let index: Int
        let lineX: CGFloat
        /// The label's leading edge.
        let pillX: CGFloat
        let row: Int
        let flipped: Bool
    }

    /// Space between a line and its label.
    static let hang: CGFloat = 5
    /// Space between two labels in a row.
    static let gap: CGFloat = 6

    static func place(lineXs: [CGFloat], pillWidth: CGFloat, laneWidth: CGFloat) -> [Placement] {
        guard laneWidth > 0 else { return [] }
        var rows: [[ClosedRange<CGFloat>]] = []
        var placed: [Placement] = []
        for index in lineXs.indices.sorted(by: { lineXs[$0] > lineXs[$1] }) {
            let x = lineXs[index]
            var pillX = x + hang
            var flipped = false
            if pillX + pillWidth > laneWidth {
                pillX = x - hang - pillWidth
                flipped = true
            }
            pillX = min(max(pillX, 0), max(0, laneWidth - pillWidth))
            let pill = pillX ... pillX + pillWidth
            let span = min(x, pill.lowerBound) ... max(x, pill.upperBound)

            let lowest = placed.filter { pill.contains($0.lineX) }.map { $0.row + 1 }.max() ?? 0
            let ceiling = placed.filter { ($0.pillX ... $0.pillX + pillWidth).contains(x) }.map(\.row).min() ?? Int.max
            func holds(_ row: Int) -> Bool {
                row >= rows.count || rows[row].allSatisfy {
                    span.upperBound + gap <= $0.lowerBound || span.lowerBound >= $0.upperBound + gap
                }
            }
            var row = lowest
            while row < ceiling, !holds(row) {
                row += 1
            }
            if row >= ceiling {
                row = lowest
                while !holds(row) {
                    row += 1
                }
            }
            while rows.count <= row {
                rows.append([])
            }
            rows[row].append(span)
            placed.append(Placement(index: index, lineX: x, pillX: pillX, row: row, flipped: flipped))
        }
        return placed.sorted { $0.index < $1.index }
    }
}

// MARK: - Controls

/// Zoom and position, on one glass panel at the bottom of the screen.
private struct SessionTimelineControls: View {
    let viewport: TimelineGraphViewport
    let doses: [SessionLaneDose]
    let wide: Bool
    let foldSplit: ClosedRange<CGFloat>?

    private static let padding: CGFloat = Spacing.xl

    var body: some View {
        Group {
            if wide, let fold = foldSplit, fold.lowerBound > Self.padding * 2 {
                HStack(spacing: 0) {
                    TimelineZoomControl(viewport: viewport)
                        .frame(width: fold.lowerBound - Self.padding * 2)
                    Spacer(minLength: fold.upperBound - fold.lowerBound + Self.padding * 2)
                    TimelinePositionControl(viewport: viewport, doses: doses)
                }
            } else if wide {
                HStack(spacing: Spacing.xxxl) {
                    TimelineZoomControl(viewport: viewport)
                        .frame(maxWidth: 320)
                    TimelinePositionControl(viewport: viewport, doses: doses)
                }
            } else {
                VStack(spacing: Spacing.xl) {
                    TimelinePositionControl(viewport: viewport, doses: doses)
                    TimelineZoomControl(viewport: viewport)
                }
            }
        }
        .padding(Self.padding)
        .glassEffect(.regular, in: .rect(cornerRadius: Theme.CornerRadius.card))
        .disabled(viewport.extent == nil)
    }
}

/// A zoom slider between zoom-out and zoom-in buttons. The slider runs on a
/// log scale, so each stretch of it doubles or halves the time shown.
private struct TimelineZoomControl: View {
    let viewport: TimelineGraphViewport

    private static let step: CGFloat = 1.6

    var body: some View {
        let low = log(Double(viewport.extent?.minZoom ?? 1))
        let high = log(Double(TimelineGraphViewport.maxZoom))
        HStack(spacing: Spacing.md) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") {
                viewport.setZoom(viewport.effectiveZoom / Self.step)
            }
            .labelStyle(.iconOnly)
            .disabled(Double(viewport.effectiveZoom) <= exp(low) + 0.001)
            Slider(
                value: Binding(
                    get: { log(Double(viewport.effectiveZoom)) },
                    set: { viewport.setZoom(CGFloat(exp($0))) },
                ),
                in: low ... max(high, low + 0.01),
            ) {
                Text("Zoom")
            }
            .tint(Theme.accent)
            .accessibilityValue(Text(Duration.seconds(viewport.visibleSpan * 60), format: .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))
            Button("Zoom In", systemImage: "plus.magnifyingglass") {
                viewport.setZoom(viewport.effectiveZoom * Self.step)
            }
            .labelStyle(.iconOnly)
            .disabled(viewport.effectiveZoom >= TimelineGraphViewport.maxZoom - 0.001)
        }
        .font(.body)
        .foregroundStyle(Theme.accent)
        .buttonStyle(.borderless)
    }
}

/// Where the window sits in the session: a track the length of the whole
/// session, with a dot for each dose, and a thumb as wide as the window.
/// Dragging the thumb, or touching the track, moves the window; the times at
/// its two ends are under it.
private struct TimelinePositionControl: View {
    let viewport: TimelineGraphViewport
    let doses: [SessionLaneDose]

    @State private var trackWidth: CGFloat = 0
    /// Where in the thumb the drag took hold, so it doesn't jump to the finger.
    @State private var grab: CGFloat?

    private static let trackHeight: CGFloat = 26

    var body: some View {
        let total = viewport.extent?.totalSpan ?? 0
        let fraction = total > 0 ? min(1, viewport.visibleSpan / total) : 1
        let thumbWidth = max(Self.trackHeight, trackWidth * fraction)
        let travel = max(0, trackWidth - thumbWidth)
        let maxPan = viewport.maxPanOffset
        let thumbX = maxPan > 0 ? travel * CGFloat(viewport.visibleStart / maxPan) : 0
        VStack(spacing: Spacing.xs) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.platformTertiarySystemFill)
                Canvas { context, size in
                    guard total > 0 else { return }
                    for dose in doses {
                        guard let minute = viewport.minute(of: dose.timestamp) else { continue }
                        let x = min(max(CGFloat(minute / total) * size.width, 4), size.width - 4)
                        let dot = CGRect(x: x - 2.5, y: size.height / 2 - 2.5, width: 5, height: 5)
                        context.fill(Path(ellipseIn: dot), with: .color(dose.color))
                    }
                }
                .allowsHitTesting(false)
                Capsule()
                    .fill(Theme.accent.opacity(0.16))
                    .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: 1.5))
                    .frame(width: thumbWidth)
                    .offset(x: thumbX)
            }
            .frame(height: Self.trackHeight)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trackWidth = $0 }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard travel > 0 else { return }
                        let hold = grab ?? {
                            let inside = value.startLocation.x - thumbX
                            let anchor = (0 ... thumbWidth).contains(inside) ? inside : thumbWidth / 2
                            grab = anchor
                            return anchor
                        }()
                        let left = min(max(value.location.x - hold, 0), travel)
                        viewport.setVisibleStart(Double(left / travel) * maxPan)
                    }
                    .onEnded { _ in grab = nil },
            )
            HStack {
                windowTime(viewport.visibleStart)
                Spacer()
                windowTime(viewport.visibleStart + viewport.visibleSpan)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Position"))
        .accessibilityValue(Text(windowDescription))
        // Skip's adjustable action takes an untyped handler it never calls.
        #if !os(Android)
            .accessibilityAdjustableAction { direction in
                let step = viewport.visibleSpan / 4
                switch direction {
                case .increment: viewport.setVisibleStart(viewport.visibleStart + step)
                case .decrement: viewport.setVisibleStart(viewport.visibleStart - step)
                @unknown default: break
                }
            }
        #endif
    }

    private func windowTime(_ minute: Double) -> Text {
        guard let date = viewport.date(atMinute: minute) else { return Text(verbatim: "") }
        return Text(date, format: .dateTime.hour().minute())
    }

    private var windowDescription: String {
        guard let start = viewport.date(atMinute: viewport.visibleStart),
              let end = viewport.date(atMinute: viewport.visibleStart + viewport.visibleSpan) else { return "" }
        let from = start.formatted(date: .omitted, time: .shortened)
        let to = end.formatted(date: .omitted, time: .shortened)
        return String(localized: "\(from) to \(to)")
    }
}
