import SwiftUI

/// The real time of day, for scenes that follow it. Read on the main thread
/// once per frame; a value, so the renderer can carry it off-main.
nonisolated struct SceneClock: Sendable {
    /// 0 … 1 from local midnight.
    let dayFraction: Double
    /// 1 … 12.
    let month: Int
    /// 1 … 31.
    let day: Int

    init(date: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute, .month, .day], from: date)
        dayFraction = (Double(parts.hour ?? 12) * 60 + Double(parts.minute ?? 0)) / 1_440
        month = parts.month ?? 6
        day = parts.day ?? 15
    }
}

/// Draws one frame of a scene. A value, rebuilt per frame; every random
/// choice comes from `SeededRNG` re-seeded the same way, so the frame is a
/// pure function of size and time.
///
/// `nonisolated`: `Canvas(rendersAsynchronously: true)` draws on a
/// background thread on hardware (the simulator draws on main), and under
/// the project's `MainActor` default isolation an implicitly main-actor
/// renderer traps on its first off-main call — a launch crash the simulator
/// never shows. Everything it reads is a `Sendable` value.
nonisolated struct SceneRenderer {
    let decor: SkinDecorations
    /// Every glyph at every size bucket, rendered once — see `GlyphAtlas`.
    let atlas: [Image]
    /// The twelve zodiac signs then the seven classical planets, rendered
    /// once for the skins whose scene sets type on a wheel. Empty for the
    /// rest — see `WheelAtlas`.
    var wheel: [Image] = []
    /// Glyph's plants, two frames each, baked once. Empty for the rest — see
    /// `GardenAtlas`.
    var garden: [Image] = []
    /// Grain and scanline tiles, rendered once — see ``SkinTextures``.
    let textures: SkinTextures.Tiles
    let size: CGSize
    let time: TimeInterval
    let dark: Bool
    /// Device tilt, -1 … 1 per axis. Zero on the simulator and at rest.
    let tilt: CGPoint
    let clock: SceneClock
    /// The screen is pushed or a sheet, for a scene that draws those
    /// differently from a tab root.
    var presented = false
    /// The arcade's idle round, this frame; see ``ArcadeCabinet``.
    var arcadeRound: ArcadeScene?

    /// How strongly a scene draws its solid figures: a moon, sprites, the
    /// marks on a wheel. Whole at a tab root, where cards cover most of the
    /// ground. A share of that under a pushed screen or a sheet, where titles,
    /// chips and charts lie straight on the ground and a figure at full
    /// strength strikes through them.
    var figureStrength: Double {
        presented ? 0.4 : 1
    }

    /// The window into the aquarium: a layer at `depth` (0 far, 1 at the
    /// glass) slides opposite the tilt, farther layers less.
    func parallax(_ depth: Double) -> CGSize {
        CGSize(width: -tilt.x * 34 * depth, height: tilt.y * 26 * depth)
    }

    /// Sticker sizes are bucketed so each glyph is rendered a handful of
    /// times into the atlas instead of laid out once per sticker per frame.
    static let glyphSizes: [CGFloat] = [12, 16, 20, 26, 34]

    static func atlasIndex(glyph: Int, bucket: Int) -> Int {
        glyph * glyphSizes.count + bucket
    }

    func draw(in context: inout GraphicsContext) {
        switch decor.scene {
        case .stickers:
            drawDots(in: &context, count: 110, alpha: 0.05 ... 0.13, color: .white)
            drawGlyphs(in: &context, share: 1.0)
        case let .nightSky(sky):
            drawGlows(sky.glows, in: &context)
            drawStars(sky, in: &context)
            if sky.moon { drawMoon(sky, in: &context) }
            drawGlyphs(in: &context, share: 0.45)
        case let .underwater(water):
            drawWater(water, in: &context)
            drawGlyphs(in: &context, share: 0.3)
        case let .paper(garden):
            drawPaperGarden(garden, in: &context)
            drawGlyphs(in: &context, share: 0.35)
        case let .fireflies(night):
            drawFireflies(night, in: &context)
            drawGlyphs(in: &context, share: 0.25)
        case let .snow(snow):
            drawSnow(snow, in: &context)
            drawGlyphs(in: &context, share: 0.3)
        case let .arcade(arcade):
            drawArcade(arcade, in: &context)
            drawGlyphs(in: &context, share: 0.3)
        case let .sky(sky):
            drawSky(sky, in: &context)
            drawGlyphs(in: &context, share: 0.3)
        case let .molecule(molecule):
            drawMolecule(molecule, in: &context)
        case let .fireworks(fw):
            drawFireworks(fw, in: &context)
            // Thin: the bursts already carry the life in this scene.
            drawGlyphs(in: &context, share: 0.16)
        case let .ephemeris(e):
            drawEphemeris(e, in: &context)
            drawGlyphs(in: &context, share: 0.2)
        case let .glyphGarden(garden):
            // The petals that fall are the garden's own: no stickers.
            drawGlyphGarden(garden, in: &context)
        case .kaleidoscope:
            // The window is `KaleidoscopeField`, under this canvas, and it is
            // the whole scene. No stickers over it: loose glyphs drifting
            // across a church window read as clutter.
            break
        case let .nocturne(n):
            drawNocturne(n, in: &context)
        case let .velvet(v):
            drawVelvet(v, in: &context)
        }
    }

    // MARK: Shared pieces

    /// Faint dots — the sticker skin's ground, the plankton in deep water.
    func drawDots(in context: inout GraphicsContext, count: Int, alpha: ClosedRange<Double>, color: Color, twinkle: Bool = false) {
        var rng = SeededRNG(seed: 0xE1A5)
        for _ in 0 ..< count {
            let x = rng.unit() * size.width
            let y = rng.unit() * size.height
            let r = 0.6 + rng.unit() * 1.1
            var a = alpha.lowerBound + rng.unit() * (alpha.upperBound - alpha.lowerBound)
            if twinkle {
                let period = (1.5 + rng.unit() * 2) * 2 * .pi
                let offset = rng.unit() * 2 * .pi
                a *= 0.6 + 0.4 * sin(Self.wrappedPhase(time: time, period: period, offset: offset))
            }
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color.opacity(a)))
        }
    }

    func drawGlows(_ glows: [SkinGlow], in context: inout GraphicsContext) {
        let reach = max(size.width, size.height) * 0.75
        for glow in glows {
            let center = CGPoint(x: glow.center.x * size.width, y: glow.center.y * size.height)
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [glow.color.opacity(glow.opacity), glow.color.opacity(0)]),
                    center: center, startRadius: 0, endRadius: reach,
                ),
            )
        }
    }

    /// A soft bloom: a radial gradient to zero alpha, never a blur.
    func bloom(_ color: Color, at center: CGPoint, radius: CGFloat, alpha: Double, in context: inout GraphicsContext) {
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.35), color.opacity(0)]),
                center: center, startRadius: 0, endRadius: radius,
            ),
        )
    }

    // MARK: Particle layout (size-independent normalized coordinates)

    /// Periodic phase in `[0, 1)` driven solely by `time` and `rate`, never by
    /// canvas dimensions. Resizing a window or sheet rescales particle
    /// coordinates linearly instead of shifting `time mod size` by millions of
    /// points when `time` is `timeIntervalSinceReferenceDate`.
    static func wrappedUnit(start: Double, rate: Double, time: TimeInterval) -> Double {
        guard start.isFinite, rate.isFinite, time.isFinite else { return 0 }
        let raw = (start + time * rate).truncatingRemainder(dividingBy: 1)
        return raw < 0 ? raw + 1 : raw
    }

    /// Periodic phase in `[0, 2π)` reduced in `Double` before trig calls so
    /// wall-clock timestamps (~8.2 × 10⁸ s) stay bounded and smooth.
    static func wrappedPhase(time: TimeInterval, period: Double, offset: Double = 0) -> Double {
        guard time.isFinite, period.isFinite, period > 0, offset.isFinite else { return 0 }
        return wrappedUnit(start: offset / (2 * .pi), rate: 1 / period, time: time) * 2 * .pi
    }

    /// Rotation angle in `[0, 360)` reduced in `Double` so `GraphicsContext.rotate`
    /// receives a bounded angle instead of tens of billions of degrees.
    static func wrappedDegrees(time: TimeInterval, period: Double, direction: Double = 1) -> Double {
        guard time.isFinite, period.isFinite, period > 0, direction.isFinite else { return 0 }
        return wrappedUnit(start: 0, rate: direction / period, time: time) * 360
    }

    struct GlyphFrame: Equatable, Sendable {
        let dx: Double
        let dy: Double
        let spinDegrees: Double
        let brightness: Double
    }

    /// Per-frame bob, sway, bounded rotation, and twinkle for one glyph sticker.
    static func glyphFrame(
        for item: GlyphPlacement,
        spins: Bool,
        twinkles: Bool,
        time: TimeInterval,
    ) -> GlyphFrame {
        let phase = item.phase
        let bob = 4 + phase * 4
        let sway = 5 + (1 - phase) * 5
        let dy = 8 * sin(wrappedPhase(time: time, period: bob, offset: phase * 2 * .pi))
        let dx = 4 * sin(wrappedPhase(time: time, period: sway, offset: phase * 6 * .pi))
        let spin = spins
            ? wrappedDegrees(time: time, period: 8 + phase * 4, direction: phase < 0.5 ? 1 : -1)
            : 0
        let brightness = twinkles
            ? 0.55 + 0.45 * (0.5 + 0.5 * sin(wrappedPhase(time: time, period: 1.6, offset: phase * 2 * .pi)))
            : 1
        return GlyphFrame(dx: dx, dy: dy, spinDegrees: spin, brightness: brightness)
    }

    struct StarFrame: Equatable, Sendable {
        let driftY: Double
        let twinkle: Double
        let brightness: Double
    }

    /// Per-frame vertical drift and twinkle for one night-sky star.
    static func starFrame(for star: StarPlacement, index: Int, time: TimeInterval) -> StarFrame {
        let driftPeriod = (5 + Double(index % 5)) * 2 * .pi
        let driftY = star.drift * sin(wrappedPhase(time: time, period: driftPeriod, offset: star.phase))
        let twinkle = 0.5 + 0.5 * sin(wrappedPhase(time: time, period: star.period, offset: star.phase))
        let brightness = 0.35 + 0.65 * twinkle
        return StarFrame(driftY: driftY, twinkle: twinkle, brightness: brightness)
    }

    struct GlyphPlacement: Equatable, Sendable {
        let u: Double
        let v: Double
        let edge: Double
        let glyphIndex: Int
        let fontSize: Double
        let opacity: Double
        let phase: Double
        let skip: Double
    }

    /// Fixed jittered grid in normalized `[0, 1]` coordinates so resizing
    /// rescales stickers smoothly instead of reseeding or re-bucketing rows.
    static func glyphPlacements(glyphCount: Int, columns: Int = 4, rows: Int = 8) -> [GlyphPlacement] {
        guard glyphCount > 0, columns > 0, rows > 0 else { return [] }
        var rng = SeededRNG(seed: 0x61F5_7919)
        let cellW = 1.0 / Double(columns)
        let cellH = 1.0 / Double(rows)
        var placements: [GlyphPlacement] = []
        placements.reserveCapacity(columns * rows)
        for row in 0 ..< rows {
            for col in 0 ..< columns {
                let skip = rng.unit()
                let u = (Double(col) + 0.12 + rng.unit() * 0.76) * cellW
                let v = (Double(row) + 0.10 + rng.unit() * 0.80) * cellH
                let edge = min(u, 1 - u) * 2 // 0 at the edge, 1 at center
                let glyphIndex = Int(rng.next() % UInt64(glyphCount))
                let fontSize = 12 + rng.unit() * 14 + (1 - edge) * 8
                let opacity = 0.22 + rng.unit() * 0.3 + (1 - edge) * 0.12
                let phase = rng.unit()
                placements.append(GlyphPlacement(
                    u: u, v: v, edge: edge, glyphIndex: glyphIndex,
                    fontSize: fontSize, opacity: opacity, phase: phase, skip: skip,
                ))
            }
        }
        return placements
    }

    struct StarPlacement: Equatable, Sendable {
        let u: Double
        let v: Double
        let tier: Double
        let radius: CGFloat
        let period: Double
        let phase: Double
        let drift: Double
    }

    /// Night-sky stars in normalized `[0, 1]` coordinates from a size-free seed.
    static func starPlacements(seed: UInt64, density: Double) -> [StarPlacement] {
        let count = max(1, Int((170 * density).rounded()))
        var rng = SeededRNG(seed: seed)
        var placements: [StarPlacement] = []
        placements.reserveCapacity(count)
        for _ in 0 ..< count {
            let u = rng.unit()
            let v = rng.unit()
            let tier = rng.unit()
            let r: CGFloat = tier > 0.9 ? 1.9 + rng.unit() : tier > 0.6 ? 1.1 + rng.unit() * 0.6 : 0.5 + rng.unit() * 0.5
            let period = 1.4 + rng.unit() * 3.2
            let phase = rng.unit() * 2 * .pi
            let drift = 2 + rng.unit() * 3
            placements.append(StarPlacement(u: u, v: v, tier: tier, radius: r, period: period, phase: phase, drift: drift))
        }
        return placements
    }

    struct BubblePlacement: Equatable, Sendable {
        let u: Double
        let v: Double
        let radius: CGFloat
        let phase: Double
    }

    /// Underwater bubbles in normalized `[0, 1]` coordinates at `time`.
    static func bubblePlacements(count: Int = 26, time: TimeInterval) -> [BubblePlacement] {
        var rng = SeededRNG(seed: 0xB0B)
        let referenceSpan = 900.0
        var placements: [BubblePlacement] = []
        placements.reserveCapacity(count)
        for _ in 0 ..< count {
            let u = rng.unit()
            let r = 1.5 + rng.unit() * 3.5
            let speed = 14 + rng.unit() * 22
            let phase = rng.unit() * 6.28
            let start = rng.unit()
            let v = wrappedUnit(start: start, rate: speed / referenceSpan, time: time)
            placements.append(BubblePlacement(u: u, v: v, radius: r, phase: phase))
        }
        return placements
    }

    struct JellyfishPlacement: Equatable, Sendable {
        let u: Double
        let v: Double
        let scale: Double
        let phase: Double
        let speciesIndex: Int
    }

    /// Underwater jellyfish lanes in normalized `[0, 1]` coordinates at `time`.
    static func jellyfishPlacements(count: Int = 7, speciesCount: Int, time: TimeInterval) -> [JellyfishPlacement] {
        guard count > 0, speciesCount > 0 else { return [] }
        var rng = SeededRNG(seed: 0x1E11)
        let referenceSpan = 1_080.0
        let speed = 16.0
        var placements: [JellyfishPlacement] = []
        placements.reserveCapacity(count)
        for i in 0 ..< count {
            let u = 0.12 + 0.76 * rng.unit()
            let scale = 0.55 + rng.unit() * 0.7
            let phase = rng.unit()
            let start = (Double(i) + rng.unit() * 0.25) / Double(count)
            let speciesIndex = Int(rng.next() % UInt64(speciesCount))
            let v = wrappedUnit(start: start, rate: speed / referenceSpan, time: time)
            placements.append(JellyfishPlacement(u: u, v: v, scale: scale, phase: phase, speciesIndex: speciesIndex))
        }
        return placements
    }

    // MARK: Glyph stickers

    /// One sticker per cell of a jittered grid, so the field is spread rather
    /// than clumped, a little bigger and brighter toward the edges. `share`
    /// thins the field for scenes that carry their own life.
    func drawGlyphs(in context: inout GraphicsContext, share: Double) {
        let glyphs = decor.glyphs
        guard size.width > 0, size.height > 0, !glyphs.isEmpty else { return }
        let topInset = min(80, size.height * 0.1)
        let usableHeight = max(0, size.height - topInset)
        for item in Self.glyphPlacements(glyphCount: glyphs.count) {
            if item.skip > share * 0.82 { continue }
            let x = item.u * size.width
            let y = topInset + item.v * usableHeight
            let glyph = glyphs[item.glyphIndex]
            let fontSize = item.fontSize
            let opacity = item.opacity

            let spins = ["✦", "✧", "✿", "✗", "✚", "⋆", "✩"].contains(glyph.symbol)
            let twinkles = ["✦", "✧", "☆", "⋆", "✩"].contains(glyph.symbol)
            // The site's `drift` (a slow bob), `.bob` sway, `.spin` (8–12s)
            // and the ✦ twinkle, each on this sticker's own phase.
            let frame = Self.glyphFrame(for: item, spins: spins, twinkles: twinkles, time: time)

            let shift = parallax(0.35 + 0.5 * (1 - item.edge))
            let center = CGPoint(x: x + frame.dx + shift.width, y: y + frame.dy + shift.height)
            if twinkles {
                bloom(glyph.color, at: center, radius: fontSize * 0.9, alpha: 0.35 * opacity * frame.brightness, in: &context)
            }
            let bucket = Self.glyphSizes.indices.min { abs(Self.glyphSizes[$0] - fontSize) < abs(Self.glyphSizes[$1] - fontSize) } ?? 0
            let index = Self.atlasIndex(glyph: item.glyphIndex, bucket: bucket)
            guard atlas.indices.contains(index) else { continue }
            let image = context.resolve(atlas[index])
            context.drawLayer { layer in
                layer.opacity = opacity * frame.brightness
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(frame.spinDegrees))
                layer.draw(image, at: .zero, anchor: .center)
            }
        }
    }

    // MARK: Night sky

    /// Tsuki's `FloatingStarsView`: each star has its own twinkle speed, a
    /// sine drift, and a halo behind a bright core — the halo a gradient, so
    /// it costs one fill.
    func drawStars(_ sky: SkinNightSky, in context: inout GraphicsContext) {
        let stars = Self.starPlacements(seed: sky.seed, density: sky.density)
        if dark { context.blendMode = .plusLighter }
        for (i, star) in stars.enumerated() {
            let baseX = star.u * size.width
            let baseY = star.v * size.height
            let r = star.radius
            let shift = parallax(0.15 + 0.6 * star.tier)
            let frame = Self.starFrame(for: star, index: i, time: time)
            let y = baseY + frame.driftY + shift.height
            let x = baseX + shift.width
            let twinkle = frame.twinkle
            let brightness = frame.brightness
            let center = CGPoint(x: x, y: y)
            if star.tier > 0.6 {
                bloom(sky.haloColor, at: center, radius: r * 4.5, alpha: (dark ? 0.55 : 0.35) * brightness, in: &context)
            }
            context.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                with: .color(sky.starColor.opacity((dark ? 0.95 : 0.8) * brightness)),
            )
            // The brightest stars get four points.
            if star.tier > 0.9 {
                var cross = Path()
                let arm = r * (3 + twinkle * 1.5)
                cross.move(to: CGPoint(x: x - arm, y: y)); cross.addLine(to: CGPoint(x: x + arm, y: y))
                cross.move(to: CGPoint(x: x, y: y - arm)); cross.addLine(to: CGPoint(x: x, y: y + arm))
                context.stroke(cross, with: .color(sky.starColor.opacity(0.5 * brightness)), lineWidth: 0.8)
            }
        }
        context.blendMode = .normal
    }

    /// Tsuki's sleeping moon: a crescent in the top-right with a breathing
    /// glow, closed eyes and a small smile.
    private func drawMoon(_ sky: SkinNightSky, in context: inout GraphicsContext) {
        // Proportions measured off Tsuki's app icon (moon r ≈ 300 px there):
        // the bite opens to the right, and the face is small and clustered on
        // the thick left body, a little below center.
        let r: CGFloat = 38
        let shift = parallax(0.9)
        let center = CGPoint(x: size.width - 74 + shift.width, y: size.height * 0.42 + shift.height)
        let breathe = 0.5 + 0.5 * sin(Self.wrappedPhase(time: time, period: 3))
        bloom(sky.haloColor, at: center, radius: r * 2.4 + 6 * breathe, alpha: (dark ? 0.5 : 0.3) * (0.7 + 0.3 * breathe) * figureStrength, in: &context)
        if let resource = sky.moonImage {
            // The icon's own moon, face and glow included; its crescent spans
            // about 0.85 of the image width, so size the image from the radius.
            let image = context.resolve(Image(resource))
            let side = r * 2.35
            let rect = CGRect(x: center.x - side / 2, y: center.y - side * image.size.height / image.size.width / 2, width: side, height: side * image.size.height / image.size.width)
            context.drawLayer { layer in
                layer.opacity = (dark ? 1 : 0.92) * figureStrength
                layer.draw(image, in: rect)
            }
            return
        }
        context.opacity = figureStrength
        defer { context.opacity = 1 }
        context.drawLayer { layer in
            layer.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)), with: .color(sky.starColor.opacity(dark ? 0.95 : 0.9)))
            layer.blendMode = .destinationOut
            let bite = CGPoint(x: center.x + r * 0.50, y: center.y - r * 0.05)
            let br = r * 0.92
            layer.fill(Path(ellipseIn: CGRect(x: bite.x - br, y: bite.y - br, width: br * 2, height: br * 2)), with: .color(.black))
        }
        let ink = sky.moonInk.opacity(0.85)
        let stroke = StrokeStyle(lineWidth: max(1.2, r * 0.035), lineCap: .round)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * r, y: center.y + y * r)
        }
        // Happy closed eyes: "∩" arcs.
        var eyes = Path()
        for eye in [at(-0.75, 0.18), at(-0.60, 0.15)] {
            let half = r * 0.07
            eyes.move(to: CGPoint(x: eye.x - half, y: eye.y))
            eyes.addQuadCurve(to: CGPoint(x: eye.x + half, y: eye.y), control: CGPoint(x: eye.x, y: eye.y - r * 0.09))
        }
        var smile = Path()
        let m = at(-0.67, 0.29)
        smile.move(to: CGPoint(x: m.x - r * 0.06, y: m.y))
        smile.addQuadCurve(to: CGPoint(x: m.x + r * 0.06, y: m.y), control: CGPoint(x: m.x, y: m.y + r * 0.07))
        context.stroke(eyes, with: .color(ink), style: stroke)
        context.stroke(smile, with: .color(ink), style: stroke)
        for blush in [at(-0.84, 0.28), at(-0.50, 0.24)] {
            context.fill(
                Path(ellipseIn: CGRect(x: blush.x - r * 0.05, y: blush.y - r * 0.035, width: r * 0.10, height: r * 0.07)),
                with: .color(sky.moonBlush.opacity(0.4)),
            )
        }
    }

    // MARK: Underwater

    private func drawWater(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        // The water column: shallow at the top, deep below.
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [water.shallow, water.deep]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height),
            ),
        )
        // Night dive in the dark; sunlit deep in the light.
        drawRays(water, in: &context)
        drawCaustics(water, in: &context)
        drawSurface(water, in: &context)
        drawDots(in: &context, count: 50, alpha: 0.08 ... 0.3, color: water.bubble, twinkle: true)
        drawFog(water, in: &context)
        drawJellyfish(water, in: &context)
        drawBubbles(water, in: &context)
        // The glass: a vignette so the edges read as a window frame.
        let reach = max(size.width, size.height) * 0.72
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [water.deep.opacity(0), water.deep.opacity(dark ? 0.6 : 0.25)]),
                center: CGPoint(x: size.width / 2, y: size.height / 2), startRadius: reach * 0.45, endRadius: reach,
            ),
        )
    }

    /// Caustics: slow sine ripples near the surface, two speeds so they
    /// interfere, fading with depth.
    private func drawCaustics(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        var rng = SeededRNG(seed: 0xCA05)
        if dark { context.blendMode = .plusLighter }
        let band = size.height * 0.28
        let shift = parallax(0.18)
        for i in 0 ..< 6 {
            let y0 = 24 + band * Double(i) / 6 + shift.height
            let amp = 4 + rng.unit() * 6
            let wavelength = 70 + rng.unit() * 60
            let phase = rng.unit() * 6.28
            let speed1 = 0.5 + rng.unit() * 0.4
            let speed2 = 0.25 + rng.unit() * 0.2
            let fade = 1 - Double(i) / 6
            let alpha = (dark ? 0.07 : 0.15) * fade
            var ripple = Path()
            var x: CGFloat = -20
            var first = true
            while x <= size.width + 20 {
                let y = y0 + amp * sin(x / wavelength + time * speed1 + phase) + amp * 0.5 * sin(x / (wavelength * 0.55) - time * speed2)
                if first { ripple.move(to: CGPoint(x: x + shift.width, y: y)); first = false } else { ripple.addLine(to: CGPoint(x: x + shift.width, y: y)) }
                x += 12
            }
            context.stroke(ripple, with: .color(water.ray.opacity(alpha)), style: StrokeStyle(lineWidth: 1.5 + rng.unit() * 1.5, lineCap: .round))
        }
        context.blendMode = .normal
    }

    /// The surface: a bright band at the top in the light; a faint wavering
    /// line in the dark.
    private func drawSurface(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        if dark {
            var line = Path()
            var x: CGFloat = 0
            line.move(to: CGPoint(x: 0, y: 6))
            while x <= size.width {
                line.addLine(to: CGPoint(x: x, y: 6 + 2 * sin(x / 40 + time * 0.8)))
                x += 10
            }
            context.blendMode = .plusLighter
            context.stroke(line, with: .color(water.ray.opacity(0.06)), lineWidth: 1)
            context.blendMode = .normal
        } else {
            context.fill(
                Path(CGRect(x: 0, y: 0, width: size.width, height: 110)),
                with: .linearGradient(
                    Gradient(colors: [water.ray.opacity(0.45), water.ray.opacity(0)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: 110),
                ),
            )
        }
    }

    /// Depth fog over the bottom of the column, drawn before the jellies so
    /// the far ones sink into it.
    private func drawFog(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        context.fill(
            Path(CGRect(x: 0, y: size.height * 0.55, width: size.width, height: size.height * 0.45)),
            with: .linearGradient(
                Gradient(colors: [water.deep.opacity(0), water.deep.opacity(dark ? 0.4 : 0.15)]),
                startPoint: CGPoint(x: 0, y: size.height * 0.55), endPoint: CGPoint(x: 0, y: size.height),
            ),
        )
    }

    /// Light from the surface: translucent wedges swaying slowly, each drawn
    /// as three nested wedges so its edges fade across. Faint moon rays at
    /// night; sun in the light.
    private func drawRays(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        var rng = SeededRNG(seed: 0xA7)
        if dark { context.blendMode = .plusLighter }
        let shift = parallax(0.12)
        let count = dark ? 5 : 8
        let reach = size.height * (dark ? 0.6 : 0.9)
        for i in 0 ..< count {
            let x = size.width * (0.05 + 0.9 * rng.unit()) + shift.width
            let width = 14 + rng.unit() * 30
            let phase = rng.unit() * 6.28
            let sway = (6 + rng.unit() * 8) * sin(time * 2 * .pi / (9 + Double(i)) + phase)
            let alpha = (dark ? 0.05 : 0.18) * (0.7 + 0.3 * sin(time / 3 + phase)) / 3
            for spread in [1.0, 0.66, 0.33] as [CGFloat] {
                var ray = Path()
                ray.move(to: CGPoint(x: x - width * 0.3 * spread, y: -20))
                ray.addLine(to: CGPoint(x: x + width * 0.3 * spread, y: -20))
                ray.addLine(to: CGPoint(x: x + width * 1.3 * spread + sway * 6, y: size.height))
                ray.addLine(to: CGPoint(x: x - width * 1.3 * spread + sway * 6, y: size.height))
                ray.closeSubpath()
                context.fill(
                    ray,
                    with: .linearGradient(
                        Gradient(colors: [water.ray.opacity(alpha), water.ray.opacity(0)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: reach),
                    ),
                )
            }
        }
        context.blendMode = .normal
    }

    private func drawBubbles(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        let span = size.height + 60
        for bubble in Self.bubblePlacements(time: time) {
            let r = bubble.radius
            // Rise, wobble, wrap — vertical phase is normalized so a resize rescales smoothly.
            let shift = parallax(0.3 + Double(r) / 5 * 0.7)
            let y = size.height + 30 - bubble.v * span + shift.height
            let x = bubble.u * size.width + 6 * sin(time / 1.7 + bubble.phase) + shift.width
            let alpha = dark ? 0.45 : 0.6
            context.stroke(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                with: .color(water.bubble.opacity(alpha)), lineWidth: 0.9,
            )
            // The highlight that makes a ring read as a sphere — sunlight only.
            if !dark {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r * 0.45, y: y - r * 0.55, width: r * 0.5, height: r * 0.4)),
                    with: .color(water.bubble.opacity(alpha * 0.9)),
                )
            }
        }
    }

    /// Jellyfish swimming up: rocuronium's cast and Piru's own, each a pure
    /// function of `(lane, time)` (see `SkinJellies.swift`). Species by seeded
    /// draw; the small ones are far, behind more water, move less and lose
    /// light with distance.
    private func drawJellyfish(_ water: SkinUnderwater, in context: inout GraphicsContext) {
        guard !water.bells.isEmpty else { return }
        let span = size.height + 240
        let speed = 16.0
        let cast: [JellySpecies] = [.piru, .piru, .remi, .remi, .sparkler, .aurora, .koko, .bitjelly]
        for (i, jelly) in Self.jellyfishPlacements(speciesCount: cast.count, time: time).enumerated() {
            let laneX = size.width * jelly.u
            let scale = jelly.scale
            let phase = jelly.phase
            let species = cast[jelly.speciesIndex]
            let bellColor = water.bells[i % water.bells.count]
            let depth = (scale - 0.55) / 0.7
            let shift = parallax(0.25 + 0.75 * depth)
            // Every species is sized by its bell, whatever units it draws in.
            let unit = 34 * scale / species.bellWidth
            let rise = speed
            let beat = species.beat
            let motion = JellyMotion(period: beat.period, amp: beat.amp, sway: 14 * scale / unit, swayPeriod: 7 + Double(i), rise: rise / unit, phase: phase)
            let off = motion.offset(at: time)
            let x = laneX + off.x * unit + shift.width
            let y = size.height + 160 - jelly.v * span + (off.y + rise / unit * time) * unit + shift.height
            let tiltDeg = 3.5 * sin(time * 2 * .pi / 9 + phase * 6.28)
            let alpha = (dark ? 1.0 : 0.85) * (0.55 + 0.45 * depth)
            // Light lost with distance: far jellies sink toward the water.
            let color = depth < 0.5 ? bellColor.mix(with: water.deep, by: (0.5 - depth) * 0.8) : bellColor
            context.drawLayer { layer in
                layer.opacity = alpha
                layer.translateBy(x: x, y: y)
                layer.rotate(by: .degrees(tiltDeg))
                layer.scaleBy(x: unit, y: unit)
                // Every creature keeps every feature at every size.
                species.draw(in: &layer, time: time, motion: motion, bell: color, dark: dark, showFace: true)
            }
        }
    }
}
