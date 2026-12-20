import SwiftUI

// Hebi's invaders: the sprites, the cast, and the rules the round's parts
// share. The round itself is `ArcadeGame`; the backdrop runs one on its own
// with the pilot flying, and tapping the ship hands it to you.

// MARK: - Sprites

/// Pixel art as rows of `X`. Original designs, drawn for this skin — the
/// arcade's invaders are an idea, not a sprite sheet to copy.
nonisolated enum ArcadeSprite {
    /// Three kinds, two frames each, 8 × 6.
    static let invaderRows: [[[String]]] = [
        [
            ["..XXXX..", ".XXXXXX.", "XX.XX.XX", "XXXXXXXX", ".X.XX.X.", "X......X"],
            ["..XXXX..", ".XXXXXX.", "XX.XX.XX", "XXXXXXXX", "..X..X..", ".X.XX.X."],
        ],
        [
            ["X......X", ".XXXXXX.", "XX.XX.XX", ".XXXXXX.", "..X..X..", ".X....X."],
            ["..X..X..", "XXXXXXXX", "XX.XX.XX", ".XXXXXX.", ".X.XX.X.", "X......X"],
        ],
        [
            ["...XX...", "..XXXX..", ".X.XX.X.", "XXXXXXXX", "..X..X..", ".X.XX.X."],
            ["...XX...", "..XXXX..", ".X.XX.X.", "XXXXXXXX", ".X.XX.X.", "X.X..X.X"],
        ],
    ]
    /// The red raiders — a little plane nosing down, 1942's formation.
    static let raiderRows = [".X.X.X.", "..XXX..", "XXXXXXX", "..XXX..", "...X..."]
    static let shipRows = ["....X....", "...XXX...", "...XXX...", ".X.XXX.X.", "XXXXXXXXX", "XXXXXXXXX", "X..XXX..X"]
    static let wingmanRows = ["..X..", ".XXX.", "XXXXX", "X.X.X"]
    /// One mark per power-up, drawn inside its capsule.
    static let powRows: [ArcadePower: [String]] = [
        .wide: ["X...X", ".X.X.", "..X..", "..X.."],
        .wingmen: ["..X..", "X.X.X", "XXXXX", "X...X"],
        .bomb: [".XXX.", "XXXXX", "XXXXX", ".XXX."],
        .loop: [".XXX.", "X...X", "X...X", ".XXX."],
        .laser: ["..X..", "..X..", "..X..", ".XXX."],
        .charm: [".X.X.", "XXXXX", ".XXX.", "..X.."],
        .shield: ["XXXXX", "X...X", ".X.X.", "..X.."],
        // Kurage Rush's: a rocket, an arrow through, two moons round a core.
        .missile: ["..X..", ".XXX.", ".XXX.", "X.X.X"],
        .pierce: ["..X..", ".XXX.", "..X..", "..X.."],
        .orbitals: ["X...X", ".XXX.", ".XXX.", "X...X"],
        // Hebi's own: a bolt, a ghost, a horseshoe magnet, an hourglass.
        .speed: ["..XX.", ".XX..", "..XX.", ".XX.."],
        .ghost: [".XXX.", "X.X.X", "XXXXX", "X.X.X"],
        .magnet: ["XX.XX", "XX.XX", "X...X", ".XXX."],
        .slow: ["XXXXX", ".XXX.", ".X.X.", "XXXXX"],
    ]

    /// Play mode's extra aliens, from the second wave on.
    /// Armored: takes two hits, and shows the first as a crack.
    static let shieldedRows: [[String]] = [
        ["..XXXXXX..", ".XXXXXXXX.", "XX.XXXX.XX", "XXXXXXXXXX", "X.XX..XX.X", "X.X....X.X", "..XX..XX.."],
        ["..XXXXXX..", ".XXXXXXXX.", "XX.XXXX.XX", "XXXXXXXXXX", "X.XX..XX.X", "..X....X..", ".X......X."],
    ]
    /// Drawn dark over a shielded alien that has taken its first hit.
    static let crackRows = ["....X.....", ".....X....", "....X.....", "...X.X....", "..X...X...", "..........", ".........."]
    /// Two aliens holding hands: shot, it comes apart into two minis. Split
    /// down the seam so each half can take its own color.
    static let splitterRows: [[String]] = [
        [".XX...XX.", "XXXX.XXXX", "X.XX.XX.X", "XXXX.XXXX", ".X.X.X.X.", "X.......X"],
        [".XX...XX.", "XXXX.XXXX", "X.XX.XX.X", "XXXX.XXXX", ".X.X.X.X.", ".X.....X."],
    ]
    static let miniRows: [[String]] = [
        [".X.X.", "XXXXX", "X.X.X", ".X.X."],
        [".X.X.", "XXXXX", "X.X.X", "X...X"],
    ]
    /// A one-eyed alien that stays put and aims (its eye drawn separately).
    static let sniperRows: [[String]] = [
        ["..XXXX..", ".XXXXXX.", "XX....XX", "XX....XX", ".XXXXXX.", "X.X..X.X"],
        ["..XXXX..", ".XXXXXX.", "XX....XX", "XX....XX", ".XXXXXX.", ".X.XX.X."],
    ]
    static let sniperEye = path(["..XX..", ".XXXX.", "..XX.."], pixel: pixel)
    /// Bulky, two hits, and it lays spreads as it dives.
    static let bomberRows: [[String]] = [
        ["XX.XX.XX.X", "XXXXXXXXXX", "X.XXXXXX.X", "XXXXXXXXXX", ".XX....XX.", "XX......XX"],
        ["X.XX.XX.XX", "XXXXXXXXXX", "X.XXXXXX.X", "XXXXXXXXXX", "..XX..XX..", ".XX....XX."],
    ]
    /// It turns as it flies, and dies in a ring of bullets.
    static let spinnerRows: [[String]] = [
        ["...XX...", ".X.XX.X.", "..XXXX..", "XXX..XXX", "..XXXX..", ".X.XX.X.", "...XX..."],
        ["X..XX..X", "...XX...", ".XXXXXX.", "..X..X..", ".XXXXXX.", "...XX...", "X..XX..X"],
    ]
    static let sniper: [Path] = sniperRows.map { path($0, pixel: pixel) }
    static let bomber: [Path] = bomberRows.map { path($0, pixel: pixel) }
    static let spinner: [Path] = spinnerRows.map { path($0, pixel: pixel) }
    /// The bonus ship across the top: points, and always a POW.
    static let mothershipRows = [
        ".....XXXXXX.....", "...XXXXXXXXXX...", "..XXXXXXXXXXXX..", ".XX.XX.XX.XX.XX.",
        "XXXXXXXXXXXXXXXX", "..XXX..XX..XXX..", "...X........X...",
    ]

    static let pixel: CGFloat = 2
    /// The mothership's portholes, the gaps in its fourth row.
    static let mothershipLights: [CGPoint] = [3, 6, 9, 12].map { CGPoint(x: (CGFloat($0) - 8 + 0.5) * pixel, y: 0) }
    static let invaders: [[Path]] = invaderRows.map { $0.map { path($0, pixel: pixel) } }
    static let raider = path(raiderRows, pixel: pixel)
    static let ship = path(shipRows, pixel: pixel)
    static let wingman = path(wingmanRows, pixel: pixel)
    static let pows: [ArcadePower: Path] = powRows.mapValues { path($0, pixel: 1.6) }
    static let shielded: [Path] = shieldedRows.map { path($0, pixel: pixel) }
    static let crack = path(crackRows, pixel: pixel)
    /// Left and right halves, per frame. Each half is padded back to the
    /// full width so both stay centered on the same point.
    static let splitter: [(left: Path, right: Path)] = splitterRows.map { rows in
        let left = rows.map { String($0.enumerated().map { $0.offset < 4 ? $0.element : "." }) }
        let right = rows.map { String($0.enumerated().map { $0.offset > 4 ? $0.element : "." }) }
        return (path(left, pixel: pixel), path(right, pixel: pixel))
    }
    static let mini: [Path] = miniRows.map { path($0, pixel: pixel) }
    static let mothership = path(mothershipRows, pixel: pixel)
    /// A rocket pointing up, drawn turned to its heading.
    static let rocket = path([".X.", "XXX", "XXX", "X.X"], pixel: 1.5)

    /// A many-colored sprite: every letter but "." is a pixel of that letter's color.
    static func art(_ rows: [String], pixel: CGFloat) -> PixelArt {
        let letters = Set(rows.joined()).subtracting(["."])
        let layers = letters.sorted().map { letter in
            (letter, path(rows.map { String($0.map { $0 == letter ? "X" : "." }) }, pixel: pixel))
        }
        return PixelArt(all: path(rows.map { String($0.map { $0 == "." ? "." : "X" }) }, pixel: pixel), layers: layers)
    }

    /// Invader footprint, for hits.
    static let invaderSize = CGSize(width: 16, height: 12)

    /// The lit pixels as one path, centered on the origin — one fill per sprite.
    static func path(_ rows: [String], pixel: CGFloat) -> Path {
        let w = CGFloat(rows.map(\.count).max() ?? 0) * pixel, h = CGFloat(rows.count) * pixel
        var p = Path()
        for (y, row) in rows.enumerated() {
            for (x, c) in row.enumerated() where c == "X" {
                p.addRect(CGRect(x: CGFloat(x) * pixel - w / 2, y: CGFloat(y) * pixel - h / 2, width: pixel, height: pixel))
            }
        }
        return p
    }
}

