import Testing
@testable import Piru

@Suite("OnboardingStep")
struct OnboardingStepTests {
    @Test
    func `With Health available, depth leads to the Health step`() {
        let flow = OnboardingStep.flow(healthAvailable: true, syncAvailable: false)
        #expect(OnboardingStep.depth.next(in: flow) == .health)
        #expect(OnboardingStep.health.next(in: flow) == .reminders)
        #expect(OnboardingStep.progressSteps(in: flow).contains(.health))
    }

    @Test
    func `Without Health, depth leads straight to reminders`() {
        let flow = OnboardingStep.flow(healthAvailable: false, syncAvailable: false)
        #expect(!flow.contains(.health))
        #expect(OnboardingStep.depth.next(in: flow) == .reminders)
        #expect(OnboardingStep.progressSteps(in: flow)
            == [.privacy, .tour, .depth, .reminders, .importData, .skins])
    }

    @Test
    func `With sync available, reminders lead to sync and sync to import`() {
        let flow = OnboardingStep.flow(healthAvailable: true, syncAvailable: true)
        #expect(OnboardingStep.reminders.next(in: flow) == .sync)
        #expect(OnboardingStep.sync.next(in: flow) == .importData)
        #expect(OnboardingStep.progressSteps(in: flow).contains(.sync))
    }

    @Test
    func `Without sync, reminders lead straight to import`() {
        let flow = OnboardingStep.flow(healthAvailable: true, syncAvailable: false)
        #expect(!flow.contains(.sync))
        #expect(OnboardingStep.reminders.next(in: flow) == .importData)
    }

    @Test(arguments: [true, false], [true, false])
    func `The flow runs from welcome to done`(healthAvailable: Bool, syncAvailable: Bool) {
        let flow = OnboardingStep.flow(healthAvailable: healthAvailable, syncAvailable: syncAvailable)
        #expect(flow.first == .welcome)
        #expect(flow.last == .done)
        #expect(OnboardingStep.done.next(in: flow) == nil)
    }
}
