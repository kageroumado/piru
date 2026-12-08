import SwiftUI

// Yuki (雪): a window in winter, keeping Yuki's own time. Yuki is a Pomodoro
// timer: twenty-five minutes of work, five of rest. The scene runs that on
// the wall clock. From the hour and the half hour it snows for twenty-five
// minutes: flakes fall, snow settles on the hills and the pines, frost grows
// in from the corners of the glass, and the cabin's window is lit, because
// someone in there is working. Then for five minutes it clears: the snow
// stops, the stars and the moon come out, the frost draws back, and the
// moon's halo breathes in for four seconds, holds for two and out for four,
// which is the breathing Yuki walks you through on a break.

// MARK: - The session

/// Where the wall clock is in Yuki's half hour.
nonisolated struct YukiSession: Sendable {
    static let focus = 25.0 * 60
    static let rest = 5.0 * 60
    static let length = focus + rest

    /// Seconds into the half hour, `0 ..< length`.
    let into: Double

    init(into: Double) {
        let wrapped = into.truncatingRemainder(dividingBy: Self.length)
        self.into = wrapped < 0 ? wrapped + Self.length : wrapped
    }

    /// From the scene's clock: its minute of the day, and the seconds the
    /// renderer's own time is into that minute.
    init(clock: SceneClock, time: Double) {
        let minute = (clock.dayFraction * 1_440).rounded()
        let seconds = time.truncatingRemainder(dividingBy: 60)
        self.init(into: minute.truncatingRemainder(dividingBy: 30) * 60 + (seconds < 0 ? seconds + 60 : seconds))
    }

    var resting: Bool { into >= Self.focus }

    private static func ease(_ u: Double) -> Double {
        let c = max(0, min(1, u))
        return c * c * (3 - 2 * c)
    }

    /// How hard it is snowing, 0 … 1: it comes on over the first minute and a
    /// half, and thins out over the last two before the sky clears.
    var snowfall: Double {
        guard !resting else { return 0 }
        return Self.ease(into / 90) * Self.ease((Self.focus - into) / 120)
    }

    /// How much has settled, 0 … 1: snow on the hills, frost on the glass.
    /// It builds through the work, and goes over the rest, so the next
    /// session starts on a clean window.
    var settled: Double {
        resting ? 1 - Self.ease((into - Self.focus) / Self.rest) : Self.ease(into / Self.focus)
    }

    /// How clear the sky is, 0 … 1: only during the rest, opening over its
    /// first minute and closing over its last.
    var clearing: Double {
        guard resting else { return 0 }
        let since = into - Self.focus
        return Self.ease(since / 60) * Self.ease((Self.rest - since) / 45)
    }

    /// Yuki's breathing: in for four seconds, held for two, out for four.
    /// 0 at empty, 1 at full.
    static func breath(at time: Double) -> Double {
        let t = time.truncatingRemainder(dividingBy: 10)
        let p = t < 0 ? t + 10 : t
        return p < 4 ? ease(p / 4) : p < 6 ? 1 : 1 - ease((p - 6) / 4)
    }
}

// MARK: - The scene

