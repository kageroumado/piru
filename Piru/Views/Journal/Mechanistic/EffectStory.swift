import Foundation

/// The worked example the "How this works" story draws: one reference dose of
/// oral amphetamine (40 mg at 08:00), and the same dose taken again at hour 4.
/// Both runs come directly from the live ``EffectEngine`` and ``SleepHorizon``,
/// so every curve and every number quoted in prose reflects the real implementation.
nonisolated struct EffectStory {
    /// One engine run as the five series the story draws, evenly sampled over ``EffectStory/hours``.
    struct Run: Equatable, Sendable {
        /// Dopamine above its resting level (0 = resting).
        var dopamine: [Double]
        /// Acute hedonic adaptation set-point `Cs` on the same scale.
        var adapted: [Double]
        /// Mood (signed hedonic reward minus opponent-process offset dip).
        var feeling: [Double]
        /// Focus (Arnsten prefrontal cortical activation; declines smoothly without mid-peak rebound).
        var energy: [Double]
        /// Physical Body stimulation (0–100% blend of peripheral autonomic + central LC-NE wakefulness).
        var body: [Double]
        /// Non-tolerizing autonomic wakefulness drive (0…1; powers Sleep Horizon).
        var wakefulness: [Double]
        /// Vesicular dopamine store remaining (1 = full).
        var store: [Double]
        var doseHours: [Double]

        var count: Int {
            dopamine.count
        }

        /// The run `k` of the way from this one to `other`, sample by sample. Keeps this run's dose times.
        func blended(toward other: Run, by k: Double) -> Run {
            func mix(_ a: [Double], _ b: [Double]) -> [Double] {
                zip(a, b).map { $0 + ($1 - $0) * k }
            }
            return Run(
                dopamine: mix(dopamine, other.dopamine),
                adapted: mix(adapted, other.adapted),
                feeling: mix(feeling, other.feeling),
                energy: mix(energy, other.energy),
                body: mix(body, other.body),
                wakefulness: mix(wakefulness, other.wakefulness),
                store: mix(store, other.store),
                doseHours: doseHours,
            )
        }
    }

    /// Top (and signed Feeling floor) of each lane's value axis, shared by both runs so morphing preserves scale.
    struct Scale: Equatable, Sendable {
        let dopamine: Double
        let feeling: Double
        let feelingFloor: Double
        let energy: Double
        let wakefulness: Double
    }

    let single: Run
    let repeated: Run
    let scale: Scale

    /// Sample where Feeling peaks after one dose, and ``climbHours`` later.
    let feelingPeak: Int
    let afterPeak: Int
    /// Sample where Energy peaks after one dose.
    let energyPeak: Int
    /// Sleep Horizon estimates for the single and repeated 08:00 schedules.
    let singleSleep: SleepHorizon.Estimate
    let repeatedSleep: SleepHorizon.Estimate

    /// Hours covered by the worked example canvas.
    static let hours = 18.0
    /// Hour at which the repeated schedule takes a second dose.
    static let repeatHour = 4.0
    /// Offset after Feeling peak used in the clockwise-hysteresis comparison.
    static let climbHours = 2.0
    static let substance = "Amphetamine"
    static let exampleDoseMg = 40.0
    static let sleepProfile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0)

    func hour(at index: Int) -> Double {
        Double(index) / Double(max(1, single.count - 1)) * Self.hours
    }

    private func index(atHour hour: Double) -> Int {
        min(max(0, Int((hour / Self.hours * Double(single.count - 1)).rounded())), single.count - 1)
    }

    // MARK: Figures quoted in story captions

    /// Fractional fall in dopamine from the Feeling peak to `sample` (0…1).
    func dopamineFall(at sample: Int) -> Double {
        guard single.dopamine[feelingPeak] > 1e-9 else { return 0 }
        return max(0, 1 - single.dopamine[sample] / single.dopamine[feelingPeak])
    }

    /// Fractional fall in Feeling from its peak to `sample` (0…1).
    func feelingFall(at sample: Int) -> Double {
        guard single.feeling[feelingPeak] > 1e-9 else { return 0 }
        return max(0, 1 - single.feeling[sample] / single.feeling[feelingPeak])
    }

    /// How much higher dopamine peaks with the second dose (e.g. 0.20 = 20% higher).
    var repeatDopamineRise: Double {
        let base = max(single.dopamine.max() ?? 1, 1e-9)
        return max(0, (repeated.dopamine.max() ?? 0) / base - 1)
    }

    /// Ratio of the second dose's Feeling peak (after `repeatHour + 0.5h`) to the first dose's peak.
    var repeatFeelingRatio: Double {
        let from = index(atHour: Self.repeatHour + 0.5)
        let to = index(atHour: min(Self.hours, Self.repeatHour * 2.5))
        guard from <= to, single.feeling[feelingPeak] > 1e-9 else { return 0 }
        return (repeated.feeling[from ... to].max() ?? 0) / single.feeling[feelingPeak]
    }

    /// Additional hours of sleep delay added by the second dose at hour 4.
    var repeatSleepExtraHours: Double {
        max(0, repeatedSleep.delayHours - singleSleep.delayHours)
    }

    // MARK: Build

    @concurrent
    static func make(params: SubstanceModelParams) async -> EffectStory? {
        build(params: params)
    }

    static func build(params: SubstanceModelParams) -> EffectStory? {
        guard params.refDoseMg > 0 else { return nil }
        func simulate(_ doseHours: [Double]) -> (run: Run, sleep: SleepHorizon.Estimate) {
            let agent = EffectAgent(params: params, doseMg: exampleDoseMg, at: doseHours)
            let fullTimeline = EffectEngine.simulate(
                EffectParams(),
                agents: [agent],
                options: EffectSimulationOptions(tMax: 30.0),
            )
            let sleep = SleepHorizon.compute(timeline: fullTimeline, profile: sleepProfile)
            let lastIdx = fullTimeline.t.lastIndex(where: { $0 <= hours + 1e-6 }) ?? (fullTimeline.t.count - 1)
            func sampled(_ series: [Double], offset: Double = 0) -> [Double] {
                stride(from: 0, through: lastIdx, by: 2).map { series[$0] - offset }
            }
            let run = Run(
                dopamine: sampled(fullTimeline.D, offset: 1),
                adapted: sampled(fullTimeline.adaptedD, offset: 1),
                feeling: sampled(fullTimeline.eu),
                energy: sampled(fullTimeline.drive).map { max(0, $0) },
                body: sampled(fullTimeline.body),
                wakefulness: sampled(fullTimeline.autonomic),
                store: sampled(fullTimeline.store),
                doseHours: doseHours,
            )
            return (run, sleep)
        }

        let singleSim = simulate([0])
        let repeatedSim = simulate([0, repeatHour])
        let single = singleSim.run
        let repeated = repeatedSim.run

        guard single.count > 2, repeated.count == single.count,
              let feelingPeak = single.feeling.indices.max(by: { single.feeling[$0] < single.feeling[$1] }),
              let energyPeak = single.energy.indices.max(by: { single.energy[$0] < single.energy[$1] }),
              single.feeling[feelingPeak] > 0.05,
              single.dopamine[feelingPeak] > 0.05,
              single.energy[energyPeak] > 0.05
        else { return nil }

        let afterPeak = feelingPeak + Int((climbHours / hours * Double(single.count - 1)).rounded())
        guard afterPeak < single.count,
              single.feeling[afterPeak] < single.feeling[feelingPeak]
        else { return nil }

        func top(_ series: KeyPath<Run, [Double]>) -> Double {
            max(single[keyPath: series].max() ?? 0, repeated[keyPath: series].max() ?? 0, 0.0001)
        }

        let minFeeling = min(single.feeling.min() ?? 0, repeated.feeling.min() ?? 0)
        let feelingFloor = minFeeling < -0.02 ? min(-0.22, minFeeling * 1.15) : 0.0

        return EffectStory(
            single: single,
            repeated: repeated,
            scale: Scale(
                dopamine: top(\.dopamine) * 1.06,
                feeling: top(\.feeling) * 1.06,
                feelingFloor: feelingFloor,
                energy: top(\.energy) * 1.06,
                wakefulness: max(top(\.wakefulness) * 1.12, 0.6),
            ),
            feelingPeak: feelingPeak,
            afterPeak: afterPeak,
            energyPeak: energyPeak,
            singleSleep: singleSim.sleep,
            repeatedSleep: repeatedSim.sleep,
        )
    }
}

