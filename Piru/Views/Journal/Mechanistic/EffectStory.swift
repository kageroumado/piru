import Foundation

/// The worked example the "How this works" story draws: one reference dose of
/// amphetamine by mouth, and the same dose taken again ``repeatHour`` hours in.
/// Both are ``EffectEngine`` runs, reduced to the series the story draws and
/// the figures its sentences quote.
nonisolated struct EffectStory {
    /// One engine run as the six series the story draws, evenly sampled over
    /// ``EffectStory/hours``.
    struct Run {
        /// Dopamine above its resting level (0 = resting).
        var dopamine: [Double]
        /// The level dopamine has adapted to, on the same scale.
        var adapted: [Double]
        var feeling: [Double]
        /// The engine's depletion pressure (``EffectTimeline/anx``).
        var weight: [Double]
        var energy: [Double]
        /// How full the vesicle store is (1 = full).
        var store: [Double]
        var doseHours: [Double]

        var count: Int {
            dopamine.count
        }

        /// The run `k` of the way from this one to `other`, sample by sample. It keeps this run's doses.
        func blended(toward other: Run, by k: Double) -> Run {
            func mix(_ a: [Double], _ b: [Double]) -> [Double] {
                zip(a, b).map { $0 + ($1 - $0) * k }
            }
            return Run(
                dopamine: mix(dopamine, other.dopamine),
                adapted: mix(adapted, other.adapted),
                feeling: mix(feeling, other.feeling),
                weight: mix(weight, other.weight),
                energy: mix(energy, other.energy),
                store: mix(store, other.store),
                doseHours: doseHours,
            )
        }
    }

    /// The top of each lane's value axis, shared by both runs so the picture
    /// keeps its scale while one morphs into the other.
    struct Scale {
        let dopamine: Double
        let feeling: Double
        let weight: Double
        let energy: Double
    }

    let single: Run
    let repeated: Run
    let scale: Scale

    /// The sample where Feeling peaks after one dose, and the one ``climbHours`` later.
    let feelingPeak: Int
    let afterPeak: Int
    /// The sample where the weight peaks after one dose.
    let weightPeak: Int

    /// The hours the example covers.
    static let hours = 16.0
    /// When the second run takes its second dose.
    static let repeatHour = 4.0
    /// How long after the Feeling peak the story compares the two curves.
    /// The sentence for ``EffectStoryStep/climb`` says "two hours".
    static let climbHours = 2.0
    static let substance = "Amphetamine"

    func hour(at index: Int) -> Double {
        Double(index) / Double(max(1, single.count - 1)) * Self.hours
    }

    private func index(atHour hour: Double) -> Int {
        min(max(0, Int((hour / Self.hours * Double(single.count - 1)).rounded())), single.count - 1)
    }

    // MARK: Figures the sentences quote

    /// How far dopamine has fallen from its value at the Feeling peak, `sample` later (0…1).
    func dopamineFall(at sample: Int) -> Double {
        1 - single.dopamine[sample] / single.dopamine[feelingPeak]
    }

    /// How far Feeling has fallen from its peak at `sample` (0…1).
    func feelingFall(at sample: Int) -> Double {
        1 - single.feeling[sample] / single.feeling[feelingPeak]
    }

    /// How much higher dopamine peaks with the second dose (0.2 = 20% higher).
    var repeatDopamineRise: Double {
        (repeated.dopamine.max() ?? 0) / (single.dopamine.max() ?? 1) - 1
    }

    /// The second dose's Feeling peak over the first dose's. The window
    /// opens half an hour after the second dose, past the first one's tail.
    var repeatFeelingRatio: Double {
        let from = index(atHour: Self.repeatHour + 0.5), to = index(atHour: Self.repeatHour * 2)
        return (repeated.feeling[from ... to].max() ?? 0) / single.feeling[feelingPeak]
    }

    /// The weight's peak with the second dose over its peak with one.
    var repeatWeightRatio: Double {
        (repeated.weight.max() ?? 0) / single.weight[weightPeak]
    }

    // MARK: Build

    /// Runs the engine for both schedules. `nil` when the example lacks a
    /// part of the story: a Feeling peak, a weight, or a store that empties.
    @concurrent
    static func make(params: SubstanceModelParams) async -> EffectStory? {
        build(params: params)
    }

    static func build(params: SubstanceModelParams) -> EffectStory? {
        guard params.refDoseMg > 0 else { return nil }
        func run(_ doseHours: [Double]) -> Run {
            let agent = EffectAgent(params: params, doses: doseHours.map { (t: $0, amt: 1) })
            let timeline = EffectEngine.simulate(EffectParams(), agents: [agent], tMax: hours)
            func sampled(_ series: [Double], offset: Double = 0) -> [Double] {
                stride(from: 0, to: series.count, by: 2).map { series[$0] - offset }
            }
            return Run(
                dopamine: sampled(timeline.D, offset: 1),
                adapted: sampled(timeline.adaptedD, offset: 1),
                feeling: sampled(timeline.eu).map { max(0, $0) },
                weight: sampled(timeline.anx).map { max(0, $0) },
                energy: sampled(timeline.drive),
                store: sampled(timeline.store),
                doseHours: doseHours,
            )
        }
        let single = run([0]), repeated = run([0, repeatHour])
        guard single.count > 2, repeated.count == single.count,
              let feelingPeak = single.feeling.indices.max(by: { single.feeling[$0] < single.feeling[$1] }),
              let weightPeak = single.weight.indices.max(by: { single.weight[$0] < single.weight[$1] }),
              single.feeling[feelingPeak] > 0.05, single.weight[weightPeak] > 0.05,
              single.dopamine[feelingPeak] > 0.05, (single.store.min() ?? 1) < 0.98
        else { return nil }
        let afterPeak = feelingPeak + Int((climbHours / hours * Double(single.count - 1)).rounded())
        // The climb sentence says both have fallen by then.
        guard afterPeak < single.count, single.dopamine[afterPeak] < single.dopamine[feelingPeak],
              single.feeling[afterPeak] < single.feeling[feelingPeak]
        else { return nil }
        func top(_ series: KeyPath<Run, [Double]>) -> Double {
            max(single[keyPath: series].max() ?? 0, repeated[keyPath: series].max() ?? 0, 0.0001)
        }
        return EffectStory(
            single: single,
            repeated: repeated,
            scale: Scale(dopamine: top(\.dopamine) * 1.06, feeling: top(\.feeling) * 1.06, weight: top(\.weight) * 1.06, energy: top(\.energy) * 1.06),
            feelingPeak: feelingPeak,
            afterPeak: afterPeak,
            weightPeak: weightPeak,
        )
    }
}

