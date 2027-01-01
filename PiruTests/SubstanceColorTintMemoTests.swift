import Foundation
import Testing
@testable import Piru

/// ``SubstanceColorStore/defaultTint(for:)``, which holds each generated tint, against the
/// generator run afresh, the oracle.
@Suite("Substance color tint memo")
@MainActor
struct SubstanceColorTintMemoTests {
    @Test
    func `A held default tint is the one the generator gives`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        SubstanceColorStore.installCatalogTints()
        let names = Array(SubstanceStore.shared.allNames.prefix(300)) + ["LSD-25", "Molly", "Not A Substance"]
        for name in names {
            let expected = SubstanceLibrary.lookup(name).map { SubstanceColorGenerator.color(for: $0).displayP3 }
                ?? SubstanceColorGenerator.color(category: .other, seed: name.lowercased()).displayP3
            #expect(SubstanceColorStore.defaultTint(for: name) == expected, "\(name)")
            #expect(SubstanceColorStore.defaultTint(for: name) == expected, "\(name)")
        }
    }
}
