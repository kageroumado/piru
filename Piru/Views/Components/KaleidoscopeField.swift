import SwiftUI

/// Everything about one frame of the Kaleidoscope scene that depends on the
/// clock, as the small numbers the shader takes.
///
/// Computed here in double precision and handed over reduced: the backdrop's
/// clock is seconds since 2001, about 8e8, and a 32-bit float that large steps
/// in units of a minute. Each value below is periodic, so it wraps to a small
/// range before it is narrowed.
///
/// Only the clock moves it, and slowly. Not the device's tilt: following the
/// hand takes thirty frames a second of the app's most expensive drawing,
/// which lagged on a recent phone and is out of reach of the older ones many
/// people run this on. And never the screen's scrolling: a flick would spin
/// the whole picture in a fraction of a second, and a full-screen pattern
/// changing that fast is a seizure risk.
nonisolated struct KaleidoscopeMotion: Equatable, Sendable {
    /// The mirror's turn, in radians: the whole picture rotating.
    let rotation: Float
    /// Where the eye is in the folded space: on the scene's line, as far
    /// along it as the clock has carried it. The space repeats every two
    /// tiles, so the distance along is within that.
    let origin: SIMD3<Float>
    /// Which way the eye faces, as a turn about the upright axis and a nod,
    /// in radians.
    let orbit: SIMD2<Float>
    /// The fold's constant. It sets the shape of everything, and it sways a
    /// little about the pattern's own, so the filaments slowly bend and
    /// regroup.
    let fold: SIMD3<Float>
    /// How wide the eye's view is.
    let zoom: Float
    /// Where each of the melt's four waves is in its cycle, in radians.
    let meltPhases: SIMD4<Float>
    /// The halls: where the eye is in the building, which way it looks off
    /// the tunnel's axis, and how far it has rolled, in radians.
    let hallEye: SIMD3<Float>
    let hallLook: SIMD2<Float>
    let hallRoll: Float
    /// The hue the nearest depth is lit in, in degrees, `0 ..< 360`. The
    /// farther depths run on round the wheel from it: see
    /// ``KaleidoscopeLight``.
    let hue: Double
    /// The fold's center as a unit point of the canvas: its exact middle.
    let center: SIMD2<Float>

    /// Seconds for one turn of the mirror, one pass of the eye through a
    /// cell, each of the heading's two swings, each of the fold's three
    /// sways, one breath of the zoom and each of the melt's four waves.
    /// Pairwise coprime, so the same picture does not come round again for
    /// days.
    static let turnPeriod: Double = 601
    static let flightPeriod: Double = 307
    static let orbitPeriods: (x: Double, y: Double) = (173, 127)
    static let foldPeriods: (x: Double, y: Double, z: Double) = (89, 113, 149)
    static let breathPeriod: Double = 53
    static let meltPeriods: (Double, Double, Double, Double) = (37, 59, 47, 211)
    /// The halls: units of the building flown a second, a thirtieth of the
    /// tunnel's width; seconds for each of the eye's two wanders across the
    /// tunnel and each of its two glances aside; and the stretch of tunnel
    /// flown before the eye is carried back to its start. The building does
    /// not repeat along the tunnel, so there is one jump at the end of each
    /// stretch: once in seventeen hours of looking.
    static let hallPace: Double = 1.0 / 30
    static let hallWanders: (x: Double, y: Double) = (137, 181)
    static let hallGlances: (x: Double, y: Double) = (97, 131)
    static let hallStretch: Double = 2000
    /// The colors' pace: the seconds a whole turn of the wheel would take,
    /// half an hour. Slow enough that a glance never catches it moving, and
    /// fast enough that the next glance, minutes later, finds it changed. It
    /// runs on the wall's clock whatever the scene's speed.
    static let huePeriod: Double = 1801
    /// The part of the wheel the travelling colors keep to: from teal up
    /// through blue, violet, pink and red to yellow, and back the way they
    /// came. No green: the picture shows ``KaleidoscopeLight/span`` degrees
    /// ahead of this hue and the ground and the accent sit up to 70 ahead of
    /// it (`KaleidoscopePalette`), so anywhere between these two ends one of
    /// them is green, and by day that makes the pearl ground mint and every
    /// button a pharmacy's green. A hue the person picks is theirs to pick.
    static let hueShore: Double = 172
    static let hueReach: Double = 236
    /// Seconds for the colors to go out to the far end and come back.
    static let hueRound: Double = huePeriod * 2 * hueReach / 360

    /// The heading the eye rests at and how far it swings either side.
    private static let orbitRest = SIMD2<Double>(0.35, 0)
    private static let orbitSwing = SIMD2<Double>(0.30, 0.22)
    /// How far the fold sways about the pattern's constant.
    private static let foldSway = 0.012
    /// The hue at time zero: violet, running on through grape to pink, the
    /// skin's own colors.
    static let hueRest: Double = 280

    /// `time` is the scene's own clock, which a speed setting runs faster or
    /// slower than the wall's; `wallTime` is the wall's, which the colors
    /// keep. Both are zero in the frame Reduce Motion holds.
    init(time: Double, wallTime: Double, scene: KaleidoscopeScene) {
        rotation = Float(Self.wrapped(time, period: Self.turnPeriod) * 2 * .pi)

        let cell = 2 * scene.pattern.tile
        origin = SIMD3(
            Float(scene.flight.x),
            Float(scene.flight.y),
            Float(Self.wrapped(scene.flight.start / cell + Self.wrapped(time, period: Self.flightPeriod), period: 1) * cell),
        )

        orbit = SIMD2(
            Float(Self.orbitRest.x + Self.orbitSwing.x * Self.swing(time, period: Self.orbitPeriods.x)),
            Float(Self.orbitRest.y + Self.orbitSwing.y * Self.swing(time, period: Self.orbitPeriods.y)),
        )

        let sway = Self.foldPeriods
        fold = SIMD3(
            Float(scene.pattern.fold.x + Self.foldSway * Self.swing(time, period: sway.x)),
            Float(scene.pattern.fold.y + Self.foldSway * Self.swing(time, period: sway.y)),
            Float(scene.pattern.fold.z + Self.foldSway * Self.swing(time, period: sway.z)),
        )

        zoom = Float(scene.view + 0.08 * Self.swing(time, period: Self.breathPeriod))
        let melt = Self.meltPeriods
        meltPhases = SIMD4(
            Float(Self.wrapped(time, period: melt.0) * 2 * .pi),
            Float(Self.wrapped(time, period: melt.1) * 2 * .pi),
            Float(Self.wrapped(time, period: melt.2) * 2 * .pi),
            Float(Self.wrapped(time, period: melt.3) * 2 * .pi),
        )
        hallEye = SIMD3(
            Float(0.05 * Self.swing(time, period: Self.hallWanders.x)),
            Float(0.05 * cos(Self.wrapped(time, period: Self.hallWanders.y) * 2 * .pi)),
            Float(Self.wrapped(time, period: Self.hallStretch / Self.hallPace) * Self.hallStretch),
        )
        hallLook = SIMD2(
            Float(0.22 * Self.swing(time, period: Self.hallGlances.x)),
            Float(0.16 * Self.swing(time, period: Self.hallGlances.y)),
        )
        // One roll in five to thirteen minutes, by the seed, either way.
        let rollPeriod = 7 / abs(scene.pattern.hallRoll)
        hallRoll = Float((scene.pattern.hallRoll < 0 ? -1 : 1) * Self.wrapped(time, period: rollPeriod) * 2 * .pi)
        hue = scene.fixedHue ?? Self.hue(at: wallTime)
        center = SIMD2(0.5, 0.5)
    }

    /// The hue the travelling colors are at, in degrees, `0 ..< 360`. The
    /// app's own colors follow the same clock: see `KaleidoscopeTint`.
    ///
    /// A fold, never a jump: the hue turns round at each end of its reach, so
    /// two frames are always neighbors on the wheel.
    static func hue(at time: Double) -> Double {
        let start = (hueRest - hueShore) / (2 * hueReach)
        return hue(round: start + wrapped(time, period: hueRound))
    }

    /// The hue a `fraction` of the way through the colors' round: out from
    /// ``hueShore`` over the first half, back over the second.
    static func hue(round fraction: Double) -> Double {
        let along = wrapped(fraction, period: 1) * 2 * hueReach
        let out = along <= hueReach ? along : 2 * hueReach - along
        return wrapped((hueShore + out) / 360, period: 1) * 360
    }

    /// `time / period`, as the fraction of the current period: `0 ..< 1`.
    private static func wrapped(_ time: Double, period: Double) -> Double {
        let fraction = (time / period).truncatingRemainder(dividingBy: 1)
        return fraction < 0 ? fraction + 1 : fraction
    }

    /// A sine with this period, zero at time zero.
    private static func swing(_ time: Double, period: Double) -> Double {
        sin(wrapped(time, period: period) * 2 * .pi)
    }
}

