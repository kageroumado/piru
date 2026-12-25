import SwiftUI
import Synchronization

// Five scenes for the second batch of skins — a paper garden (Origami +
// Kaze), fireflies and an aurora (Hotaru), snow (Yuki), a neon arcade (Hebi)
// and a living sky (Kumo). Each is a pure
// function of `(size, time, tilt, clock)` from `SeededRNG`, drawn by
// `SceneRenderer` on the one clock; every number was read from the source
// app named in the comment above it.

nonisolated extension SceneRenderer {
    // MARK: - Paper garden

    /// Origami's washi ground with its grain, Kaze's raked sand bending around
    /// stones, sakura petals on Kaze's fall, and fireflies after dark.
    func drawPaperGarden(_ garden: SkinPaperGarden, in context: inout GraphicsContext) {
        var rng = SeededRNG(seed: 0x5A0D)
        let light = !dark
        if let grain = textures.grain {
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .tiledImage(grain, scale: 1 / 3))
        }
        // The sand: the lower 55%, a gradient between Kaze's two sands.
        let sandTop = size.height * 0.45
        context.fill(
            Path(CGRect(x: 0, y: sandTop, width: size.width, height: size.height - sandTop)),
            with: .linearGradient(
                Gradient(colors: [garden.sand1.opacity(0), garden.sand1.opacity(light ? 0.55 : 0.5), garden.sand2.opacity(light ? 0.7 : 0.6)]),
                startPoint: CGPoint(x: 0, y: sandTop), endPoint: CGPoint(x: 0, y: size.height),
            ),
        )
        // Two stones, with their moss, that the rake bends around.
        struct Stone { let c: CGPoint; let w: CGFloat; let h: CGFloat }
        let stones = [
            Stone(c: CGPoint(x: size.width * (0.28 + rng.unit() * 0.1), y: sandTop + size.height * 0.18), w: 50, h: 40),
            Stone(c: CGPoint(x: size.width * (0.7 + rng.unit() * 0.1), y: sandTop + size.height * 0.38), w: 70, h: 55),
        ]
        let shift = parallax(0.5)
        // Grooves: Kaze's fine rake, one every 9pt, bending around the stones.
        for row in stride(from: sandTop + 14, to: size.height, by: 9) {
            var groove = Path()
            var x: CGFloat = -4
            var first = true
            while x <= size.width + 4 {
                var y = row + 1.5 * sin(x / 60 + row / 40)
                for s in stones {
                    let dx = x - s.c.x, dy = row - s.c.y
                    let r = max(s.w, s.h) * 0.8
                    let d2 = (dx * dx) / (r * r * 1.6) + (dy * dy) / (r * r)
                    y += (dy < 0 ? -1 : 1) * 9 * exp(-d2 * 2.2)
                }
                let p = CGPoint(x: x + shift.width, y: y + shift.height)
                if first { groove.move(to: p); first = false } else { groove.addLine(to: p) }
                x += 8
            }
            context.stroke(groove, with: .color(Color.white.opacity(light ? 0.4 : 0.08)), lineWidth: 1)
            context.stroke(groove.offsetBy(dx: 0, dy: 1.2), with: .color(garden.groove.opacity(light ? 0.16 : 0.35)), lineWidth: 1)
        }
        for s in stones {
            // Rings, then the stone with Kaze's gradient and hairline, then moss.
            for i in 1 ... 5 {
                let rr = CGFloat(i) * 9
                let ring = Path(ellipseIn: CGRect(x: s.c.x - s.w / 2 - rr + shift.width, y: s.c.y - s.h / 2 - rr * 0.8 + shift.height, width: s.w + rr * 2, height: s.h + rr * 1.6))
                context.stroke(ring, with: .color(garden.groove.opacity((light ? 0.14 : 0.3) * (1 - Double(i) / 6))), lineWidth: 1)
            }
            let rect = CGRect(x: s.c.x - s.w / 2 + shift.width, y: s.c.y - s.h / 2 + shift.height, width: s.w, height: s.h)
            context.fill(Path(ellipseIn: rect), with: .linearGradient(Gradient(colors: [garden.stone.mix(with: .white, by: 0.15), garden.stone.mix(with: .black, by: 0.2)]), startPoint: rect.origin, endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
            context.stroke(Path(ellipseIn: rect), with: .color(garden.stone.mix(with: .black, by: 0.3).opacity(0.5)), lineWidth: 1)
            for (dx, dy, mw) in [(-0.3, 0.25, 0.4), (0.25, 0.3, 0.3)] {
                let m = CGRect(x: rect.minX + rect.width * (0.5 + dx) - rect.width * mw / 2, y: rect.minY + rect.height * (0.5 + dy) - 4, width: rect.width * mw, height: 8)
                context.fill(Path(ellipseIn: m), with: .color(garden.moss.opacity(0.75)))
            }
        }
        // Petals on Kaze's fall: 60±30 pt/s at −0.3±0.5 rad, xAccel 10, yAccel −15 (SpriteKit y-up).
        var prng = SeededRNG(seed: 0x9E7A1)
        let span = size.height + 120
        let referenceSpan = 960.0
        for _ in 0 ..< 22 {
            let start = prng.unit()
            let t = Self.wrappedUnit(start: start, rate: 1 / 14.0, time: time) * 14.0
            let angle = -0.3 + (prng.unit() - 0.5)
            let speed = 60 + (prng.unit() - 0.5) * 60
            let vx = cos(angle) * speed * 0.35, vy = -sin(angle) * speed * 0.35 + 25
            let x0 = -40 + prng.unit() * size.width * 0.8
            let x = x0 + vx * t + 5 * t * t * 0.3 + parallax(0.3 + prng.unit() * 0.5).width
            let v = Self.wrappedUnit(start: 0, rate: 1, time: (vy * t + 7.5 * t * t * 0.3) / referenceSpan)
            let y = v * span - 60
            let rot = 1.5 * t + prng.unit() * 6.28
            let alpha = max(0.2, 0.8 - 0.05 * t)
            let scale = 0.3 + prng.unit() * 0.3
            context.drawLayer { layer in
                layer.translateBy(x: x, y: y)
                layer.rotate(by: .radians(rot))
                layer.scaleBy(x: scale * 2.4, y: scale * 2.4)
                layer.fill(Path(ellipseIn: CGRect(x: -5, y: -4, width: 10, height: 8)), with: .color(garden.petal.opacity(alpha)))
            }
        }
        // Fireflies over the garden at night — Kaze's, with its blink keyframes.
        if dark {
            var frng = SeededRNG(seed: 0xF1E)
            for i in 0 ..< 12 {
                let life = 6 + frng.unit() * 6
                let u = ((time / life) + frng.unit()).truncatingRemainder(dividingBy: 1)
                let a = u < 0.2 ? u / 0.2 * 0.8 : (u < 0.8 ? 0.8 : (1 - u) / 0.2 * 0.8)
                let x = size.width * (0.1 + 0.8 * frng.unit()) + 12 * sin(time / 3 + Double(i)) + parallax(0.6).width
                let y = size.height * (0.2 + 0.6 * frng.unit()) + 8 * sin(time / 2.3 + Double(i) * 1.7) + parallax(0.6).height
                bloom(garden.firefly, at: CGPoint(x: x, y: y), radius: 8, alpha: a * 0.7, in: &context)
                context.fill(Path(ellipseIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)), with: .color(garden.firefly.opacity(a)))
            }
        }
        // Kaze's vignette, floored at .5.
        let reach = max(size.width, size.height) * 0.7
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(Gradient(colors: [garden.groove.opacity(0), garden.groove.opacity(light ? 0.12 : 0.3)]), center: CGPoint(x: size.width / 2, y: size.height / 2), startRadius: reach * 0.5, endRadius: reach),
        )
    }

    // MARK: - Hebi: Neon City

    /// A perspective grid floor scrolling toward the viewer, pixel stars, a
    /// snake walking a seeded path on an invisible grid, its food, scanlines.
    func drawArcade(_ arcade: SkinArcade, in context: inout GraphicsContext) {
        var rng = SeededRNG(seed: 0x5E8A)
        let vp = size.height * 0.52 + parallax(0.1).height
        // Stars: 2×2 pixels, upper half.
        for _ in 0 ..< 60 {
            let depth = rng.unit()
            let x = rng.unit() * size.width + parallax(0.1 + depth * 0.4).width
            let y = rng.unit() * vp * 0.95
            let a = 0.3 + 0.7 * (0.5 + 0.5 * sin(Self.wrappedPhase(time: time, period: 2 * .pi / (1 + depth * 2), offset: depth * 20)))
            context.fill(Path(CGRect(x: x.rounded(), y: y.rounded(), width: 2, height: 2)), with: .color(arcade.star.opacity(a * (dark ? 0.9 : 0.6))))
        }
        // The sun, sitting on the horizon: its top half, pale pink to
        // magenta, with the slats cut through its lower part widening toward
        // the line. Far away, so it barely moves with the tilt.
        let r = min(size.width * 0.36, 160)
        let sunX = size.width / 2 + parallax(0.05).width
        bloom(arcade.border, at: CGPoint(x: sunX, y: vp - r * 0.4), radius: r * 1.6, alpha: dark ? 0.22 : 0.12, in: &context)
        context.drawLayer { sun in
            sun.opacity = dark ? 1 : 0.85
            sun.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: vp)))
            let disc = CGRect(x: sunX - r, y: vp - r, width: r * 2, height: r * 2)
            sun.fill(
                Path(ellipseIn: disc),
                with: .linearGradient(Gradient(colors: [arcade.border.mix(with: .white, by: 0.55), arcade.border]), startPoint: CGPoint(x: 0, y: vp - r), endPoint: CGPoint(x: 0, y: vp)),
            )
            sun.blendMode = .destinationOut
            for k in 0 ..< 6 {
                let u = CGFloat(k) / 5
                sun.fill(Path(CGRect(x: disc.minX, y: vp - r * (0.55 - 0.5 * u), width: disc.width, height: 2 + 5 * u)), with: .color(.black))
            }
        }
        drawCity(arcade, horizon: vp, in: &context)
        // The floor.
        if dark { context.blendMode = .plusLighter }
        var lines = Path()
        for k in 0 ..< 14 {
            let u = Double(k) / 13
            let xTop = size.width * (0.35 + u * 0.3)
            let xBottom = size.width * (-0.6 + u * 2.2)
            lines.move(to: CGPoint(x: xTop, y: vp))
            lines.addLine(to: CGPoint(x: xBottom, y: size.height))
        }
        for k in 0 ..< 12 {
            let z = ((Double(k) / 12) + time * 0.12).truncatingRemainder(dividingBy: 1)
            let y = vp + (size.height - vp) * z * z
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(lines, with: .color(arcade.wall.opacity(dark ? 0.45 : 0.35)), lineWidth: dark ? 1 : 1)
        var horizon = Path()
        horizon.move(to: CGPoint(x: 0, y: vp))
        horizon.addLine(to: CGPoint(x: size.width, y: vp))
        context.stroke(horizon, with: .color(arcade.border.opacity(0.7)), lineWidth: 1.5)
        bloom(arcade.border, at: CGPoint(x: size.width / 2, y: vp), radius: size.width * 0.5, alpha: dark ? 0.18 : 0.08, in: &context)
        context.blendMode = .normal
        // The round: the idle one with the pilot flying, laid out for the
        // window, so only a backdrop that fills it draws it. In its own layer,
        // so the fruit's blast can shake the round without moving the sky.
        if let round = arcadeRound, abs(round.size.width - size.width) < 2, abs(round.size.height - size.height) < 2 {
            context.drawLayer { layer in
                layer.opacity = figureStrength
                round.draw(in: &layer, dark: dark)
            }
        }
        // Scanlines and a vignette.
        if let scan = textures.scanlines {
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .tiledImage(scan, scale: 1 / 3))
        }
        let reach = max(size.width, size.height) * 0.72
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(colors: [Color.black.opacity(0), Color.black.opacity(dark ? 0.45 : 0.1)]), center: CGPoint(x: size.width / 2, y: size.height / 2), startRadius: reach * 0.5, endRadius: reach))
    }

    /// Hebi's skyline between the sun and the floor, dimmer than ely.pink's.
    func drawCity(_ arcade: SkinArcade, horizon: CGFloat, in context: inout GraphicsContext) {
        let city = HebiCity.laid(width: size.width, height: size.height, horizon: horizon)
        let shift = parallax(0.08)
        context.drawLayer { layer in
            layer.translateBy(x: shift.width, y: 0)
            layer.fill(city.far, with: .color(arcade.grid))
            layer.fill(city.farRoofs, with: .color(arcade.wall.opacity(dark ? 0.5 : 0.35)))
            layer.fill(city.near, with: .color(arcade.grid.mix(with: .black, by: dark ? 0.35 : 0.12)))
            layer.fill(city.nearRoofs, with: .color(arcade.border.opacity(dark ? 0.5 : 0.35)))
            // The windows go on and off slowly, one tint per path.
            var lit = [Path(), Path(), Path(), Path()]
            for w in city.windows where sin(time * 0.25 + w.phase) > -0.4 {
                lit[w.tint].addRect(w.rect)
            }
            for (tint, path) in zip([arcade.snake, arcade.border, arcade.pow, arcade.star], lit) {
                layer.fill(path, with: .color(tint.opacity(dark ? 0.4 : 0.3)))
            }
        }
    }

    // MARK: - Kumo: a living sky

    /// Kumo's sky by the real clock and season: its gradients lerped through
    /// dawn and dusk, sun or moon on an arc, its stars, three cloud layers on
    /// their own speeds, rain or snow by month, the night aurora band.
    func drawSky(_ sky: SkinSky, in context: inout GraphicsContext) {
        let f = clock.dayFraction
        let hour = f * 24
        let dawn = max(0, min(1, (hour - 5) / 2)), dusk = max(0, min(1, (hour - 17) / 3))
        let dayness: Double = if hour < 5 { 0 } else if hour < 7 { dawn } else if hour < 17 { 1 } else if hour < 20 { 1 - dusk } else { 0 }
        let sunset: Double = if hour >= 5 && hour < 7 { sin(dawn * .pi) } else if hour >= 17 && hour < 20 { sin(dusk * .pi) } else { 0 }
        // Dark keeps a night family, because its copy is pale. Light runs the
        // whole day: each of its sky tokens is pale enough to carry dark copy.
        let mode = dark ? min(dayness, 0.25) : dayness
        func mixColor(_ n: Color, _ d: Color, _ s: Color) -> Color {
            n.mix(with: d, by: mode).mix(with: s, by: sunset * 0.7)
        }
        let top = mixColor(sky.night.0, sky.day.0, sky.sunset.0)
        let bottom = mixColor(sky.night.1, sky.day.1, sky.sunset.1)
        let wobble = sin(time * 0.1) * 0.05
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: size.width * (0.3 + wobble), y: 0), endPoint: CGPoint(x: size.width * (0.7 - wobble), y: size.height)),
        )
        // Sun or moon on an arc over the trailing half of the screen: large
        // titles, headers and the first line of every list start at the
        // leading edge, and an orb crossing the whole width parks under them.
        let isNight = mode < 0.4
        let arcT = isNight ? ((f + 0.5).truncatingRemainder(dividingBy: 1) - 0.25) / 0.5 : (f - 0.25) / 0.5
        let angle = .pi * max(0.05, min(0.95, arcT))
        let orb = CGPoint(x: size.width * (0.74 - cos(angle) * 0.18) + parallax(0.05).width, y: size.height * 0.3 - sin(angle) * size.height * 0.2 + parallax(0.05).height)
        if isNight {
            bloom(dark ? sky.moon : sky.cloud, at: orb, radius: 70, alpha: 0.35, in: &context)
            // One crescent, cut in its own layer. A second disc painted in the
            // sky's color hides the first only while nothing else is behind
            // it: over the gradient, the bloom, a star or a cloud it shows as
            // the disc it is.
            context.drawLayer { moon in
                moon.fill(Path(ellipseIn: CGRect(x: orb.x - 16, y: orb.y - 16, width: 32, height: 32)), with: .color(sky.moon.opacity(0.95)))
                moon.blendMode = .destinationOut
                moon.fill(Path(ellipseIn: CGRect(x: orb.x - 10, y: orb.y - 22, width: 32, height: 32)), with: .color(.black))
            }
            for _ in 0 ..< 1 {
                var rng = SeededRNG(seed: 0x5A7)
                for _ in 0 ..< 80 {
                    let x = rng.unit() * size.width, y = rng.unit() * size.height * 0.6
                    let sz = 1 + rng.unit() * 2, speed = 0.5 + rng.unit() * 2.5, phase = rng.unit() * 6.28, b = 0.5 + rng.unit() * 0.5
                    let tw = (sin(Self.wrappedPhase(time: time, period: 2 * .pi / speed, offset: phase)) + 1) / 2
                    let a = b * (0.4 + tw * 0.6), cs = sz * (0.8 + tw * 0.2)
                    context.fill(Path(ellipseIn: CGRect(x: x - cs * 2, y: y - cs * 2, width: cs * 4, height: cs * 4)), with: .color(sky.star.opacity(a * 0.12)))
                    context.fill(Path(ellipseIn: CGRect(x: x - cs, y: y - cs, width: cs * 2, height: cs * 2)), with: .color(sky.star.opacity(a)))
                }
            }
            let auroraY = size.height * 0.15 + sin(time * 0.2) * 20
            context.fill(Path(CGRect(x: 0, y: auroraY - 60, width: size.width, height: 120)), with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0), .init(color: sky.auroraPurple.opacity(0.06), location: 0.4), .init(color: sky.auroraCyan.opacity(0.04), location: 0.6), .init(color: .clear, location: 1)]), startPoint: CGPoint(x: 0, y: auroraY - 60), endPoint: CGPoint(x: 0, y: auroraY + 60)))
        } else {
            bloom(sky.sun, at: orb, radius: 120, alpha: 0.45, in: &context)
            context.fill(Path(ellipseIn: CGRect(x: orb.x - 20, y: orb.y - 20, width: 40, height: 40)), with: .color(sky.sun.opacity(0.95)))
        }
        // Clouds: Kumo's three layers.
        let cloudReferenceSpan = 860.0
        for (speed, yPos, scale, alpha) in [(8.0, 0.12, 1.2, 0.15), (15.0, 0.22, 1.0, 0.2), (22.0, 0.08, 0.8, 0.12)] {
            let shift = parallax(speed / 22 * 0.6)
            for i in 0 ..< 3 {
                let u = Self.wrappedUnit(start: Double(i) * 0.35, rate: -speed / cloudReferenceSpan, time: time)
                let x = -260 + u * Double(size.width) * 2 + shift.width
                let y = size.height * yPos + sin(time * 0.3 + Double(i)) * 10 + shift.height
                let w = 200 * scale, h = 60 * scale
                var cloud = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: h / 2)
                cloud.addRoundedRect(in: CGRect(x: x + w * 0.2, y: y - h * 0.3, width: w * 0.6, height: h * 0.8), cornerSize: CGSize(width: h * 0.4, height: h * 0.4))
                // By day the clouds are white on a pale sky and need most of
                // their own strength to show at all.
                context.fill(cloud, with: .color(sky.cloud.opacity(alpha * (dark ? (isNight ? 0.7 : 1.4) : 3))))
            }
        }
        // Weather by season. Snow is the clouds' white at night and the rain's
        // ink by day, where white flakes would not show.
        var wrng = SeededRNG(seed: 0x8A1)
        let weatherReferenceSpan = 900.0
        let m = clock.month
        let flake = dark ? sky.cloud : sky.rain
        if m == 12 || m <= 2 {
            for _ in 0 ..< 60 {
                let x0 = wrng.unit() * size.width, vx = -20 + wrng.unit() * 40, vy = 40 + wrng.unit() * 80
                let scale = 0.3 + wrng.unit() * 0.7, phase = wrng.unit() * 6.28, start = wrng.unit()
                let t = Self.wrappedUnit(start: start, rate: 1 / 12.0, time: time) * 12.0
                let x = x0 + vx * t + sin((phase + t) * 2) * 15 + parallax(0.5).width
                let v = Self.wrappedUnit(start: start, rate: vy / weatherReferenceSpan, time: time)
                let y = -20 + v * (size.height + 40)
                context.fill(Path(ellipseIn: CGRect(x: x - 3 * scale, y: y - 3 * scale, width: 6 * scale, height: 6 * scale)), with: .color(flake.opacity((0.4 + wrng.unit() * 0.5) * (1 - t / 12 * 0.3) * (dark ? 1 : 0.5))))
            }
        } else if m == 3 || m == 4 || m == 10 || m == 11 {
            for _ in 0 ..< 90 {
                let x0 = -20 + wrng.unit() * (size.width + 40), vx = -15 + wrng.unit() * 20, vy = 600 + wrng.unit() * 400
                let scale = 0.5 + wrng.unit() * 0.5, alpha = 0.2 + wrng.unit() * 0.3, start = wrng.unit()
                let t = Self.wrappedUnit(start: start, rate: 1 / 2.0, time: time) * 2.0
                let x = x0 + vx * t + parallax(0.3).width
                let v = Self.wrappedUnit(start: start, rate: vy / weatherReferenceSpan, time: time)
                let y = -20 + v * (size.height + 120)
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: 1.5 * scale, height: 18 * scale * 0.7), cornerRadius: 1), with: .color(sky.rain.opacity(0.6 * alpha * 0.7)))
            }
        }
    }

    // MARK: - dose.wiki

    /// dose.wiki's home page: its four page halos breathing slowly, its
    /// molecule ring large and faint behind the right half of the screen, and
    /// one node pulse walking the ring's six outer vertices.
    func drawMolecule(_ molecule: SkinMolecule, in context: inout GraphicsContext) {
        // Halos: the site's `--theme-page-halo-*`, each breathing ±20% on its
        // own phase. Their light page is near-white with barely a tint.
        let mode = dark ? 1.0 : 0.15
        let breathing = molecule.halos.enumerated().map { i, halo in
            SkinGlow(halo.color, at: halo.center, opacity: halo.opacity * mode * (0.8 + 0.2 * sin(time / 8 + Double(i) * 1.7)))
        }
        drawGlows(breathing, in: &context)

        // The ring: their logo as a template, tinted with the skin's ink.
        let shift = parallax(0.5)
        let width = size.width * 1.05
        let center = CGPoint(x: size.width * 0.66 + shift.width, y: size.height * 0.40 + sin(time / 9) * 8 + shift.height)
        var image = context.resolve(Image(molecule.image))
        image.shading = .color(molecule.ink)
        let height = width * image.size.height / image.size.width
        let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        context.drawLayer { layer in
            layer.opacity = dark ? 0.045 : 0.03
            layer.draw(image, in: rect)
        }

        // One pulse walking the mark's three outer nodes (right, bottom-left,
        // top-left), one node every 2.4 s.
        let radius = width * 0.43
        let step = time / 2.4
        let index = Int(step.rounded(.down)) % 3
        let fraction = step - step.rounded(.down)
        let angle = Double(index) * 2 * Double.pi / 3
        let node = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        let envelope = sin(fraction * .pi)
        context.drawLayer { layer in
            if dark { layer.blendMode = .plusLighter }
            bloom(molecule.ink, at: node, radius: 28, alpha: (dark ? 0.08 : 0.05) * envelope, in: &layer)
        }
    }
}

