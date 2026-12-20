import CoreGraphics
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
}

private enum ArcadeRushTestError: Error { case noArcade }
