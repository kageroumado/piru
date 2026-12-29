import Foundation
import Testing
@testable import Piru

/// The values ``SubstanceStore`` holds once read, against a fresh read of the same thing.
@Suite("Substance store memo", .serialized)
@MainActor
struct SubstanceStoreMemoTests {
    @Test
    func `The data signature follows Library Mode and the name setting`() {
        let store = SubstanceStore.shared
        let wasActive = LocalBrandName.isActive
        let wasEnglish = Defaults[.substanceNamesInEnglish]
        defer {
            LocalBrandName.setActive(wasActive)
            Defaults[.substanceNamesInEnglish] = wasEnglish
        }

        LocalBrandName.setActive(false)
        Defaults[.substanceNamesInEnglish] = false
        let generics = store.dataSignature
        #expect(store.dataSignature == generics)

        LocalBrandName.setActive(true)
        let brands = store.dataSignature
        #expect(brands != generics)

        Defaults[.substanceNamesInEnglish] = true
        #expect(store.dataSignature != brands)

        LocalBrandName.setActive(false)
        Defaults[.substanceNamesInEnglish] = false
        #expect(store.dataSignature == generics)
    }
}
