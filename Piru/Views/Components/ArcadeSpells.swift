import SwiftUI

// Spell cards: a boss fights in named, timed attacks, Touhou's way. A fight
// is a spellbook of five cards, plain attacks between named spells, each
// with its own share of the boss's health and its own time limit. Beat a
// spell without being hit or bombing and you capture it for a bonus; either
// way, when a card ends every bullet on the field turns into points and a
// capsule drops. The boss's `hp`/`maxHP` are the current card's.

nonisolated struct SpellCard: Sendable {
    /// Nil for a plain attack between spells.
    let name: LocalizedStringResource?
    /// Its share of the boss's whole health.
    let share: Double
    let seconds: Double

    var isSpell: Bool { name != nil }
}

nonisolated struct Spellbook: Sendable {
    let cards: [SpellCard]
    let total: Int
    private(set) var index = 0
    var startedAt: Double
    /// No hit taken and no bomb used since this card began.
    var clean = true

    init(_ cards: [SpellCard], total: Int, clock: Double) {
        self.cards = cards
        self.total = total
        startedAt = clock
    }

    var card: SpellCard { cards[index] }
    var isLast: Bool { index == cards.count - 1 }
    /// Named spells still to come after this one, for the stars by the bar.
    var spellsAfter: Int { cards[(index + 1)...].count(where: \.isSpell) }
    /// What capturing this card pays; later cards pay more.
    var bonus: Int { 4_000 + 2_000 * index }

    func hp(_ i: Int) -> Int {
        max(1, Int(Double(total) * cards[i].share))
    }

    /// The least health the card may have at `clock`: nothing breaks a card
    /// in under 55% of its time, however much firepower is on it, so a fight
    /// is paced by its timer rather than by the player's power.
    func floor(of maxHP: Int, at clock: Double) -> Int {
        let allowed = (clock - startedAt) / (0.55 * card.seconds)
        return Int((Double(maxHP) * max(0, 1 - allowed)).rounded(.up))
    }

    /// A seed for this card's randomness, so the same card on the same wave
    /// plays out the same way every time and can be learned.
    func seed(boss: Int, wave: Int) -> UInt64 {
        UInt64(boss) &* 1_000_003 &+ UInt64(wave) &* 101 &+ UInt64(index)
    }

    func timeLeft(at clock: Double) -> Double {
        max(0, card.seconds - (clock - startedAt))
    }

    mutating func advance(at clock: Double) {
        index += 1
        startedAt = clock
        clean = true
    }

    static func bitjelly(total: Int, clock: Double) -> Spellbook {
        Spellbook([
            SpellCard(name: nil, share: 0.18, seconds: 30),
            SpellCard(name: "Jelly Sign 「Pulse of the Deep」", share: 0.2, seconds: 35),
            SpellCard(name: nil, share: 0.17, seconds: 30),
            SpellCard(name: "Sting Sign 「Thousand Tendrils」", share: 0.2, seconds: 40),
            SpellCard(name: "Brood Sign 「Parade of Little Jellies」", share: 0.25, seconds: 45),
        ], total: total, clock: clock)
    }

    static func ryujin(total: Int, clock: Double) -> Spellbook {
        Spellbook([
            SpellCard(name: nil, share: 0.18, seconds: 30),
            SpellCard(name: "Dragon Sign 「Coiling Heavens」", share: 0.2, seconds: 35),
            SpellCard(name: nil, share: 0.17, seconds: 30),
            SpellCard(name: "Storm Sign 「Rain of the Dragon King」", share: 0.2, seconds: 40),
            SpellCard(name: "Tide Sign 「Ebb and Flow」", share: 0.25, seconds: 45),
        ], total: total, clock: clock)
    }

    static func orochi(total: Int, clock: Double) -> Spellbook {
        Spellbook([
            SpellCard(name: nil, share: 0.18, seconds: 30),
            SpellCard(name: "Serpent Sign 「Eight Valleys, Eight Hills」", share: 0.2, seconds: 35),
            SpellCard(name: nil, share: 0.17, seconds: 30),
            SpellCard(name: "Sake Sign 「Eight Vats of Sake」", share: 0.2, seconds: 40),
            SpellCard(name: "「Kusanagi」", share: 0.25, seconds: 45),
        ], total: total, clock: clock)
    }

    static func abductor(total: Int, clock: Double) -> Spellbook {
        Spellbook([
            SpellCard(name: nil, share: 0.18, seconds: 30),
            SpellCard(name: "Abduct Sign 「Close Encounter」", share: 0.2, seconds: 35),
            SpellCard(name: nil, share: 0.17, seconds: 30),
            SpellCard(name: "Saucer Sign 「Crop Circles」", share: 0.2, seconds: 40),
            SpellCard(name: "「Mothership Down」", share: 0.25, seconds: 45),
        ], total: total, clock: clock)
    }
}