/// A sprite in several colors, a path per color letter.
nonisolated struct PixelArt: Sendable {
    let all: Path
    let layers: [(Character, Path)]
}

/// Play mode's cast.
nonisolated enum ArcadeAlien: Sendable {
    case plain
    case shielded
    case splitter
    case mini
    /// Stays in formation and aims kunai at you (from wave 4).
    case sniper
    /// Two hits; lays three-way spreads as it dives (from wave 6).
    case bomber
    /// Bursts into a ring of bullets when it dies (from wave 8).
    case spinner

    var hp: Int { self == .shielded || self == .bomber ? 2 : 1 }
    /// How hard it sidesteps a bullet on a dive: armor is slow, minis quick.
    var agility: CGFloat {
        switch self {
        case .plain: 0.6
        case .shielded: 0.35
        case .splitter: 0.5
        case .mini: 0.8
        case .sniper: 0.5
        case .bomber: 0.3
        case .spinner: 0.9
        }
    }
    var points: Int {
        switch self {
        case .plain: 30
        case .shielded: 60
        case .splitter: 40
        case .mini: 25
        case .sniper: 50
        case .bomber: 70
        case .spinner: 60
        }
    }
}

nonisolated enum ArcadePower: CaseIterable, Sendable {
    case wide
    case wingmen
    /// A bubble on the ship that takes a hit for it, life and power-ups
    /// kept. Stacks to three, and shields the wingmen flying with it.
    case shield
    case bomb
    case loop
    /// Six seconds of a beam that pierces the whole column above the ship.
    case laser
    /// Homing rockets beside the guns that burst over an area. Stacks to two.
    case missile
    /// Shots go through their first enemy (two at the second level).
    case pierce
    /// Orbs circling the ship that swat bullets and bump enemies. Two, then four.
    case orbitals
    /// Ten seconds of the snake on your side. Rare, and it will not cycle.
    case charm
    // Hebi's four timed power-ups, each for as long as Hebi gave it. Its
    // fifth, the shield, is the one above.
    /// The guns fire at Hebi's boosted pace: every 0.6 of the usual wait.
    case speed
    /// Nothing touches the ship or its wingmen, and it can still shoot.
    case ghost
    /// Falling capsules come to the ship from ``ArcadeRules/magnetReach``.
    case magnet
    /// Everything that is not yours runs slow (``ArcadeTuning/slowPace``).
    /// Kurage Rush's Chrono is this capsule.
    case slow

    /// What a shot turns a capsule into, in order. Charm stays out of it: it
    /// is rare, and shooting your way to it would make it common.
    static let cycle: [ArcadePower] = [.wide, .wingmen, .shield, .loop, .laser, .missile, .pierce, .orbitals, .bomb, .speed, .ghost, .magnet, .slow]

    /// The ones a weapon slot holds (``ArcadeTuning/weaponSlots``).
    var isWeapon: Bool {
        switch self {
        case .wide, .missile, .pierce, .orbitals, .laser: true
        case .wingmen, .shield, .bomb, .loop, .charm, .speed, .ghost, .magnet, .slow: false
        }
    }

    /// Seconds a timed one lasts; `nil` for the ones that are kept or spent.
    var duration: Double? {
        switch self {
        case .laser: 6
        case .charm: 10
        case .speed: 5
        case .ghost: 6
        case .magnet: 8
        case .slow: 5
        case .wide, .wingmen, .shield, .bomb, .loop, .missile, .pierce, .orbitals: nil
        }
    }

    /// The capsule's color. The round's own are POW yellow and the rare charm
    /// the fruit's magenta; Hebi's keep Hebi's colors, so they read as its.
    func shell(_ arcade: SkinArcade) -> Color {
        switch self {
        case .wide, .wingmen, .shield, .bomb, .loop, .laser, .speed, .missile, .pierce, .orbitals: arcade.pow
        case .charm: arcade.food
        case .ghost: arcade.wall.mix(with: arcade.star, by: 0.35)
        case .magnet: arcade.raider
        case .slow: arcade.invader
        }
    }

    var next: ArcadePower {
        guard let i = Self.cycle.firstIndex(of: self) else { return self }
        return Self.cycle[(i + 1) % Self.cycle.count]
    }

    /// `charm` is the chance of the rare heart.
    static func random(_ rng: inout SeededRNG, charm: Double = 0.08) -> ArcadePower {
        rng.unit() < charm ? .charm : cycle[Int(rng.next() % UInt64(cycle.count))]
    }
}