private nonisolated extension Path {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> Path {
        applying(CGAffineTransform(translationX: dx, y: dy))
    }
}

// MARK: - Hebi's city

/// A skyline on Hebi's horizon, in front of the sun: two rows of buildings
/// with a neon edge along each roof and a scatter of lit windows. Laid out
/// once per size from a seed; each frame only chooses which windows are on.
/// Sparse on purpose: it stands behind your journal.
nonisolated struct HebiCity: Sendable {
    struct Window: Sendable { let rect: CGRect; let tint: Int; let phase: Double }

    let far: Path, near: Path, farRoofs: Path, nearRoofs: Path
    let windows: [Window]

    private struct Key: Hashable { let w: Int, h: Int, horizon: Int }
    private static let cache = Mutex<[Key: HebiCity]>([:])

    static func laid(width: CGFloat, height: CGFloat, horizon: CGFloat) -> HebiCity {
        let key = Key(w: Int(width), h: Int(height), horizon: Int(horizon))
        if let city = cache.withLock({ $0[key] }) { return city }
        let city = HebiCity(width: width, height: height, horizon: horizon)
        cache.withLock { $0[key] = city }
        return city
    }

    private init(width: CGFloat, height: CGFloat, horizon: CGFloat) {
        var rng = SeededRNG(seed: 0xC17E)
        var paths = [Path(), Path()], roofs = [Path(), Path()]
        var windows: [Window] = []
        for row in 0 ..< 2 {
            let tallest = height * (row == 0 ? 0.2 : 0.12)
            var x: CGFloat = -10
            while x < width + 10 {
                let w = (row == 0 ? 26 : 34) + CGFloat(rng.unit()) * (row == 0 ? 46 : 70)
                let h = tallest * (0.25 + 0.75 * CGFloat(rng.unit()))
                // Lower in the middle, so the sun shows through the gap.
                let fromMiddle = abs(x + w / 2 - width / 2) / (width / 2)
                let tall = h * (0.45 + 0.55 * min(1, fromMiddle * 1.4))
                let top = horizon - tall
                paths[row].addRect(CGRect(x: x, y: top, width: w, height: tall))
                roofs[row].addRect(CGRect(x: x, y: top, width: w, height: 1.5))
                if rng.unit() < 0.3 {
                    roofs[row].addRect(CGRect(x: x + w * 0.45, y: top - 10 - CGFloat(rng.unit()) * 14, width: 1.5, height: 10 + CGFloat(rng.unit()) * 14))
                }
                var wy = top + 8
                while wy < horizon - 6 {
                    var wx = x + 5
                    while wx < x + w - 6 {
                        if rng.unit() < 0.1 {
                            windows.append(Window(rect: CGRect(x: wx, y: wy, width: 3, height: 4), tint: Int(rng.next() % 4), phase: rng.unit() * 60))
                        }
                        wx += 8
                    }
                    wy += 9
                }
                x += w + CGFloat(rng.unit()) * 6
            }
        }
        far = paths[0]
        near = paths[1]
        farRoofs = roofs[0]
        nearRoofs = roofs[1]
        self.windows = windows
    }
}