/// What the Kaleidoscope's scene is drawn from, apart from the clock: the
/// pattern a seed grew, the line the eye flies down in it, and what the person
/// has set. See `KaleidoscopeSettings`.
nonisolated struct KaleidoscopeScene: Equatable, Sendable {
    var pattern: KaleidoscopePattern
    var flight: KaleidoscopeFlight
    /// How many mirrors fold the picture: 0, 1, 4 or 6.
    var mirrors: Int
    /// How wide the eye's view is: 1.6 takes in the most, 0.5 stands close.
    var view: Double
    /// How far the view runs before the mirrors fold it, 0 to 1.
    var melt: Double
    /// The hue the colors are held at, or `nil` while they travel.
    var fixedHue: Double?
    var engine = KaleidoscopeEngine.fractal
    /// The halls: how many times the block is cut, and the width of a line
    /// in shaded pixels.
    var cuts = 4.0
    var lineWidth = 1.05
    /// How far the picture is blurred, 0 to 1, for a page that is easier to
    /// read over it.
    var blur = 0.0

    /// Frames a second. Under a ring of mirrors the scene is run for one
    /// wedge (``KaleidoscopeWedge``), a sixth of the folds with six mirrors,
    /// and what that saves is spent on frames. Drawn whole, with one mirror
    /// or none, it costs every pixel and keeps the rate that always could be
    /// afforded: at 15 it is already as dear as the other scenes are at 30.
    var frameRate: Double {
        mirrors >= KaleidoscopeWedge.fewestMirrors ? Self.ringedRate : Self.wholeRate
    }

    static let ringedRate: Double = 24
    /// `SkinScene.kaleidoscope.frameRate`, which a test holds this to.
    static let wholeRate: Double = 15

    /// The scene as the skin comes.
    static let resting = KaleidoscopeSettings().scene
}

