import SwiftUI

// What the tutorial watches and the moves it makes on the field.
extension ArcadeGame {
    // MARK: Tutorial

    /// What the player has done this round, for the tutorial to watch.
    struct Tally {
        var rolls = 0
        var fruits = 0
        var pickups: [ArcadePower] = []
        /// Points the ship has flown.
        var travel: CGFloat = 0
    }

    var formationCleared: Bool { formation.isCleared }

    var capsulesFalling: Int { pows.count }

    /// Nothing on the field but you and the snake.
    func clearField() {
        for i in formation.members.indices { formation.members[i].alive = false }
        divers = []
        bombs = []
    }

    /// A lesson passed: a sparkle round the ship.
    func celebrate() {
        bursts.append(Burst(p: ship, age: 0, life: 0.7, color: arcade.pow, reach: 36))
        buzz(true)
    }

    /// Clears the field and deals the first formation.
    func dealFormation() {
        divers = []
        formation = .wave(1, width: size.width, top: formationTop, rng: &rng)
    }
}
