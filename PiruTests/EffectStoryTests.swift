import Foundation
import Testing
@testable import Piru

/// The "How this works" story: its example builds from the bundled database,
/// every sentence's claim holds on that example, and each step reveals the
/// parts it should.
@Suite("EffectStory")
@MainActor
struct EffectStoryTests {
    private func example() async throws -> EffectStory {
        // The lookup the player makes.
        await SubstanceStore.shared.ensureAllLoaded()
        let name = EffectStory.substance
        let pharmacology = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])
        let params = try #require(SubstanceModelDatabase.params(name: name, pharmacology: pharmacology[name]))
        return try #require(EffectStory.build(params: params))
    }

    private func sample(_ story: EffectStory, hour: Double) -> Int {
        min(max(0, Int((hour / EffectStory.hours * Double(story.single.count - 1)).rounded())), story.single.count - 1)
    }

    @Test
    func `The example builds from the bundled amphetamine row, both runs on one time base`() async throws {
        let story = try await example()
        #expect(story.single.count == story.repeated.count)
        #expect(story.single.doseHours == [0])
        #expect(story.repeated.doseHours == [0, EffectStory.repeatHour])
        #expect(story.afterPeak > story.feelingPeak)
        #expect(abs(story.hour(at: story.afterPeak) - story.hour(at: story.feelingPeak) - EffectStory.climbHours) < 0.05)
    }

    @Test
    func `Dopamine stays up for hours and its adapted level follows`() async throws {
        let story = try await example()
        let run = story.single
        let peak = try #require(run.dopamine.max())
        #expect(run.dopamine[sample(story, hour: 12)] > 0.5 * peak)
        #expect(run.adapted[sample(story, hour: 6)] > 0.4 * run.dopamine[sample(story, hour: 6)])
    }

    @Test
    func `Feeling peaks where the gap is widest and falls faster than dopamine after it`() async throws {
        let story = try await example()
        let run = story.single
        let gap = zip(run.dopamine, run.adapted).map { $0 - $1 }
        let widest = try #require(gap.indices.max { gap[$0] < gap[$1] })
        #expect(abs(story.hour(at: widest) - story.hour(at: story.feelingPeak)) < 1)
        #expect(story.dopamineFall(at: story.afterPeak) > 0)
        #expect(story.feelingFall(at: story.afterPeak) > story.dopamineFall(at: story.afterPeak) + 0.1)
    }

    @Test
    func `The stores drain in the first hours, refill over hours, and the weight peaks while they are lowest`() async throws {
        let story = try await example()
        let run = story.single
        let lowest = try #require(run.store.indices.min { run.store[$0] < run.store[$1] })
        #expect(run.store[lowest] < 0.9)
        #expect(story.hour(at: lowest) < 8)
        #expect(run.store[sample(story, hour: story.hour(at: lowest) + 1)] < 0.95)
        #expect(run.store[run.count - 1] > run.store[lowest] + 0.1)
        #expect(abs(story.hour(at: story.weightPeak) - story.hour(at: lowest)) < 1.5)
    }

    @Test
    func `Energy comes first, dips while the stores are low, and outlasts the good feeling`() async throws {
        let story = try await example()
        let run = story.single
        let energyPeak = try #require(run.energy.indices.max { run.energy[$0] < run.energy[$1] })
        let lowest = try #require(run.store.indices.min { run.store[$0] < run.store[$1] })
        #expect(energyPeak < story.feelingPeak)
        #expect(run.energy[lowest] < run.energy[sample(story, hour: story.hour(at: lowest) + 4)])
        let late = sample(story, hour: 12)
        #expect(run.energy[late] / run.energy[energyPeak] > run.feeling[late] / run.feeling[story.feelingPeak])
    }

    @Test
    func `The same dose again lifts dopamine higher and makes the weight heavier`() async throws {
        let story = try await example()
        #expect(story.repeatDopamineRise > 0.05)
        #expect(story.repeatWeightRatio > 1.2)
    }

    @Test
    func `Each sentence quotes the figures of the example it is drawn over`() async throws {
        let story = try await example()
        for step in EffectStoryStep.allCases {
            #expect(!step.sentence(for: story).isEmpty)
        }
        let percent = { (fraction: Double) in fraction.formatted(.percent.precision(.fractionLength(0))) }
        let climb = EffectStoryStep.climb.sentence(for: story)
        #expect(climb.contains(percent(story.dopamineFall(at: story.afterPeak))))
        #expect(climb.contains(percent(story.feelingFall(at: story.afterPeak))))
        let again = EffectStoryStep.again.sentence(for: story)
        #expect(again.contains(percent(story.repeatDopamineRise)))
        #expect(again.contains(story.repeatWeightRatio.formatted(.number.precision(.fractionLength(1)))))
        // The sentence says how the second peak compares only when it differs by a tenth or more.
        let ratio = story.repeatFeelingRatio
        #expect(again.contains(percent(abs(ratio - 1))) == (abs(ratio - 1) > 0.1))
    }

    @Test
    func `A blend runs from one run to the other`() async throws {
        let story = try await example()
        func apart(_ a: [Double], _ b: [Double]) -> Double {
            zip(a, b).map { abs($0 - $1) }.max() ?? .infinity
        }
        #expect(apart(story.single.blended(toward: story.repeated, by: 0).dopamine, story.single.dopamine) < 1e-9)
        #expect(apart(story.single.blended(toward: story.repeated, by: 1).weight, story.repeated.weight) < 1e-9)
        let half = story.single.blended(toward: story.repeated, by: 0.5)
        #expect(apart(half.store, zip(story.single.store, story.repeated.store).map { ($0 + $1) / 2 }) < 1e-9)
        #expect(half.doseHours == story.single.doseHours)
    }

    @Test
    func `Each step draws its own part, keeps the earlier ones and leaves the later ones blank`() {
        #expect(EffectStoryReveal(step: nil, progress: 0) == EffectStoryReveal())

        let dose = EffectStoryReveal(step: .dose, progress: 0.5)
        #expect(dose.dopamine == 0.5)
        #expect(dose.adapted == 0)
        #expect(dose.lanes == [.dopamine])

        let adapts = EffectStoryReveal(step: .adapts, progress: 0.25)
        #expect(adapts.dopamine == 1)
        #expect(adapts.adapted == 0.25)
        #expect(adapts.gap == 0)

        let lifting = EffectStoryReveal(step: .gap, progress: 0.4)
        #expect(lifting.gap > 0.8)
        #expect(lifting.feelingFlight == 0)
        #expect(!lifting.lanes.contains(.feeling))
        let landed = EffectStoryReveal(step: .gap, progress: 1)
        #expect(landed.feelingFlight == 1)
        #expect(landed.lanes == [.dopamine, .feeling])

        let climb = EffectStoryReveal(step: .climb, progress: 1)
        #expect(climb.climb == 1)
        #expect(EffectStoryReveal(step: .stores, progress: 0).climb == nil)

        let stores = EffectStoryReveal(step: .stores, progress: 0.5)
        #expect(stores.storeFill == 0.5)
        #expect(stores.emptied == 0)
        #expect(stores.lanes == [.dopamine, .feeling, .stores])

        let weight = EffectStoryReveal(step: .weight, progress: 0.2)
        #expect(weight.storeFill == 1)
        #expect(weight.emptied == 0.5)
        #expect(weight.weightFlight == 0)
        #expect(weight.energy == 0)

        let energy = EffectStoryReveal(step: .energy, progress: 0.5)
        #expect(energy.energy == 0.5)
        #expect(energy.weightFlight == 1)
        #expect(energy.lanes == Set(EffectStoryLane.allCases))

        let again = EffectStoryReveal(step: .again, progress: 1)
        #expect(again.blend == 1)
        #expect(again.lanes == Set(EffectStoryLane.allCases))
        #expect(EffectStoryReveal(step: .energy, progress: 1).blend == 0)
    }

    @Test
    func `The player steps forward and back, and Play carries on from where it stands`() {
        let player = EffectStoryPlayer()
        #expect(player.step == nil)
        player.back(animated: false)
        #expect(player.step == nil)

        player.next(animated: false)
        #expect(player.step == .dose)
        #expect(player.drawingSince == nil)
        #expect(!player.isPlaying)
        player.next(animated: true)
        #expect(player.step == .adapts)
        #expect(player.drawingSince != nil)
        #expect(player.previousFocus == EffectStoryStep.dose.focus)
        player.back(animated: false)
        #expect(player.step == .dose)

        // A fully drawn step hands straight over to the next one.
        player.play(animated: false)
        #expect(player.isPlaying)
        #expect(player.step == .adapts)
        player.pause()
        #expect(!player.isPlaying)
        #expect(player.step == .adapts)

        // A step still drawing keeps drawing; only the run restarts.
        player.next(animated: true)
        let run = player.runID
        player.play(animated: true)
        #expect(player.step == .gap)
        #expect(player.runID == run + 1)

        while let step = player.step, step.next != nil {
            player.next(animated: false)
        }
        #expect(player.step == .again)
        player.play(animated: false)
        #expect(player.step == .dose)
        player.back(animated: false)
        #expect(player.step == nil)
        player.play(animated: false)
        #expect(player.step == .dose)
    }

    @Test
    func `A run that wakes after a newer step began leaves that step alone`() async {
        let player = EffectStoryPlayer()
        player.next(animated: true)
        let stale = Task { await player.run(animated: true) }
        await Task.yield()
        player.next(animated: true)
        await stale.value
        #expect(player.step == .adapts)
        #expect(player.drawingSince != nil)
    }

    @Test
    func `The story plays in about half a minute`() {
        #expect((20 ... 35).contains(EffectStoryStep.totalSeconds))
        #expect(EffectStoryStep.allCases.last?.holdSeconds == 0)
    }
}
