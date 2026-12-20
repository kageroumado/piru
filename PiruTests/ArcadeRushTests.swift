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
        // A capsule caught on the way may have added one.
        #expect(game.lives >= 3)
        #expect(game.lastHitBy != nil)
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
        #expect(game.lastHitBy == .strayBullet)
        #expect(ArcadeCause.strayBullet.name.key == "a stray bullet")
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

    // MARK: Bosses

    @Test
    func `Kurage Rush brings a boss every sixth wave, the four in turn, and Hebi's modes between them`() {
        let rush = ArcadeWave.Schedule.rush
        #expect((1 ... 24).compactMap { ArcadeBossKind.on(wave: $0, schedule: rush) } == [.bitjelly, .abductor, .ryujin, .orochi])
        #expect(ArcadeBossKind.on(wave: 6, schedule: rush) == .bitjelly)
        #expect(ArcadeBossKind.on(wave: 24, schedule: rush) == .orochi)
        #expect(ArcadeBossKind.on(wave: 30, schedule: rush) == .bitjelly)
        #expect(rush.finalWave == 24)
        let kinds = (1 ... 12).map { ArcadeWave.kind(of: $0, on: rush) }
        #expect(kinds == [.classic, .classic, .maze, .classic, .timeAttack, .boss, .battle, .classic, .maze, .classic, .timeAttack, .boss])
        // Hebi's own tens are as they were, with the bosses taking turns on them.
        #expect(ArcadeBossKind.on(wave: 10, schedule: .hebi) == .bitjelly)
        #expect(ArcadeBossKind.on(wave: 20, schedule: .hebi) == .abductor)
        #expect(ArcadeWave.Schedule.hebi.finalWave == 40)
        #expect(ArcadeTuning.rush.schedule == .rush && ArcadeTuning.standard.schedule == .hebi)
    }

    /// A round on Kurage Rush's schedule at full power that cannot be lost,
    /// against a boss at a quarter of its health, about to meet `wave`.
    private func fight(wave: Int, health: Double = 0.25) throws -> ArcadeGame {
        var tuning = safe(.rush)
        tuning.bossHealth = health
        tuning.weaponSlots = 0
        let game = try round(tuning: tuning)
        for power in [ArcadePower.wide, .wide, .wingmen, .missile, .missile, .pierce, .pierce] { game.grant(power) }
        game.skip(toWave: wave)
        return game
    }

    @Test(arguments: [(6, ArcadeBossKind.bitjelly), (12, .abductor), (18, .ryujin), (24, .orochi)])
    func `Each boss comes on its wave, goes furious at full power, fights through five cards and can be beaten`(wave: Int, kind: ArcadeBossKind) throws {
        let game = try fight(wave: wave)
        var date = 1_000.0
        var saw = false, sawFury = false, cards: Set<Double> = []
        for _ in 0 ..< 720 {
            run(game, from: &date, seconds: 0.5)
            if game.bossOut {
                saw = true
                #expect(game.bossKind == kind)
                sawFury = sawFury || game.bossFurious
                if let show = game.spellShow { cards.insert(show.startedAt) }
                // While a boss is up the snake is away.
                #expect(game.scene.snake.isEmpty)
            } else if saw {
                break
            }
        }
        #expect(saw)
        #expect(sawFury, "five-way and both wingmen make it furious")
        #expect(cards.count == 5)
        #expect(!game.bossOut, "beaten within six minutes at a quarter of its health")
        #expect(game.cleared == (kind == .orochi), "only the last boss clears the run")
        #expect(game.scene.bombs.count <= ArcadeRules.bulletCap + 200)
    }

    @Test
    func `A card holds against firepower for most of its time, so a fight is a fight`() throws {
        let game = try fight(wave: 6, health: 1)
        var date = 1_000.0
        var began: Double?, ended: Double?
        for _ in 0 ..< 60 * 400 {
            date += 1.0 / 60
            _ = game.advance(to: date)
            if began == nil, game.bossOut { began = date }
            if began != nil, !game.bossOut { ended = date; break }
        }
        let seconds = try #require(ended) - #require(began)
        #expect(seconds > 90 && seconds < 260, "Bitjelly fell in \(Int(seconds)) s")
    }

    @Test
    func `A spell beaten clean is captured; a hit or a bomb spoils it`() {
        var book = Spellbook.bitjelly(total: 1_000, clock: 0)
        #expect(!book.card.isSpell)
        book.advance(at: 30)
        #expect(book.card.isSpell && book.clean)
        #expect(book.bonus == 6_000)
        // Nothing breaks a card in under 55% of its time.
        let hp = book.hp(book.index)
        #expect(book.floor(of: hp, at: 30) == hp)
        #expect(book.floor(of: hp, at: 30 + 0.55 * book.card.seconds) == 0)
        #expect(book.timeLeft(at: 30 + book.card.seconds + 1) == 0)
        #expect(book.seed(boss: 1, wave: 6) == Spellbook.bitjelly(total: 5, clock: 9).seed(boss: 1, wave: 6) + 1)
    }

    /// Plays a fight into Bitjelly's first spell and through it. `hit` lands
    /// one bullet on the ship as the spell begins; after that nothing can
    /// touch it. Returns the round as the spell ends.
    private func firstSpell(hit: Bool) throws -> ArcadeGame {
        let game = try fight(wave: 6)
        var date = 1_000.0
        for _ in 0 ..< 60 * 120 where game.spellShow?.name == nil {
            date += 1.0 / 60
            // A ghost all the way there: the plain card before it cannot spoil anything.
            if game.scene.ghostUntil - game.scene.clock < 1 { game.grant(.ghost) }
            _ = game.advance(to: date)
        }
        #expect(game.spellShow?.name != nil)
        if hit {
            // Let the ghost wear off, take one on the nose, and go back under it.
            for _ in 0 ..< 60 * 8 where game.scene.ghostUntil > game.scene.clock {
                date += 1.0 / 60
                _ = game.advance(to: date)
            }
            game.volley([bullet(past: game, dx: 0)])
            run(game, from: &date, seconds: 0.3)
            #expect(game.lastHitBy != nil)
        }
        for _ in 0 ..< 60 * 60 where game.spellShow?.name != nil {
            date += 1.0 / 60
            if game.scene.ghostUntil - game.scene.clock < 1 { game.grant(.ghost) }
            _ = game.advance(to: date)
        }
        return game
    }

    @Test
    func `A spell beaten with no hit taken is captured for its bonus`() throws {
        let game = try firstSpell(hit: false)
        #expect(game.spellsCaptured == 1)
        #expect(game.callout?.text.key == "Spell Card Bonus!")
    }

    @Test
    func `Taking a hit during a spell loses its bonus`() throws {
        let game = try firstSpell(hit: true)
        #expect(game.spellsCaptured == 0)
        #expect(game.callout?.text.key == "Bonus Failed")
    }

    @Test
    func `Orochi's most wounded heads are the ones cut off`() {
        var hydra = ArcadeHydra(width: 390, top: 120, hp: 1_000, clock: 0)
        hydra.necks[5].wounds = 9
        hydra.necks[2].wounds = 4
        hydra.necks[7].wounds = 1
        let cut = hydra.sever(forCard: 1, clock: 1)
        #expect(cut.count == 2)
        #expect(Array(hydra.living) == [0, 1, 3, 4, 6, 7])
        _ = hydra.sever(forCard: 4, clock: 2)
        #expect(hydra.living.count == ArcadeHydra.heads[4])
        #expect(hydra.living[1] == Array(hydra.living)[1])
    }

    @Test
    func `Ryūjin is hurt only through his pearl`() {
        var dragon = ArcadeDragon(width: 390, top: 120, hp: 1_000, clock: 0)
        var rng = SeededRNG(seed: 1), bullets: [ArcadeBomb] = []
        for k in 0 ..< 600 {
            dragon.step(1.0 / 60, clock: Double(k) / 60, ship: CGPoint(x: 195, y: 600), size: CGSize(width: 390, height: 844), top: 120, density: 1, rng: &rng, into: &bullets)
        }
        #expect(dragon.body.count == ArcadeDragon.segments)
        #expect(dragon.pearlHit(dragon.pearl))
        #expect(dragon.bodyHit(dragon.body[10]))
        #expect(!dragon.pearlHit(dragon.body[10]))
        #expect(!bullets.isEmpty)
    }

    @Test
    func `The backdrop's round never meets a boss`() throws {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        var date = 1_000.0
        for _ in 0 ..< 30 * 300 {
            date += 1.0 / 30
            _ = game.advance(to: date)
            guard !game.bossOut, game.wave <= 4 else {
                Issue.record("the idle round reached wave \(game.wave)")
                return
            }
        }
        #expect(!game.scene.snake.isEmpty)
    }

    // MARK: The step

    @Test
    func `A frame a hair long or short of a sixtieth takes exactly one tick`() throws {
        let game = try round(tuning: safe())
        var date = 1_000.0
        let before = game.scene.clock
        for k in 0 ..< 600 {
            date += 1.0 / 60 + (k.isMultiple(of: 2) ? 0.0005 : -0.0005)
            _ = game.advance(to: date)
        }
        #expect(abs(game.scene.clock - before - 600 * ArcadeGame.tick) < 1e-9)
    }

    @Test
    func `A slow frame rate plays at the right speed, in whole ticks`() throws {
        let game = try round(tuning: safe())
        var date = 1_000.0
        let before = game.scene.clock
        for _ in 0 ..< 150 {
            date += 1.0 / 15
            _ = game.advance(to: date)
        }
        #expect(abs(game.scene.clock - before - 10) < 0.02)
    }

    @Test
    func `The backdrop's round steps at the rate it is drawn at`() throws {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        var clocks: Set<Double> = []
        for k in 1 ... 120 { clocks.insert(game.advance(to: 1_000 + Double(k) / 60)) }
        #expect(clocks.count == 60 || clocks.count == 61)
    }

    @Test
    func `The same seed plays the same game at any frame rate`() throws {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        func play(frame: (Int) -> Double) -> [Int] {
            var date = 5_000.0
            let game = ArcadeGame(size: Self.field, arcade: arcade, time: date, idle: true, seed: 20_260_930)
            game.takeOver(tuning: safe(.rush))
            let began = game.scene.clock
            var k = 0
            // Up to the last moments at the given frame rate, then tick by
            // tick, so both land on the same tick before they are compared.
            while game.scene.clock - began < 59.5 {
                date += frame(k)
                k += 1
                _ = game.advance(to: date)
            }
            while game.scene.clock - began < 60 - 1e-6 {
                date += ArcadeGame.tick
                _ = game.advance(to: date)
            }
            return [game.score, game.wave, game.grazes, game.scene.aliens.count, game.scene.bombs.count]
        }
        let steady = play { _ in 1.0 / 60 }
        let jittery = play { k in [1.0 / 30, 1.0 / 90, 1.0 / 45, 1.0 / 60][k % 4] }
        #expect(steady[0] > 0)
        #expect(steady == jittery)
    }

    // MARK: Checkpoints, boosts, the second loop

    @Test
    func `A checkpoint rebuilds the run on its wave, with its powers`() throws {
        let game = try round(mood: .shy, tuning: safe(.rush))
        var date = 1_000.0
        game.grant(.wide)
        game.grant(.missile)
        game.grant(.shield)
        game.skip(toWave: 7)
        run(game, from: &date, seconds: 3)
        let saved = game.checkpoint
        let back = try JSONDecoder().decode(ArcadeGame.Checkpoint.self, from: JSONEncoder().encode(saved))
        #expect(back == saved)

        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        let fresh = ArcadeGame(size: Self.field, arcade: arcade, time: date, idle: true)
        fresh.resume(from: back)
        let now = fresh.checkpoint
        #expect(now.score == saved.score && now.lives == saved.lives)
        #expect(now.wide == 1 && now.missiles == 1 && now.shield >= 1)
        #expect(now.tuning == saved.tuning && now.mood == .shy)
        #expect(fresh.callout?.text.key == "Wave %lld")
        run(fresh, from: &date, seconds: 3)
        #expect(fresh.wave == saved.wave)
    }

    @Test
    func `Every third wave cleared owes a boost in Kurage Rush, and taking one settles it`() throws {
        let game = try round(tuning: safe(.rush))
        var date = 1_000.0
        game.skip(toWave: 3)
        run(game, from: &date, seconds: 0.2)
        #expect(!game.boostDue)
        game.skip(toWave: 4)
        run(game, from: &date, seconds: 0.2)
        #expect(game.boostDue)
        var rng = SeededRNG(seed: 9)
        let offer = ArcadeBoost.offer(&rng)
        #expect(Set(offer).count == 3)
        ArcadeBoost.orbitals.apply(to: game)
        #expect(!game.boostDue)
        #expect(game.scene.orbitals.count == 2)
        // The standard game offers none.
        let standard = try round(tuning: safe())
        standard.skip(toWave: 4)
        run(standard, from: &date, seconds: 0.2)
        #expect(!standard.boostDue)
    }

    @Test
    func `Each boost does what it says`() throws {
        for boost in ArcadeBoost.allCases {
            let game = try round(tuning: safe(.rush))
            let before = game.tuning, loops = game.loops
            boost.apply(to: game)
            switch boost {
            case .plating: #expect(game.plating == 2)
            case .shield: #expect(game.scene.shield == 1)
            case .wide: #expect(game.scene.wideLevel == 1)
            case .wingmen: #expect(game.scene.wingmen.count == 2)
            case .missile: #expect(game.scene.missileLevel == 1)
            case .pierce: #expect(game.scene.pierceLevel == 1)
            case .orbitals: #expect(game.scene.orbitals.count == 2)
            case .rolls: #expect(game.loops == loops + 2)
            case .trigger: #expect(game.tuning.fireInterval < before.fireInterval)
            case .laser: #expect(game.tuning.laserSeconds == before.laserSeconds + 3)
            case .magnet: #expect(game.tuning.pickupReach > before.pickupReach)
            case .snake: #expect(game.tuning.snakePace > before.snakePace)
            }
        }
    }

    @Test
    func `The second loop is denser and faster`() throws {
        let game = try round(tuning: .rush)
        game.beginLoopTwo()
        #expect(game.tuning.density > ArcadeTuning.rush.density)
        #expect(game.tuning.bulletSpeed > ArcadeTuning.rush.bulletSpeed)
        #expect(game.tuning.enemyFire > ArcadeTuning.rush.enemyFire)
    }

    // MARK: The profile

    /// A profile on defaults of its own.
    private func profile() throws -> (ArcadeProfile, UserDefaults) {
        let name = "arcade-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (ArcadeProfile(defaults: defaults), defaults)
    }

    @Test
    func `A run's tuning is Kurage Rush's rules, the difficulty, then what the hangar has bought`() throws {
        let (profile, _) = try profile()
        #expect(profile.tuning() == .rush)
        profile.difficulty = .hard
        var hard = ArcadeTuning.rush
        ArcadeDifficulty.hard.apply(to: &hard)
        #expect(profile.tuning() == hard)
        #expect(hard.enemyFire > 1 && hard.bossHealth > 1 && !hard.revenge)
        var lunatic = ArcadeTuning.rush
        ArcadeDifficulty.lunatic.apply(to: &lunatic)
        #expect(lunatic.revenge)
        var easy = ArcadeTuning.rush
        ArcadeDifficulty.easy.apply(to: &easy)
        #expect(easy.lives == 5 && easy.enemyFire < 1)
        // Every difficulty keeps the Rush's own rules.
        #expect(easy.schedule == .rush && lunatic.weaponSlots == 3)
    }

    @Test
    func `Coins come from score and waves at the difficulty's rate, and buy upgrades level by level`() throws {
        let (profile, defaults) = try profile()
        #expect(profile.bank(score: 50_000, wave: 10, difficulty: .normal) == 550)
        #expect(profile.bank(score: 50_000, wave: 10, difficulty: .lunatic) == 1_100)
        #expect(profile.coins == 1_650)
        #expect(profile.best(.normal) == 50_000 && profile.best(.hard) == 0)
        #expect(profile.price(.trigger) == 250)
        profile.buy(.trigger)
        profile.buy(.trigger)
        #expect(profile.level(.trigger) == 2 && profile.coins == 800)
        // Not enough for the third level: nothing happens.
        profile.buy(.trigger)
        #expect(profile.level(.trigger) == 2 && profile.coins == 800)
        profile.buy(.bubble)
        #expect(profile.coins == 100)
        let tuning = profile.tuning()
        #expect(abs(tuning.fireInterval - 0.2 * 0.81) < 1e-9)
        #expect(tuning.startShield == 1)
        // It is all still there for the next launch.
        let again = ArcadeProfile(defaults: defaults)
        #expect(again.coins == 100 && again.level(.trigger) == 2 && again.best(.normal) == 50_000)
        #expect(again.tuning() == tuning)
    }

    @Test
    func `Every upgrade changes the tuning, and the safety ones stop at one level`() {
        for upgrade in ArcadeUpgrade.allCases {
            var tuning = ArcadeTuning.rush
            upgrade.apply(level: 1, to: &tuning)
            #expect(tuning != .rush, "\(upgrade)")
            #expect(!upgrade.costs.isEmpty)
            #expect(ArcadeSprite.pows[upgrade.sprite] != nil)
        }
        for upgrade in [ArcadeUpgrade.hull, .plating, .arsenal] { #expect(upgrade.costs.count == 1) }
    }

    @Test
    func `The bullet assist slows what is fired at you, and the trainer's switches reach the round`() throws {
        let (profile, _) = try profile()
        profile.bullets = .lots
        #expect(profile.tuning().bulletSpeed == 0.7)
        var tuning = ArcadeTuning.rush
        ArcadeTrainer().apply(to: &tuning)
        #expect(tuning.invincible && tuning.endlessRolls && !tuning.boosts)
        #expect(tuning.startWide == 2 && tuning.startWingmen == 2 && tuning.weaponSlots == 0)
        let game = try round(tuning: tuning)
        #expect(game.scene.wideLevel == 2 && game.scene.missileLevel == 2 && game.scene.orbitals.count == 2)
    }

    @Test
    func `A run closed mid-way is kept, and the daily keeps its best for a fortnight`() throws {
        let (profile, defaults) = try profile()
        #expect(!profile.hasCheckpoint)
        let game = try round(tuning: .rush)
        game.skip(toWave: 5)
        profile.checkpoint = game.checkpoint
        #expect(ArcadeProfile(defaults: defaults).checkpoint == game.checkpoint)
        profile.checkpoint = nil
        #expect(!ArcadeProfile(defaults: defaults).hasCheckpoint)

        for day in 1 ... 20 { profile.recordDaily(String(format: "2026-12-%02d", day), score: day * 100) }
        #expect(profile.dailyBest("2026-12-20") == 2_000)
        #expect(profile.dailyBest("2026-12-06") == 0)
        profile.recordDaily("2026-12-20", score: 5)
        #expect(profile.dailyBest("2026-12-20") == 2_000)
    }

    // MARK: The tutorial

    @Test
    func `The tutorial deals one lesson at a time into a round nothing else enters`() throws {
        var tuning = ArcadeTuning.rush
        tuning.invincible = true
        tuning.endlessRolls = true
        tuning.enemyFire = 0
        tuning.scripted = true
        let game = try round(tuning: tuning)
        let tutorial = ArcadeTutorial()
        var date = 1_000.0
        func play(_ seconds: Double, moving: Bool = false) {
            for k in 0 ..< Int(seconds * 60) {
                date += 1.0 / 60
                if moving { game.target = CGPoint(x: 195 + 150 * sin(Double(k) / 20), y: game.target.y) }
                tutorial.update(game, clock: game.advance(to: date))
            }
        }
        play(0.1)
        #expect(tutorial.lesson == .fly)
        #expect(game.scene.aliens.isEmpty)
        play(6, moving: true)
        #expect(tutorial.lesson == .shoot)
        #expect(!game.scene.aliens.isEmpty)
        game.clearField()
        play(2)
        #expect(tutorial.lesson == .roll)
        game.roll()
        play(2)
        #expect(tutorial.lesson == .capsule)
        play(9)
        // The ship's own fire may have burst the fruit already, which counts.
        #expect(tutorial.lesson == .fruit || tutorial.lesson == .heart)
        if !game.hunting { try game.burstFruit(#require(game.scene.food)) }
        play(2)
        #expect(tutorial.lesson == .heart)
        game.snakeCrashed(at: .zero)
        play(2)
        #expect(tutorial.lesson == .done)
        play(6)
        #expect(tutorial.finished)
        // Scripted: no wave was dealt behind the lessons, and nothing raided.
        #expect(game.wave == 1)
        #expect(game.scene.raiders.isEmpty && game.scene.mothership == nil)
    }
}

private enum ArcadeRushTestError: Error { case noArcade }