// MARK: - Steps & lanes

/// Horizontal bands of the story's stage, each on its own value axis.
nonisolated enum EffectStoryLane: CaseIterable {
    case dopamine
    case feeling
    case energy
    case wakefulness
}

/// The v2 story steps, in order. Every step reflects a verified mechanism in ``EffectEngine`` & ``SleepHorizon``.
nonisolated enum EffectStoryStep: Int, CaseIterable, Comparable {
    /// Dopamine rises and stays up for hours.
    case dose
    /// Acute adaptation (`Cs`) chases it.
    case adapts
    /// The positive gap lifts off and lands as Feeling.
    case gap
    /// A marker rides two hours past the Feeling peak: clockwise acute tolerance.
    case climb
    /// Energy / Focus follows a slower cortical clock and declines steadily without dipping.
    case energy
    /// Autonomic wakefulness adapts least of all and sets the Sleep Horizon.
    case sleepTail
    /// Morphs to a repeat dose at hour 4: blunted second Feeling peak, later Sleep Horizon.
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

    var drawSeconds: Double {
        switch self {
        case .gap: 2.2
        case .climb, .again: 1.6
        case .dose, .adapts, .energy, .sleepTail: 1.4
        }
    }

    var holdSeconds: Double {
        switch self {
        case .adapts: 1.4
        case .gap: 1.6
        case .dose: 2.0
        case .energy: 2.4
        case .sleepTail: 2.6
        case .climb: 3.0
        case .again: 0
        }
    }

    var focus: Set<EffectStoryLane> {
        switch self {
        case .dose, .adapts: [.dopamine]
        case .gap, .climb: [.dopamine, .feeling]
        case .energy: [.feeling, .energy]
        case .sleepTail: [.feeling, .wakefulness]
        case .again: Set(EffectStoryLane.allCases)
        }
    }

    static var totalSeconds: Double {
        allCases.reduce(0) { $0 + $1.drawSeconds + $1.holdSeconds }
    }
}

