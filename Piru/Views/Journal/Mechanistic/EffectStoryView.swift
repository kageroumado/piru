import SwiftUI

// MARK: - Player

/// Loads the story's example and steps through it. The stage reads the time a
/// step began drawing and animates from the clock; this object changes once
/// per step.
@Observable
@MainActor
final class EffectStoryPlayer {
    private(set) var story: EffectStory?
    /// The step on screen; `nil` shows the finished picture of one dose.
    private(set) var step: EffectStoryStep?
    /// When the step on screen began drawing; `nil` once it is fully drawn.
    private(set) var drawingSince: Date?
    /// The lanes the step before this one held in focus, which the stage fades from.
    private(set) var previousFocus = Set(EffectStoryLane.allCases)
    /// Whether the story advances by itself.
    private(set) var isPlaying = false
    /// Changes whenever ``run(animated:)`` has to start over.
    private(set) var runID = 0
    /// When the step on screen was shown, drawn or not.
    private var shownAt = Date.distantPast

    func load() async {
        guard story == nil else { return }
        let name = EffectStory.substance
        let pharmacology = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])
        guard let params = SubstanceModelDatabase.params(name: name, pharmacology: pharmacology[name]) else { return }
        story = await EffectStory.make(params: params)
    }

    /// Starts the story from its first step, or carries on from a step in
    /// the middle: straight to the next one when this one is fully drawn.
    func play(animated: Bool) {
        isPlaying = true
        guard let step, let next = step.next else { return show(.dose, animated: animated) }
        if drawingSince == nil {
            show(next, animated: animated)
        } else {
            runID += 1
        }
    }

    func pause() {
        isPlaying = false
        runID += 1
    }

    func next(animated: Bool) {
        isPlaying = false
        guard let step else { return show(.dose, animated: animated) }
        show(step.next, animated: animated)
    }

    func back(animated: Bool) {
        isPlaying = false
        guard let step else { return }
        show(step.previous, animated: animated)
    }

    private func show(_ next: EffectStoryStep?, animated: Bool) {
        previousFocus = step?.focus ?? Set(EffectStoryLane.allCases)
        step = next
        shownAt = .now
        drawingSince = animated && next != nil ? shownAt : nil
        runID += 1
    }

    /// Waits out the current step's drawing time, then, while playing, its
    /// hold, and shows the next step. A step shown without animation waits
    /// the same time, so the story takes as long to read either way.
    /// Restarted by ``runID``; a run that wakes after a newer one began
    /// changes nothing.
    func run(animated: Bool) async {
        guard let step else { return }
        let token = runID
        let remaining = step.drawSeconds - Date.now.timeIntervalSince(shownAt)
        if remaining > 0, drawingSince != nil || isPlaying {
            try? await Task.sleep(for: .seconds(remaining))
        }
        guard !Task.isCancelled, runID == token else { return }
        drawingSince = nil
        guard isPlaying else { return }
        guard let next = step.next else {
            isPlaying = false
            return
        }
        try? await Task.sleep(for: .seconds(step.holdSeconds))
        guard !Task.isCancelled, runID == token else { return }
        show(next, animated: animated)
    }
}

// MARK: - Section

/// The drawn story at the top of "How this works": the finished picture of
/// one example dose, and a button that plays how each curve comes from the
/// one before it.
struct EffectStorySection: View {
    let player: EffectStoryPlayer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let story = player.story {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    EffectStoryCaption(story: story, step: player.step)
                    EffectStoryStage(
                        story: story,
                        step: player.step,
                        drawingSince: player.drawingSince,
                        previousFocus: player.previousFocus,
                    )
                    EffectStoryTransport(player: player, animated: !reduceMotion)
                }
                .padding(.vertical, Spacing.xs)
                .listRowBackground(CardBackground())
                .task(id: player.runID) {
                    await player.run(animated: !reduceMotion)
                }
            } footer: {
                Text("An example: one dose of amphetamine by mouth, as the model estimates it.")
            }
        }
    }
}