/// The colors of the Kaleidoscope's light.
///
/// The picture shows a short arc of the hue wheel at a time, ``span`` degrees
/// of it from the nearest depth to the farthest, so every color on screen is a
/// neighbor of every other and none is another's opposite. The arc travels
/// the wheel from teal to yellow and back, leaving green out
/// (``KaleidoscopeMotion/hue``).
///
/// Each hue is given the lightness it has in nature: yellow lightest, violet
/// darkest, the rest between. Held at one lightness, a wheel's yellows are mud
/// and its blues glare. Yellow is also drawn a little pale: a saturated
/// yellow dims to olive on a dark ground, a pale one to champagne.
///
/// The skin's ground, cards and accent take the same hue (`KaleidoscopePalette`),
/// so no part of the wheel is the page's opposite.
nonisolated enum KaleidoscopeLight {
    /// Degrees of the wheel on show at once.
    static let span: Double = 60
    /// The stops handed to the shader, evenly spaced along the arc.
    static let stops = 4

    /// The hue that is lightest.
    private static let lightestHue: Double = 100
    /// Yellow, and how many degrees either side of it the paling has mostly
    /// worn off by.
    private static let palestHue: Double = 95
    private static let paleReach: Double = 40

    /// The light at `hue`, fitted to Display P3. By night it is saturated
    /// light on a dark ground; by day it is paler, a tint on the pearl.
    static func color(hue: Double, dark: Bool) -> Oklch {
        let toward = cos((hue - lightestHue) * .pi / 180)
        let apart = (hue - palestHue + 180).truncatingRemainder(dividingBy: 360)
        let off = ((apart < 0 ? apart + 360 : apart) - 180) / paleReach
        let pale = exp(-off * off)
        let light = dark
            ? Oklch(l: 0.72 + 0.17 * toward, c: 0.24 - 0.10 * pale, h: hue)
            : Oklch(l: 0.80 + 0.07 * toward, c: 0.14 - 0.03 * pale, h: hue)
        return light.fittedToDisplayP3
    }

    /// The arc starting at `hue`, nearest depth first.
    static func arc(from hue: Double, dark: Bool) -> [Oklch] {
        (0 ..< stops).map { color(hue: hue + span * Double($0) / Double(stops - 1), dark: dark) }
    }
}