// MARK: - Steps

/// A horizontal band of the story's picture, each with its own value axis.
nonisolated enum EffectStoryLane: CaseIterable {
    case dopamine
    case feeling
    case stores
    case energy
}

/// The story's steps, in the order they play. Each draws one thing.
nonisolated enum EffectStoryStep: Int, CaseIterable, Comparable {
    /// Dopamine rises.
    case dose
    /// The adapted level chases it.
    case adapts
    /// The gap between them lifts off and lands as Feeling.
    case gap
    /// A marker rides past the Feeling peak; both curves report their fall.
    case climb
    /// The store drains and refills.
    case stores
    /// The emptied part of the store lands under Feeling as the weight.
    case weight
    /// Energy rises, sags and holds.
    case energy
    /// The picture morphs to the same dose taken again.
    case again

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var next: EffectStoryStep? {
        EffectStoryStep(rawValue: rawValue + 1)
    }

    var previous: EffectStoryStep? {
        EffectStoryStep(rawValue: rawValue - 1)
    }

    /// How long the step takes to draw.
    var drawSeconds: Double {
        switch self {
        case .gap, .weight: 2.2
        case .climb, .again: 1.6
        case .dose, .adapts, .stores, .energy: 1.4
        }
    }

    /// How long the finished step stays up before the next one plays: the
    /// time its sentence takes to read.
    var holdSeconds: Double {
        switch self {
        case .adapts: 1.2
        case .gap: 1.4
        case .dose, .stores: 2
        case .weight: 2.2
        case .energy: 2.6
        case .climb: 3.2
        case .again: 0
        }
    }

    /// The lanes the step is about; the others fade back.
    var focus: Set<EffectStoryLane> {
        switch self {
        case .dose, .adapts: [.dopamine]
        case .gap, .climb: [.dopamine, .feeling]
        case .stores: [.dopamine, .stores]
        case .weight: [.stores, .feeling]
        case .energy: [.stores, .energy]
        case .again: Set(EffectStoryLane.allCases)
        }
    }

    /// The whole story played through, in seconds.
    static var totalSeconds: Double {
        allCases.reduce(0) { $0 + $1.drawSeconds + $1.holdSeconds }
    }
}

// MARK: - Reveal

/// How much of each part of the picture is drawn at one moment of one step.
/// Every value runs 0…1; a part an earlier step drew is 1, a later step's 0.
nonisolated struct EffectStoryReveal: Equatable {
    /// How far along the time axis each curve has been drawn.
    var dopamine = 1.0
    var adapted = 1.0
    var gap = 1.0
    var storeFill = 1.0
    var emptied = 1.0
    var energy = 1.0
    /// How far the gap has traveled from the dopamine lane to its place as
    /// Feeling: 0 has not left, 1 has landed.
    var feelingFlight = 1.0
    /// How far the store's emptied part has traveled to its place as the weight.
    var weightFlight = 1.0
    /// How far the climb marker has ridden past the Feeling peak; `nil`
    /// outside ``EffectStoryStep/climb``.
    var climb: Double?
    /// How far the picture has morphed from one dose to the repeated dose.
    var blend = 0.0
    /// The lanes that have been introduced.
    var lanes = Set(EffectStoryLane.allCases)

    /// The finished picture of one dose.
    init() {}

    /// The picture `progress` (0…1) of the way through drawing `step`; a
    /// `nil` step is the finished picture.
    init(step: EffectStoryStep?, progress: Double) {
        guard let step else { return }
        let p = min(max(progress, 0), 1)
        func part(_ own: EffectStoryStep, _ value: Double) -> Double {
            step > own ? 1 : step == own ? min(max(value, 0), 1) : 0
        }
        dopamine = part(.dose, p)
        adapted = part(.adapts, p)
        gap = part(.gap, p / 0.45)
        feelingFlight = part(.gap, Self.ease((p - 0.5) / 0.5))
        climb = step == .climb ? Self.ease(p) : nil
        storeFill = part(.stores, p)
        emptied = part(.weight, p / 0.4)
        weightFlight = part(.weight, Self.ease((p - 0.5) / 0.5))
        energy = part(.energy, p)
        blend = step == .again ? Self.ease(p) : 0
        lanes = [.dopamine]
        if feelingFlight > 0 { lanes.insert(.feeling) }
        if step >= .stores { lanes.insert(.stores) }
        if step >= .energy { lanes.insert(.energy) }
    }

    /// Cubic ease in and out over 0…1.
    static func ease(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
