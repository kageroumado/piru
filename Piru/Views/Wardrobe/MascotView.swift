import MetalKit
import QuartzCore
import SwiftUI

/// Piru, moving: the state between frames, and the taps and drags that reach them.
@MainActor
final class MascotActor: NSObject, MTKViewDelegate {
    var outfit = Outfit.first
    var dark = false
    var mood = MascotMood.calm
    var atDesk = false
    var isStill = false {
        didSet { view.map(applyPace) }
    }

    var isActive = true {
        didSet {
            if !isActive { lastFrame = nil }
            view.map(applyPace)
        }
    }

    private weak var view: MTKView?
    private var clock: Float = 0
    private var lastFrame: CFTimeInterval?
    private var moods = SIMD4<Float>(1, 0, 0, 0)
    private var sinceReaction: Float = .infinity
    private var framing: MascotFraming?
    private var spin: Float = 0
    private var isDragging = false

    private enum Pace {
        /// The length of a hop, and how long Piru stays pleased after it.
        static let hop: Float = 0.9
        static let pleased: Float = 1.4
        /// While a reaction's last piece of confetti may still be in the air.
        static let busy: Float = 2.6
        static let calmRate = 30
        static let busyRate = 60
    }

    /// Something nice happened: a hop, a smile, and whatever the pieces do.
    func react() {
        sinceReaction = 0
        view.map(applyPace)
    }

    func drag(by points: CGFloat) {
        isDragging = true
        spin += Float(points) * 0.012
        redraw()
    }

    func letGo() {
        isDragging = false
        // Come back the short way round.
        spin = remainder(spin, 2 * .pi)
        redraw()
    }

    func attach(_ view: MTKView) {
        self.view = view
        view.delegate = self
        applyPace(view)
    }

    func redraw() {
        guard isStill, let view else { return }
        #if canImport(UIKit)
            view.setNeedsDisplay()
        #else
            view.needsDisplay = true
        #endif
    }

    private func applyPace(_ view: MTKView) {
        let thermalPaused = ProcessInfo.processInfo.thermalState == .critical
        let paused = isStill || !isActive || thermalPaused
        view.isPaused = paused
        view.enableSetNeedsDisplay = isStill && isActive
        let rate = sinceReaction < Pace.busy && !ProcessInfo.processInfo.isLowPowerModeEnabled ? Pace.busyRate : Pace.calmRate
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
        if isStill, isActive { redraw() }
    }

    func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {
        redraw()
    }

    func draw(in view: MTKView) {
        guard isActive, let renderer = MascotRenderer.shared, view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = renderer.queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        let now = CACurrentMediaTime()
        let step = isStill ? 0 : Float(min(0.05, now - (lastFrame ?? now)))
        lastFrame = now
        let wasBusy = sinceReaction < Pace.busy
        advance(by: step)
        if wasBusy, sinceReaction >= Pace.busy { applyPace(view) }

        let goal = MascotFraming(outfit)
        if framing == nil || isStill { framing = goal }
        framing?.approach(goal, by: min(1, step * 6))
        let aspect = Float(view.drawableSize.width / view.drawableSize.height)
        renderer.draw(
            scene(), at: MascotMoment(time: clock, moods: moods, sinceReaction: isStill ? .infinity : sinceReaction),
            camera: .stage(framing ?? goal, aspect: aspect), into: encoder,
        )
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private func advance(by step: Float) {
        clock += step
        sinceReaction += step
        if !isDragging { spin *= pow(0.96, step * 60) }
        let isPleased = mood == .glad || sinceReaction < Pace.pleased
        let goal = isPleased ? MascotMood.glad : mood
        for each in MascotMood.allCases {
            let target: Float = each == goal ? 1 : 0
            // At rest there is nothing to melt into: the mood is simply on.
            moods[each.rawValue] = isStill ? (each == mood ? 1 : 0) : moods[each.rawValue] + (target - moods[each.rawValue]) * min(1, step * (isPleased ? 9 : 3.5))
        }
    }

    /// The pill's own motion: a slow bob and sway, and the hop.
    private func scene() -> MascotScene {
        let isHopping = !isStill && sinceReaction < Pace.hop
        let isGlad = mood == .glad || isHopping
        var bob: Float = 0, tilt: Float = 0, sway: Float = 0.12, squash: Float = 1
        if !isStill {
            let speed: Float = switch mood {
            case .sleepy: 0.7
            case .resting: 1
            default: 1.6
            }
            bob = sin(clock * speed) * 0.05
            tilt = mood == .sleepy ? 0.12 + sin(clock * 0.7) * 0.03 : sin(clock * 0.9) * 0.04
            sway = sin(clock * 0.5) * 0.3
        }
        if isHopping {
            let progress = sinceReaction / Pace.hop
            bob += abs(sin(progress * 2 * .pi)) * 0.28
            squash = 1 + sin(progress * 4 * .pi) * 0.05
        }
        let face: MascotScene.Face = isGlad ? .happy : mood == .sleepy ? .sleepy : .open
        let prop: MascotScene.Prop? = isGlad ? nil : mood == .sleepy ? .zzz : mood == .resting ? .cup : nil
        return MascotScene(
            outfit: outfit, dark: dark, face: face, blinking: !isStill && clock.truncatingRemainder(dividingBy: 3.6) < 0.12 && clock > 1,
            prop: prop, atDesk: atDesk,
            stance: MascotMotion.matrix(at: [0, bob, 0], turn: [0, sway + spin, tilt], scale: [1 / squash, squash, 1 / squash]),
            // On a dark ground a shadow would glow.
            lift: dark ? nil : max(0, bob),
        )
    }
}

/// Piru in 3D. Drag to turn them, tap to please them.
struct MascotView: View {
    let outfit: Outfit
    var mood: MascotMood = .calm
    /// Counts up each time something nice happens to Piru.
    var pleased = 0
    var atDesk = false
    /// Whether what is behind Piru is dark, where that is not the color scheme's to say.
    var onDark: Bool?