/// One wedge of the ring of mirrors, and the rectangle it is drawn in.
///
/// Under `n` mirrors the picture is `2n` copies of one wedge, so the scene is
/// run for that wedge alone and the rest is copied from it: a twelfth of the
/// folds for six mirrors. The wedge reaches from the picture's center to past
/// its farthest corner, and lies along the layer's long side so that it fits
/// in the layer it is drawn into.
nonisolated struct KaleidoscopeWedge: Equatable {
    /// Half a sector, in radians: the wedge runs from its axis up to this.
    let halfAngle: Double
    /// The rectangle the wedge is drawn in, in the layer's points.
    let size: CGSize
    /// Layer points to one unit of the scene: half the layer's long side.
    let span: Double
    /// Whether the wedge lies down the layer's height.
    let tall: Bool

    /// Room round the wedge in its rectangle, so that the ring never reads a
    /// pixel from outside it.
    static let margin = 2.0
    /// How far melting can carry a point of the screen, in units of the
    /// scene, at its most. `Kaleidoscope.metal`'s `melted` moves it this far.
    static let meltReach = 0.6
    /// A ring of this many mirrors or more is drawn from a wedge. One mirror
    /// halves the work at most, for a second pass over every pixel.
    static let fewestMirrors = 4

    /// `-piruKaleidoscopeWhole` draws the scene for every pixel in a DEBUG
    /// build, to measure what the wedge saves.
    private static let measuresWholePicture: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-piruKaleidoscopeWhole")
        #else
            false
        #endif
    }()

    /// `nil` when the picture is not a ring of mirrors, or when the wedge
    /// would not fit in the layer, and the scene is drawn for every pixel.
    init?(mirrors: Int, melt: Double, center: SIMD2<Float>, in layer: CGSize) {
        guard mirrors >= Self.fewestMirrors, layer.width > 0, layer.height > 0, !Self.measuresWholePicture else { return nil }
        let long = max(layer.width, layer.height), short = min(layer.width, layer.height)
        let span = long / 2
        // The farthest a corner is from the center, and then as far again
        // as melting can push what is looked up.
        let cx = Double(center.x) * layer.width, cy = Double(center.y) * layer.height
        let corner = hypot(max(cx, layer.width - cx), max(cy, layer.height - cy))
        let reach = corner + melt * Self.meltReach * span
        let half = Double.pi / Double(mirrors)
        let size = CGSize(width: (reach + 2 * Self.margin).rounded(.up), height: (reach * sin(half) + 2 * Self.margin).rounded(.up))
        guard size.width <= long, size.height <= short else { return nil }
        halfAngle = half
        self.span = span
        tall = layer.height >= layer.width
        self.size = tall ? CGSize(width: size.height, height: size.width) : size
    }
}

