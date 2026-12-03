import Foundation
import Testing
@testable import Piru

/// A custom substance, combination product or relabel is found by the same
/// prefix, substring or typo as a catalog substance, in every search surface.
@Suite("Custom substance search")
@MainActor
struct CustomSubstanceSearchTests {
    private let tincture = CustomSubstanceEntry(name: "Grandma Valerian Tincture", unit: "mL")
    private let product = CustomSubstanceEntry(
        name: "Zolbrex Solution",
        unit: "mL",
        components: [CombinationComponent(substance: "Caffeine", amountPerUnit: 20, unit: "mg", route: .oral)],
    )
    private let relabel = CustomSubstanceEntry(name: "Caffeine", displayName: "Morning Brew")

    private func search(_ query: String) async -> [String] {
        await SubstanceStore.shared.ensureAllLoaded()
        let keys = SubstanceLibrary.personalSearchKeys(for: [tincture, product, relabel])
        return SubstanceStore.shared.searchMatches(query, limit: 50, personal: keys).map(\.substance.name)
    }

    @Test
    func `A custom substance is found by a prefix of its name`() async {
        #expect(await search("grandma val").first == "Grandma Valerian Tincture")
    }

    @Test
    func `A custom substance is found by a word inside its name`() async {
        #expect(await search("tinctur").contains("Grandma Valerian Tincture"))
    }

    @Test
    func `A custom substance is found through a typo`() async {
        #expect(await search("grandma valerian tinctrue").contains("Grandma Valerian Tincture"))
    }

    @Test
    func `A combination product is found by a prefix of its name`() async {
        #expect(await search("zolb").first == "Zolbrex Solution")
    }

    @Test
    func `A relabel finds the catalog substance by a prefix of the label`() async {
        #expect(await search("morning br").first == "Caffeine")
    }

    @Test
    func `A catalog exact match still ranks above a custom prefix match`() async {
        let custom = CustomSubstanceEntry(name: "Caffeine Pouches Homemade")
        await SubstanceStore.shared.ensureAllLoaded()
        let keys = SubstanceLibrary.personalSearchKeys(for: [custom])
        let names = SubstanceStore.shared.searchMatches("caffeine", limit: 50, personal: keys).map(\.substance.name)
        #expect(names.first == "Caffeine")
        #expect(names.contains("Caffeine Pouches Homemade"))
    }

    @Test
    func `A relabel keys the catalog row and a custom-only entry carries its own substance`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let keys = SubstanceLibrary.personalSearchKeys(for: [tincture, relabel])
        let catalogID = SubstanceStore.shared.nameIndex["caffeine"]
        #expect(catalogID != nil)
        #expect(keys.names["morning brew"] == catalogID)
        let tinctureID = try? #require(keys.names["grandma valerian tincture"])
        #expect(tinctureID.map { $0 < 0 } == true)
        #expect(tinctureID.flatMap { keys.substances[$0]?.name } == "Grandma Valerian Tincture")
    }

    @Test
    func `No customs leave the catalog search unchanged`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let plain = SubstanceStore.shared.searchMatches("meth", limit: 20).map(\.substance.name)
        let keyed = SubstanceStore.shared.searchMatches(
            "meth", limit: 20, personal: SubstanceLibrary.personalSearchKeys(for: []),
        ).map(\.substance.name)
        #expect(plain == keyed)
    }
}