// MARK: - Reveal state

/// Reveal progress (0…1) of each visual element at one instant in one step.
nonisolated struct EffectStoryReveal: Equatable {
    var dopamine = 1.0
    var adapted = 1.0
    var gap = 1.0
    var energy = 1.0
    var wakefulness = 1.0
    /// 0 = still on dopamine lane, 1 = landed as Feeling.
    var feelingFlight = 1.0
    /// Progress of the clockwise-hysteresis marker; `nil` outside `.climb`.
    var climb: Double?
    /// Blend from single dose (0) to repeat dose (1).
    var blend = 0.0
    var lanes = Set(EffectStoryLane.allCases)

    init() {}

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
        energy = part(.energy, p)
        wakefulness = part(.sleepTail, p)
        blend = step == .again ? Self.ease(p) : 0
        lanes = [.dopamine]
        if feelingFlight > 0 { lanes.insert(.feeling) }
        if step >= .energy { lanes.insert(.energy) }
        if step >= .sleepTail { lanes.insert(.wakefulness) }
    }

    static func ease(_ t: Double) -> Double {
        let clamped = min(max(t, 0), 1)
        return clamped < 0.5 ? 4 * clamped * clamped * clamped : 1 - pow(-2 * clamped + 2, 3) / 2
    }
}
