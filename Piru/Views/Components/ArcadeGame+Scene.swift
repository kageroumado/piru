import SwiftUI

// What Kurage Rush draws: the spots the guns and escorts fly at, and the
// frame as one value.
extension ArcadeGame {
    var wingmanSpots: ArcadeSpots {
        let wide: CGFloat = focused ? 13 : 26
        var spots = ArcadeSpots()
        if wingmen > 0 { spots.append(CGPoint(x: ship.x - wide, y: ship.y + 8)) }
        if wingmen > 1 { spots.append(CGPoint(x: ship.x + wide, y: ship.y + 8)) }
        return spots
    }

    /// Every muzzle in the flight: the nose, then each wingman's. Wingmen fly
    /// your gun, so whatever the ship fires, they fire too.
    var guns: ArcadeSpots {
        var spots = ArcadeSpots()
        spots.append(CGPoint(x: ship.x, y: ship.y - 10))
        for wing in wingmanSpots { spots.append(CGPoint(x: wing.x, y: wing.y - 6)) }
        return spots
    }

    /// How much wider Wide makes the laser, on each side.
    var beamReach: CGFloat { CGFloat(wideLevel) * 8 }

    // MARK: Drawing

    /// Where the raiders still flying are.
    var raiderSpots: ArcadeSpots {
        var spots = ArcadeSpots()
        guard let raid else { return spots }
        for k in 0 ..< 5 where raid.alive[k] { spots.append(raiderPosition(raid, k).0) }
        return spots
    }

    /// This frame, as a value the canvas can take off the main actor.
    var scene: ArcadeScene {
        ArcadeScene(
            arcade: arcade, size: size, clock: clock, top: formationTop, idle: idle, isOver: isOver,
            snake: snakeAway ? [] : snake.body, food: snakeAway ? nil : snake.food, fruit: snake.kind, fruitHits: snake.hitsLeft, nextFood: snake.nextFood, nextFruit: snake.nextKind,
            foodAt: foodAt, egg: egg, charmedUntil: charmedUntil, mood: mood, walls: walls, rivals: rivals,
            formation: formation, divers: divers,
            brood: brood, mothership: mothership,
            raiders: raiderSpots,
            pows: pows, shots: shots, rockets: rockets, missileLevel: missileLevel, pierceLevel: pierceLevel, orbitals: orbitalSpots,
            focused: focused && !idle, hurtAt: hurtAt, bombAt: bombAt, pendingHit: pendingHitAt != nil,
            bombs: bombs, bursts: bursts, boss: boss, ufo: ufo, dragon: dragon, hydra: hydra, spellActive: spellShow?.name != nil,
            ship: ship, wingmen: wingmanSpots, shields: shields, shield: shield, rollStart: rollStart,
            invulnerableUntil: invulnerableUntil, laserUntil: laserUntil, laserSeconds: tuning.laserSeconds, wideLevel: wideLevel, beams: guns, beamReach: beamReach,
            speedUntil: speedUntil, ghostUntil: ghostUntil, magnetUntil: magnetUntil, slowUntil: slowUntil,
        )
    }
}