/// What the HUD shows of the card in play.
nonisolated struct SpellShow: Sendable {
    let name: LocalizedStringResource?
    let timeLeft: Double
    let startedAt: Double
    let spellsAfter: Int
}

/// Bitjelly's spells, as bullets for a moment of the fight. Pure: they take
/// the moment and add its bullets to the round's own, which owns the rest.
nonisolated enum BitjellySpells {
    private static func bullet(_ from: CGPoint, _ a: Double, _ v: Double, _ kind: BulletKind = .orb, tint: Int, curl: Double = 0) -> ArcadeBomb {
        ArcadeBomb(p: from, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), orb: true, kind: kind, tint: tint, curl: curl)
    }

    /// Jelly Sign 「Pulse of the Deep」: every heartbeat, three rings at three
    /// speeds, so each beat arrives as layered waves; each beat turns a little.
    static func pulse(beat: Int, from origin: CGPoint, density: Double, into bullets: inout [ArcadeBomb]) {
        let n = Int(18 * density)
        for (layer, (speed, tint, kind)) in [(80.0, 5, BulletKind.rice), (115.0, 1, .orb), (150.0, 0, .orb)].enumerated() {
            let turn = Double(beat) * 0.19 + Double(layer) * .pi / Double(n)
            for k in 0 ..< n {
                bullets.append(bullet(origin, Double(k) / Double(n) * 2 * .pi + turn, speed, kind, tint: tint))
            }
        }
    }

    /// Sting Sign 「Thousand Tendrils」: six streams of rice falling from the
    /// hem, each swaying on its own, walls you thread between.
    static func tendrils(clock: Double, from hem: CGPoint, into bullets: inout [ArcadeBomb]) {
        for i in 0 ..< 6 {
            let x = hem.x + CGFloat(i - 3) * 20 + 10
            let sway = sin(clock * 2.4 + Double(i) * 1.1) * 70
            bullets.append(ArcadeBomb(p: CGPoint(x: x, y: hem.y), v: CGVector(dx: sway, dy: 150), orb: true, kind: .rice, tint: 1))
        }
    }

    /// The aimed kunai between the tendrils: a five-way fan at the ship.
    static func fan(from: CGPoint, at ship: CGPoint, ways: Int = 5, speed: Double = 210, tint: Int = 2, into bullets: inout [ArcadeBomb]) {
        let aim = atan2(ship.y - from.y, ship.x - from.x)
        for k in 0 ..< ways {
            bullets.append(bullet(from, aim + (Double(k) - Double(ways - 1) / 2) * 0.16, speed, .kunai, tint: tint))
        }
    }

    /// Brood Sign 「Parade of Little Jellies」: a four-armed flower of stars
    /// turning under the bell (with its brood called out between).
    static func flower(t: Double, from origin: CGPoint, density: Double, into bullets: inout [ArcadeBomb]) {
        let arms = max(3, Int(4 * density))
        for k in 0 ..< arms {
            bullets.append(bullet(origin, t * 1.5 + Double(k) / Double(arms) * 2 * .pi, 120, .star, tint: 2, curl: 0.3))
        }
    }

    /// And slow big orbs on every other beat, crossing the flower.
    static func bigRing(beat: Int, from origin: CGPoint, density: Double, into bullets: inout [ArcadeBomb]) {
        let n = Int(12 * density)
        for k in 0 ..< n {
            bullets.append(bullet(origin, Double(k) / Double(n) * 2 * .pi + Double(beat) * 0.4, 70, .big, tint: 3))
        }
    }
}