// MARK: - Rules

/// What the round's parts share: the formation's grid, the dive, the
/// pilot's numbers, and where home is.
nonisolated enum ArcadeRules {
    /// An invader out of its slot: it swoops, dives at the ship, and if it
    /// misses comes back in over the top to take its place again. A swarmer
    /// from the top edge has no slot (`col` -1) and is gone when it misses.
    struct Diver {
        var p: CGPoint
        var v: CGVector
        var col: Int, row: Int
        var age: Double
        /// Swings out left (-1) or right (1) before it dives.
        var side: CGFloat
        var returning = false
        var alien: ArcadeAlien = .plain
        var hp = 1
        /// Whether this one watches for bullets at all.
        var dodges = false
    }

    static let spacing = CGSize(width: 26, height: 20)
    static let shotSpeed: CGFloat = 520, bombSpeed: CGFloat = 150
    /// A new fruit cannot be burst for this long: it grows in first, so a
    /// stream of fire already on its spot does not set the snake on you.
    static let ripen = 0.8
    /// How far the magnet reaches for a capsule, and how fast one comes.
    static let magnetReach: CGFloat = 150, magnetPull: CGFloat = 260
    /// Hebi's Speed Boost, as the share of the wait between volleys.
    static let speedPace = 0.6
    /// A bullet this close to the ship without hitting it grazes, once, for
    /// this much; every so many grazes is a bomb, up to the most you can hold.
    static let grazeReach: CGFloat = 16
    static let grazePoints = 10, grazesPerBomb = 100, bombCap = 6
    /// The most enemy bullets in the air at once.
    static let bulletCap = 700
    /// How long after a hit a bomb still cancels it.
    static let deathbombWindow = 0.2
    /// The risk multiplier: what it gains a second while the snake hunts
    /// (before the snake's mood), and where it stops.
    static let riskRate = 0.08, riskCap = 3.0

    /// Home height: just over the horizon, the floor's own line. The pilot
    /// drifts around it rather than riding it.
    static func home(in size: CGSize) -> CGFloat {
        size.height * 0.52 - 16
    }

    /// One step of a dive toward `prey`. Returns false when the diver is back
    /// in its slot.
    static func steer(_ d: inout Diver, toward prey: CGPoint, slot: CGPoint, bottom: CGFloat, dt: Double, speed: CGFloat = 1) -> Bool {
        d.age += dt
        if d.returning {
            let dx = slot.x - d.p.x, dy = slot.y - d.p.y
            let dist = hypot(dx, dy)
            if dist < 4 { return false }
            let step = min(dist, 170 * speed * dt)
            d.v = CGVector(dx: dx / dist * 170 * speed, dy: dy / dist * 170 * speed)
            d.p.x += dx / dist * step
            d.p.y += dy / dist * step
            return true
        }
        if d.age < 0.7 {
            // The peel-off: a half loop out to the side, rising a little.
            let a = d.age / 0.7 * .pi
            d.v = CGVector(dx: d.side * 110 * speed * cos(a * 0.5), dy: (-60 * cos(a) + 40) * speed)
        } else {
            // The dive: down hard, bending toward the ship.
            let pull = max(-170, min(170, (prey.x - d.p.x) * 2.6)) * speed
            d.v = CGVector(dx: d.v.dx + (pull - d.v.dx) * min(1, 5 * dt), dy: 150 * speed)
        }
        d.p.x += d.v.dx * dt
        d.p.y += d.v.dy * dt
        if d.p.y > bottom {
            // Missed: round the back of the screen and in over the top.
            d.returning = true
            d.p = CGPoint(x: slot.x, y: -14)
        }
        return true
    }

    /// The idle pilot, the same one ely.pink/hebi flies. It thinks and moves
    /// separately: about twelve times a second it scores the spots around the
    /// ship (danger from everything projected to when it would get there, a
    /// led shot on its target, a falling POW, a home height that drifts, and
    /// not changing its mind too sharply) and picks the cheapest; then the
    /// ship steers there with capped speed and acceleration, so it curves
    /// rather than snapping. Something about to land is rolled through.
    enum Pilot {
        static let speed: CGFloat = 230, accel: CGFloat = 1_100
        static let offsets: [CGFloat] = [-130, -90, -55, -28, -10, 0, 10, 28, 55, 90, 130]
        static let lifts: [CGFloat] = [-70, -40, -18, 0, 18, 40, 70]

        static func home(_ base: CGFloat, at t: Double) -> CGFloat {
            base + 45 * CGFloat(sin(t * 0.31)) + 18 * CGFloat(sin(t * 0.77 + 1))
        }
    }
}

