import Foundation
import Testing
@testable import Piru

/// Mechanism-to-explanation contract tests for "How this works" (`EffectStory`).
/// Every sentence the UI shows must remain true on the live `EffectEngine` and `SleepHorizon` output.
@Suite("EffectStory")
nonisolated struct EffectStoryTests {
    private func example() async throws -> EffectStory {
        await SubstanceStore.shared.ensureAllLoaded()
        let name = EffectStory.substance
        let pharmacology = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])
        let params = try #require(SubstanceModelDatabase.params(name: name, pharmacology: pharmacology[name]))
        return try #require(await EffectStory.make(params: params))
    }

    private func sample(_ story: EffectStory, hour: Double) -> Int {
        min(max(0, Int((hour / EffectStory.hours * Double(story.single.count - 1)).rounded())), story.single.count - 1)
    }

    @Test
    func `The worked example builds from the bundled amphetamine row on one shared time base`() async throws {
        let story = try await example()
        #expect(story.single.count == story.repeated.count)
        #expect(story.single.doseHours == [0])
        #expect(story.repeated.doseHours == [0, EffectStory.repeatHour])
        #expect(story.afterPeak > story.feelingPeak)
        #expect(abs(story.hour(at: story.afterPeak) - story.hour(at: story.feelingPeak) - EffectStory.climbHours) < 0.08)
    }

    @Test
    func `Contract — Dopamine stays elevated for hours while adaptation follows`() async throws {
        let story = try await example()
        let run = story.single
        let peak = try #require(run.dopamine.max())
        #expect(run.dopamine[sample(story, hour: 10)] > 0.45 * peak)
        #expect(run.adapted[sample(story, hour: 6)] > 0.45 * run.dopamine[sample(story, hour: 6)])
    }

    @Test
    func `Contract — Feeling peaks on the rise, drops faster than dopamine (clockwise acute tolerance), and dips modestly below baseline during offset`() async throws {
        let story = try await example()
        #expect(story.feelingFall(at: story.afterPeak) > story.dopamineFall(at: story.afterPeak) + 0.15)
        // Single 40 mg d-amphetamine dips modestly below baseline in the evening before recovering.
        let minFeeling = try #require(story.single.feeling.min())
        #expect(minFeeling < -0.05 && minFeeling > -0.25)
    }

    @Test
    func `Contract — Energy declines steadily without a mid-peak dip and outlasts Feeling`() async throws {
        let story = try await example()
        let run = story.single
        var minSoFar = run.energy[story.energyPeak]
        var rebound = 0.0
        for i in story.energyPeak ..< run.count {
            minSoFar = min(minSoFar, run.energy[i])
            rebound = max(rebound, run.energy[i] - minSoFar)
        }
        #expect(rebound < 0.05)

        let late = sample(story, hour: 10)
        #expect(run.energy[late] / run.energy[story.energyPeak] > run.feeling[late] / run.feeling[story.feelingPeak])
    }

    @Test
    func `Contract — Wakefulness outlasts Feeling and delays Sleep Horizon`() async throws {
        let story = try await example()
        #expect(story.singleSleep.delayHours >= 2.0)
        #expect(story.singleSleep.dissociationTailHours >= 3.0)
        // Single 40 mg dose leaves vesicular stores mostly full (Boileau 2010).
        #expect((story.single.store.min() ?? 0) >= 0.88)
    }

    @Test
    func `Contract — Repeat dose at hour 4 lifts dopamine higher, blunts second Feeling peak, and shifts sleep later`() async throws {
        let story = try await example()
        #expect(story.repeatDopamineRise > 0.05)
        #expect(story.repeatFeelingRatio < 0.95)
        #expect(story.repeatSleepExtraHours >= 1.0)
    }

    @Test
    @MainActor
    func `Each story sentence quotes live figures computed from the example`() async throws {
        let story = try await example()
        for step in EffectStoryStep.allCases {
            #expect(!step.sentence(for: story).isEmpty)
        }
        let percent = { (fraction: Double) in fraction.formatted(.percent.precision(.fractionLength(0))) }
        let climb = EffectStoryStep.climb.sentence(for: story)
        #expect(climb.contains(percent(story.dopamineFall(at: story.afterPeak))))
        #expect(climb.contains(percent(story.feelingFall(at: story.afterPeak))))

        let sleepLine = EffectStoryStep.sleepTail.sentence(for: story)
        #expect(sleepLine.contains(DosePK.shortDuration(minutes: story.singleSleep.dissociationTailHours * 60)))

        let again = EffectStoryStep.again.sentence(for: story)
        #expect(again.contains(percent(story.repeatDopamineRise)))
        #expect(again.contains(DosePK.shortDuration(minutes: story.repeatSleepExtraHours * 60)))
    }

    @Test
    func `A blend interpolates smoothly between single and repeated runs`() async throws {
        let story = try await example()
        func apart(_ a: [Double], _ b: [Double]) -> Double {
            zip(a, b).map { abs($0 - $1) }.max() ?? .infinity
        }
        #expect(apart(story.single.blended(toward: story.repeated, by: 0).dopamine, story.single.dopamine) < 1e-9)
        #expect(apart(story.single.blended(toward: story.repeated, by: 1).wakefulness, story.repeated.wakefulness) < 1e-9)
        let half = story.single.blended(toward: story.repeated, by: 0.5)
        #expect(apart(half.energy, zip(story.single.energy, story.repeated.energy).map { ($0 + $1) / 2 }) < 1e-9)
        #expect(half.doseHours == story.single.doseHours)
    }

    @Test
    func `Each reveal step draws its own lane without exposing future lanes`() {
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
        #expect(EffectStoryReveal(step: .energy, progress: 0).climb == nil)

        let energy = EffectStoryReveal(step: .energy, progress: 0.5)
        #expect(energy.energy == 0.5)
        #expect(energy.wakefulness == 0)
        #expect(energy.lanes == [.dopamine, .feeling, .energy])

        let wake = EffectStoryReveal(step: .sleepTail, progress: 0.5)
        #expect(wake.energy == 1)
        #expect(wake.wakefulness == 0.5)
        #expect(wake.lanes == Set(EffectStoryLane.allCases))

        let again = EffectStoryReveal(step: .again, progress: 1)
        #expect(again.blend == 1)
        #expect(EffectStoryReveal(step: .sleepTail, progress: 1).blend == 0)
    }

    @Test
    @MainActor
    func `The player steps forward and back, and Play continues cleanly`() {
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
        player.play(animated: false)
        #expect(player.isPlaying)
        #expect(player.step == .adapts)
        player.pause()
        #expect(!player.isPlaying)

        while let step = player.step, step.next != nil {
            player.next(animated: false)
        }
        #expect(player.step == .again)
        player.play(animated: false)
        #expect(player.step == .dose)
    }

    @Test
    func `The story plays in about half a minute and ends with zero trailing hold`() {
        #expect((18 ... 32).contains(EffectStoryStep.totalSeconds))
        #expect(EffectStoryStep.allCases.last?.holdSeconds == 0)
    }
}
