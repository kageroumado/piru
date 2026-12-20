import CoreGraphics
import Foundation
import Testing
@testable import Piru

/// Kurage Rush's rules, as the arcade round carries them.
@MainActor
@Suite("Kurage Rush's rules in the arcade")
struct ArcadeRushTests {
    private static let field = CGSize(width: 390, height: 844)

    /// A round a player has just taken, its snake in `mood`.
    private func round(mood: SnakeMood = .plain, tuning: ArcadeTuning = .standard) throws -> ArcadeGame {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        game.takeOver(tuning: tuning, mood: mood)
        return game
    }

    /// A tuning whose ship cannot lose a life, for a test that needs the round to last.
    private func safe(_ tuning: ArcadeTuning = .standard) -> ArcadeTuning {
        var tuning = tuning
        tuning.invincible = true
        return tuning
    }

    // MARK: The crash

    @Test
    func `A hunting snake that crashes goes calm and gets a fresh fruit`() throws {
        let game = try round()
        try game.burstFruit(#require(game.scene.food))
        #expect(game.hunting)
        #expect(game.scene.food == nil)
        game.snakeCrashed(at: .zero)
        #expect(!game.hunting)
        #expect(game.scene.food != nil)
        #expect(game.scene.egg == nil)
        #expect(game.callout?.text.key == "Calm again!")
    }

    @Test
    func `A vengeful snake stays set on you through a crash, and still gets its fruit`() throws {
        let game = try round(mood: .vengeful)
        try game.burstFruit(#require(game.scene.food))
        game.snakeCrashed(at: .zero)
        #expect(game.hunting)
        #expect(game.scene.food != nil)
        #expect(game.callout?.text.key != "Calm again!")
    }

    @Test
    func `A calm snake that crashes keeps the fruit that was out, and says nothing`() throws {
        let game = try round()
        let fruit = try #require(game.scene.food)
        game.snakeCrashed(at: .zero)
        #expect(!game.hunting)
        #expect(try #require(game.scene.food) == fruit)
        #expect(game.callout == nil)
    }

    @Test
    func `Every run rolls its snake a mood, and the backdrop's stays plain`() throws {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        var seen: Set<SnakeMood> = []
        for k in 0 ..< 40 {
            let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000 + Double(k) * 7.3, idle: true)
            #expect(game.mood == .plain)
            game.takeOver()
            seen.insert(game.mood)
        }
        #expect(seen == Set(SnakeMood.allCases))
    }

    // MARK: Moods and the risk multiplier

    @Test
    func `A greedy snake roams quicker, a shy one hunts slower, a vengeful one faster and for more`() {
        #expect(SnakeMood.greedy.roamPace < SnakeMood.plain.roamPace)
        #expect(SnakeMood.shy.huntPace > SnakeMood.plain.huntPace)
        #expect(SnakeMood.vengeful.huntPace < SnakeMood.plain.huntPace)
        #expect(SnakeMood.shy.riskRate < 1 && SnakeMood.vengeful.riskRate > 1)
        #expect(SnakeMood.plain.roamPace == 1 && SnakeMood.plain.huntPace == 1 && SnakeMood.plain.riskRate == 1)
    }

    /// Runs `seconds` of the round at sixty frames a second.
    private func run(_ game: ArcadeGame, from date: inout Double, seconds: Double) {
        for _ in 0 ..< Int(seconds * 60) {
            date += 1.0 / 60
            _ = game.advance(to: date)
        }
    }

    @Test
    func `The multiplier holds at one while the snake is calm and climbs at its mood's rate while it hunts`() throws {
        for mood in SnakeMood.allCases {
            let game = try round(mood: mood)
            var date = 1_000.0
            run(game, from: &date, seconds: 0.5)
            #expect(game.multiplier == 1)
            try game.burstFruit(#require(game.scene.food))
            // Nothing can hit the ship in its first second and a half.
            run(game, from: &date, seconds: 0.5)
            let climbed = game.multiplier - 1
            #expect(abs(climbed - 0.5 * ArcadeRules.riskRate * mood.riskRate) < 0.004, "\(mood)")
            #expect(game.peakMultiplier == game.multiplier)
        }
    }

    @Test
    func `What is earned is paid at the multiplier, and a calm snake keeps what the hunt built`() throws {
        let game = try round()
        var date = 1_000.0
        func worth(_ scene: ArcadeScene) -> Int { scene.fruit.points + (scene.fruit == .boss ? ArcadeFruit.bossBonus : 0) }
        var owed = worth(game.scene)
        try game.burstFruit(#require(game.scene.food))
        #expect(game.score == owed)
        run(game, from: &date, seconds: 1)
        game.snakeCrashed(at: .zero)
        let held = game.multiplier
        #expect(held > 1.05)
        let before = game.score
        owed = worth(game.scene)
        try game.burstFruit(#require(game.scene.food))
        #expect(game.score - before == Int((Double(owed) * held).rounded()))
    }

    @Test
    func `The multiplier never passes its cap, and a hit takes it back to one`() throws {
        // No bomb in hand, so a hit is a life at once.
        var tuning = ArcadeTuning.standard
        tuning.bombs = 0
        let game = try round(mood: .vengeful, tuning: tuning)
        var date = 1_000.0
        try game.burstFruit(#require(game.scene.food))
        var lives = game.lives, sawHit = false
        for _ in 0 ..< 60 * 120 where !game.isOver {
            date += 1.0 / 60
            _ = game.advance(to: date)
            #expect(game.multiplier <= ArcadeRules.riskCap)
            if game.lives < lives {
                sawHit = true
                #expect(game.multiplier == 1)
            }
            lives = game.lives
        }
        #expect(sawHit)
    }

    // MARK: Capsules

    @Test
    func `Missiles launch a pair from every gun, Pierce marks the shots, Orbitals come two and then four`() throws {
        let game = try round(tuning: safe())
        var date = 1_000.0
        game.grant(.missile)
        game.grant(.pierce)
        game.grant(.orbitals)
        run(game, from: &date, seconds: 0.3)
        var scene = game.scene
        #expect(scene.rockets.count == 2)
        #expect(scene.missileLevel == 1 && scene.pierceLevel == 1)
        #expect(scene.shots.allSatisfy { $0.pierce == 1 })
        #expect(scene.orbitals.count == 2)
        game.grant(.orbitals)
        game.grant(.orbitals)
        game.grant(.wingmen)
        run(game, from: &date, seconds: 1.2)
        scene = game.scene
        #expect(scene.orbitals.count == 4)
        #expect(scene.rockets.count >= 6, "three guns, a pair each")
    }

    @Test
    func `A rocket homes on what is above it and bursts there`() throws {
        let game = try round(tuning: safe())
        var date = 1_000.0
        game.grant(.missile)
        let before = game.score
        run(game, from: &date, seconds: 6)
        #expect(game.score > before)
        #expect(game.scene.rockets.allSatisfy { $0.age <= 3 })
    }

    @Test
    func `Kurage Rush holds three weapons and the oldest makes room; the standard game holds them all`() throws {
        let rush = try round(tuning: .rush)
        for power in [ArcadePower.wide, .missile, .pierce, .orbitals] { rush.grant(power) }
        #expect(rush.scene.wideLevel == 0)
        #expect(rush.scene.missileLevel == 1 && rush.scene.pierceLevel == 1 && rush.scene.orbitals.count == 2)
        // A second level of one already held pushes nothing out.
        rush.grant(.missile)
        #expect(rush.scene.missileLevel == 2 && rush.scene.pierceLevel == 1 && rush.scene.orbitals.count == 2)

        let standard = try round()
        for power in [ArcadePower.wide, .missile, .pierce, .orbitals] { standard.grant(power) }
        #expect(standard.scene.wideLevel == 1 && standard.scene.missileLevel == 1)
        #expect(ArcadePower.allCases.filter(\.isWeapon) == [.wide, .laser, .missile, .pierce, .orbitals])
    }

    /// Drops `count` capsules on the ship, one after another, and waits for each.
    private func feed(_ game: ArcadeGame, _ count: Int, from date: inout Double) {
        for _ in 0 ..< count {
            game.drop(.loop)
            run(game, from: &date, seconds: 7)
        }
    }

    @Test
    func `Every fifth capsule is a life in Kurage Rush, up to five; every one in the standard game`() throws {
        let rush = try round(tuning: safe(.rush))
        var date = 1_000.0
        feed(rush, 4, from: &date)
        #expect(rush.lives == 3)
        feed(rush, 1, from: &date)
        #expect(rush.lives == 4)
        feed(rush, 10, from: &date)
        #expect(rush.lives == 5)

        let standard = try round(tuning: safe())
        date = 1_000
        feed(standard, 2, from: &date)
        #expect(standard.lives == 5)
    }

    @Test
    func `The Heart is always a life`() throws {
        let game = try round(tuning: safe(.rush))
        var date = 1_000.0
        game.drop(.charm)
        run(game, from: &date, seconds: 7)
        #expect(game.lives == 4)
    }

    /// Sets the snake on the ship and runs until a life is gone.
    private func loseALife(_ game: ArcadeGame, from date: inout Double) throws {
        if !game.hunting { try game.burstFruit(#require(game.scene.food)) }
        let lives = game.lives
        for _ in 0 ..< 60 * 180 where game.lives == lives && !game.isOver {
            date += 1.0 / 60
            _ = game.advance(to: date)
        }
        #expect(game.lives == lives - 1)
    }

    @Test
    func `Plating takes a life and leaves the power-ups; the next hit takes them`() throws {
        var tuning = ArcadeTuning.standard
        tuning.plating = 1
        tuning.lives = 5
        let game = try round(mood: .vengeful, tuning: tuning)
        var date = 1_000.0
        game.grant(.wide)
        game.grant(.missile)
        #expect(game.plating == 1)
        try loseALife(game, from: &date)
        #expect(game.plating == 0)
        #expect(game.scene.wideLevel == 1 && game.scene.missileLevel == 1)
        #expect(game.callout?.text.key == "Plating held!")
        try loseALife(game, from: &date)
        #expect(game.scene.wideLevel == 0 && game.scene.missileLevel == 0)
    }

    @Test
    func `Slow-mo runs at Hebi's two thirds in the standard game and Chrono's 40% in Kurage Rush`() {
        #expect(ArcadeTuning.standard.slowPace == 1 / 1.5)
        #expect(ArcadeTuning.rush.slowPace == 0.4)
    }

    @Test
    func `The laser's clock stands still while time is slowed`() throws {
        let game = try round(tuning: safe(.rush))
        var date = 1_000.0
        game.grant(.laser)
        game.grant(.slow)
        run(game, from: &date, seconds: 4)
        let scene = game.scene
        #expect(abs((scene.laserUntil - scene.clock) - scene.laserSeconds) < 0.05)
        run(game, from: &date, seconds: 2)
        #expect(game.scene.laserUntil - game.scene.clock < scene.laserSeconds - 0.9)
    }

    @Test
    func `An invincible ship is hit and loses nothing`() throws {
        let game = try round(mood: .vengeful, tuning: safe())
        var date = 1_000.0
        try game.burstFruit(#require(game.scene.food))
        run(game, from: &date, seconds: 60)
        #expect(game.lives == 3)
        #expect(!game.isOver)
    }

    @Test
    func `A round takes off with what its tuning gives it`() throws {
        var tuning = ArcadeTuning.rush
        tuning.lives = 4
        tuning.loops = 4
        tuning.startWide = 1
        tuning.startWingmen = 2
        tuning.startShield = 1
        tuning.startMissiles = 1
        let game = try round(tuning: tuning)
        let scene = game.scene
        #expect(game.lives == 4 && game.loops == 4)
        #expect(scene.wideLevel == 1 && scene.wingmen.count == 2 && scene.shield == 1 && scene.shields == 2 && scene.missileLevel == 1)
    }

    // MARK: Graze, the core, bombs

    /// A bullet falling past the ship, `dx` to its side, from just above it.
    private func bullet(past game: ArcadeGame, dx: CGFloat, kind: BulletKind = .orb) -> ArcadeBomb {
        let ship = game.scene.ship
        return ArcadeBomb(p: CGPoint(x: ship.x + dx, y: ship.y - 30), v: CGVector(dx: 0, dy: 150), orb: true, kind: kind)
    }

    /// A round past the moment a new ship cannot be hit, with no bombs in
    /// hand unless `bombs` says so, and nothing else on the field to hit it.
    private func settled(bombs: Int = 0, tuning: ArcadeTuning = .standard) throws -> (ArcadeGame, Double) {
        var tuning = tuning
        tuning.bombs = bombs
        tuning.enemyFire = 0
        let game = try round(tuning: tuning)
        var date = 1_000.0
        run(game, from: &date, seconds: 1.6)
        return (game, date)
    }

    @Test
    func `A bullet that passes close grazes once, for points, and costs nothing`() throws {
        var (game, date) = try settled()
        let before = game.score
        game.volley([bullet(past: game, dx: 10)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.grazes == 1)
        #expect(game.score >= before + ArcadeRules.grazePoints)
        #expect(game.lives == 3)
    }

    @Test
    func `Only the ship's core is hit: a bullet at its wing goes by, one at its middle does not`() throws {
        var (game, date) = try settled()
        game.volley([bullet(past: game, dx: 5)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.lives == 3)
        game.volley([bullet(past: game, dx: 2)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.lives == 2)
        #expect(game.lastHitBy?.key == "a stray bullet")
    }

    @Test
    func `A big bullet is as big as it looks`() throws {
        var (game, date) = try settled()
        game.volley([bullet(past: game, dx: 5, kind: .big)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.lives == 2)
    }

    @Test
    func `Bullets go through the wingmen`() throws {
        var (game, date) = try settled()
        game.grant(.wingmen)
        let wing = try #require(game.scene.wingmen.first)
        game.volley([ArcadeBomb(p: CGPoint(x: wing.x, y: wing.y - 30), v: CGVector(dx: 0, dy: 150), orb: true)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.scene.wingmen.count == 2)
        #expect(game.lives == 3)
    }

    @Test
    func `A ghost is neither hit nor grazed`() throws {
        var (game, date) = try settled()
        game.grant(.ghost)
        game.volley([bullet(past: game, dx: 0), bullet(past: game, dx: 10)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.lives == 3)
        #expect(game.grazes == 0)
    }

    @Test
    func `With a bomb in hand a hit waits a moment, and a bomb in that moment cancels it`() throws {
        var (game, date) = try settled(bombs: 2)
        game.volley([bullet(past: game, dx: 0)])
        for _ in 0 ..< 30 where game.pendingHitAt == nil {
            date += 1.0 / 60
            _ = game.advance(to: date)
        }
        #expect(game.pendingHitAt != nil)
        #expect(game.lives == 3)
        game.useBomb()
        #expect(game.callout?.text.key == "Deathbomb!")
        run(game, from: &date, seconds: 1)
        #expect(game.lives == 3)
        #expect(game.bombsHeld == 1)
    }

    @Test
    func `A hit that is not bombed costs the life, and the bombs are made good`() throws {
        var (game, date) = try settled(bombs: 2)
        game.useBomb()
        #expect(game.bombsHeld == 1)
        // A bomb's three seconds of cover first.
        run(game, from: &date, seconds: 3.1)
        game.volley([bullet(past: game, dx: 0)])
        run(game, from: &date, seconds: 1)
        #expect(game.lives == 2)
        #expect(game.bombsHeld == 2)
    }

    @Test
    func `A bomb turns every bullet into points, hurts everything, and covers the ship`() throws {
        var (game, date) = try settled(bombs: 1)
        game.volley((0 ..< 20).map { ArcadeBomb(p: CGPoint(x: 20 + CGFloat($0) * 15, y: 200), v: CGVector(dx: 0, dy: 10), orb: true) })
        run(game, from: &date, seconds: 0.1)
        let before = game.score, aliens = game.scene.aliens.count
        game.useBomb()
        #expect(game.scene.bombs.isEmpty)
        #expect(game.score >= before + 20 * ArcadeRules.grazePoints)
        #expect(game.scene.aliens.count < aliens)
        #expect(game.bombsHeld == 0)
        game.volley([bullet(past: game, dx: 0)])
        run(game, from: &date, seconds: 0.5)
        #expect(game.lives == 3)
        // And none left: the button does nothing.
        let score = game.score
        game.useBomb()
        #expect(game.score == score)
    }

    @Test
    func `A Bomb capsule is one more bomb to carry, and a hundred grazes is another`() throws {
        var (game, date) = try settled(bombs: 1)
        game.grant(.bomb)
        #expect(game.bombsHeld == 2)
        for _ in 0 ..< 10 { game.grant(.bomb) }
        #expect(game.bombsHeld == ArcadeRules.bombCap)

        (game, date) = try settled(bombs: 1)
        for _ in 0 ..< 10 {
            game.volley((0 ..< 10).map { _ in bullet(past: game, dx: 10) })
            run(game, from: &date, seconds: 0.5)
        }
        #expect(game.grazes == 100)
        #expect(game.bombsHeld == 2)
    }

    @Test
    func `Focus pulls the wingmen in and closes the spread to a stream`() throws {
        var (game, date) = try settled()
        game.grant(.wingmen)
        game.grant(.wide)
        let open = game.scene
        let wide = try abs(#require(open.wingmen.first).x - open.ship.x)
        game.focused = true
        run(game, from: &date, seconds: 0.5)
        let scene = game.scene
        #expect(scene.focused)
        #expect(try abs(#require(scene.wingmen.first).x - scene.ship.x) < wide)
        let fresh = scene.shots.filter { $0.p.y > scene.ship.y - 200 }
        #expect(!fresh.isEmpty && fresh.allSatisfy { abs($0.vx) <= 120 * 0.3 + 0.001 })
    }

    @Test
    func `The newer cast joins as the waves climb: snipers from four, bombers from six, spinners from eight`() {
        func cast(_ wave: Int) -> Set<ArcadeAlien> {
            var seen: Set<ArcadeAlien> = []
            for seed in 0 ..< 40 {
                var rng = SeededRNG(seed: UInt64(seed))
                seen.formUnion(ArcadeFormation.wave(wave, width: 390, top: 110, rng: &rng).members.map(\.alien))
            }
            return seen
        }
        #expect(cast(3).isDisjoint(with: [.sniper, .bomber, .spinner]))
        #expect(cast(4).contains(.sniper) && !cast(4).contains(.bomber))
        #expect(cast(6).contains(.bomber) && !cast(6).contains(.spinner))
        #expect(cast(8).isSuperset(of: [.sniper, .bomber, .spinner]))
        #expect(ArcadeAlien.bomber.hp == 2)
    }
}

private enum ArcadeRushTestError: Error { case noArcade }
