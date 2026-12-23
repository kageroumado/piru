import SwiftUI

// Hebi's own rules, folded into the round. Hebi (蛇) is the snake game this
// skin is named for: four foods, a combo, five power-ups, and four ways to
// play beside the classic one. There you are the snake. Here you fly the
// ship and the snake is the round's, so each rule is carried over to the side
// of the board it can mean something on: the foods are the snake's fruit and
// your egg, the combo counts what you shoot down, the power-ups fall as
// capsules, and Maze, Battle and Time Attack are waves.

// MARK: - Fruit

/// Hebi's four foods. The snake eats them; shot, one is your egg (see
/// `ArcadeGame.burstFruit`).
nonisolated enum ArcadeFruit: CaseIterable, Sendable {
    case normal
    case bonus
    /// Worth the least, and the one to go for: it bursts into a capsule, as
    /// Hebi's paid ten coins where the others paid one or three.
    case golden
    /// Takes three, bites and shots alike, and shows how many are left.
    case boss

    var hits: Int { self == .boss ? 3 : 1 }

    /// What a hit on it pays: Hebi's base points (10, 25, 5, 15) at twenty
    /// to one, which makes the plain fruit the 200 it has always paid here.
    var points: Int {
        switch self {
        case .normal: 200
        case .bonus: 500
        case .golden: 100
        case .boss: 300
        }
    }

    /// Paid on top for the hit that finishes a boss fruit: Hebi's 50.
    static let bossBonus = 1_000

    /// Hebi's odds: 70, 15, 10 and 5 in a hundred.
    static func roll(_ rng: inout SeededRNG) -> ArcadeFruit {
        let r = rng.unit()
        return r < 0.70 ? .normal : r < 0.85 ? .bonus : r < 0.95 ? .golden : .boss
    }

    /// Hebi's magenta, orange, gold and violet, from the skin's own tokens.
    func color(_ arcade: SkinArcade) -> Color {
        switch self {
        case .normal: arcade.food
        case .bonus: arcade.raider.mix(with: arcade.pow, by: 0.55)
        case .golden: arcade.pow
        case .boss: arcade.wall
        }
    }
}

// MARK: - Combo

/// Hebi's combo: each one inside the window raises the count, and the count
/// sets what the next is worth. There it counted food; here it counts what
/// you shoot down, and a hit that costs a life drops it.
nonisolated struct ArcadeCombo: Sendable {
    private(set) var count = 0
    private(set) var until = -1.0

    /// Hebi's two seconds.
    static let window = 2.0
    /// A ship shoots down about five things in the time a snake eats one, so
    /// Hebi's steps (2, 4, 6 and 10 eaten) come five times as far apart.
    static let pace = 5

    /// Hebi's table: ×1, ×1.5, ×2, ×3, ×5.
    static func multiplier(for count: Int) -> Double {
        switch count / pace {
        case ...1: 1
        case 2 ... 3: 1.5
        case 4 ... 5: 2
        case 6 ... 9: 3
        default: 5
        }
    }

    var multiplier: Double { Self.multiplier(for: count) }

    /// One more, at `clock`. True when it raised the multiplier.
    mutating func bump(at clock: Double) -> Bool {
        if clock > until { count = 0 }
        let before = multiplier
        count += 1
        until = clock + Self.window
        return multiplier > before
    }

    mutating func drop() {
        count = 0
        until = -1
    }

    /// The count while the window is open, for the HUD.
    func live(at clock: Double) -> Int {
        clock <= until ? count : 0
    }
}

// MARK: - Waves

/// Hebi's modes as waves. Classic is every other wave; Endless is the round
/// itself, which already gets harder a wave at a time. The backdrop's own
/// round stays classic: walls, rivals and a clock are for a player.
nonisolated enum ArcadeWave: Sendable {
    case classic
    /// Walls between you and the formation. Nothing fired gets through them.
    case maze
    /// Three more snakes after the same fruit, and in your way.
    case battle
    /// Clear it against the clock for what is left on it.
    case timeAttack
    /// A boss's: Bitjelly, the Abductor, Ryūjin and Orochi in turn.
    case boss

    /// Which waves are whose.
    enum Schedule: String, Sendable, Codable {
        /// Hebi's own, in tens: Maze on 3, Battle on 6, Time Attack on 8, a
        /// boss on 10.
        case hebi
        /// Kurage Rush's, in sixes: a boss every sixth wave, and Hebi's modes
        /// between them, a classic wave between each: Maze on 3, Time Attack
        /// on 5, and Battle on the wave after a boss.
        case rush

        var bossEvery: Int { self == .hebi ? 10 : 6 }
        /// The last boss's wave: beating it clears the round.
        var finalWave: Int { bossEvery * ArcadeBossKind.allCases.count }
    }

    static func kind(of wave: Int, on schedule: Schedule = .hebi) -> ArcadeWave {
        switch schedule {
        case .hebi:
            switch wave % 10 {
            case 0: .boss
            case 3: .maze
            case 6: .battle
            case 8: .timeAttack
            default: .classic
            }
        case .rush:
            switch wave % 6 {
            case 0: .boss
            case 3: .maze
            case 5: .timeAttack
            case 1 where wave > 1: .battle
            default: .classic
            }
        }
    }

    /// A time attack's clock, and what each second left on it pays.
    static let limit = 45.0
    static let secondBonus = 200
}

