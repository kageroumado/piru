import SwiftUI

// MARK: - Player

@Observable
@MainActor
final class EffectStoryPlayer {
    private(set) var story: EffectStory?
    private(set) var step: EffectStoryStep?
    private(set) var drawingSince: Date?
    private(set) var previousFocus = Set(EffectStoryLane.allCases)
    private(set) var isPlaying = false
    private(set) var runID = 0
    private var shownAt = Date.distantPast

    func load() async {
        guard story == nil else { return }
        let name = EffectStory.substance
        let pharmacology = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])
        guard let params = SubstanceModelDatabase.params(name: name, pharmacology: pharmacology[name]) else { return }
        story = await EffectStory.make(params: params)
    }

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
                Text("An example: one 40 mg dose of amphetamine by mouth at 08:00, as the model estimates it.")
            }
        }
    }
}

// MARK: - Caption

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

    static func overview(of story: EffectStory) -> String {
        let feeling = Int(story.hour(at: story.feelingPeak).rounded())
        let delay = DosePK.shortDuration(minutes: story.singleSleep.delayHours * 60)
        return String(localized: "One modeled dose. Feeling peaks around hour \(feeling), while wakefulness delays sleep by about \(delay).")
    }

    func sentence(for story: EffectStory) -> String {
        switch self {
        case .dose:
            return String(localized: "You take a dose. Dopamine rises and stays elevated for hours.")
        case .adapts:
            return String(localized: "Your brain adapts toward that higher level.")
        case .gap:
            return String(localized: "Feeling tracks the gap above what your brain has adapted to.")
        case .climb:
            let dopamine = Self.percent(story.dopamineFall(at: story.afterPeak))
            let feeling = Self.percent(story.feelingFall(at: story.afterPeak))
            return String(localized: "Effects feel strongest while dopamine is rising. 2 hours after the peak, dopamine is down \(dopamine) while Feeling is down \(feeling).")
        case .energy:
            return String(localized: "Energy and focus adapt more slowly, declining steadily and outlasting Feeling.")
        case .sleepTail:
            let tail = DosePK.shortDuration(minutes: story.singleSleep.dissociationTailHours * 60)
            return String(localized: "Body wakefulness adapts least of all, staying active about \(tail) after Feeling settles and setting your Sleep Horizon.")
        case .again:
            let hour = Int(EffectStory.repeatHour)
            let rise = Self.percent(story.repeatDopamineRise)
            let extraSleep = DosePK.shortDuration(minutes: story.repeatSleepExtraHours * 60)
            let ratio = story.repeatFeelingRatio
            if ratio < 0.9 {
                return String(localized: "The same dose again at hour \(hour): dopamine climbs \(rise) higher, the second Feeling peak is \(Self.percent(1 - ratio)) smaller, and sleep shifts \(extraSleep) later.")
            }
            if ratio > 1.1 {
                return String(localized: "The same dose again at hour \(hour): dopamine climbs \(rise) higher, Feeling rises \(Self.percent(ratio - 1)) above the first peak, and sleep shifts \(extraSleep) later.")
            }
            return String(localized: "The same dose again at hour \(hour): dopamine climbs \(rise) higher, Feeling matches the first peak, and sleep shifts \(extraSleep) later.")
        }
    }
}

// MARK: - Transport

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

    private var duration: String {
        Duration.seconds(EffectStoryStep.totalSeconds.rounded()).formatted(.units(allowed: [.seconds], width: .narrow))
    }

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

private struct EffectStoryStage: View {
    let story: EffectStory
    let step: EffectStoryStep?
    let drawingSince: Date?
    let previousFocus: Set<EffectStoryLane>

    private enum Metric {
        static let focusSeconds = 0.35
    }

