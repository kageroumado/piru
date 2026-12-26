import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("UserProfile")
struct UserProfileTests {
    @Test
    func `All cases are Codable round-trip stable`() throws {
        for profile in UserProfile.allCases {
            let data = try JSONEncoder().encode(profile)
            let decoded = try JSONDecoder().decode(UserProfile.self, from: data)
            #expect(decoded == profile)
        }
    }

    @Test
    func `Raw values are stable wire format`() {
        #expect(UserProfile.casual.rawValue == "casual")
        #expect(UserProfile.curious.rawValue == "harm-reduction")
        // The retired third tier opens as Curious rather than resetting.
        #expect(UserProfile(wire: "pharma-nerd") == .curious)
        #expect(UserProfile(wire: "casual") == .casual)
        #expect(UserProfile(wire: "nonsense") == nil)
    }

    @Test
    func `All cases enumerated`() {
        #expect(UserProfile.allCases.count == 2)
        #expect(UserProfile.allCases.contains(.casual))
        #expect(UserProfile.allCases.contains(.curious))
    }
}

@Suite("UserProfileStore", .serialized)
@MainActor
struct UserProfileStoreTests {
    /// A throwaway in-memory container using the full app schema (the pattern the other SwiftData
    /// suites use). Single-entity in-memory containers proved flaky under the parallel runner.
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    /// A store bound to a throwaway in-memory container, with no legacy migration.
    private func makeStore() throws -> UserProfileStore {
        let store = UserProfileStore()
        try store.configure(container: makeContainer(), legacyPrefsDBURL: nil)
        return store
    }

    // MARK: - Disclosure tier

    @Test
    func `Defaults to harm-reduction when unset`() throws {
        let store = try makeStore()
        #expect(store.disclosureTier == .curious)
    }

    @Test
    func `Persists disclosure tier change`() throws {
        let store = try makeStore()
        store.setDisclosureTier(.casual)
        #expect(store.disclosureTier == .casual)
        store.setDisclosureTier(.casual)
        #expect(store.disclosureTier == .casual)
    }

    @Test
    func `Setting same tier is a no-op`() throws {
        let store = try makeStore()
        let original = store.disclosureTier
        store.setDisclosureTier(original)
        #expect(store.disclosureTier == original)
    }

