import Foundation
import Testing
@testable import Piru

@MainActor
@Suite("Contextual first-moment discoverability tips (F304)")
struct ContextualTipsTests {
    private func makeStore() throws -> (ContextualTipStore, UserDefaults, String) {
        let suite = "piru.tests.contextual-tips.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: OnboardingState.completedKey)
        let store = ContextualTipStore(defaults: defaults, honorsScreenshotSuppression: false)
        return (store, defaults, suite)
    }

    // MARK: - Row #1: Combination products

    @Test
    func `Combination product tip triggers when 2+ meds share a slot or a pair is co-logged 3+ times`() throws {
        let (store, defaults, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        #expect(!store.shouldShowCombinationProducts(hasExistingCombination: false, sameSlotMedCount: 1, coLoggedPairCount: 2))
        #expect(store.shouldShowCombinationProducts(hasExistingCombination: false, sameSlotMedCount: 2))
        #expect(store.shouldShowCombinationProducts(hasExistingCombination: false, sameSlotMedCount: 0, coLoggedPairCount: 3))
        #expect(!store.shouldShowCombinationProducts(hasExistingCombination: true, sameSlotMedCount: 3))

        #expect(ContextualTipRules.maxSameSlotMedCount(reminderSlotsPerMed: [[480], [480, 1_200], [1_200]]) == 2)
        #expect(ContextualTipRules.maxSameSlotMedCount(reminderSlotsPerMed: [[480], [540]]) == 1)

        // Gated behind onboarding completion.
        defaults.set(false, forKey: OnboardingState.completedKey)
        #expect(!store.shouldShowCombinationProducts(hasExistingCombination: false, sameSlotMedCount: 3))
    }

    // MARK: - Row #2: Custom substances

    @Test
    func `Custom substances tip triggers on first custom substance or empty search and stays dismissed`() throws {
        let (store, _, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        #expect(!store.shouldShowCustomSubstances(customCount: 0, emptySearchQueryLength: 1))
        #expect(store.shouldShowCustomSubstances(customCount: 1))
        #expect(store.shouldShowCustomSubstances(customCount: 0, emptySearchQueryLength: 2))

        store.dismiss(.customSubstances)
        #expect(!store.shouldShowCustomSubstances(customCount: 1))
    }

    // MARK: - Row #3: Tolerance recovery chart

    @Test
    func `Tolerance recovery tip triggers after 3 distinct logged days and retires once visited`() throws {
        let (store, _, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let base = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9)))
        let twoDays = [base, base.addingTimeInterval(3_600), base.addingTimeInterval(86_400)]
        let threeDays = twoDays + [base.addingTimeInterval(2 * 86_400)]

        #expect(ContextualTipRules.distinctCalendarDays(of: twoDays, calendar: calendar) == 2)
        #expect(ContextualTipRules.distinctCalendarDays(of: threeDays, calendar: calendar) == 3)

        #expect(!store.shouldShowToleranceRecovery(distinctDaysLogged: 2))
        #expect(store.shouldShowToleranceRecovery(distinctDaysLogged: 3))

        store.markToleranceVisited()
        #expect(store.hasVisitedTolerance)
        #expect(!store.shouldShowToleranceRecovery(distinctDaysLogged: 10))
    }

    // MARK: - Row #4: Official site & Android/Mac download link

    @Test
    func `Other platforms tip triggers before a second device is synced`() throws {
        let (store, _, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        #expect(store.shouldShowOtherPlatformsLink(hasSyncedOtherDevice: false))
        #expect(!store.shouldShowOtherPlatformsLink(hasSyncedOtherDevice: true))
    }

    // MARK: - Row #5: Body load (PK) curves on timeline

    @Test
    func `Timeline curves tip triggers on Timeline with entries while curves or axis are off`() throws {
        let (store, _, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        #expect(!store.shouldShowTimelineCurves(isTimelineGrouping: false, hasEntries: true, pkCurvesEnabled: false, showsAxis: true))
        #expect(!store.shouldShowTimelineCurves(isTimelineGrouping: true, hasEntries: false, pkCurvesEnabled: false, showsAxis: true))
        #expect(!store.shouldShowTimelineCurves(isTimelineGrouping: true, hasEntries: true, pkCurvesEnabled: true, showsAxis: true))
        #expect(store.shouldShowTimelineCurves(isTimelineGrouping: true, hasEntries: true, pkCurvesEnabled: false, showsAxis: true))
        #expect(store.shouldShowTimelineCurves(isTimelineGrouping: true, hasEntries: true, pkCurvesEnabled: true, showsAxis: false))
    }

    // MARK: - Persistence & Reset

    @Test
    func `Tip dismissals persist across fresh ContextualTipStore instances and clear on resetAll`() throws {
        let (store, defaults, suite) = try makeStore()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        store.dismiss(.timelineCurves)
        store.markToleranceVisited()

        let reloaded = ContextualTipStore(defaults: defaults, honorsScreenshotSuppression: false)
        #expect(reloaded.isDismissed(.timelineCurves))
        #expect(reloaded.isDismissed(.toleranceRecovery))
        #expect(reloaded.hasVisitedTolerance)
        #expect(!reloaded.isDismissed(.combinationProducts))

        reloaded.resetAll()
        #expect(reloaded.dismissed.isEmpty)
        #expect(!reloaded.hasVisitedTolerance)
        #expect(reloaded.shouldShowTimelineCurves(isTimelineGrouping: true, hasEntries: true, pkCurvesEnabled: false, showsAxis: true))
    }
}