/// The Kaleidoscope skin's light: one rectangle colored by
/// `Kaleidoscope.metal`. It sits under the backdrop's canvas, inside the
/// backdrop's own `TimelineView`, so it ticks on the same clock and stops with
/// it under Reduce Motion, Low Power and heat.
///
/// The shader is the most expensive thing the app draws: up to a hundred and
/// thirty folds for every pixel it colors. So it colors few. The rectangle is laid
/// out ``coarseness`` times smaller than the screen, flattened to an image at
/// that size, and scaled back up.
struct KaleidoscopeField: View {
    let scene: KaleidoscopeScene
    let motion: KaleidoscopeMotion
    let dark: Bool
    /// The skin's background, which the light is laid over.
    let ground: Color
    /// The screen is pushed or a sheet. Those are the screens with headings,
    /// charts and footnotes set straight on the ground, so the light is
    /// quieter there; a tab root carries it at full strength.
    var presented = false

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let light = KaleidoscopeLight.arc(from: motion.hue, dark: dark).map(\.displayP3.color)
        let coarseness = Self.coarseness(displayScale: displayScale)
        GeometryReader { proxy in
            let layer = CGSize(width: proxy.size.width / coarseness, height: proxy.size.height / coarseness)
            picture(light: light, in: layer)
                .drawingGroup(opaque: true)
                // Blurred while it is small, which is the cheap place to.
                .blur(radius: scene.blur * Self.mostBlur / coarseness, opaque: true)
                .scaleEffect(coarseness, anchor: .topLeading)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }

    /// The picture at the layer's size: the scene drawn for every pixel, or,
    /// under a ring of mirrors, drawn for one wedge and the ring filled from
    /// that. See ``KaleidoscopeWedge``.
    @ViewBuilder
    private func picture(light: [Color], in layer: CGSize) -> some View {
        // The halls melt in their own space, not on the screen.
        let melt = scene.engine == .fractal ? scene.melt : 0
        if let wedge = KaleidoscopeWedge(mirrors: scene.mirrors, melt: melt, center: motion.center, in: layer) {
            ZStack(alignment: .topLeading) {
                Color.clear
                Rectangle()
                    .frame(width: wedge.size.width, height: wedge.size.height)
                    .colorEffect(shader(light: light, wedge: wedge))
            }
            .frame(width: layer.width, height: layer.height)
            .layerEffect(ring(wedge, melt: melt), maxSampleOffset: layer)
        } else {
            Rectangle()
                .frame(width: layer.width, height: layer.height)
                .colorEffect(shader(light: light, wedge: nil))
        }
    }

    /// Fills the picture from the one wedge drawn in the layer's corner.
    private func ring(_ wedge: KaleidoscopeWedge, melt: Double) -> Shader {
        ShaderLibrary.kaleidoscopeRing(
            .boundingRect,
            .float2(CGFloat(motion.center.x), CGFloat(motion.center.y)),
            .float(motion.rotation),
            .float(Float(scene.mirrors)),
            .float(scene.engine == .halls ? 1 : 0),
            .float(Float(melt)),
            .float4(
                CGFloat(motion.meltPhases.x), CGFloat(motion.meltPhases.y),
                CGFloat(motion.meltPhases.z), CGFloat(motion.meltPhases.w),
            ),
            .float(Float(KaleidoscopeWedge.margin)),
            .float(wedge.tall ? 1 : 0),
            .color(ground),
        )
    }

    /// The blur at its most, in points: the beads lose their edges and stay
    /// beads. More than this and the picture is a wash of color, which is a
    /// different skin and no easier to read over.
    private static let mostBlur = 6.0