// MARK: - Caption

/// The sentence for the step on screen. Every sentence is laid out, so the
/// card keeps the height of the tallest one and the stage never jumps.
private struct EffectStoryCaption: View {
    let story: EffectStory
    let step: EffectStoryStep?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(EffectStoryStep.allCases, id: \.self) { other in
                Text(other.sentence(for: story)).hidden()
            }
            Text(EffectStoryStep.overview(of: story)).hidden()
            Text(step?.sentence(for: story) ?? EffectStoryStep.overview(of: story))
                .contentTransition(.opacity)
        }
        .font(.title3.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .animation(.easeInOut(duration: 0.2), value: step)
        .accessibilityElement(children: .combine)
        #if !os(Android)
            .onChange(of: step) { _, step in
                AccessibilityNotification.Announcement(step?.sentence(for: story) ?? EffectStoryStep.overview(of: story)).post()
            }
        #endif
    }
}

extension EffectStoryStep {
    private static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    /// What the finished picture of one dose shows.
    static func overview(of story: EffectStory) -> String {
        let feeling = Int(story.hour(at: story.feelingPeak).rounded())
        let weight = Int(story.hour(at: story.weightPeak).rounded())
        return String(localized: "One dose, as the model draws it. The good feeling peaks around hour \(feeling), the weight around hour \(weight).")
    }

    /// The step's one sentence. Its figures are read off the example's runs.
    func sentence(for story: EffectStory) -> String {
        switch self {
        case .dose:
            return String(localized: "You take a dose. Dopamine goes up and stays up for hours.")
        case .adapts:
            return String(localized: "Your brain gets used to it.")
        case .gap:
            return String(localized: "What feels good is the gap between the two.")
        case .climb:
            let dopamine = Self.percent(story.dopamineFall(at: story.afterPeak))
            let feeling = Self.percent(story.feelingFall(at: story.afterPeak))
            return String(localized: "So it feels best on the way up. Two hours after the peak, dopamine is down \(dopamine) and the good feeling is down \(feeling).")
        case .stores:
            return String(localized: "The dose also uses up dopamine stores. They take hours to refill.")
        case .weight:
            return String(localized: "While the stores are low you feel a weight: tense and restless.")
        case .energy:
            return String(localized: "Energy comes first. It dips while the stores are low, then outlasts the good feeling.")
        case .again:
            let hour = Int(EffectStory.repeatHour)
            let rise = Self.percent(story.repeatDopamineRise)
            let weight = story.repeatWeightRatio.formatted(.number.precision(.fractionLength(1)))
            let feeling = story.repeatFeelingRatio
            if feeling > 1.1 {
                return String(localized: "The same dose again at hour \(hour): dopamine goes \(rise) higher, it feels \(Self.percent(feeling - 1)) better than the first time, and the weight is \(weight)× heavier.")
            }
            if feeling < 0.9 {
                return String(localized: "The same dose again at hour \(hour): dopamine goes \(rise) higher, it feels \(Self.percent(1 - feeling)) less good than the first time, and the weight is \(weight)× heavier.")
            }
            return String(localized: "The same dose again at hour \(hour): dopamine goes \(rise) higher, it feels no better than the first time, and the weight is \(weight)× heavier.")
        }
    }
}

// MARK: - Transport

/// The story's controls, laid out like a media player: a row of step dots,
/// then previous, play and next.
private struct EffectStoryTransport: View {
    let player: EffectStoryPlayer
    let animated: Bool

    private enum Metric {
        static let dot: CGFloat = 6
    }

