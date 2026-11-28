import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Privacy — the widget name mirror while the decoy shows")
@MainActor
struct DecoyWidgetMirrorTests {
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    @Test
    func `Binding to another journal rewrites the display-name mirror with that journal's names`() throws {
        let mirror = try #require(UserDefaults(suiteName: "piru.tests.mirror.\(UUID().uuidString)"))
        let real = try makeContainer()
        let decoy = try makeContainer()

        let store = CustomSubstanceStore.forTesting(context: real.mainContext, mirrorDefaults: mirror)
        var entry = CustomSubstanceEntry(name: "Methylphenidate")
        entry.displayName = "Morning focus"
        store.add(entry)
        func names() -> [String: String] {
            mirror.dictionary(forKey: CustomSubstanceStore.displayNameMapKey) as? [String: String] ?? [:]
        }
        #expect(names() == ["methylphenidate": "Morning focus"])

        // The decoy's store is bound: nothing of the real journal's is left
        // for a widget to read.
        store.configure(container: decoy)
        #expect(names().isEmpty)
        var coffee = CustomSubstanceEntry(name: "Caffeine")
        coffee.displayName = "Coffee"
        store.add(coffee)
        #expect(names() == ["caffeine": "Coffee"])

        store.configure(container: real)
        #expect(names() == ["methylphenidate": "Morning focus"])
    }
}
