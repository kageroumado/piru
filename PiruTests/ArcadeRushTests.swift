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
    private func round(mood: SnakeMood = .plain) throws -> ArcadeGame {
        guard case let .arcade(arcade)? = Skin.hebi.decorations?.scene else { throw ArcadeRushTestError.noArcade }
        let game = ArcadeGame(size: Self.field, arcade: arcade, time: 1_000, idle: true)
        game.takeOver(mood: mood)
        return game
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
        let game = try round(mood: .vengeful)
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
}

private enum ArcadeRushTestError: Error { case noArcade }