    var body: some View {
        VStack(spacing: Spacing.xl) {
            HStack(spacing: Spacing.md) {
                ForEach(EffectStoryStep.allCases, id: \.self) { step in
                    Circle()
                        .fill(step == player.step ? Theme.accent : Color.platformTertiarySystemFill)
                        .frame(width: Metric.dot, height: Metric.dot)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Step"))
            .accessibilityValue(stepValue)

            HStack(spacing: Spacing.xxl) {
                Button {
                    player.back(animated: animated)
                } label: {
                    Image(systemName: "backward.end.fill")
                }
                .skinButtonStyle(.neutral)
                .buttonBorderShape(.circle)
                .disabled(player.step == nil)
                .accessibilityLabel(Text("Previous step"))

                Button {
                    if player.isPlaying { player.pause() } else { player.play(animated: animated) }
                } label: {
                    playLabel
                }
                .skinButtonStyle(.prominent)
                .buttonBorderShape(player.step == nil ? .capsule : .circle)
                .tint(Theme.accent)
                .accessibilityLabel(playTitle)

                Button {
                    player.next(animated: animated)
                } label: {
                    Image(systemName: "forward.end.fill")
                }
                .skinButtonStyle(.neutral)
                .buttonBorderShape(.circle)
                .accessibilityLabel(Text("Next step"))
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
    }

    /// How long the whole story takes, shown beside Play before it starts.
    private var duration: String {
        Duration.seconds(EffectStoryStep.totalSeconds.rounded()).formatted(.units(allowed: [.seconds], width: .narrow))
    }

    /// The play button's glyph, with the duration beside it before the story
    /// starts. A hidden digit keeps the button one height in every state.
    private var playLabel: some View {
        ZStack {
            Text(verbatim: "0").hidden()
            HStack(spacing: Spacing.sm) {
                Image(systemName: playSymbol)
                if player.step == nil, !player.isPlaying {
                    Text(verbatim: duration).monospacedDigit()
                }
            }
        }
    }

    private var playSymbol: String {
        if player.isPlaying { return "pause.fill" }
        guard let step = player.step else { return "play.fill" }
        return step.next == nil ? "arrow.counterclockwise" : "play.fill"
    }

    private var playTitle: Text {
        if player.isPlaying { return Text("Pause") }
        guard let step = player.step else { return Text("Play the explanation · \(duration)") }
        return step.next == nil ? Text("Replay") : Text("Play")
    }

    private var stepValue: Text {
        guard let step = player.step else { return Text(verbatim: "") }
        return Text("\(step.rawValue + 1) of \(EffectStoryStep.allCases.count)")
    }
}

// MARK: - Stage

/// The picture, redrawn every frame while a step is drawing and once when it
/// has finished.
private struct EffectStoryStage: View {
    let story: EffectStory
    let step: EffectStoryStep?
    let drawingSince: Date?
    let previousFocus: Set<EffectStoryLane>

    private enum Metric {
        /// How long the lanes take to fade to a step's focus.
        static let focusSeconds = 0.35
    }

    var body: some View {
        Group {
            if let drawingSince, let step {
                // In the tree only while a step draws, so the schedule needs no pause.
                TimelineView(.animation) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(drawingSince)
                    EffectStoryCanvas(
                        story: story,
                        step: step,
                        progress: elapsed / step.drawSeconds,
                        focusBlend: elapsed / Metric.focusSeconds,
                        previousFocus: previousFocus,
                    )
                }
            } else {
                EffectStoryCanvas(story: story, step: step, progress: 1, focusBlend: 1, previousFocus: previousFocus)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One frame of the picture: four lanes on a shared time axis, in the style
/// of the Effect Estimates charts.
private struct EffectStoryCanvas: View {
    let story: EffectStory
    let step: EffectStoryStep?
    /// How far the step's drawing has come (0…1).
    let progress: Double
    /// How far the lanes have faded from the previous step's focus (0…1).
    let focusBlend: Double
    let previousFocus: Set<EffectStoryLane>

    /// The height of a lane's title line.
    @ScaledMetric(relativeTo: .caption) private var titleBand: CGFloat = 18

    var body: some View {
        let lanes = Lanes(titleBand: titleBand)
        Canvas { context, size in
            let reveal = EffectStoryReveal(step: step, progress: progress)
            let picture = Picture(
                lanes: lanes,
                run: reveal.blend > 0 ? story.single.blended(toward: story.repeated, by: reveal.blend) : story.single,
                reveal: reveal,
                scale: story.scale,
                minX: Lanes.edge,
                maxX: max(Lanes.edge + 1, size.width - Lanes.edge),
                focus: step?.focus ?? Set(EffectStoryLane.allCases),
                previousFocus: previousFocus,
                focusBlend: min(max(focusBlend, 0), 1),
            )
            drawGrid(&context, picture)
            drawDoses(&context, picture)
            drawDopamine(&context, picture)
            if reveal.lanes.contains(.feeling) { drawFeeling(&context, picture) }
            if reveal.lanes.contains(.stores) { drawStores(&context, picture) }
            if reveal.lanes.contains(.energy) { drawEnergy(&context, picture) }
            drawFlights(&context, picture)
            drawClimb(&context, picture)
        }
        .frame(height: lanes.height)
    }

    // MARK: Geometry

    /// Where each lane sits down the canvas, from the title line's height.
    private struct Lanes {
        let titleBand: CGFloat

        static let edge: CGFloat = 5
        static let dopaminePlot: CGFloat = 104
        static let feelingPlot: CGFloat = 50
        static let weightPlot: CGFloat = 38
        static let storesPlot: CGFloat = 40
        static let energyPlot: CGFloat = 50
        /// Room under a lane for a label that hangs below its plot.
        static let hang: CGFloat = 18
        static let hourBand: CGFloat = 20

        var dopamineTop: CGFloat { titleBand }
        var dopamineBase: CGFloat { dopamineTop + Self.dopaminePlot }
        var feelingTitle: CGFloat { dopamineBase + Self.hang }
        var feelingBase: CGFloat { feelingTitle + titleBand + Self.feelingPlot }
        var weightFloor: CGFloat { feelingBase + Self.weightPlot }
        var storesTitle: CGFloat { weightFloor + Self.hang }
        var storesTop: CGFloat { storesTitle + titleBand }
        var storesBottom: CGFloat { storesTop + Self.storesPlot }
        var energyTitle: CGFloat { storesBottom + 12 }
        var energyBase: CGFloat { energyTitle + titleBand + Self.energyPlot }
        var height: CGFloat { energyBase + Self.hourBand }
    }

    /// Everything one frame draws from: the run, how much of it is revealed,
    /// and the value-to-point mapping of each lane.
    private struct Picture {
        let lanes: Lanes
        let run: EffectStory.Run
        let reveal: EffectStoryReveal
        let scale: EffectStory.Scale
        let minX: CGFloat
        let maxX: CGFloat
        let focus: Set<EffectStoryLane>
        let previousFocus: Set<EffectStoryLane>
        let focusBlend: Double

        /// The opacity of a lane out of focus.
        static let dimmed = 0.3

        var samples: Int { run.count }

        func x(_ index: Int) -> CGFloat {
            minX + CGFloat(index) / CGFloat(max(1, samples - 1)) * (maxX - minX)
        }

        func x(hour: Double) -> CGFloat {
            minX + CGFloat(hour / EffectStory.hours) * (maxX - minX)
        }

        /// How many samples a curve drawn `fraction` of the way across covers.
        func count(_ fraction: Double) -> Int {
            min(samples, max(0, Int((fraction * Double(samples)).rounded())))
        }

        func alpha(_ lane: EffectStoryLane) -> Double {
            let from = previousFocus.contains(lane) ? 1 : Self.dimmed
            let to = focus.contains(lane) ? 1 : Self.dimmed
            return from + (to - from) * focusBlend
        }

        func yDopamine(_ value: Double) -> CGFloat {
            lanes.dopamineBase - CGFloat(max(0, value) / scale.dopamine) * Lanes.dopaminePlot
        }

        func yFeeling(_ value: Double) -> CGFloat {
            lanes.feelingBase - CGFloat(value / scale.feeling) * Lanes.feelingPlot
        }

        func yWeight(_ value: Double) -> CGFloat {
            lanes.feelingBase + CGFloat(value / scale.weight) * Lanes.weightPlot
        }

        /// The top of the store's fill.
        func yStore(_ index: Int) -> CGFloat {
            lanes.storesBottom - CGFloat(min(max(run.store[index], 0), 1)) * Lanes.storesPlot
        }

        func yEnergy(_ value: Double) -> CGFloat {
            lanes.energyBase - CGFloat(max(0, value) / scale.energy) * Lanes.energyPlot
        }

        /// The top and bottom edges of the gap between dopamine and its adapted level.
        func gapTop(_ index: Int) -> CGFloat {
            yDopamine(max(run.dopamine[index], run.adapted[index]))
        }

        func gapBottom(_ index: Int) -> CGFloat {
            yDopamine(run.adapted[index])
        }

        /// A line through the first `count` samples, broken wherever `include` is false.
        func line(_ count: Int, y: (Int) -> CGFloat, where include: (Int) -> Bool = { _ in true }) -> Path {
            var path = Path()
            guard count > 1 else { return path }
            var drawing = false
            for index in 0 ..< count {
                guard include(index) else {
                    drawing = false
                    continue
                }
                let point = CGPoint(x: x(index), y: y(index))
                if drawing { path.addLine(to: point) } else { path.move(to: point) }
                drawing = true
            }
            return path
        }

        /// The area between two edges over the first `count` samples.
        func band(_ count: Int, top: (Int) -> CGFloat, bottom: (Int) -> CGFloat) -> Path {
            var path = line(count, y: top)
            guard count > 1 else { return path }
            for index in stride(from: count - 1, through: 0, by: -1) {
                path.addLine(to: CGPoint(x: x(index), y: bottom(index)))
            }
            path.closeSubpath()
            return path
        }
    }

    private enum Stroke {
        static let curve = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
        static let edge = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        static let adapted = StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3])
        static let baseline = StrokeStyle(lineWidth: 1, dash: [4, 4])
        static let hour = StrokeStyle(lineWidth: 1, dash: [2, 4])
        static let guide = StrokeStyle(lineWidth: 1.5, dash: [2, 3])
        static let tip: CGFloat = 3.5
    }

    private static let small = CanvasFont.style(.caption2, weight: .medium)
    private static let strong = CanvasFont.style(.caption2, weight: .semibold, monospacedDigit: true)
    private static let title = CanvasFont.style(.caption, weight: .semibold)

    // MARK: Shared marks

    private func label(
        _ context: inout GraphicsContext, _ string: String, font: CanvasFont = small, color: Color = Theme.secondaryLabel,
        at point: CGPoint, anchor: UnitPoint = .center,
    ) {
        context.draw(context.resolve(CanvasLabel(string, font: font, color: color)), at: point, anchor: anchor)
    }

    private func laneTitle(_ context: inout GraphicsContext, _ picture: Picture, _ string: String, top: CGFloat) {
        label(&context, string, font: Self.title, color: .primary, at: CGPoint(x: picture.minX, y: top + picture.lanes.titleBand / 2 - 2), anchor: .leading)
    }

    private func baseline(_ context: inout GraphicsContext, _ picture: Picture, y: CGFloat, alpha: Double) {
        var path = Path()
        path.move(to: CGPoint(x: picture.minX, y: y))
        path.addLine(to: CGPoint(x: picture.maxX, y: y))
        context.stroke(path, with: .color(.secondary.opacity(0.35 * alpha)), style: Stroke.baseline)
    }

    /// The dot at the leading end of a curve that is still being drawn.
    private func tip(_ context: inout GraphicsContext, _ picture: Picture, count: Int, y: (Int) -> CGFloat, color: Color) {
        guard count > 0, count < picture.samples else { return }
        let center = CGPoint(x: picture.x(count - 1), y: y(count - 1))
        context.fill(Path(ellipseIn: CGRect(x: center.x - Stroke.tip, y: center.y - Stroke.tip, width: Stroke.tip * 2, height: Stroke.tip * 2)), with: .color(color))
    }

    private func gradient(_ color: Color, from top: CGFloat, to bottom: CGFloat, alpha: Double) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: [color.opacity(0.42 * alpha), color.opacity(0.1 * alpha)]),
            startPoint: CGPoint(x: 0, y: top),
            endPoint: CGPoint(x: 0, y: bottom),
        )
    }

    // MARK: Axis

    private func drawGrid(_ context: inout GraphicsContext, _ picture: Picture) {
        let step = 4.0
        var hour = step
        while hour < EffectStory.hours {
            let x = picture.x(hour: hour)
            var line = Path()
            line.move(to: CGPoint(x: x, y: picture.lanes.dopamineTop))
            line.addLine(to: CGPoint(x: x, y: picture.lanes.energyBase))
            context.stroke(line, with: .color(.primary.opacity(0.22)), style: Stroke.hour)
            label(&context, DosePK.shortDuration(minutes: hour * 60), at: CGPoint(x: x, y: picture.lanes.energyBase + 11))
            hour += step
        }
    }

    private func drawDoses(_ context: inout GraphicsContext, _ picture: Picture) {
        let color = Theme.accent
        func mark(_ hour: Double, alpha: Double) {
            let x = picture.x(hour: hour)
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: picture.lanes.dopamineTop))
            guide.addLine(to: CGPoint(x: x, y: picture.lanes.energyBase))
            context.stroke(guide, with: .color(color.opacity(0.28 * alpha)), style: Stroke.guide)
            let dot = CGRect(x: x - Stroke.tip, y: picture.lanes.energyBase - Stroke.tip, width: Stroke.tip * 2, height: Stroke.tip * 2)
            context.fill(Path(ellipseIn: dot), with: .color(color.opacity(alpha)))
        }
        for hour in story.single.doseHours {
            mark(hour, alpha: 1)
        }
        if picture.reveal.blend > 0 {
            for hour in story.repeated.doseHours where !story.single.doseHours.contains(hour) {
                mark(hour, alpha: picture.reveal.blend)
            }
        }
    }