nonisolated extension SceneRenderer {
    func drawSnow(_ snow: SkinSnow, in context: inout GraphicsContext) {
        guard size.width > 0, size.height > 0 else { return }
        let session = YukiSession(clock: clock, time: time)
        let unit = max(0.3, min(1.25, size.width / 390))
        // What falls and what grows on the glass steps back under a page of
        // copy; the land far behind it stays.
        let strength = (1 + figureStrength) / 2

        drawWinterSky(snow, session: session, unit: unit, in: &context)
        drawWinterLand(snow, session: session, unit: unit, in: &context)
        drawSnowfall(snow, amount: session.snowfall, unit: unit, strength: strength, in: &context)
        drawFrost(snow, grown: 0.3 + 0.7 * session.settled, unit: unit, strength: strength, in: &context)
    }

    // MARK: Sky

    /// Overcast while it snows. When it clears: stars and a full moon by
    /// night, a low pale sun by day, and the halo that breathes.
    private func drawWinterSky(_ snow: SkinSnow, session: YukiSession, unit: CGFloat, in context: inout GraphicsContext) {
        let overcast = 1 - session.clearing
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0)] {
            bloom(snow.frost, at: corner, radius: 240 * unit, alpha: (dark ? 0.10 : 0.22) * overcast, in: &context)
        }
        let clear = session.clearing
        guard clear > 0.01 else { return }
        if dark {
            var rng = SeededRNG(seed: 0x5001)
            for _ in 0 ..< 38 {
                let depth = rng.unit()
                let shift = parallax(0.1 + depth * 0.2)
                let x = rng.unit() * size.width + shift.width
                let y = rng.unit() * size.height * 0.62 + shift.height
                let r = (0.8 + depth * 1.1) * unit
                let a = (0.45 + rng.unit() * 0.5) * (0.7 + 0.3 * sin(time * (0.6 + depth) + depth * 12)) * clear
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(snow.frost.opacity(a)))
            }
        }
        let orb = CGPoint(x: size.width * 0.78 + parallax(0.08).width, y: size.height * 0.25 + parallax(0.08).height)
        let breath = YukiSession.breath(at: time)
        bloom(snow.moon, at: orb, radius: (46 + 26 * breath) * unit, alpha: (dark ? 0.20 + 0.16 * breath : 0.30 + 0.20 * breath) * clear, in: &context)
        let r = 15 * unit
        context.fill(Path(ellipseIn: CGRect(x: orb.x - r, y: orb.y - r, width: r * 2, height: r * 2)), with: .color(snow.moon.opacity((dark ? 0.95 : 0.85) * clear)))
        if dark {
            // The moon's seas, faint, so it is a moon and not a lamp.
            for (dx, dy, s) in [(-0.3, -0.2, 0.3), (0.25, 0.1, 0.22), (-0.1, 0.38, 0.18)] {
                let q = CGPoint(x: orb.x + r * dx, y: orb.y + r * dy), w = r * s
                context.fill(Path(ellipseIn: CGRect(x: q.x - w, y: q.y - w, width: w * 2, height: w * 2)), with: .color(snow.hill.opacity(0.22 * clear)))
            }
        }
    }

    // MARK: Land

    /// Two snowed hills, a stand of pines on the far one and a cabin on the
    /// near one. The snow line rises and the pines whiten as it settles.
    private func drawWinterLand(_ snow: SkinSnow, session: YukiSession, unit: CGFloat, in context: inout GraphicsContext) {
        let settled = session.settled
        func hill(base: CGFloat, swell: CGFloat, phase: Double, depth: Double) -> (Path, (CGFloat) -> CGFloat) {
            let shift = parallax(depth).width
            func top(_ x: CGFloat) -> CGFloat {
                let u = Double((x - shift) / max(1, size.width))
                return base - swell * CGFloat(0.5 + 0.5 * sin(u * 4.1 + phase)) - swell * 0.3 * CGFloat(sin(u * 9.7 + phase * 2)) - 7 * unit * CGFloat(settled)
            }
            var path = Path()
            path.move(to: CGPoint(x: -10, y: size.height + 10))
            var x: CGFloat = -10
            while x <= size.width + 10 {
                path.addLine(to: CGPoint(x: x, y: top(x)))
                x += 6
            }
            path.addLine(to: CGPoint(x: size.width + 10, y: size.height + 10))
            path.closeSubpath()
            return (path, top)
        }
        let (far, farTop) = hill(base: size.height * 0.80, swell: 34 * unit, phase: 0.6, depth: 0.12)
        context.fill(far, with: .color(snow.hill))

        // Pines on the far hill: three tiers each, a cap of snow on every
        // tier that thickens as it settles.
        var rng = SeededRNG(seed: 0x5002)
        for _ in 0 ..< 7 {
            let x = (0.06 + rng.unit() * 0.5) * size.width + parallax(0.12).width
            let tall = (28 + rng.unit() * 22) * unit
            let foot = farTop(x) + 2 * unit
            var tree = Path(), caps = Path()
            tree.addRect(CGRect(x: x - 1 * unit, y: foot - tall * 0.2, width: 2 * unit, height: tall * 0.2))
            for tier in 0 ..< 3 {
                let t = CGFloat(tier)
                let half = tall * (0.30 - 0.07 * t)
                let bottom = foot - tall * (0.14 + 0.27 * t)
                let peak = bottom - tall * 0.40
                tree.move(to: CGPoint(x: x - half, y: bottom))
                tree.addLine(to: CGPoint(x: x, y: peak))
                tree.addLine(to: CGPoint(x: x + half, y: bottom))
                tree.closeSubpath()
                let cap = 0.28 + 0.42 * CGFloat(settled)
                caps.move(to: CGPoint(x: x - half * cap, y: peak + (bottom - peak) * cap))
                caps.addLine(to: CGPoint(x: x, y: peak))
                caps.addLine(to: CGPoint(x: x + half * cap, y: peak + (bottom - peak) * cap))
                caps.closeSubpath()
            }
            context.fill(tree, with: .color(snow.pine))
            context.fill(caps, with: .color(snow.drift.opacity(dark ? 0.85 : 1)))
        }

        let (near, nearTop) = hill(base: size.height * 0.87, swell: 26 * unit, phase: 2.4, depth: 0.25)
        // The cabin sits in the near hill, so the hill is drawn over its foot.
        let cx = size.width * 0.72 + parallax(0.25).width
        let ground = nearTop(cx) + 3 * unit
        let wide = 30 * unit, tall = 16 * unit
        let walls = CGRect(x: cx - wide / 2, y: ground - tall, width: wide, height: tall + 6 * unit)
        context.fill(Path(walls), with: .color(snow.pine))
        var roof = Path()
        roof.move(to: CGPoint(x: walls.minX - 3 * unit, y: walls.minY))
        roof.addLine(to: CGPoint(x: cx, y: walls.minY - 12 * unit))
        roof.addLine(to: CGPoint(x: walls.maxX + 3 * unit, y: walls.minY))
        roof.closeSubpath()
        context.fill(roof, with: .color(snow.pine))
        // The snow on the roof: a band along both slopes, deeper as it settles.
        let deep = (1.6 + 2.6 * CGFloat(settled)) * unit
        context.stroke(Path { p in
            p.move(to: CGPoint(x: walls.minX - 3 * unit, y: walls.minY - deep / 2))
            p.addLine(to: CGPoint(x: cx, y: walls.minY - 12 * unit - deep / 2))
            p.addLine(to: CGPoint(x: walls.maxX + 3 * unit, y: walls.minY - deep / 2))
        }, with: .color(snow.drift), style: StrokeStyle(lineWidth: deep, lineCap: .round, lineJoin: .round))
        // Its window: lit while the session is on, low on a break.
        let working = session.resting ? 0.28 : 0.92 + 0.08 * sin(time * 1.1)
        let pane = CGRect(x: cx - 9 * unit, y: walls.minY + 4.5 * unit, width: 7 * unit, height: 7 * unit)
        if dark { bloom(snow.window, at: CGPoint(x: pane.midX, y: pane.midY), radius: 28 * unit, alpha: 0.36 * working, in: &context) }
        context.fill(Path(pane), with: .color(snow.window.opacity(working)))
        context.fill(near, with: .color(snow.drift))

        // Clear and still: the fresh snow glitters.
        let glint = session.clearing
        if glint > 0.05 {
            for k in 0 ..< 16 {
                let x = rng.unit() * size.width
                let y = nearTop(x) + (4 + rng.unit() * 30) * unit
                let a = max(0, sin(time * (1.3 + rng.unit()) + Double(k) * 2.2)) * glint
                guard a > 0.3 else { continue }
                let r = 1.1 * unit
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color((dark ? snow.frost : snow.flake).opacity(a * 0.8)))
            }
        }
    }

    // MARK: Snowfall

    /// Three depths. Far and middle are specks; the nearest are crystals,
    /// each grown from its own seed, turning as it falls.
    private func drawSnowfall(_ snow: SkinSnow, amount: Double, unit: CGFloat, strength: Double, in context: inout GraphicsContext) {
        guard amount > 0.01 else { return }
        var rng = SeededRNG(seed: 0x5000)
        let span = size.height + 60
        func fall(_ y0: Double, _ speed: Double, _ birth: Double) -> CGFloat {
            let wrapped = (y0 + (time + birth) * speed).truncatingRemainder(dividingBy: Double(span))
            return CGFloat(wrapped < 0 ? wrapped + Double(span) : wrapped) - 30
        }
        for _ in 0 ..< 64 {
            let depth = rng.unit()
            let speed = 12 + depth * 30
            let radius = (0.8 + depth * 2.1) * unit
            let opacity = 0.18 + depth * 0.4
            let driftAmp = 8 + rng.unit() * 20
            let driftFreq = 0.3 + rng.unit() * 0.7
            let driftPhase = rng.unit() * 6.28
            let x0 = rng.unit()
            let y = fall(rng.unit() * Double(span), speed, rng.unit() * 20)
            let shift = parallax(0.2 + 0.6 * depth)
            let x = x0 * size.width + sin(time * driftFreq + driftPhase) * driftAmp * Double(unit) + shift.width
            let a = opacity * amount * (dark ? 1.5 : 1.2) * (depth > 0.6 ? strength : 1)
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y + shift.height - radius, width: radius * 2, height: radius * 2)), with: .color(snow.flake.opacity(min(1, a))))
        }
        for k in 0 ..< 8 {
            let seed = 0x5C00 &+ UInt64(k) &* 0x9E37
            let speed = 20 + rng.unit() * 14
            let radius = (8 + rng.unit() * 7) * unit
            let x0 = (Double(k) + 0.2 + rng.unit() * 0.6) / 8
            let swayAmp = 14 + rng.unit() * 22
            let swayFreq = 0.25 + rng.unit() * 0.4
            let phase = rng.unit() * 6.28
            let spin = (rng.unit() < 0.5 ? -1.0 : 1.0) * (0.12 + rng.unit() * 0.2)
            let y = fall(rng.unit() * Double(span), speed, rng.unit() * 40)
            let shift = parallax(0.9)
            let centre = CGPoint(x: x0 * size.width + sin(time * swayFreq + phase) * swayAmp * Double(unit) + shift.width, y: y + shift.height)
            // Half strength, and thin: the cards are glass, so a crystal
            // passes behind the copy on them.
            let crystal = Self.snowCrystal(at: centre, radius: radius, turn: time * spin + phase, seed: seed)
            context.stroke(crystal, with: .color(snow.flake.opacity(0.5 * amount * strength)), style: StrokeStyle(lineWidth: 1.05 * unit, lineCap: .round))
        }
    }

    /// A snow crystal: six arms alike, as every one is, and the side branches
    /// that make this one itself, placed and sized from its seed. Some carry
    /// a small plate at the heart.
    static func snowCrystal(at c: CGPoint, radius r: CGFloat, turn: Double, seed: UInt64) -> Path {
        var rng = SeededRNG(seed: seed)
        let pairs = 2 + Int(rng.next() % 2)
        let places = (0 ..< pairs).map { _ in 0.3 + rng.unit() * 0.55 }
        let lengths = (0 ..< pairs).map { _ in 0.18 + rng.unit() * 0.24 }
        let plate = rng.unit() < 0.45
        var path = Path()
        for arm in 0 ..< 6 {
            let a = turn + Double(arm) * .pi / 3
            let dx = CGFloat(cos(a)), dy = CGFloat(sin(a))
            path.move(to: c)
            path.addLine(to: CGPoint(x: c.x + dx * r, y: c.y + dy * r))
            for (place, length) in zip(places, lengths) {
                let from = CGPoint(x: c.x + dx * r * CGFloat(place), y: c.y + dy * r * CGFloat(place))
                for side in [-1.0, 1.0] {
                    let b = a + side * .pi / 3
                    path.move(to: from)
                    path.addLine(to: CGPoint(x: from.x + CGFloat(cos(b)) * r * CGFloat(length), y: from.y + CGFloat(sin(b)) * r * CGFloat(length)))
                }
            }
        }
        if plate {
            let h = r * 0.26
            for corner in 0 ..< 6 {
                let a = turn + Double(corner) * .pi / 3
                let p = CGPoint(x: c.x + CGFloat(cos(a)) * h, y: c.y + CGFloat(sin(a)) * h)
                if corner == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        }
        return path
    }

    // MARK: Frost

    /// Frost on the glass: ferns growing in from the two top corners, as far
    /// as `grown` says. One path, so it costs a single stroke.
    private func drawFrost(_ snow: SkinSnow, grown: Double, unit: CGFloat, strength: Double, in context: inout GraphicsContext) {
        var frost = Path()
        let stems: [(heading: Double, length: CGFloat)] = [(0.30, 150), (0.80, 200), (1.28, 135)]
        for (k, stem) in stems.enumerated() {
            Self.frostFern(from: CGPoint(x: -2, y: -2), heading: stem.heading, length: stem.length * unit, grown: grown, seed: 0xF057 &+ UInt64(k), into: &frost)
            Self.frostFern(from: CGPoint(x: size.width + 2, y: -2), heading: .pi - stem.heading, length: stem.length * unit, grown: grown, seed: 0xF157 &+ UInt64(k), into: &frost)
        }
        // By day white frost does not show on a pale sky: it is drawn in the
        // flake's periwinkle.
        let ink = dark ? snow.frost.opacity(0.34 * strength) : snow.flake.opacity(0.30 * strength)
        context.stroke(frost, with: .color(ink), style: StrokeStyle(lineWidth: 0.9 * unit, lineCap: .round))
    }

    /// One fern: a stem that wanders a little, a needle either side of every
    /// joint, a barb on every needle. It is drawn joint by joint only as far
    /// as it has grown, and the last needles before the tip are still short.
    static func frostFern(from origin: CGPoint, heading: Double, length: CGFloat, grown: Double, seed: UInt64, into path: inout Path) {
        var rng = SeededRNG(seed: seed)
        let joints = 13
        let step = length / CGFloat(joints)
        var p = origin, a = heading
        for joint in 0 ..< joints {
            let u = Double(joint) / Double(joints)
            // Every joint takes its numbers whether or not it is drawn, so
            // the part already there never changes as the rest grows.
            let bend = (rng.unit() - 0.5) * 0.24
            let spread = (0.92 + rng.unit() * 0.25, 0.92 + rng.unit() * 0.25)
            guard u < grown else { break }
            a += bend
            let q = CGPoint(x: p.x + CGFloat(cos(a)) * step, y: p.y + CGFloat(sin(a)) * step)
            path.move(to: p)
            path.addLine(to: q)
            let reach = step * 2.7 * CGFloat(1 - u * 0.7) * CGFloat(min(1, (grown - u) * 5))
            for (side, angle) in [(-1.0, spread.0), (1.0, spread.1)] {
                let b = a + side * angle
                let bx = CGFloat(cos(b)), by = CGFloat(sin(b))
                path.move(to: q)
                path.addLine(to: CGPoint(x: q.x + bx * reach, y: q.y + by * reach))
                let mid = CGPoint(x: q.x + bx * reach * 0.55, y: q.y + by * reach * 0.55)
                let c = b + side * 0.85
                path.move(to: mid)
                path.addLine(to: CGPoint(x: mid.x + CGFloat(cos(c)) * reach * 0.36, y: mid.y + CGFloat(sin(c)) * reach * 0.36))
            }
            p = q
        }
    }
}