    var body: some View {
        Group {
            if let drawingSince, let step {
                #if os(Android)
                    TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
                        let elapsed = timeline.date.timeIntervalSince(drawingSince)
                        EffectStoryCanvas(
                            story: story,
                            step: step,
                            progress: elapsed / step.drawSeconds,
                            focusBlend: elapsed / Metric.focusSeconds,
                            previousFocus: previousFocus,
                        )
                    }
                #else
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
                #endif
            } else {
                EffectStoryCanvas(story: story, step: step, progress: 1, focusBlend: 1, previousFocus: previousFocus)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct EffectStoryCanvas: View {
    let story: EffectStory
    let step: EffectStoryStep?
    let progress: Double
    let focusBlend: Double
    let previousFocus: Set<EffectStoryLane>

    @ScaledMetric(relativeTo: .caption) private var titleBand: CGFloat = 18

    private static let wakeTint = Oklch(l: 0.64, c: 0.13, h: 255).displayP3.color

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
            if reveal.lanes.contains(.energy) { drawEnergy(&context, picture) }
            if reveal.lanes.contains(.wakefulness) { drawWakefulness(&context, picture) }
            drawFlights(&context, picture)
            drawClimb(&context, picture)
        }
        .frame(height: lanes.height)
    }

    // MARK: Geometry

    private struct Lanes {
        let titleBand: CGFloat

        static let edge: CGFloat = 5
        static let dopaminePlot: CGFloat = 100
        static let feelingPlot: CGFloat = 52
        static let energyPlot: CGFloat = 52
        static let wakePlot: CGFloat = 46
        static let gap: CGFloat = 14
        static let hourBand: CGFloat = 20

        var dopamineTop: CGFloat { titleBand }
        var dopamineBase: CGFloat { dopamineTop + Self.dopaminePlot }
        var feelingTitle: CGFloat { dopamineBase + Self.gap + 4 }
        var feelingTop: CGFloat { feelingTitle + titleBand }
        var feelingBottom: CGFloat { feelingTop + Self.feelingPlot }
        func feelingZeroY(scale: EffectStory.Scale) -> CGFloat {
            let span = max(scale.feeling - scale.feelingFloor, 0.0001)
            return feelingTop + CGFloat(scale.feeling / span) * Self.feelingPlot
        }
        var feelingBase: CGFloat { feelingBottom }
        var energyTitle: CGFloat { feelingBase + Self.gap }
        var energyBase: CGFloat { energyTitle + titleBand + Self.energyPlot }
        var wakeTitle: CGFloat { energyBase + Self.gap }
        var wakeBase: CGFloat { wakeTitle + titleBand + Self.wakePlot }
        var height: CGFloat { wakeBase + Self.hourBand }
    }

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

        static let dimmed = 0.3

        var samples: Int { run.count }

        func x(_ index: Int) -> CGFloat {
            minX + CGFloat(index) / CGFloat(max(1, samples - 1)) * (maxX - minX)
        }

        func x(hour: Double) -> CGFloat {
            minX + CGFloat(hour / EffectStory.hours) * (maxX - minX)
        }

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

        var feelingZeroY: CGFloat {
            lanes.feelingZeroY(scale: scale)
        }

        func yFeeling(_ value: Double) -> CGFloat {
            let span = max(scale.feeling - scale.feelingFloor, 0.0001)
            return lanes.feelingTop + CGFloat((scale.feeling - value) / span) * Lanes.feelingPlot
        }

        func yEnergy(_ value: Double) -> CGFloat {
            lanes.energyBase - CGFloat(max(0, value) / scale.energy) * Lanes.energyPlot
        }

        func yWake(_ value: Double) -> CGFloat {
            lanes.wakeBase - CGFloat(max(0, value) / scale.wakefulness) * Lanes.wakePlot
        }

        func gapTop(_ index: Int) -> CGFloat {
            yDopamine(max(run.dopamine[index], run.adapted[index]))
        }

        func gapBottom(_ index: Int) -> CGFloat {
            yDopamine(run.adapted[index])
        }

        func line(_ count: Int, y: (Int) -> CGFloat) -> Path {
            var path = Path()
            guard count > 1 else { return path }
            path.move(to: CGPoint(x: x(0), y: y(0)))
            for index in 1 ..< count {
                path.addLine(to: CGPoint(x: x(index), y: y(index)))
            }
            return path
        }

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

    private func tip(_ context: inout GraphicsContext, _ picture: Picture, count: Int, y: (Int) -> CGFloat, color: Color) {
        guard count > 0, count < picture.samples else { return }
        let center = CGPoint(x: picture.x(count - 1), y: y(count - 1))
        context.fill(Path(ellipseIn: CGRect(x: center.x - Stroke.tip, y: center.y - Stroke.tip, width: Stroke.tip * 2, height: Stroke.tip * 2)), with: .color(color))
    }

    private func gradient(_ color: Color, from top: CGFloat, to bottom: CGFloat, alpha: Double) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: [color.opacity(0.40 * alpha), color.opacity(0.08 * alpha)]),
            startPoint: CGPoint(x: 0, y: top),
            endPoint: CGPoint(x: 0, y: bottom),
        )
    }

    // MARK: Axis & marks

    private func drawGrid(_ context: inout GraphicsContext, _ picture: Picture) {
        let step = 4.0
        var hour = step
        while hour < EffectStory.hours {
            let x = picture.x(hour: hour)
            var line = Path()
            line.move(to: CGPoint(x: x, y: picture.lanes.dopamineTop))
            line.addLine(to: CGPoint(x: x, y: picture.lanes.wakeBase))
            context.stroke(line, with: .color(.primary.opacity(0.22)), style: Stroke.hour)
            label(&context, DosePK.shortDuration(minutes: hour * 60), at: CGPoint(x: x, y: picture.lanes.wakeBase + 11))
            hour += step
        }
    }

    private func drawDoses(_ context: inout GraphicsContext, _ picture: Picture) {
        let color = Theme.accent
        func mark(_ hour: Double, alpha: Double) {
            let x = picture.x(hour: hour)
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: picture.lanes.dopamineTop))
            guide.addLine(to: CGPoint(x: x, y: picture.lanes.wakeBase))
            context.stroke(guide, with: .color(color.opacity(0.28 * alpha)), style: Stroke.guide)
            let dot = CGRect(x: x - Stroke.tip, y: picture.lanes.wakeBase - Stroke.tip, width: Stroke.tip * 2, height: Stroke.tip * 2)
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
            let low = min(run.adapted[picture.samples - 1], run.adapted[picture.samples / 2])
            label(&context, String(localized: "what your brain is used to"), at: CGPoint(x: picture.maxX - 2, y: picture.yDopamine(low) + 10), anchor: .trailing)
        }
        let middle = picture.samples / 5
        if reveal.gap >= 1, picture.gapBottom(middle) - picture.gapTop(middle) > 16 {
            label(
                &context, String(localized: "the gap"), font: Self.strong, color: .primary,
                at: CGPoint(x: picture.x(middle), y: (picture.gapTop(middle) + picture.gapBottom(middle)) / 2),
            )
        }
    }

    private func drawFeeling(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, reveal = picture.reveal, alpha = picture.alpha(.feeling)
        let lens = EffectLens.feeling
        let zeroY = picture.feelingZeroY
        laneTitle(&context, picture, String(localized: "Feeling"), top: picture.lanes.feelingTitle)
        baseline(&context, picture, y: zeroY, alpha: alpha)
        if reveal.feelingFlight >= 1 {
            let posTop = { (index: Int) in picture.yFeeling(max(0, run.feeling[index])) }
            context.fill(
                picture.band(picture.samples, top: posTop, bottom: { _ in zeroY }),
                with: gradient(lens.color, from: picture.lanes.feelingTop, to: zeroY, alpha: alpha),
            )
            if picture.scale.feelingFloor < 0 {
                let fullY = picture.yFeeling(-lens.fullCrashDepth)
                let negBottom = { (index: Int) in picture.yFeeling(min(0, run.feeling[index])) }
                let fillStops = lens.negativeFillStops().map {
                    Gradient.Stop(color: $0.color.opacity(alpha), location: $0.location)
                }
                context.fill(
                    picture.band(picture.samples, top: { _ in zeroY }, bottom: negBottom),
                    with: .linearGradient(
                        Gradient(stops: fillStops),
                        startPoint: CGPoint(x: 0, y: zeroY),
                        endPoint: CGPoint(x: 0, y: fullY),
                    ),
                )
                let strokeStops = lens.negativeStrokeStops().map {
                    Gradient.Stop(color: $0.color.opacity(alpha), location: $0.location)
                }
                context.stroke(
                    picture.line(picture.samples, y: { picture.yFeeling(run.feeling[$0]) }),
                    with: .linearGradient(
                        Gradient(stops: strokeStops),
                        startPoint: CGPoint(x: 0, y: zeroY),
                        endPoint: CGPoint(x: 0, y: fullY),
                    ),
                    style: Stroke.edge,
                )
            } else {
                context.stroke(
                    picture.line(picture.samples, y: { picture.yFeeling(run.feeling[$0]) }),
                    with: .color(lens.color.opacity(alpha)),
                    style: Stroke.edge,
                )
            }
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

    private func drawWakefulness(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run, alpha = picture.alpha(.wakefulness), lanes = picture.lanes
        let tint = Self.wakeTint
        laneTitle(&context, picture, String(localized: "Wakefulness"), top: lanes.wakeTitle)
        baseline(&context, picture, y: lanes.wakeBase, alpha: alpha)
        let drawn = picture.count(picture.reveal.wakefulness)
        let top = { (index: Int) in picture.yWake(run.wakefulness[index]) }
        context.fill(
            picture.band(drawn, top: top, bottom: { _ in lanes.wakeBase }),
            with: gradient(tint, from: lanes.wakeBase - Lanes.wakePlot, to: lanes.wakeBase, alpha: alpha),
        )
        context.stroke(picture.line(drawn, y: top), with: .color(tint.opacity(alpha)), style: Stroke.edge)
        tip(&context, picture, count: drawn, y: top, color: tint)
    }

    // MARK: Flights & climb marker

    private func drawFlights(_ context: inout GraphicsContext, _ picture: Picture) {
        let run = picture.run
        let feeling = picture.reveal.feelingFlight
        if feeling > 0, feeling < 1 {
            func mix(_ from: CGFloat, _ to: CGFloat, _ k: Double) -> CGFloat {
                from + (to - from) * CGFloat(k)
            }
            let path = picture.band(
                picture.samples,
                top: { mix(picture.gapTop($0), picture.yFeeling(max(0, run.feeling[$0])), feeling) },
                bottom: { mix(picture.gapBottom($0), picture.feelingZeroY, feeling) },
            )
            context.fill(path, with: .color(EffectLens.feeling.color.opacity(0.3 + 0.2 * feeling)))
        }
    }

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
        func fall(_ fraction: Double, y: CGFloat) {
            guard fraction >= 0.005 else { return }
            let text = (-fraction).formatted(.percent.precision(.fractionLength(0)))
            label(&context, text, font: Self.strong, color: .primary, at: CGPoint(x: picture.x(riding) + 7, y: y - 11), anchor: .leading)
        }
        fall(story.dopamineFall(at: riding), y: picture.yDopamine(run.dopamine[riding]))
        fall(story.feelingFall(at: riding), y: picture.yFeeling(run.feeling[riding]))
    }
}