    // MARK: Lanes

    private func drawDopamine(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, reveal = picture.reveal, alpha = picture.alpha(.dopamine)
        let tint = DopaminePalette.dopamine
        laneTitle(&context, picture, String(localized: "Dopamine"), top: 0)
        baseline(&context, picture, y: picture.lanes.dopamineBase, alpha: alpha)
        if reveal.dopamine > 0.25 {
            label(&context, String(localized: "baseline"), at: CGPoint(x: picture.maxX - 2, y: picture.lanes.dopamineBase + 9), anchor: .trailing)
        }

        let gap = picture.count(reveal.gap)
        context.fill(picture.band(gap, top: picture.gapTop, bottom: picture.gapBottom), with: .color(EffectLens.feeling.color.opacity(0.3 * alpha)))

        let adapted = picture.count(reveal.adapted)
        let adaptedY = { (index: Int) in picture.yDopamine(run.adapted[index]) }
        context.stroke(picture.line(adapted, y: adaptedY), with: .color(Theme.secondaryLabel.opacity(alpha)), style: Stroke.adapted)
        tip(&context, picture, count: adapted, y: adaptedY, color: Theme.secondaryLabel)

        let level = picture.count(reveal.dopamine)
        let levelY = { (index: Int) in picture.yDopamine(run.dopamine[index]) }
        context.stroke(picture.line(level, y: levelY), with: .color(tint.opacity(alpha)), style: Stroke.curve)
        tip(&context, picture, count: level, y: levelY, color: tint)

        if reveal.adapted >= 1 {
            // Under the dashed line where it runs lowest across the label's width.
            let low = min(run.adapted[picture.samples - 1], run.adapted[picture.samples / 2])
            label(&context, String(localized: "what your brain is used to"), at: CGPoint(x: picture.maxX - 2, y: picture.yDopamine(low) + 10), anchor: .trailing)
        }
        let middle = picture.samples * 3 / 8
        if reveal.gap >= 1, picture.gapBottom(middle) - picture.gapTop(middle) > 18 {
            label(
                &context, String(localized: "the gap"), font: Self.strong, color: .primary,
                at: CGPoint(x: picture.x(middle), y: (picture.gapTop(middle) + picture.gapBottom(middle)) / 2),
            )
        }
    }