    private func shader(light: [Color], wedge: KaleidoscopeWedge?) -> Shader {
        // What says where the scene is being drawn: the whole picture, or
        // one wedge of it in a rectangle of its own.
        let span = Shader.Argument.float(Float(wedge?.span ?? 0))
        let angle = Shader.Argument.float(Float(wedge?.halfAngle ?? 0))
        let margin = Shader.Argument.float(Float(KaleidoscopeWedge.margin))
        let tall = Shader.Argument.float(wedge?.tall == true ? 1 : 0)
        let strength = Self.strength(dark: dark) * (presented ? Self.presentedShare : 1)
        let melt = Shader.Argument.float4(
            CGFloat(motion.meltPhases.x), CGFloat(motion.meltPhases.y),
            CGFloat(motion.meltPhases.z), CGFloat(motion.meltPhases.w),
        )
        switch scene.engine {
        case .fractal:
            return ShaderLibrary.kaleidoscope(
                .boundingRect,
                span, angle, margin, tall,
                .float2(CGFloat(motion.center.x), CGFloat(motion.center.y)),
                .float(motion.rotation),
                .float3(CGFloat(motion.origin.x), CGFloat(motion.origin.y), CGFloat(motion.origin.z)),
                .float2(CGFloat(motion.orbit.x), CGFloat(motion.orbit.y)),
                .float3(CGFloat(motion.fold.x), CGFloat(motion.fold.y), CGFloat(motion.fold.z)),
                .float(motion.zoom),
                .float(Float(scene.pattern.tile)),
                .float(Float(scene.pattern.folds)),
                .float(Float(scene.mirrors)),
                .float(Float(scene.melt)),
                melt,
                .float(Float(scene.flight.gain)),
                .float(strength),
                .float(dark ? 0 : 1),
                .color(ground),
                .color(light[0]), .color(light[1]), .color(light[2]), .color(light[3]),
            )
        case .halls:
            return ShaderLibrary.kaleidoscopeHalls(
                .boundingRect,
                span, angle, margin, tall,
                .float2(CGFloat(motion.center.x), CGFloat(motion.center.y)),
                .float(motion.rotation),
                .float3(CGFloat(motion.hallEye.x), CGFloat(motion.hallEye.y), CGFloat(motion.hallEye.z)),
                .float2(CGFloat(motion.hallLook.x), CGFloat(motion.hallLook.y)),
                .float(motion.hallRoll),
                // The halls take Reformer's wider lens: a tunnel wants more
                // of it in view than a field of lights does.
                .float(motion.zoom + 0.15),
                .float(Float(scene.pattern.hallCut)),
                .float(Float(scene.pattern.hallTurns.x)),
                .float(Float(scene.pattern.hallTurns.y)),
                .float(Float(scene.cuts)),
                .float(Float(scene.lineWidth)),
                .float(Float(scene.mirrors)),
                .float(Float(scene.melt)),
                melt,
                .float(strength),
                .float(dark ? 0 : 1),
                .color(ground),
                .color(light[0]), .color(light[1]), .color(light[2]), .color(light[3]),
            )
        }
    }

    /// How many times smaller than the screen, each way, the shader's layer
    /// is. The layer is flattened at the display's own scale, so this leaves
    /// one shaded pixel to each ``pointsPerSample`` points whatever the
    /// display.
    nonisolated static func coarseness(displayScale: CGFloat) -> CGFloat {
        max(1, displayScale * pointsPerSample)
    }

    /// The side of one shaded pixel, in points. Half a point draws crisper
    /// beads at four times the work; a whole point is what older phones can
    /// carry.
    nonisolated static let pointsPerSample: CGFloat = 1

    /// How opaque the light is where it is brightest. It is a ground for copy,
    /// so it never reaches full strength; by day it is a tint on the pearl.
    nonisolated static func strength(dark: Bool) -> Float {
        dark ? 0.84 : 0.70
    }

    /// How much of its strength the light keeps behind a pushed screen or a
    /// sheet.
    nonisolated static let presentedShare: Float = 0.3
}