    @State private var actor = MascotActor()
    @State private var lastDrag: CGFloat = 0
    @State private var taps = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        MascotCanvas(
            actor: actor, outfit: outfit, mood: mood, dark: onDark ?? (colorScheme == .dark),
            atDesk: atDesk, isStill: reduceMotion, isActive: scenePhase == .active,
        )
        .contentShape(Rectangle())
        .onTapGesture {
            taps += 1
            actor.react()
        }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    actor.drag(by: value.translation.width - lastDrag)
                    lastDrag = value.translation.width
                }
                .onEnded { _ in
                    lastDrag = 0
                    actor.letGo()
                },
        )
        .onChange(of: pleased) { actor.react() }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Piru"))
        .accessibilityValue(Text(outfit.spokenPieces))
        .accessibilityAddTraits(.isImage)
    }
}

#if canImport(UIKit)
    private typealias PlatformRepresentable = UIViewRepresentable
#else
    private typealias PlatformRepresentable = NSViewRepresentable
#endif

private struct MascotCanvas: PlatformRepresentable {
    let actor: MascotActor
    let outfit: Outfit
    let mood: MascotMood
    let dark: Bool
    let atDesk: Bool
    let isStill: Bool
    let isActive: Bool

    private func make() -> MTKView {
        let view = MTKView(frame: .zero, device: MascotRenderer.shared?.device)
        view.colorPixelFormat = MascotRenderer.colorFormat
        #if os(macOS)
            view.colorspace = MascotRenderer.colorSpace
        #else
            // `MTKView.colorspace` is macOS-only; on iOS the drawable's layer carries the tag.
            (view.layer as? CAMetalLayer)?.colorspace = MascotRenderer.colorSpace
        #endif
        view.depthStencilPixelFormat = MascotRenderer.depthFormat
        view.sampleCount = MascotRenderer.samples
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        actor.attach(view)
        return view
    }

    private func update() {
        if actor.mood != mood, mood == .glad { actor.react() }
        actor.outfit = outfit
        actor.mood = mood
        actor.dark = dark
        actor.atDesk = atDesk
        if actor.isStill != isStill { actor.isStill = isStill }
        if actor.isActive != isActive { actor.isActive = isActive }
        actor.redraw()
    }

    #if canImport(UIKit)
        func makeUIView(context _: Context) -> MTKView {
            let view = make()
            view.isOpaque = false
            view.backgroundColor = .clear
            return view
        }

        func updateUIView(_: MTKView, context _: Context) {
            update()
        }

        static func dismantleUIView(_ uiView: MTKView, coordinator _: ()) {
            uiView.isPaused = true
            uiView.delegate = nil
        }
    #else
        func makeNSView(context _: Context) -> MTKView {
            let view = make()
            view.layer?.isOpaque = false
            return view
        }

        func updateNSView(_: MTKView, context _: Context) {
            update()
        }

        static func dismantleNSView(_ nsView: MTKView, coordinator _: ()) {
            nsView.isPaused = true
            nsView.delegate = nil
        }
    #endif
}

/// A still picture of a whole outfit, or of one piece up close.
struct MascotPicture: View {
    let outfit: Outfit
    var piece: String?
    let side: CGFloat

    @State private var picture: CGImage?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var request: MascotPictures.Request {
        .init(outfit: outfit, piece: piece, dark: colorScheme == .dark, pixels: Int(side * displayScale))
    }

    var body: some View {
        ZStack {
            if let picture {
                Image(decorative: picture, scale: displayScale)
                    .resizable()
            }
        }
        .frame(width: side, height: side)
        .task(id: request) { picture = await MascotPictures.shared.picture(request) }
        .accessibilityHidden(true)
    }
}