/// Who comes on a boss wave, in turn. Orochi on the fourth ends the round's
/// run (``ArcadeWave/Schedule/finalWave``); past it they come round again.
nonisolated enum ArcadeBossKind: CaseIterable, Sendable {
    case bitjelly
    case abductor
    case ryujin
    case orochi

    static func on(wave: Int, schedule: ArcadeWave.Schedule) -> ArcadeBossKind? {
        guard wave > 0, wave % schedule.bossEvery == 0 else { return nil }
        return allCases[(wave / schedule.bossEvery - 1) % allCases.count]
    }
}

/// What hit the ship, for the game-over card. A case rather than its words:
/// the round names one on every touch, and the words are only wanted once.
nonisolated enum ArcadeCause: Sendable {
    case landing
    case tractorBeam
    case diver
    case brood
    case raider
    case snake
    case rival
    case bitjelly
    case abductorHull
    case curtain
    case ryujinCoils
    case orochiJaws
    case orochiBreath
    case bomb
    case bitjellyBullets
    case abductorBullets
    case ryujinStorm
    case orochiVenom
    case strayBullet

    var name: LocalizedStringResource {
        switch self {
        case .landing: "the invaders, landing"
        case .tractorBeam: "a saucer's tractor beam"
        case .diver: "a diving invader"
        case .brood: "one of Bitjelly's brood"
        case .raider: "a red raider"
        case .snake: "the snake"
        case .rival: "a rival snake"
        case .bitjelly: "Bitjelly herself"
        case .abductorHull: "the Abductor's hull"
        case .curtain: "a laser curtain"
        case .ryujinCoils: "Ryūjin's coils"
        case .orochiJaws: "Orochi's jaws"
        case .orochiBreath: "Orochi's breath"
        case .bomb: "an invader's bomb"
        case .bitjellyBullets: "Bitjelly's bullets"
        case .abductorBullets: "the Abductor's bullets"
        case .ryujinStorm: "Ryūjin's storm"
        case .orochiVenom: "Orochi's venom"
        case .strayBullet: "a stray bullet"
        }
    }
}

// MARK: - Maze

/// Hebi's maze, laid in the sky between the formation and the ship: its
/// broken bar with the middle open, and its two posts, hung from the bar.
nonisolated enum ArcadeMaze {
    typealias Cell = ArcadeSnake.Cell

    static func key(_ c: Cell) -> Int {
        c.x * 10_000 + c.y
    }

    /// The walls for a field `cols` wide whose bar lies on `row`.
    static func walls(cols: Int, row: Int) -> [Cell] {
        guard cols >= 16 else { return [] }
        var cells: [Cell] = []
        let middle = cols / 2
        // Hebi clears seven cells round the center of every wall it lays.
        for x in 3 ..< cols - 3 where abs(x - middle) > 3 {
            cells.append((x, row))
        }
        for x in [cols / 3, 2 * cols / 3] where abs(x - middle) > 3 {
            for y in row + 1 ... row + 4 {
                cells.append((x, y))
            }
        }
        return cells
    }
}

// MARK: - Rivals

/// One of Battle's snakes. Hebi's own: it goes for the nearest fruit four
/// times in five and anywhere it can the fifth, never reverses, and dies
/// when nothing is open in front of it.
nonisolated struct ArcadeRival: Sendable {
    typealias Cell = ArcadeSnake.Cell

    var body: [Cell]
    var dir: Cell
    /// Which of the three it is, for its color.
    let tint: Int
    var growth = 0

    static let startLength = 3
    /// What shooting one in the head pays: Hebi's 50, at twenty to one.
    static let points = 1_000

    init(at start: Cell, dir: Cell, tint: Int) {
        self.dir = dir
        self.tint = tint
        body = (0 ..< Self.startLength).map { (start.x - dir.x * $0, start.y - dir.y * $0) }
    }

    var head: CGPoint { ArcadeSnake.center(body[0]) }

    /// Hebi's three, each a few cells in from a corner of the sky.
    static func pack(cols: Int, skyRows: Int) -> [ArcadeRival] {
        [
            ArcadeRival(at: (4, 4), dir: (1, 0), tint: 0),
            ArcadeRival(at: (cols - 5, skyRows - 5), dir: (-1, 0), tint: 1),
            ArcadeRival(at: (4, skyRows - 5), dir: (0, -1), tint: 2),
        ]
    }

    /// One step toward `fruit`. False when it had nowhere to go, and is dead.
    /// `open` says whether a cell is inside the field and clear of everything
    /// else; its own body it checks itself.
    mutating func step(toward fruit: Cell?, rng: inout SeededRNG, open: (Cell) -> Bool) -> Bool {
        let h = body[0]
        let turns: [Cell] = [dir, (-dir.y, dir.x), (dir.y, -dir.x)]
        let ways = turns.filter { d in
            let next: Cell = (h.x + d.x, h.y + d.y)
            return open(next) && !body.dropLast().contains { $0 == next }
        }
        guard !ways.isEmpty else { return false }
        let anywhere = ways[Int(rng.next() % UInt64(ways.count))]
        let move: Cell = if let fruit, rng.unit() < 0.8 {
            ways.min { a, b in
                abs(h.x + a.x - fruit.x) + abs(h.y + a.y - fruit.y) < abs(h.x + b.x - fruit.x) + abs(h.y + b.y - fruit.y)
            } ?? anywhere
        } else {
            anywhere
        }
        dir = move
        body.insert((h.x + move.x, h.y + move.y), at: 0)
        if growth > 0 {
            growth -= 1
        } else {
            body.removeLast()
        }
        return true
    }
}

/// A number that floats up from where it was earned, for the cabinet's HUD.
nonisolated struct ArcadeFloat: Sendable {
    var text: String
    var p: CGPoint
    var at: Double
    var color: Color

    /// Seconds it rises and fades over.
    static let life = 0.9
}
