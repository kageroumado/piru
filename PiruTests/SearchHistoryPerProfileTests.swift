import Foundation
import Testing
@testable import Piru

@Suite("Search history — one list per profile")
@MainActor
struct SearchHistoryPerProfileTests {
    @Test
    func `What one journal searched for is not in another's list`() throws {
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.search-history.\(UUID().uuidString)"))
        let decoy = UUID()
        var open: UUID?
        let store = SearchHistoryStore.forTesting(defaults: defaults) {
            open.map { "\(SearchHistoryStore.storageKey).\($0.uuidString.lowercased())" } ?? SearchHistoryStore.storageKey
        }
        store.record("Ketamine")
        store.record("2C-B")
        #expect(store.recent == ["2C-B", "Ketamine"])

        // The decoy journal opens: its list starts empty, and fills on its own.
        open = decoy
        store.reloadFromDefaults()
        #expect(store.recent.isEmpty)
        store.record("Caffeine")
        #expect(store.recent == ["Caffeine"])

        // Back in the user's own journal, their list is as they left it.
        open = nil
        store.reloadFromDefaults()
        #expect(store.recent == ["2C-B", "Ketamine"])
    }

    @Test
    func `The owner's list keeps its key, and anyone else's is scoped`() {
        let other = UUID()
        #expect(ProfileScope.key(SearchHistoryStore.storageKey, for: ProfileRegistry.ownerID()) == "piru.searchHistory.v1")
        #expect(ProfileScope.key(SearchHistoryStore.storageKey, for: other) == "piru.searchHistory.v1.\(other.uuidString.lowercased())")
        #expect(StoreBinding.boundTypes.contains { $0 == SearchHistoryStore.self })
        let exported = ExportedSettings.all.first { $0.key == SearchHistoryStore.storageKey }
        #expect(exported?.perProfile == true)
    }
}