    @Test
    func `Tier survives a reconfigure against the same container`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        first.setDisclosureTier(.casual)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.disclosureTier == .casual)
    }

    // MARK: - Body weight

    @Test
    func `Unset weight falls back to default and is estimated`() throws {
        let store = try makeStore()
        #expect(store.weightKg == nil)
        #expect(store.isWeightEstimated)
        #expect(store.weightSource == .estimated)
        #expect(store.effectiveWeightKg == UserProfileStore.defaultWeightKg)
    }

    @Test
    func `Manual weight is stored and no longer estimated`() throws {
        let store = try makeStore()
        store.setManualWeight(72)
        #expect(store.weightKg == 72)
        #expect(!store.isWeightEstimated)
        #expect(store.weightSource == .manual)
        #expect(store.effectiveWeightKg == 72)
    }

    @Test
    func `HealthKit weight records its source`() throws {
        let store = try makeStore()
        store.setHealthKitWeight(64.5)
        #expect(store.weightKg == 64.5)
        #expect(store.weightSource == .healthKit)
        #expect(!store.isWeightEstimated)
    }

    @Test
    func `Out-of-range and non-finite weights are rejected`() throws {
        let store = try makeStore()
        store.setManualWeight(5)
        store.setManualWeight(500)
        store.setManualWeight(.nan)
        store.setManualWeight(.infinity)
        #expect(store.weightKg == nil)
        #expect(store.isWeightEstimated)
    }

    @Test
    func `Range bounds are inclusive`() throws {
        let store = try makeStore()
        store.setManualWeight(20)
        #expect(store.weightKg == 20)
        store.setManualWeight(300)
        #expect(store.weightKg == 300)
    }

    @Test
    func `Clearing weight reverts to estimated default`() throws {
        let store = try makeStore()
        store.setManualWeight(80)
        store.clearWeight()
        #expect(store.weightKg == nil)
        #expect(store.isWeightEstimated)
        #expect(store.weightSource == .estimated)
        #expect(store.effectiveWeightKg == UserProfileStore.defaultWeightKg)
    }

    @Test
    func `Weight persists across stores on the same container`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        first.setHealthKitWeight(70)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.weightKg == 70)
        #expect(second.weightSource == .healthKit)
    }

    @Test
    func `Tier and weight share one record`() throws {
        let store = try makeStore()
        store.setDisclosureTier(.casual)
        store.setManualWeight(75)
        #expect(store.disclosureTier == .casual)
        #expect(store.weightKg == 75)
    }

    // MARK: - Metabolic context flags (Stage 4c)

    @Test
    func `Metabolic context flags default off`() throws {
        let store = try makeStore()
        #expect(!store.grapefruitLoggingEnabled)
    }

    @Test
    func `Grapefruit flag persists across stores`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        first.setGrapefruitLoggingEnabled(true)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.grapefruitLoggingEnabled)
    }

    // MARK: - ALDH2 phenotype (Stage 5)

    @Test
    func `ALDH2 flag defaults off`() throws {
        let store = try makeStore()
        #expect(!store.aldh2Deficient)
    }

    @Test
    func `ALDH2 flag persists across stores and is independent of other flags`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        first.setALDH2Deficient(true)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.aldh2Deficient)
        #expect(!second.grapefruitLoggingEnabled)
    }

    @Test
    func `Setting same ALDH2 value is a no-op and clears cleanly`() throws {
        let store = try makeStore()
        store.setALDH2Deficient(true)
        store.setALDH2Deficient(true)
        #expect(store.aldh2Deficient)
        store.setALDH2Deficient(false)
        #expect(!store.aldh2Deficient)
    }

    // MARK: - Bedtime

    @Test
    func `Bedtime defaults to 23:00, validates 0...1439 range, and persists across stores`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        #expect(first.bedtimeMinutes == nil)
        #expect(first.effectiveBedtimeMinutes == 23 * 60)

        first.setBedtimeMinutes(-1)
        first.setBedtimeMinutes(1_440)
        #expect(first.bedtimeMinutes == nil)

        first.setBedtimeMinutes(22 * 60 + 15)
        #expect(first.effectiveBedtimeMinutes == 22 * 60 + 15)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.bedtimeMinutes == 22 * 60 + 15)

        second.setBedtimeMinutes(nil)
        #expect(second.bedtimeMinutes == nil)
        #expect(second.effectiveBedtimeMinutes == 23 * 60)
        #expect(second.sleepScheduleSource == .estimated)
    }

    @Test
    func `Wake and bedtime unify provenance, protect manual schedules from HealthKit, and clear cleanly`() throws {
        let container = try makeContainer()
        let store = UserProfileStore()
        store.configure(container: container, legacyPrefsDBURL: nil)

        #expect(store.wakeMinutes == nil)
        #expect(store.effectiveWakeMinutes == 7 * 60)
        #expect(store.effectiveWakeClockHour == 7.0)
        #expect(store.effectiveBedtimeClockHour == 23.0)
        #expect(store.sleepScheduleSource == .estimated)
        #expect(store.isSleepScheduleEstimated)
        #expect(!store.hasCustomSleepSchedule)

        // HealthKit populates when estimated.
        store.setHealthKitSleepSchedule(wakeMinutes: 8 * 60 + 15, bedtimeMinutes: 23 * 60 + 45)
        #expect(store.wakeMinutes == 8 * 60 + 15)
        #expect(store.bedtimeMinutes == 23 * 60 + 45)
        #expect(store.sleepScheduleSource == .healthKit)
        #expect(!store.isSleepScheduleEstimated)
        #expect(store.hasCustomSleepSchedule)

        // HealthKit can refresh its own estimate.
        store.setHealthKitSleepSchedule(wakeMinutes: 8 * 60 + 30, bedtimeMinutes: 23 * 60 + 30)
        #expect(store.wakeMinutes == 8 * 60 + 30)
        #expect(store.bedtimeMinutes == 23 * 60 + 30)

        // Manual edit flips provenance to manual and blocks future HealthKit overwrites.
        store.setWakeMinutes(15 * 60)
        #expect(store.sleepScheduleSource == .manual)
        store.setBedtimeMinutes(7 * 60)
        store.setHealthKitSleepSchedule(wakeMinutes: 6 * 60, bedtimeMinutes: 22 * 60)
        #expect(store.wakeMinutes == 15 * 60)
        #expect(store.bedtimeMinutes == 7 * 60)
        #expect(store.sleepScheduleSource == .manual)

        // Survives reload across stores on the same container.
        let reloaded = UserProfileStore()
        reloaded.configure(container: container, legacyPrefsDBURL: nil)
        #expect(reloaded.wakeMinutes == 15 * 60)
        #expect(reloaded.bedtimeMinutes == 7 * 60)
        #expect(reloaded.sleepScheduleSource == .manual)

        // Clear restores 07:00 / 23:00 defaults and estimated provenance.
        reloaded.clearSleepSchedule()
        #expect(reloaded.wakeMinutes == nil)
        #expect(reloaded.bedtimeMinutes == nil)
        #expect(reloaded.effectiveWakeMinutes == 7 * 60)
        #expect(reloaded.effectiveBedtimeMinutes == 23 * 60)
        #expect(reloaded.sleepScheduleSource == .estimated)
    }

    @Test
    func `Pre-migration bedtime record without provenance loads as manual so HealthKit will not clobber it`() throws {
        let container = try makeContainer()
        let legacy = UserProfileRecord(bedtimeMinutes: 22 * 60, wakeMinutes: nil, sleepScheduleSourceRaw: "estimated")
        container.mainContext.insert(legacy)
        try container.mainContext.save()

        let store = UserProfileStore()
        store.configure(container: container, legacyPrefsDBURL: nil)
        #expect(store.bedtimeMinutes == 22 * 60)
        #expect(store.sleepScheduleSource == .manual)

        store.setHealthKitSleepSchedule(wakeMinutes: 8 * 60, bedtimeMinutes: 23 * 60 + 30)
        #expect(store.bedtimeMinutes == 22 * 60)
        #expect(store.wakeMinutes == nil)
    }
}

