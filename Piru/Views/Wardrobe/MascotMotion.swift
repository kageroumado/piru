import Foundation
import simd

nonisolated enum MascotMood: Int, CaseIterable {
    case calm
    case glad
    case sleepy
    case resting
}

/// One moment of Piru: the time, how much of each mood there is, and how long
/// ago something pleased them. Moods are weights, so one melts into the next.
nonisolated struct MascotMoment {
    var time: Float
    var moods: SIMD4<Float>
    /// Seconds since the last reaction.
    var sinceReaction: Float

    static func still(_ mood: MascotMood, time: Float = 1) -> MascotMoment {
        var moods = SIMD4<Float>()
        moods[mood.rawValue] = 1
        return MascotMoment(time: time, moods: moods, sinceReaction: .infinity)
    }
}

/// Runs the motion lines of `wardrobe.json`. The same arithmetic as `applyMotion`
/// in `design-system/wardrobe/core.js`; the two have to stay alike.
nonisolated enum MascotMotion {
    enum Property: Int, CaseIterable {
        case turnX
        case turnY
        case turnZ
        case moveX
        case moveY
        case moveZ
        case scale
        case scaleX
        case scaleY
        case visible

        static let names = ["rx", "ry", "rz", "px", "py", "pz", "s", "sx", "sy", "vis"]
    }

    enum Wave: Int, CaseIterable {
        case sine
        case flick
        case saw
        case arch
        case turn

        static let names = ["sin", "flick", "saw", "arch", "turn"]

        func value(_ x: Float) -> Float {
            switch self {
            case .sine: return sin(x)
            case .flick:
                // Two quick twitches at the start of each lap, then nothing.
                let lap = Self.lap(x)
                if lap < 0.06 { return sin(lap / 0.06 * .pi) }
                return lap > 0.09 && lap < 0.15 ? sin((lap - 0.09) / 0.06 * .pi) : 0
            case .saw: return Self.lap(x)
            case .arch: return sin(.pi * Self.lap(x))
            case .turn: return x
            }
        }

        private static func lap(_ x: Float) -> Float {
            let turns = x / (2 * .pi)
            return turns - turns.rounded(.down)
        }
    }

    enum Reaction: Int, CaseIterable {
        case kick
        case shake
        case fly
        case fall
        case show
        case spin
        case flap
        case drop

        static let names = ["kick", "shake", "fly", "fall", "show", "spin", "flap", "drop"]

        func value(_ u: Float, turns: Float) -> Float {
            switch self {
            case .kick: sin(.pi * u)
            case .shake: sin(2 * .pi * turns * u) * (1 - u)
            case .fly: u
            case .fall: u * u
            case .show: min(1, u * 12, (1 - u) * 5)
            case .spin: 1 - pow(1 - u, 3)
            case .flap: pow(sin(.pi * turns * u), 2) * (1 - u * 0.6)
            case .drop: u < 0.3 ? sin(u / 0.3 * .pi / 2) : 1 - pow((u - 0.3) / 0.7, 2)
            }
        }
    }

    static func offset(_ motion: WardrobeCatalog.Motion, at moment: MascotMoment) -> Float {
        var value: Float = 0
        for (index, line) in motion.moods.enumerated() where moment.moods[index] > 0 {
            let swing = line[1] == 0 ? 0 : line[1] * (Wave(rawValue: Int(line[4])) ?? .sine).value(moment.time * line[2] + line[3])
            value += moment.moods[index] * (line[0] + swing)
        }
        if let react = motion.react, let kind = Reaction(rawValue: Int(react[0])) {
            let progress = (moment.sinceReaction - react[4]) / react[2]
            if progress > 0, progress < 1 { value += react[1] * kind.value(progress, turns: react[3]) }
        }
        return value
    }

    /// Where every node is, in the space of `root`, parents first.
    static func pose(
        _ nodes: [WardrobeCatalog.Node], _ motion: [WardrobeCatalog.Motion], at moment: MascotMoment, root: simd_float4x4,
    ) -> [simd_float4x4] {
        var turn = nodes.map(\.turn), at = nodes.map(\.at), scale = nodes.map(\.scale)
        for line in motion {
            let value = offset(line, at: moment), node = line.node
            switch Property(rawValue: line.on) {
            case .turnX: turn[node].x += value
            case .turnY: turn[node].y += value
            case .turnZ: turn[node].z += value
            case .moveX: at[node].x += value
            case .moveY: at[node].y += value
            case .moveZ: at[node].z += value
            case .scale: scale[node] *= 1 + value
            case .scaleX: scale[node].x *= 1 + value
            case .scaleY: scale[node].y *= 1 + value
            case .visible: scale[node] *= max(0.0001, value)
            case nil: break
            }
        }
        var world: [simd_float4x4] = []
        world.reserveCapacity(nodes.count)
        for (index, node) in nodes.enumerated() {
            let local = matrix(at: at[index], turn: turn[index], scale: scale[index], yawFirst: node.yxz == true)
            world.append((node.parent < 0 ? root : world[node.parent]) * local)
        }
        return world
    }

    static func matrix(at: SIMD3<Float>, turn: SIMD3<Float>, scale: SIMD3<Float>, yawFirst: Bool = false) -> simd_float4x4 {
        let x = simd_quatf(angle: turn.x, axis: [1, 0, 0]), y = simd_quatf(angle: turn.y, axis: [0, 1, 0]), z = simd_quatf(angle: turn.z, axis: [0, 0, 1])
        var matrix = simd_float4x4(yawFirst ? y * x * z : x * y * z)
        matrix.columns.0 *= scale.x
        matrix.columns.1 *= scale.y
        matrix.columns.2 *= scale.z
        matrix.columns.3 = SIMD4(at, 1)
        return matrix
    }
}
