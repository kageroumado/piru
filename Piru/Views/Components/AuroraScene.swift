import SwiftUI

// Aurora (the skin that came from Hotaru, 蛍): a lake in the north on a clear
// night. A range of peaks with snow on them, spruce down to the water, and
// over all of it the aurora: one arc that sweeps up out of the mountains and
// across the whole sky, a second band low behind the peaks, both standing in
// rays that fan as they rise, and the lake giving all of it back. Fireflies
// keep to the near bank, where Hotaru had them.
//
// By day the same lake wears the day's own aurora: nacreous cloud,
// mother-of-pearl, the rose and teal bands that hang over polar mountains
// at sunrise. The peaks are pale, there is mist on the water, and what
// drifts over the bank is pollen.

// MARK: - The night

/// How active the aurora is, from the clock alone. It keeps the shape of a
/// real substorm: a long slow brightening, a breakup that comes all at once,
/// a few minutes of it dancing, and a slow recovery.
nonisolated enum AuroraNight {
    /// Seconds from one breakup to the next.
    static let cycle = 420.0
    /// What it never falls below.
    static let quiet = 0.45
    /// Where the slow brightening gets to before the breakup.
    static let brewed = 0.65
    /// Shares of the cycle: growth, breakup, the time it holds, recovery.
    /// What is left of the cycle is quiet.
    static let growth = 0.50
    static let breakup = 0.04
    static let hold = 0.14
    static let recovery = 0.26

    static func ease(_ u: Double) -> Double {
        let c = max(0, min(1, u))
        return c * c * (3 - 2 * c)
    }

    /// `quiet` … 1.
    static func activity(at time: Double) -> Double {
        let wrapped = (time / cycle).truncatingRemainder(dividingBy: 1)
        let u = wrapped < 0 ? wrapped + 1 : wrapped
        if u < growth { return quiet + (brewed - quiet) * ease(u / growth) }
        if u < growth + breakup { return brewed + (1 - brewed) * ease((u - growth) / breakup) }
        if u < growth + breakup + hold { return 1 }
        return quiet + (1 - quiet) * (1 - ease((u - growth - breakup - hold) / recovery))
    }
}

// MARK: - The land

/// The lake and what stands round it, as shares of the screen: `u` across,
/// and heights down from the top.
nonisolated enum AuroraLand {
    /// The waterline.
    static let water = 0.615
    /// How much of its height a thing keeps in its reflection, seen from a
    /// bank this low.
    static let mirror = 0.5

    /// A ridge with straight flanks: 1 at each summit (the whole numbers),
    /// 0 in the valley halfway between.
    private static func crest(_ t: Double) -> Double {
        1 - 2 * abs(t - t.rounded())
    }

    /// The range across the lake: one great peak right of the middle whose
    /// flanks run down to the water, a lower summit to the left, and the
    /// broken ground a real ridge has.
    static func peaks(_ u: Double) -> Double {
        0.60 - 0.165 * crest((u - 0.68) * 0.62) - 0.045 * crest((u - 0.21) * 1.9) - 0.020 * crest(u * 5.3 + 0.3)
            - 0.009 * crest(u * 11.7 + 0.7) - 0.003 * sin(u * 47)
    }

    /// Where the snow on the range ends: the higher the ground, the deeper
    /// the cap, running down in tongues, and none below the snowline.
    static func snow(_ u: Double) -> Double {
        let top = peaks(u)
        let cap = max(0, 0.50 - top) * 0.42
        return top + cap * (0.6 + 0.4 * crest(u * 31 + 0.2))
    }

    /// The wooded hills that come down to the water from either side.
    static func shoulders(_ u: Double) -> Double {
        water - 0.085 * AuroraNight.ease(1 - u / 0.36) - 0.06 * AuroraNight.ease((u - 0.70) / 0.30) - 0.003 * (1 + sin(u * 37))
    }

    /// The near bank, where you stand.
    static func bank(_ u: Double) -> Double {
        0.93 - 0.035 * AuroraNight.ease(1 - u / 0.3) - 0.05 * AuroraNight.ease((u - 0.6) / 0.4) + 0.008 * sin(u * 5 + 1)
    }

    /// A spruce: a trunk and tiers of drooping boughs, widening down it.
    static func spruce(base: CGPoint, height: Double, seed: UInt64, into path: inout Path) {
        var rng = SeededRNG(seed: seed)
        let tiers = 7 + Int(rng.next() % 3)
        let top = base.y - height
        path.addRect(CGRect(x: base.x - height * 0.012, y: base.y - height * 0.12, width: height * 0.024, height: height * 0.12))
        var above = top
        for tier in 1 ... tiers {
            let share = Double(tier) / Double(tiers)
            let y = top + height * 0.92 * pow(share, 1.08)
            let half = height * 0.20 * (share * 0.9 + 0.08) * (0.85 + 0.3 * rng.unit())
            let droop = height * 0.022 * (0.6 + rng.unit())
            let lean = (rng.unit() - 0.5) * half * 0.2
            path.move(to: CGPoint(x: base.x + lean, y: above - height * 0.02))
            path.addLine(to: CGPoint(x: base.x + half, y: y + droop))
            path.addLine(to: CGPoint(x: base.x + half * 0.35, y: y - droop * 0.4))
            path.addLine(to: CGPoint(x: base.x - half * 0.35, y: y - droop * 0.4))
            path.addLine(to: CGPoint(x: base.x - half, y: y + droop))
            path.closeSubpath()
            above = y - height * 0.05
        }
    }
}