nonisolated extension SceneRenderer {
    // MARK: - Selenia: the engraved wheel

    /// `ChartWheel.swift` as a backdrop: concentric rules, twelve sign sectors
    /// with their ticks, the aspect chords across the middle, and the faint
    /// dome `CelestialSphereView` turns. One revolution every twelve minutes —
    /// slow enough that it reads as still, which is what an instrument should.
    func drawEphemeris(_ e: SkinEphemeris, in context: inout GraphicsContext) {
        var rng = SeededRNG(seed: 0x5E1E)
        // The dome: a thin field of stars, no twinkle — engraved, not alive.
        for _ in 0 ..< 70 {
            let depth = rng.unit()
            let shift = parallax(0.1 + depth * 0.25)
            let x = rng.unit() * size.width + shift.width
            let y = rng.unit() * size.height + shift.height
            let r = 0.6 + depth * 0.9
            context.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                with: .color(e.star.opacity((dark ? 0.30 : 0.22) * (0.4 + depth * 0.6))),
            )
        }
        let centre = CGPoint(
            x: size.width * 0.5 + parallax(0.3).width,
            y: size.height * 0.44 + parallax(0.3).height,
        )
        let outer = min(size.width, size.height) * 0.74
        let spin = Self.wrappedPhase(time: time, period: 720)
        let inkA = dark ? 0.28 : 0.32
        let ringA = dark ? 0.22 : 0.28

        // The plate is lit from its middle, so the wheel reads as an object
        // rather than as lines lying on the background.
        bloom(e.ring, at: centre, radius: outer * 0.95, alpha: dark ? 0.10 : 0.07, in: &context)

        // Six concentric rules: the degree ring, the zodiac band, the house
        // band, the aspect circle and the hub.
        for (i, f) in [1.0, 0.93, 0.80, 0.66, 0.44, 0.13].enumerated() {
            context.stroke(
                Path(ellipseIn: CGRect(x: centre.x - outer * f, y: centre.y - outer * f, width: outer * f * 2, height: outer * f * 2)),
                with: .color(e.ring.opacity(ringA * (i == 0 || i == 1 ? 1.25 : 0.75))),
                lineWidth: i == 0 || i == 1 ? 1.3 : 0.9,
            )
        }

        // A full 360° of degree marks, every one of them, in a single path:
        // 360 subpaths cost one stroke call, and a wheel that stops short of
        // the whole circle stops being an instrument.
        var degrees = Path()
        var fives = Path()
        for d in 0 ..< 360 {
            let a = spin + Double(d) * (.pi / 180)
            let c = cos(a), sn = sin(a)
            let long = d % 5 == 0
            let inner = outer * (long ? 0.945 : 0.962)
            let from = CGPoint(x: centre.x + c * inner, y: centre.y + sn * inner)
            let to = CGPoint(x: centre.x + c * outer, y: centre.y + sn * outer)
            if long {
                fives.move(to: from)
                fives.addLine(to: to)
            } else {
                degrees.move(to: from)
                degrees.addLine(to: to)
            }
        }
        context.stroke(degrees, with: .color(e.ring.opacity(ringA * 0.5)), lineWidth: 0.6)
        context.stroke(fives, with: .color(e.ring.opacity(ringA * 0.95)), lineWidth: 0.9)

        // Twelve sign sectors: a spoke across the bands, the sign's own glyph
        // set on the zodiac band, and its element's tick beside it.
        let signBand = outer * 0.865
        for sign in 0 ..< 12 {
            let angle = spin + Double(sign) * (.pi / 6)
            let c = cos(angle), sn = sin(angle)
            var spoke = Path()
            spoke.move(to: CGPoint(x: centre.x + c * outer * 0.66, y: centre.y + sn * outer * 0.66))
            spoke.addLine(to: CGPoint(x: centre.x + c * outer * 0.93, y: centre.y + sn * outer * 0.93))
            context.stroke(spoke, with: .color(e.ring.opacity(ringA)), lineWidth: 0.9)

            // The glyph sits at the middle of its sector, not on the spoke.
            let mid = angle + .pi / 12
            let at = CGPoint(x: centre.x + cos(mid) * signBand, y: centre.y + sin(mid) * signBand)
            if wheel.indices.contains(sign) {
                context.opacity = (dark ? 0.55 : 0.5) * figureStrength
                context.draw(wheel[sign], at: at)
                context.opacity = 1
            }
            // The element repeats fire, earth, air, water around the wheel.
            let element = e.elements.isEmpty ? e.ink : e.elements[sign % e.elements.count]
            var tick = Path()
            let tc = cos(mid), ts = sin(mid)
            tick.move(to: CGPoint(x: centre.x + tc * outer * 0.795, y: centre.y + ts * outer * 0.795))
            tick.addLine(to: CGPoint(x: centre.x + tc * outer * 0.822, y: centre.y + ts * outer * 0.822))
            context.stroke(tick, with: .color(element.opacity((dark ? 0.5 : 0.45) * figureStrength)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }

        // The seven classical planets, each at its own longitude, with the
        // mark on the house band that a chart would draw to place it.
        var placed = SeededRNG(seed: 0x5E1E_0B17)
        for planet in 0 ..< 7 {
            let longitude = placed.unit() * 2 * .pi
            // Each drifts on its own period — the slowest barely at all.
            let a = spin + Self.wrappedPhase(time: time, period: 900 + Double(planet) * 420, offset: longitude)
            let c = cos(a), sn = sin(a)
            let at = CGPoint(x: centre.x + c * outer * 0.565, y: centre.y + sn * outer * 0.565)
            var stem = Path()
            stem.move(to: CGPoint(x: centre.x + c * outer * 0.645, y: centre.y + sn * outer * 0.645))
            stem.addLine(to: CGPoint(x: centre.x + c * outer * 0.665, y: centre.y + sn * outer * 0.665))
            context.stroke(stem, with: .color(e.ink.opacity(inkA)), lineWidth: 1)
            let index = WheelAtlasIndex.planets + planet
            if wheel.indices.contains(index) {
                context.opacity = (dark ? 0.62 : 0.56) * figureStrength
                context.draw(wheel[index], at: at)
                context.opacity = 1
            }
        }

        // The aspect chords across the inner circle, breathing on long phases
        // so the wheel is never quite static.
        for (i, step) in [4, 3, 6].enumerated() {
            let a = 0.5 + 0.5 * sin(time / (18 + Double(i) * 7) + Double(i) * 2)
            var chord = Path()
            for k in 0 ..< 12 where k % step == 0 {
                let a1 = spin + Double(k) * (.pi / 6)
                let a2 = spin + Double(k + step) * (.pi / 6)
                chord.move(to: CGPoint(x: centre.x + cos(a1) * outer * 0.44, y: centre.y + sin(a1) * outer * 0.44))
                chord.addLine(to: CGPoint(x: centre.x + cos(a2) * outer * 0.44, y: centre.y + sin(a2) * outer * 0.44))
            }
            context.stroke(chord, with: .color(e.ink.opacity(inkA * (0.35 + a * 0.55))), lineWidth: 0.9)
        }
    }
}
