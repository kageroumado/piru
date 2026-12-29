import SwiftUI

// The run saved as a wave begins (`ArcadeProgress.checkpoint`); `resume(from:)`
// rebuilds it.
extension ArcadeGame {
    // MARK: Checkpoints

    /// Where a run stands as a wave begins: enough to rebuild it there if the
    /// app is closed.
    struct Checkpoint: Codable, Equatable {
        var wave: Int
        var score: Int
        var lives: Int
        var loops: Int
        var bombs: Int
        var plating: Int
        var shield: Int
        var wide: Int
        var wingmen: Int
        var missiles: Int
        var pierce: Int
        var orbitals: Int
        var multiplier: Double
        var grazes: Int
        var cleared: Bool
        var mood: SnakeMood
        var tuning: ArcadeTuning
    }

    var checkpoint: Checkpoint {
        Checkpoint(
            wave: wave, score: score, lives: lives, loops: loops, bombs: bombsHeld, plating: plating, shield: shield,
            wide: wideLevel, wingmen: wingmen, missiles: missileLevel, pierce: pierceLevel, orbitals: orbitalLevel,
            multiplier: multiplier, grazes: grazes, cleared: cleared, mood: mood, tuning: tuning,
        )
    }
}