    private func drawFeeling(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, reveal = picture.reveal, alpha = picture.alpha(.feeling)
        laneTitle(&context, picture, String(localized: "Feeling"), top: picture.lanes.feelingTitle)
        baseline(&context, picture, y: picture.lanes.feelingBase, alpha: alpha)
        if reveal.feelingFlight >= 1 {
            let tint = EffectLens.feeling.color
            let top = { (index: Int) in picture.yFeeling(run.feeling[index]) }
            context.fill(
                picture.band(picture.samples, top: top, bottom: { _ in picture.lanes.feelingBase }),
                with: gradient(tint, from: picture.lanes.feelingBase - Lanes.feelingPlot, to: picture.lanes.feelingBase, alpha: alpha),
            )
            context.stroke(picture.line(picture.samples, y: top), with: .color(tint.opacity(alpha)), style: Stroke.edge)
        }
        if reveal.weightFlight >= 1 {
            let tint = EffectLens.crash
            let bottom = { (index: Int) in picture.yWeight(run.weight[index]) }
            context.fill(picture.band(picture.samples, top: { _ in picture.lanes.feelingBase }, bottom: bottom), with: .color(tint.opacity(0.28 * alpha)))
            // The edge is drawn only where there is a weight, so it never doubles the baseline.
            let floor = 0.02 * picture.scale.weight
            context.stroke(picture.line(picture.samples, y: bottom, where: { run.weight[$0] > floor }), with: .color(tint.opacity(0.9 * alpha)), style: Stroke.edge)
            if let peak = run.weight.indices.max(by: { run.weight[$0] < run.weight[$1] }), run.weight[peak] > 0.15 * picture.scale.weight {
                label(&context, String(localized: "weight"), at: CGPoint(x: picture.x(peak), y: bottom(peak) + 10))
            }
        }
    }