// MARK: - Drawing

/// The pieces both the backdrop and the cabinet draw, so a ship you pick up is
/// the same ship that was playing.
nonisolated enum ArcadeDraw {
    /// The dark edge round everything in play, so pink and purple still read
    /// against the pink sun. Invisible on the night sky, which is the point.
    static let outline = Color.black.opacity(0.7)
    /// Fury's red, for glows, bursts and a furious boss's hull.
    static let fury = Color(.displayP3, red: 1, green: 0.18, blue: 0.14)

    static func invaderTint(_ arcade: SkinArcade, row: Int) -> Color {
        [arcade.invader, arcade.wall, arcade.border][row % 3]
    }

    static func sprite(_ path: Path, at p: CGPoint, color: Color, glow: Bool, rotation: Angle = .zero, scale: CGFloat = 1, outlined: Bool = true, in context: inout GraphicsContext) {
        if glow {
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - 14 * scale, y: p.y - 14 * scale, width: 28 * scale, height: 28 * scale)),
                with: .radialGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0)]), center: p, startRadius: 0, endRadius: 14 * scale),
            )
        }
        let t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: rotation.radians).scaledBy(x: scale, y: scale)
        let placed = path.applying(t)
        // Stroked under the fill, so only the half outside the pixels shows.
        if outlined { context.stroke(placed, with: .color(outline), lineWidth: 2) }
        context.fill(placed, with: .color(color))
    }

    /// A many-colored sprite: one dark edge round all of it, then each
    /// color's pixels. `palette` maps a sprite letter to its color.
    static func pixelArt(_ art: PixelArt, at p: CGPoint, rotation: Angle = .zero, scale: CGFloat = 1, palette: [Character: Color], flash: Bool = false, in context: inout GraphicsContext) {
        let t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: rotation.radians).scaledBy(x: scale, y: scale)
        context.stroke(art.all.applying(t), with: .color(outline), lineWidth: 2)
        for (letter, path) in art.layers {
            guard let color = palette[letter] else { continue }
            context.fill(path.applying(t), with: .color(color))
        }
        if flash { context.fill(art.all.applying(t), with: .color(.white.opacity(0.4))) }
    }

    static func ship(at p: CGPoint, arcade: SkinArcade, time: Double, glow: Bool, rotation: Angle = .zero, scale: CGFloat = 1, in context: inout GraphicsContext) {
        // The engine: two pixels of the snake's cyan, flickering.
        let flame: CGFloat = sin(time * 40) > 0 ? 5 : 3
        context.fill(Path(CGRect(x: p.x - 1.5, y: p.y + 7, width: 3, height: flame)), with: .color(arcade.snake.opacity(0.9)))
        sprite(ArcadeSprite.ship, at: p, color: arcade.star, glow: glow, rotation: rotation, scale: scale, in: &context)
    }

    static func shot(at p: CGPoint, color: Color, in context: inout GraphicsContext) {
        context.fill(Path(CGRect(x: p.x - 2, y: p.y - 5, width: 4, height: 10)), with: .color(outline))
        context.fill(Path(CGRect(x: p.x - 1, y: p.y - 4, width: 2, height: 8)), with: .color(color))
    }

    /// An invader's bomb: a zigzag, the arcade's own shorthand.
    static func bomb(at p: CGPoint, color: Color, time: Double, in context: inout GraphicsContext) {
        let flip: CGFloat = sin(time * 20 + p.y) > 0 ? 1 : -1
        var z = Path()
        z.move(to: CGPoint(x: p.x, y: p.y - 5))
        z.addLine(to: CGPoint(x: p.x + 2 * flip, y: p.y - 2))
        z.addLine(to: CGPoint(x: p.x - 2 * flip, y: p.y + 1))
        z.addLine(to: CGPoint(x: p.x, y: p.y + 4))
        context.stroke(z, with: .color(outline), lineWidth: 3.5)
        context.stroke(z, with: .color(color), lineWidth: 1.5)
    }

    /// Eight pixels thrown outward, fading over `life`.
    static func burst(at p: CGPoint, age: Double, life: Double = 0.4, color: Color, reach: CGFloat = 14, in context: inout GraphicsContext) {
        let u = age / life
        guard u < 1 else { return }
        let r = reach * CGFloat(0.3 + u)
        for k in 0 ..< 8 {
            let a = Double(k) / 8 * 2 * .pi
            let q = CGPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r)
            context.fill(Path(CGRect(x: q.x - 1.5, y: q.y - 1.5, width: 3, height: 3)), with: .color(color.opacity(1 - u)))
        }
    }
}