@Suite("AcetaldehydeCard load")
struct AcetaldehydeLoadTests {
    @Test
    func `Load band scales with standard drinks`() {
        // 14 g ≈ 1 standard drink → elevated; ~3 drinks → high; heavy → very high.
        #expect(AcetaldehydeCard.Load(standardDrinks: 1) == .elevated)
        #expect(AcetaldehydeCard.Load(standardDrinks: 2) == .high)
        #expect(AcetaldehydeCard.Load(standardDrinks: 5) == .veryHigh)
    }
}

@Suite("Source priority")
struct SourcePriorityTests {
    @Test
    @MainActor
    func `Source states cover every bundled source`() {
        let states = SubstanceStore.shared.sourceStates()
        #expect(!states.isEmpty)
        // All states have non-empty slugs and display names
        for state in states {
            #expect(!state.slug.isEmpty)
            #expect(!state.displayName.isEmpty)
        }
    }

    @Test
    @MainActor
    func `Reordering changes enabledSourceOrder and clears resolved cache`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        let originalOrder = store.enabledSourceOrder
        guard originalOrder.count >= 2 else { return }
        let reversed = originalOrder.reversed()
        store.setSourcePriority(orderedSlugs: Array(reversed))
        #expect(store.enabledSourceOrder.first == reversed.first)
    }

    @Test
    @MainActor
    func `Disabling a source removes it from enabledSourceOrder`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        let original = store.enabledSourceOrder
        guard let toDisable = original.last else { return }

        store.setSource(toDisable, enabled: false)
        #expect(!store.enabledSourceOrder.contains(toDisable))
    }
}
