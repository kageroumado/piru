import Foundation
import SwiftData
import Testing
@testable import Piru

/// ``CustomSubstanceStore/signature``, held until the store reloads, against the signature encoded
/// afresh on every read, kept here as the oracle.
@Suite("Custom substance signature")
@MainActor
struct CustomSubstanceSignatureTests {
    private static func encodedSignature(_ store: CustomSubstanceStore) -> Int {
        var hasher = StableHasher()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(store.all) {
            hasher.combine(bytes: data)
        }
        return hasher.finalize()
    }

    @Test
    func `The held signature follows every edit as a fresh encoding does`() throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let store = CustomSubstanceStore.forTesting(context: container.mainContext)
        var seen: Set<Int> = []
        func check() {
            #expect(store.signature == Self.encodedSignature(store))
            #expect(store.signature == Self.encodedSignature(store))
            seen.insert(store.signature)
        }
        check()
        store.add(CustomSubstanceEntry(name: "ZZFirst"))
        check()
        store.add(CustomSubstanceEntry(name: "ZZSecond"))
        check()
        var edited = try #require(store.all.first { $0.name == "ZZFirst" })
        edited.name = "ZZFirst Renamed"
        store.update(edited)
        check()
        try store.delete(#require(store.all.first { $0.name == "ZZSecond" }))
        check()
        #expect(seen.count == 5)
    }
}
