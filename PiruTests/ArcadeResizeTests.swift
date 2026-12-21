import CoreGraphics
import Foundation
import Testing
@testable import Piru

/// A round carried on into a window of another size (`ArcadeGame.resize(to:)`):
/// a folding phone opened or closed mid-round, a turn, a split view.
@MainActor
@Suite("An arcade round that follows its window")
struct ArcadeResizeTests {
    /// A folding phone shut, open, and a narrow split view.
    private static let folded = CGSize(width: 390, height: 844)
    private static let open = CGSize(width: 744, height: 860)
    private static let narrow = CGSize(width: 320, height: 700)

    private func arcade() throws -> SkinArcade {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeResizeTestError.noArcade }
        return arcade
    }

    /// A round a player has taken at `size`, on Kurage Rush's schedule, that cannot be lost.
    private func round(at size: CGSize, wave: Int? = nil, seed: UInt64? = nil) throws -> ArcadeGame {
        var tuning = ArcadeTuning.rush
        tuning.invincible = true
        let game = try ArcadeGame(size: size, arcade: arcade(), time: 1_000, idle: true, seed: seed)
        game.takeOver(tuning: tuning, startWave: wave, mood: .plain)
        return game
    }

    private func run(_ game: ArcadeGame, from date: inout Double, seconds: Double) {
        for _ in 0 ..< Int(seconds * 60) {
            date += 1.0 / 60
            _ = game.advance(to: date)
        }
    }

    /// The run's numbers, which a resize must leave alone.
    private struct Run: Equatable {
        var score, wave, lives, bombs, combo, capsules: Int
        var multiplier, clock: Double
        var checkpoint: ArcadeGame.Checkpoint
        var timeLeft: Double?

        @MainActor
        init(_ game: ArcadeGame) {
            score = game.score
            wave = game.wave
            lives = game.lives
            bombs = game.bombsHeld
            combo = game.comboCount
            capsules = game.pows.count
            multiplier = game.multiplier
            clock = game.clock
            checkpoint = game.checkpoint
            timeLeft = game.timeLeft
        }
    }

    /// Everything on the grid is on the new grid, and the fruit is in its sky
    /// and on nothing.
    private func expectGrid(_ game: ArcadeGame, _ size: CGSize, _ comment: Comment? = nil) {
        let s = game.scene
        let cols = Int(size.width / ArcadeSnake.cell), rows = Int(size.height / ArcadeSnake.cell)
        #expect(game.snake.cols == cols && game.snake.rows == rows, comment)
        #expect(game.snake.skyRows == Int(size.height * 0.52 * 0.9 / ArcadeSnake.cell), comment)
        func inside(_ c: ArcadeSnake.Cell) -> Bool { c.x >= 0 && c.x < cols && c.y >= 0 && c.y < rows }
        #expect(game.snake.body.allSatisfy(inside), comment)
        #expect(s.rivals.allSatisfy { $0.body.allSatisfy(inside) }, comment)
        #expect(s.walls.allSatisfy(inside), comment)
        let held = Set(game.snake.body.map(ArcadeMaze.key)).union(game.wallKeys).union(s.rivals.flatMap { $0.body.map(ArcadeMaze.key) })
        for f in [s.food, s.nextFood].compactMap(\.self) {
            #expect(f.x >= 0 && f.x < cols && f.y >= 0 && f.y < game.snake.skyRows, comment)
            #expect(!held.contains(ArcadeMaze.key(f)), comment)
        }
    }

    /// Nothing is left outside the field: the ship inside its reach, the
    /// formation inside its march, the rest on the field (or just past an
    /// edge, coming in or on its way out, as anything is on any frame).
    private func expectInside(_ game: ArcadeGame, _ size: CGSize, _ comment: Comment? = nil) {
        let s = game.scene
        #expect(s.size == size, comment)
        #expect(game.ship.x >= 16 && game.ship.x <= size.width - 16, comment)
        #expect(game.ship.y >= 80 && game.ship.y <= size.height - 50, comment)
        #expect(game.target.x <= size.width - 16 && game.target.y <= size.height - 50, comment)
        for i in game.formation.members.indices where game.formation.members[i].present {
            let p = game.formation.center(i)
            #expect(p.x >= -8 && p.x <= size.width + 8, comment)
            #expect(p.y < size.height - 90, comment)
        }
        let points = s.shots.map(\.p) + s.bombs.map(\.p) + s.pows.map(\.p) + s.divers.map(\.p) + s.brood.map(\.p)
        for p in points {
            #expect(p.x >= -40 && p.x <= size.width + 40 && p.y <= size.height + 24, comment)
        }
        expectGrid(game, size, comment)
    }

    // MARK: Wider and narrower

    @Test
    func `Unfolded, the round fills the wider window and keeps the run`() throws {
        let game = try round(at: Self.folded, wave: 2)
        for power in [ArcadePower.wide, .wingmen, .missile] { game.grant(power) }
        var date = 1_000.0
        run(game, from: &date, seconds: 4)
        let before = Run(game), ship = game.ship
        game.resize(to: Self.open)
        #expect(Run(game) == before)
        #expect(game.size == Self.open)
        #expect(abs(game.ship.x - ship.x * Self.open.width / Self.folded.width) < 0.5)
        expectInside(game, Self.open)

        // The formation stands where it stood across the field, and marches
        // the whole new width from there.
        let xs = game.formation.members.indices.filter { game.formation.members[$0].present }.map { game.formation.center($0).x }
        let middle = ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2
        #expect(abs(middle - Self.open.width / 2) < 60)
        var march = game.formation, widest: CGFloat = 0
        for _ in 0 ..< 1_800 {
            march.step(1.0 / 60, wave: game.wave, width: game.size.width, hurry: 1)
            for i in march.members.indices where march.members[i].present { widest = max(widest, march.center(i).x) }
        }
        #expect(widest > Self.open.width - 40)

        // The ship reaches the far side.
        game.target = CGPoint(x: Self.open.width - 20, y: game.ship.y)
        run(game, from: &date, seconds: 1)
        #expect(game.ship.x > Self.open.width - 40)
        expectInside(game, Self.open)
    }

    @Test
    func `Folded, nothing is stranded outside the narrower window`() throws {
        let game = try round(at: Self.open, wave: 4)
        for power in [ArcadePower.wide, .wide, .wingmen, .wingmen] { game.grant(power) }
        var date = 1_000.0
        run(game, from: &date, seconds: 5)
        // Out on the far right, under the snake's fruit.
        game.target = CGPoint(x: Self.open.width - 20, y: Self.open.height - 60)
        run(game, from: &date, seconds: 1.5)
        let before = Run(game)
        for size in [Self.folded, Self.narrow] {
            game.resize(to: size)
            #expect(Run(game) == before)
            expectInside(game, size, "at \(size.width)")
        }
        let lives = game.lives
        run(game, from: &date, seconds: 10)
        expectInside(game, Self.narrow)
        #expect(game.lives == lives)
    }

    @Test
    func `A resize to the same size, or to nothing, changes nothing`() throws {
        let game = try round(at: Self.folded)
        var date = 1_000.0
        run(game, from: &date, seconds: 2)
        let ship = game.ship, body = game.snake.body.map(ArcadeMaze.key)
        game.resize(to: Self.folded)
        game.resize(to: .zero)
        #expect(game.size == Self.folded && game.ship == ship && game.snake.body.map(ArcadeMaze.key) == body)
    }

    // MARK: Bosses

    /// Where the boss is, whichever it is.
    private func bossAt(_ game: ArcadeGame) -> CGPoint? {
        game.boss?.p ?? game.ufo?.p ?? game.dragon?.head ?? game.hydra?.body
    }

    /// Its current card's health and which card it is.
    private func bossCard(_ game: ArcadeGame) -> [Int] {
        if let b = game.boss { return [b.hp, b.book.index] }
        if let u = game.ufo { return [u.hp, u.book.index] }
        if let d = game.dragon { return [d.hp, d.book.index] }
        if let h = game.hydra { return [h.hp, h.book.index] }
        return []
    }

    @Test(arguments: [(6, ArcadeBossKind.bitjelly), (12, .abductor), (18, .ryujin), (24, .orochi)])
    func `A boss fight goes on through an unfold and a fold, and can still be won`(wave: Int, kind: ArcadeBossKind) throws {
        var tuning = ArcadeTuning.rush
        tuning.invincible = true
        tuning.bossHealth = 0.25
        tuning.weaponSlots = 0
        let game = try ArcadeGame(size: Self.folded, arcade: arcade(), time: 1_000, idle: true)
        game.takeOver(tuning: tuning, mood: .plain)
        for power in [ArcadePower.wide, .wide, .wingmen, .missile, .missile, .pierce, .pierce] { game.grant(power) }
        game.skip(toWave: wave)
        var date = 1_000.0
        for _ in 0 ..< 120 where game.spellShow == nil {
            run(game, from: &date, seconds: 0.5)
        }
        #expect(game.bossKind == kind)
        var cards: Set<Double> = []
        if let show = game.spellShow { cards.insert(show.startedAt) }

        for size in [Self.open, Self.narrow] {
            let before = Run(game), card = bossCard(game), show = game.spellShow?.startedAt
            game.resize(to: size)
            #expect(Run(game) == before, "\(kind) at \(size.width)")
            #expect(bossCard(game) == card && game.spellShow?.startedAt == show, "its health and card are untouched")
            #expect(game.bossKind == kind)
            expectInside(game, size, "\(kind) at \(size.width)")
            run(game, from: &date, seconds: 3)
            if let show = game.spellShow { cards.insert(show.startedAt) }
            if let p = bossAt(game) {
                #expect(p.x > 0 && p.x < size.width, "\(kind) is on the field at \(size.width)")
            }
            expectInside(game, size, "\(kind) at \(size.width), 3 s on")
        }
        for _ in 0 ..< 720 where game.bossOut {
            run(game, from: &date, seconds: 0.5)
            if let show = game.spellShow { cards.insert(show.startedAt) }
        }
        #expect(!game.bossOut, "\(kind) is beaten on the narrower field")
        #expect(cards.count == 5)
    }

    // MARK: Hebi's modes

    @Test
    func `A maze is raised again for the new field, clear of the fruit`() throws {
        let game = try round(at: Self.folded, wave: 3)
        var date = 1_000.0
        run(game, from: &date, seconds: 2)
        #expect(!game.walls.isEmpty)
        for size in [Self.open, Self.narrow] {
            game.resize(to: size)
            let row = Int((ArcadeRules.home(in: size) - 150) / ArcadeSnake.cell)
            let fresh = ArcadeMaze.walls(cols: Int(size.width / ArcadeSnake.cell), row: row)
            #expect(game.walls.map(ArcadeMaze.key) == fresh.map(ArcadeMaze.key))
            #expect(game.wallKeys == Set(fresh.map(ArcadeMaze.key)))
            expectInside(game, size, "maze at \(size.width)")
            run(game, from: &date, seconds: 5)
            expectGrid(game, size, "maze at \(size.width), 5 s on")
        }
    }

    @Test
    func `A battle's rivals come along onto the new field`() throws {
        let game = try round(at: Self.folded, wave: 7)
        var date = 1_000.0
        run(game, from: &date, seconds: 2.5)
        let rivals = game.rivals.count
        #expect(rivals == 3)
        game.resize(to: Self.open)
        #expect(game.rivals.count == rivals)
        expectInside(game, Self.open, "battle")
        run(game, from: &date, seconds: 4)
        game.resize(to: Self.narrow)
        expectInside(game, Self.narrow, "battle folded")
        run(game, from: &date, seconds: 4)
        expectGrid(game, Self.narrow, "battle, 4 s on")
    }

    @Test
    func `A time attack's clock runs on through a resize`() throws {
        let game = try round(at: Self.folded, wave: 5)
        var date = 1_000.0
        run(game, from: &date, seconds: 3)
        let left = try #require(game.timeLeft)
        game.resize(to: Self.open)
        #expect(game.timeLeft == left)
        expectInside(game, Self.open, "time attack")
        run(game, from: &date, seconds: 2)
        #expect(try abs(#require(game.timeLeft) - (left - 2)) < 0.05)
        game.resize(to: Self.narrow)
        expectInside(game, Self.narrow, "time attack folded")
    }

    // MARK: Paused, resumed, repeated

    @Test
    func `A paused round, or one under a card, resizes and goes on from where it was`() throws {
        let game = try round(at: Self.folded, wave: 2)
        var date = 1_000.0
        run(game, from: &date, seconds: 3)
        game.isPaused = true
        let held = game.advance(to: date + 5), before = Run(game), ship = game.ship
        game.resize(to: Self.open)
        #expect(game.advance(to: date + 10) == held)
        #expect(Run(game) == before)
        #expect(game.scene.size == Self.open, "the picture under the card is the new field")
        #expect(abs(game.ship.x - ship.x * Self.open.width / Self.folded.width) < 0.5)
        expectInside(game, Self.open, "paused")
        game.isPaused = false
        date += 10
        run(game, from: &date, seconds: 3)
        #expect(game.clock > held)
        expectInside(game, Self.open, "unpaused")
    }

    @Test
    func `A run saved on the folded field resumes filling the open one`() throws {
        let game = try round(at: Self.folded, wave: 7)
        var date = 1_000.0
        run(game, from: &date, seconds: 3)
        let saved = game.checkpoint
        let back = try JSONDecoder().decode(ArcadeGame.Checkpoint.self, from: JSONEncoder().encode(saved))

        // Fold, close the app, open it unfolded: the backdrop's round is made
        // at the open window and the run resumes on it.
        let fresh = try ArcadeGame(size: Self.open, arcade: arcade(), time: date, idle: true)
        fresh.resume(from: back)
        run(fresh, from: &date, seconds: 3)
        #expect(fresh.wave == saved.wave && fresh.score >= saved.score)
        expectInside(fresh, Self.open, "resumed")
        let xs = fresh.formation.members.indices.filter { fresh.formation.members[$0].present }.map { fresh.formation.center($0).x }
        #expect((xs.max() ?? 0) > Self.folded.width, "the new wave is laid out across the open field")

        // A checkpoint holds no geometry, so the size it was taken at cannot leak.
        game.resize(to: Self.open)
        #expect(game.checkpoint == saved)
    }

    @Test
    func `The same seed resized at the same moment plays out the same`() throws {
        func play() throws -> [Int] {
            let game = try round(at: Self.folded, wave: 3, seed: 0xF01D)
            var date = 1_000.0
            run(game, from: &date, seconds: 6)
            game.resize(to: Self.open)
            run(game, from: &date, seconds: 6)
            game.resize(to: Self.narrow)
            run(game, from: &date, seconds: 6)
            return [game.score, game.wave, Int(game.ship.x), Int(game.ship.y)] + game.snake.body.map(ArcadeMaze.key)
        }
        #expect(try play() == play())
    }
}

private enum ArcadeResizeTestError: Error { case noArcade }