    private func drawStores(_ context: inout GraphicsContext, _ picture: Picture) {
        let reveal = picture.reveal, alpha = picture.alpha(.stores), lanes = picture.lanes
        let tint = DopaminePalette.store
        laneTitle(&context, picture, String(localized: "Dopamine stores"), top: lanes.storesTitle)
        let filled = picture.count(reveal.storeFill)
        context.fill(
            picture.band(filled, top: picture.yStore, bottom: { _ in lanes.storesBottom }),
            with: gradient(tint, from: lanes.storesTop, to: lanes.storesBottom, alpha: alpha),
        )
        context.fill(
            picture.band(picture.count(reveal.emptied), top: { _ in lanes.storesTop }, bottom: picture.yStore),
            with: .color(EffectLens.crash.opacity(0.22 * alpha)),
        )
        context.stroke(picture.line(filled, y: picture.yStore), with: .color(tint.opacity(alpha)), style: Stroke.edge)
        tip(&context, picture, count: filled, y: picture.yStore, color: tint)
        let frame = CGRect(x: picture.minX, y: lanes.storesTop, width: picture.maxX - picture.minX, height: Lanes.storesPlot)
        context.stroke(Path(frame), with: .color(.secondary.opacity(0.3 * alpha)), lineWidth: 1)
        if reveal.storeFill > 0.12 {
            label(&context, String(localized: "full"), at: CGPoint(x: picture.minX + 6, y: lanes.storesBottom - 9), anchor: .leading)
        }
    }

