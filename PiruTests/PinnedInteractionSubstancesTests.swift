import Foundation
import Testing
@testable import Piru

@Suite("Pinned interaction substances")
@MainActor
struct PinnedInteractionSubstancesTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "piru.tests.pinnedInteractions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test
    func `pinning adds substances in order, deduplicates case-insensitively, and trims whitespace`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let store = PinnedInteractionSubstancesStore(defaults: defaults)
        #expect(store.substances.isEmpty)

        #expect(store.pin("  Caffeine  "))
        #expect(store.pin("Sertraline"))
        #expect(!store.pin("caffeine"))
        #expect(!store.pin("   "))

        #expect(store.substances == ["Caffeine", "Sertraline"])
        #expect(store.isPinned("CAFFEINE"))
        #expect(store.isPinned("sertraline"))
        #expect(!store.isPinned("Alcohol"))
    }

    @Test
    func `unpin and toggle remove matching substance regardless of case`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let store = PinnedInteractionSubstancesStore(defaults: defaults)
        store.pin("Caffeine")
        store.pin("Alcohol")

        store.unpin("CAFFEINE")
        #expect(store.substances == ["Alcohol"])
        #expect(!store.isPinned("Caffeine"))

        store.toggle("alcohol")
        #expect(store.substances.isEmpty)

        store.toggle("MDMA")
        #expect(store.substances == ["MDMA"])
    }

    @Test
    func `pinned substances persist across store instances and respect cap`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let first = PinnedInteractionSubstancesStore(defaults: defaults)
        for index in 1 ... (PinnedInteractionSubstancesStore.maxPinned + 3) {
            first.pin("Substance \(index)")
        }
        #expect(first.substances.count == PinnedInteractionSubstancesStore.maxPinned)

        let second = PinnedInteractionSubstancesStore(defaults: defaults)
        #expect(second.substances == first.substances)
    }
}