/// What everything in one frame shares.
private nonisolated struct AuroraStage {
    let night: SkinFireflies
    let dark: Bool
    let w: Double
    let h: Double
    /// Points per point of a 390 pt phone.
    let unit: Double
    let activity: Double
    /// How strongly light is drawn: full at a tab root, less on a page of copy.
    let strength: Double

    var green: Color { night.aurora[0] }
    var cyan: Color { night.aurora[1] }
    var violet: Color { night.aurora[2] }
    var rose: Color { night.aurora[3] }
}

/// One curtain of the aurora at one moment: where its lower edge hangs, how
/// high it stands, and how bright it is along its length.
private nonisolated struct AuroraCurtain {
    let index: Double
    let strength: Double
    /// As shares of the height, by share of the width.
    let hem: @Sendable (Double) -> Double
    let rise: @Sendable (Double) -> Double
    /// 0 … 1.
    let swell: @Sendable (Double) -> Double
}

// MARK: - The scene

nonisolated extension SceneRenderer {
    func drawFireflies(_ night: SkinFireflies, in context: inout GraphicsContext) {
        guard night.aurora.count >= 4, size.width > 0, size.height > 0 else { return }
        let stage = AuroraStage(
            night: night, dark: dark, w: Double(size.width), h: Double(size.height),
            unit: max(0.3, min(1.25, Double(size.width) / 390)),
            activity: AuroraNight.activity(at: time),
            // Light, not a figure: on a page of copy it steps back half as
            // far as a moon or a sprite does.
            strength: (1 + figureStrength) / 2,
        )
        let curtains = auroraCurtains(stage)
        if dark {
            drawAuroraSky(stage, in: &context)
            context.blendMode = .plusLighter
            for curtain in curtains {
                drawCurtain(curtain, stage, in: &context)
            }
            context.blendMode = .normal
        } else {
            drawPearlSky(stage, in: &context)
        }
        drawRange(stage, in: &context)
        drawLake(stage, curtains: curtains, in: &context)
        drawShore(stage, in: &context)
        drawBank(stage, in: &context)
        drawBankLights(stage, in: &context)
    }

    private func auroraSpot(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    /// A silhouette from `line` down to the bottom of the screen, or, with
    /// `mirrored`, its reflection hanging down from the waterline.
    private func auroraOutline(_ stage: AuroraStage, depth: Double, mirrored: Bool = false, _ line: (Double) -> Double) -> Path {
        let shift = parallax(depth)
        let waterline = AuroraLand.water * stage.h + shift.height
        var path = Path()
        path.move(to: auroraSpot(-12, mirrored ? waterline : stage.h + 12))
        var x = -12.0
        while x <= stage.w + 12 {
            let y = line((x - shift.width) / stage.w) * stage.h + shift.height
            path.addLine(to: auroraSpot(x, mirrored ? waterline + (waterline - y) * AuroraLand.mirror : y))
            x += 4
        }
        path.addLine(to: auroraSpot(stage.w + 12, mirrored ? waterline : stage.h + 12))
        path.closeSubpath()
        return path
    }

    // MARK: Night sky

    /// The two curtains for this moment. The first is the arc: out of the
    /// mountains on the left, up across the sky, standing tallest where it
    /// passes overhead on the right. The second is the far band, low behind
    /// the peaks.
    private func auroraCurtains(_ stage: AuroraStage) -> [AuroraCurtain] {
        let drift = time * 0.05
        let lively = 0.8 + 0.3 * stage.activity
        // The livelier the night, the deeper the arc folds.
        let folds = 0.016 + 0.030 * stage.activity
        let now = time
        return [
            AuroraCurtain(
                index: 0, strength: 1,
                hem: { u in
                    0.50 - 0.31 * AuroraNight.ease(u * 1.1) + folds * sin(u * 6.0 + drift * 1.2) + 0.012 * sin(u * 11.3 - drift * 1.3 + 1)
                },
                rise: { u in
                    (0.13 + 0.34 * pow(max(0, u), 0.8)) * lively + 0.02 * sin(u * 8 + now * 0.05)
                },
                swell: { u in
                    0.38 + 0.62 * pow(0.5 + 0.5 * sin(u * 3.7 - drift * 1.9 + 0.6), 1.4)
                },
            ),
            AuroraCurtain(
                index: 1, strength: 0.62,
                hem: { u in
                    0.49 - 0.03 * sin(u * 2.4 + drift * 0.7 + 2) - 0.012 * sin(u * 7 + now * 0.04)
                },
                rise: { u in
                    (0.16 + 0.05 * sin(u * 4.1 - drift + 1)) * lively
                },
                swell: { u in
                    pow(0.5 + 0.5 * sin(u * 5.1 + drift * 1.4 + 2.4), 1.6)
                },
            ),
        ]
    }

    private func drawAuroraSky(_ stage: AuroraStage, in context: inout GraphicsContext) {
        // The sky under an aurora is lit by it, most where the arc is.
        context.blendMode = .plusLighter
        let lit = stage.activity * stage.strength
        bloom(stage.green, at: auroraSpot(stage.w * 0.72, stage.h * 0.2), radius: stage.w * 1.1, alpha: 0.10 * lit, in: &context)
        bloom(stage.violet, at: auroraSpot(stage.w * 0.9, stage.h * 0.02), radius: stage.w * 0.8, alpha: 0.08 * lit, in: &context)
        context.fill(
            Path(CGRect(x: 0, y: stage.h * 0.3, width: stage.w, height: stage.h * 0.32)),
            with: .linearGradient(Gradient(colors: [stage.green.opacity(0), stage.green.opacity(0.10 * lit)]), startPoint: CGPoint(x: 0, y: stage.h * 0.3), endPoint: CGPoint(x: 0, y: stage.h * 0.6)),
        )
        context.blendMode = .normal
        drawStars(SkinNightSky(starColor: stage.night.core, haloColor: stage.night.glow, density: 0.5, moon: false, glows: []), in: &context)
        // A shooting star, now and then.
        let slot = (time / 23).rounded(.down)
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(slot)) &* 0x9E37_79B9 &+ 17)
        let life = 0.8, age = time - slot * 23 - rng.unit() * 20
        let from = auroraSpot(stage.w * (0.15 + 0.7 * rng.unit()), stage.h * (0.04 + 0.2 * rng.unit()))
        let slant = (rng.unit() < 0.5 ? -1.0 : 1.0) * (0.5 + 0.4 * rng.unit())
        guard rng.unit() < 0.6, age >= 0, age < life else { return }
        let u = age / life
        let reach = 150 * stage.unit
        let head = auroraSpot(from.x + slant * reach * u, from.y + reach * 0.55 * u)
        let tail = auroraSpot(from.x + slant * reach * max(0, u - 0.3), from.y + reach * 0.55 * max(0, u - 0.3))
        var streak = Path()
        streak.move(to: tail)
        streak.addLine(to: head)
        let fade = sin(.pi * u)
        context.stroke(streak, with: .linearGradient(Gradient(colors: [stage.night.core.opacity(0), stage.night.core.opacity(0.9 * fade)]), startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: 1.4 * stage.unit, lineCap: .round))
    }

    /// The curtain's color from its top down to its hem, at `strength`.
    /// Rose and violet at the crown, then teal, then green, hot where it is
    /// densest just above the hem. In a breakup the hem itself goes rose.
    private func curtainColors(_ stage: AuroraStage, crown: Color, strength: Double) -> Gradient {
        let hot = stage.green.mix(with: stage.night.core, by: 0.45)
        let fringe = max(0, (stage.activity - 0.7) / 0.3)
        return Gradient(stops: [
            .init(color: crown.opacity(0), location: 0),
            .init(color: crown.opacity(strength * 0.7), location: 0.24),
            .init(color: stage.cyan.opacity(strength * 0.6), location: 0.52),
            .init(color: stage.green.opacity(strength * 0.85), location: 0.76),
            .init(color: hot.opacity(strength), location: 0.92),
            .init(color: stage.green.mix(with: stage.rose, by: fringe).opacity(strength * (0.5 + 0.3 * fringe)), location: 0.972),
            .init(color: stage.green.opacity(0), location: 1),
        ])
    }

    /// One length of a curtain, between its top edge and its hem, colored
    /// across itself square to the hem. With the gradient straight up and
    /// down instead, a curtain that climbs the sky comes out as a staircase.
    private func fillCurtain(_ top: (CGPoint, CGPoint), hem: (CGPoint, CGPoint), colors: Gradient, in context: inout GraphicsContext) {
        var quad = Path()
        quad.move(to: top.0)
        quad.addLine(to: top.1)
        quad.addLine(to: hem.1)
        quad.addLine(to: hem.0)
        quad.closeSubpath()
        let end = CGPoint(x: (hem.0.x + hem.1.x) / 2, y: (hem.0.y + hem.1.y) / 2)
        let above = CGPoint(x: (top.0.x + top.1.x) / 2, y: (top.0.y + top.1.y) / 2)
        let along = CGPoint(x: hem.1.x - hem.0.x, y: hem.1.y - hem.0.y)
        let length = max(0.001, hypot(along.x, along.y))
        var normal = CGPoint(x: along.y / length, y: -along.x / length)
        var distance = (above.x - end.x) * normal.x + (above.y - end.y) * normal.y
        if distance < 0 {
            normal = CGPoint(x: -normal.x, y: -normal.y)
            distance = -distance
        }
        let start = CGPoint(x: end.x + normal.x * distance, y: end.y + normal.y * distance)
        context.fill(quad, with: .linearGradient(colors, startPoint: start, endPoint: end))
    }

    /// One curtain. No blur (see ``SkinBackdrop``): it is drawn in two parts
    /// that are each smooth on their own. Its body is a row of quads that
    /// carry the height and the color down each one, all at one strength, so
    /// two neighbors never differ by a step. Its rays are one gradient over
    /// the whole sky, which keeps of the body what each ray is bright enough
    /// to show: drawn into the quads instead, the rays come out as bars. That
    /// gradient is turned about a point under the horizon, so the rays fan
    /// out as they rise, the way a curtain that passes overhead looks from
    /// under it.
    private func drawCurtain(_ curtain: AuroraCurtain, _ stage: AuroraStage, in context: inout GraphicsContext) {
        let w = stage.w, h = stage.h, c = curtain.index
        let lift = Double(parallax(0.1).height)
        // Whole points, so two lengths meet on a pixel edge and no seam
        // shows between them.
        let step = max(5, (w / 72).rounded())
        let strength = curtain.strength * (0.68 + 0.32 * stage.activity) * stage.strength
        // The rays: three trains that drift past one another, so the
        // striping shimmers. The livelier the night, the deeper they cut.
        let vanish = auroraSpot(w * 0.4, h * 0.95)
        let low = AuroraLand.water * h
        var from = atan2(low - vanish.y, -0.08 * w - vanish.x), to = atan2(low - vanish.y, 1.08 * w - vanish.x)
        if from < 0 { from += 2 * .pi }
        if to < 0 { to += 2 * .pi }
        let floor = 0.42 - 0.3 * stage.activity
        var rays: [Gradient.Stop] = [.init(color: .white.opacity(floor), location: 0)]
        let samples = 160
        for i in 0 ... samples {
            let s = Double(i) / Double(samples)
            let train = 0.40 * (0.5 + 0.5 * sin(s * 41 + time * 0.11 + c * 2))
                + 0.35 * (0.5 + 0.5 * sin(s * 97 + time * 0.23 + c * 4))
                + 0.25 * (0.5 + 0.5 * sin(s * 151 - time * 0.17 + c * 1.3))
            rays.append(.init(color: .white.opacity(floor + (1 - floor) * train), location: (from + (to - from) * s) / (2 * .pi)))
        }
        rays.append(.init(color: .white.opacity(floor), location: 1))
        context.drawLayer { layer in
            layer.blendMode = .normal
            var x = -step
            while x < w + step {
                let next = x + step
                let u0 = x / w, u1 = next / w, mid = (u0 + u1) / 2
                let crown = stage.violet.mix(with: stage.rose, by: 0.5 + 0.5 * sin(mid * 2.2 + time * 0.05 + c * 1.3))
                let y0 = curtain.hem(u0) * h + lift, y1 = curtain.hem(u1) * h + lift
                let r0 = curtain.rise(u0) * h, r1 = curtain.rise(u1) * h
                // The hem is the one near-edge an aurora has: a short foot
                // under it, so it is crisp without being a drawn line.
                let foot = (r0 + r1) / 2 * 0.04
                fillCurtain(
                    (auroraSpot(x, y0 - r0), auroraSpot(next, y1 - r1)), hem: (auroraSpot(x, y0 + foot), auroraSpot(next, y1 + foot)),
                    colors: curtainColors(stage, crown: crown, strength: strength * curtain.swell(mid)), in: &layer,
                )
                x = next
            }
            layer.blendMode = .destinationIn
            layer.fill(Path(CGRect(origin: .zero, size: size)), with: .conicGradient(Gradient(stops: rays), center: vanish, angle: .zero))
        }
    }

    // MARK: Day sky

    /// Nacreous cloud: long lens-shaped wisps high over the range, each
    /// banded rose, apricot, teal and violet across its width. A wisp is
    /// four soft ellipses a little apart, squashed by the context's own
    /// transform.
    private func drawPearlSky(_ stage: AuroraStage, in context: inout GraphicsContext) {
        let night = stage.night
        // The sun is behind the range, right of the summit.
        context.fill(
            Path(CGRect(x: 0, y: 0, width: stage.w, height: stage.h * 0.6)),
            with: .linearGradient(Gradient(colors: [stage.cyan.opacity(0.10), night.pearl.opacity(0.16)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: stage.h * 0.6)),
        )
        bloom(night.pearl, at: auroraSpot(stage.w * 0.86, stage.h * 0.5), radius: stage.w * 0.7, alpha: 0.30, in: &context)
        drawPearlWisps(stage, mirrored: false, in: &context)
    }

    private func drawPearlWisps(_ stage: AuroraStage, mirrored: Bool, in context: inout GraphicsContext) {
        let bands = [stage.rose, stage.night.pearl, stage.cyan, stage.violet]
        let waterline = AuroraLand.water * stage.h
        var rng = SeededRNG(seed: 0x9EA21)
        for wisp in 0 ..< 8 {
            let speed = 0.0016 + rng.unit() * 0.0022
            let travel = (rng.unit() + time * speed).truncatingRemainder(dividingBy: 1.7)
            let x = (travel - 0.35) * stage.w
            let height = 0.05 + 0.34 * rng.unit()
            let reach = stage.w * (0.34 + 0.3 * rng.unit())
            let flat = 0.07 + 0.06 * rng.unit()
            let tilt = -0.22 + 0.3 * rng.unit()
            let order = Int(rng.next() % 4)
            let breathing = 0.8 + 0.2 * sin(time * 0.13 + Double(wisp) * 1.9)
            let y = mirrored ? waterline + (waterline - height * stage.h) * AuroraLand.mirror : height * stage.h
            var layer = context
            layer.translateBy(x: x, y: y + Double(parallax(0.1).height))
            layer.rotate(by: .radians(mirrored ? -tilt : tilt))
            layer.scaleBy(x: 1, y: flat * (mirrored ? AuroraLand.mirror : 1))
            for band in 0 ..< 4 {
                let offset = (Double(band) - 1.5) * reach * 0.95 * (mirrored ? -1 : 1)
                let along = (Double(band) - 1.5) * reach * 0.12
                bloom(bands[(band + order) % 4], at: auroraSpot(along, offset), radius: reach, alpha: (mirrored ? 0.20 : 0.36) * breathing * stage.strength, in: &layer)
            }
        }
    }

    // MARK: Land and water

    /// The range across the lake, and the snow on it.
    private func drawRange(_ stage: AuroraStage, in context: inout GraphicsContext) {
        let night = stage.night
        let range = auroraOutline(stage, depth: 0.15, AuroraLand.peaks)
        context.fill(range, with: .color(night.peak))
        // The caps: between the ridge and the line the snow stops at.
        let shift = parallax(0.15)
        var caps = Path()
        var x = -12.0
        var top: [CGPoint] = [], bottom: [CGPoint] = []
        while x <= stage.w + 12 {
            let u = (x - shift.width) / stage.w
            top.append(auroraSpot(x, AuroraLand.peaks(u) * stage.h + shift.height))
            bottom.append(auroraSpot(x, AuroraLand.snow(u) * stage.h + shift.height))
            x += 3
        }
        caps.addLines(top + bottom.reversed())
        caps.closeSubpath()
        // By night the snow is what the aurora lights.
        let snow = stage.dark ? night.snow.mix(with: stage.green, by: 0.2 * stage.activity).opacity(0.35 + 0.45 * stage.activity) : night.snow
        context.fill(caps, with: .color(snow))
    }

    /// The lake: the sky given back at half its height, dimmer, with the
    /// range's own reflection lying over the nearest of it, and broken by
    /// the ripples.
    private func drawLake(_ stage: AuroraStage, curtains: [AuroraCurtain], in context: inout GraphicsContext) {
        let night = stage.night
        let w = stage.w, h = stage.h
        let waterline = AuroraLand.water * h + Double(parallax(0.15).height)
        let lake = CGRect(x: 0, y: waterline, width: w, height: h - waterline)
        // Not quite opaque: what shows through of the stars is their
        // reflection.
        context.fill(Path(lake), with: .color(night.water.opacity(stage.dark ? 0.88 : 1)))
        if stage.dark {
            context.blendMode = .plusLighter
            let step = max(5, (w / 72).rounded())
            for curtain in curtains {
                let strength = curtain.strength * (0.68 + 0.32 * stage.activity) * stage.strength * 0.5
                var x = -step
                while x < w + step {
                    let next = x + step
                    let u0 = x / w, u1 = next / w, mid = (u0 + u1) / 2
                    let crown = stage.violet.mix(with: stage.rose, by: 0.5 + 0.5 * sin(mid * 2.2 + time * 0.05 + curtain.index * 1.3))
                    func given(_ y: Double) -> Double { waterline + (waterline - y) * AuroraLand.mirror }
                    let y0 = curtain.hem(u0) * h, y1 = curtain.hem(u1) * h
                    let r0 = curtain.rise(u0) * h, r1 = curtain.rise(u1) * h
                    fillCurtain(
                        (auroraSpot(x, given(y0 - r0)), auroraSpot(next, given(y1 - r1))), hem: (auroraSpot(x, given(y0) - 2), auroraSpot(next, given(y1) - 2)),
                        colors: curtainColors(stage, crown: crown, strength: strength * curtain.swell(mid)), in: &context,
                    )
                    x = next
                }
            }
            context.blendMode = .normal
        } else {
            context.drawLayer { layer in
                layer.clip(to: Path(lake))
                drawPearlWisps(stage, mirrored: true, in: &layer)
            }
        }
        // The range in the water, over the sky's reflection near the far
        // shore as the range itself is over the sky.
        context.fill(auroraOutline(stage, depth: 0.15, mirrored: true, AuroraLand.peaks), with: .color(night.peak.mix(with: night.water, by: 0.35).opacity(stage.dark ? 0.94 : 0.7)))
        // Ripples: dashes of plain water across the reflection, longer and
        // further apart toward you, and here and there a glint.
        var rng = SeededRNG(seed: 0x21BB1E)
        var breaks = Path(), glints = Path()
        let rows = 18
        for row in 0 ..< rows {
            let depth = pow((Double(row) + 0.5) / Double(rows), 1.5)
            let y = waterline + depth * (h - waterline) * 0.9 + 3
            for _ in 0 ..< 4 {
                let length = (14 + 60 * depth) * stage.unit * (0.6 + 0.8 * rng.unit())
                let speed = (3 + 9 * depth) * (rng.unit() < 0.5 ? -1 : 1)
                var x = (rng.unit() * (w + 200) + time * speed).truncatingRemainder(dividingBy: w + 200)
                if x < 0 { x += w + 200 }
                x -= 100
                let glint = rng.unit() < 0.28
                if glint {
                    glints.move(to: auroraSpot(x, y))
                    glints.addLine(to: auroraSpot(x + length * 0.5, y))
                } else {
                    breaks.move(to: auroraSpot(x, y))
                    breaks.addLine(to: auroraSpot(x + length, y))
                }
            }
        }
        context.stroke(breaks, with: .color(night.water.opacity(stage.dark ? 0.55 : 0.5)), style: StrokeStyle(lineWidth: 1.3 * stage.unit, lineCap: .round))
        let shine = stage.dark ? stage.green.mix(with: night.core, by: 0.4).opacity(0.22 * stage.activity * stage.strength) : night.core.opacity(0.7)
        context.stroke(glints, with: .color(shine), style: StrokeStyle(lineWidth: 1.1 * stage.unit, lineCap: .round))
    }

    /// The far shore: the wooded hills that come down from either side, a
    /// line of spruce along the water between them, their reflection, and by
    /// day the mist that lies where the water meets them.
    private func drawShore(_ stage: AuroraStage, in context: inout GraphicsContext) {
        let night = stage.night
        let shift = parallax(0.3)
        let waterline = AuroraLand.water * stage.h + shift.height
        var woods = auroraOutline(stage, depth: 0.3, AuroraLand.shoulders)
        // Spruce tips all along it.
        var rng = SeededRNG(seed: 0x5B2CE)
        var x = -10.0
        while x < stage.w + 10 {
            let u = (x - shift.width) / stage.w
            let ground = AuroraLand.shoulders(u) * stage.h + shift.height
            // Taller on the hills, where they stand nearer.
            let tall = (5 + 9 * rng.unit()) * stage.unit * (1 + (waterline - ground) / (0.05 * stage.h))
            let half = tall * 0.2
            woods.move(to: auroraSpot(x - half, ground + 1))
            woods.addLine(to: auroraSpot(x, ground - tall))
            woods.addLine(to: auroraSpot(x + half, ground + 1))
            woods.closeSubpath()
            x += (3 + 4 * rng.unit()) * stage.unit
        }
        // Their reflection: the same shapes hung from the waterline.
        var given = context
        given.translateBy(x: 0, y: waterline * (1 + AuroraLand.mirror))
        given.scaleBy(x: 1, y: -AuroraLand.mirror)
        given.clip(to: Path(CGRect(x: -20, y: -stage.h, width: stage.w + 40, height: stage.h + waterline)))
        given.fill(woods, with: .color(night.tree.opacity(stage.dark ? 0.9 : 0.5)))
        var standing = context
        standing.clip(to: Path(CGRect(x: -20, y: -20, width: stage.w + 40, height: waterline + 21.5)))
        standing.fill(woods, with: .color(night.tree))
        // Mist on the water.
        for band in 0 ..< 3 {
            let x = stage.w * (0.2 + 0.3 * Double(band)) + sin(time * 0.02 * 6.28 + Double(band) * 2) * 30
            var layer = context
            layer.translateBy(x: x, y: waterline + (4 + 9 * Double(band)) * stage.unit)
            layer.scaleBy(x: 1, y: 0.07)
            bloom(night.fog, at: .zero, radius: stage.w * 0.6, alpha: stage.dark ? 0.5 : 0.85, in: &layer)
        }
    }

    /// Where you stand: the near bank, grass on it, and the spruce at either
    /// side that the whole view is framed in.
    private func drawBank(_ stage: AuroraStage, in context: inout GraphicsContext) {
        let shift = parallax(0.8)
        var bank = auroraOutline(stage, depth: 0.8, AuroraLand.bank)
        var rng = SeededRNG(seed: 0x6A55)
        // Grass: blades leaning the same way, as wind leaves them.
        var x = -6.0
        while x < stage.w + 6 {
            let ground = AuroraLand.bank((x - shift.width) / stage.w) * stage.h + shift.height
            let tall = (4 + 9 * rng.unit()) * stage.unit
            let lean = (1.5 + 2.5 * rng.unit()) * stage.unit + sin(time * 0.6 + x * 0.05) * 0.8 * stage.unit
            bank.move(to: auroraSpot(x - 1.1 * stage.unit, ground + 2))
            bank.addLine(to: auroraSpot(x + lean, ground - tall))
            bank.addLine(to: auroraSpot(x + 1.1 * stage.unit, ground + 2))
            bank.closeSubpath()
            x += (2.5 + 3.5 * rng.unit()) * stage.unit
        }
        for (place, tall, seed) in [(0.05, 0.33, 1), (0.17, 0.2, 2), (0.955, 0.37, 3), (0.845, 0.21, 4), (-0.02, 0.24, 5)] {
            let ground = AuroraLand.bank(place) * stage.h + shift.height
            AuroraLand.spruce(base: auroraSpot(place * stage.w + shift.width, ground + 0.02 * stage.h), height: tall * stage.h, seed: UInt64(seed), into: &bank)
        }
        context.fill(bank, with: .color(stage.night.tree))
    }

    /// Hotaru's fireflies, over the bank and the near water: each drifts on
    /// two sines, pulses, and now and then goes out for a blink. By day they
    /// are pollen: no glow, half as many.
    private func drawBankLights(_ stage: AuroraStage, in context: inout GraphicsContext) {
        let night = stage.night
        var rng = SeededRNG(seed: 0x407A)
        if stage.dark { context.blendMode = .plusLighter }
        defer { context.blendMode = .normal }
        for _ in 0 ..< (stage.dark ? 80 : 40) {
            let phase = rng.unit()
            let depth = 0.3 + rng.unit() * 0.7
            let bx = rng.unit() * stage.w, by = stage.h * (0.66 + 0.33 * rng.unit().squareRoot())
            let pulseFreq = 0.5 + rng.unit()
            let particleTime = time + phase * 100
            let shift = parallax(depth)
            let x = bx + sin(particleTime * 0.11 + phase * 6) * 26 * depth + sin(particleTime * 0.037 + phase) * 40 * depth + shift.width
            let y = by + cos(particleTime * 0.09 + phase * 4) * 20 * depth + sin(particleTime * 0.05 + phase * 2) * 30 * depth + shift.height
            let pulse = sin(particleTime * pulseFreq * 6.28318) * 0.5 + 0.5
            let flickerHash = (floor(particleTime * 3) + phase * 97).truncatingRemainder(dividingBy: 1)
            let flicker = flickerHash > 0.95 ? 0.0 : 1.0
            let brightness = (stage.dark ? pulse * pulse * flicker : 0.5 + 0.2 * pulse) * (sin(particleTime * 0.1 + phase * 6.28318) * 0.3 + 0.7)
            guard brightness > 0.02 else { continue }
            let sz = (8 + depth * 12) * (0.5 + brightness * 0.5) * (stage.dark ? 0.5 : 0.25) * stage.unit
            let center = auroraSpot(x, y)
            context.fill(
                Path(ellipseIn: CGRect(x: x - sz, y: y - sz, width: sz * 2, height: sz * 2)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: night.core.opacity(brightness * (stage.dark ? 0.95 : 0.7)), location: 0),
                        .init(color: night.glow.opacity(brightness * (stage.dark ? 0.5 : 0.2)), location: 0.35),
                        .init(color: night.glow.opacity(0), location: 1),
                    ]),
                    center: center, startRadius: 0, endRadius: sz,
                ),
            )
        }
    }
}