    private func drawEnergy(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, alpha = picture.alpha(.energy), lanes = picture.lanes
        let tint = EffectLens.energy.color
        laneTitle(&context, picture, String(localized: "Energy"), top: lanes.energyTitle)
        baseline(&context, picture, y: lanes.energyBase, alpha: alpha)
        let drawn = picture.count(picture.reveal.energy)
        let top = { (index: Int) in picture.yEnergy(run.energy[index]) }
        context.fill(
            picture.band(drawn, top: top, bottom: { _ in lanes.energyBase }),
            with: gradient(tint, from: lanes.energyBase - Lanes.energyPlot, to: lanes.energyBase, alpha: alpha),
        )
        context.stroke(picture.line(drawn, y: top), with: .color(tint.opacity(alpha)), style: Stroke.edge)
        tip(&context, picture, count: drawn, y: top, color: tint)
    }

    // MARK: Step marks

    /// A shape on its way between lanes: the gap becoming Feeling, and the
    /// store's emptied part becoming the weight.
    private func drawFlights(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, lanes = picture.lanes
        func mix(_ from: CGFloat, _ to: CGFloat, _ k: Double) -> CGFloat {
            from + (to - from) * CGFloat(k)
        }
        let feeling = picture.reveal.feelingFlight
        if feeling > 0, feeling < 1 {
            let path = picture.band(
                picture.samples,
                top: { mix(picture.gapTop($0), picture.yFeeling(run.feeling[$0]), feeling) },
                bottom: { mix(picture.gapBottom($0), lanes.feelingBase, feeling) },
            )
            context.fill(path, with: .color(EffectLens.feeling.color.opacity(0.3 + 0.2 * feeling)))
        }
        let weight = picture.reveal.weightFlight
        if weight > 0, weight < 1 {
            let path = picture.band(
                picture.samples,
                top: { _ in mix(lanes.storesTop, lanes.feelingBase, weight) },
                bottom: { mix(picture.yStore($0), picture.yWeight(run.weight[$0]), weight) },
            )
            context.fill(path, with: .color(EffectLens.crash.opacity(0.28)))
        }
    }

    /// Two markers on the dopamine and Feeling curves: one at the Feeling
    /// peak, one riding past it and reporting how far each curve has fallen.
    private func drawClimb(_ context: inout GraphicsContext, _ picture: Picture) {
        guard let climb = picture.reveal.climb else { return }
        let run = picture.run, lanes = picture.lanes
        let riding = story.feelingPeak + Int((Double(story.afterPeak - story.feelingPeak) * climb).rounded())
        func mark(_ index: Int, color: Color) {
            let x = picture.x(index)
            var rule = Path()
            rule.move(to: CGPoint(x: x, y: lanes.dopamineTop))
            rule.addLine(to: CGPoint(x: x, y: lanes.feelingBase))
            context.stroke(rule, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            for y in [picture.yDopamine(run.dopamine[index]), picture.yFeeling(run.feeling[index])] {
                context.fill(Path(ellipseIn: CGRect(x: x - Stroke.tip, y: y - Stroke.tip, width: Stroke.tip * 2, height: Stroke.tip * 2)), with: .color(color))
            }
        }
        mark(story.feelingPeak, color: Theme.secondaryLabel)
        mark(riding, color: Theme.accent)
        // A fall shows once it rounds to a whole percent: dopamine is still
        // cresting when Feeling peaks, and "-0%" says nothing.
        func fall(_ fraction: Double, y: CGFloat) {
            guard fraction >= 0.005 else { return }
            let text = (-fraction).formatted(.percent.precision(.fractionLength(0)))
            label(&context, text, font: Self.strong, color: .primary, at: CGPoint(x: picture.x(riding) + 7, y: y - 11), anchor: .leading)
        }
        fall(story.dopamineFall(at: riding), y: picture.yDopamine(run.dopamine[riding]))
        fall(story.feelingFall(at: riding), y: picture.yFeeling(run.feeling[riding]))
    }
}
