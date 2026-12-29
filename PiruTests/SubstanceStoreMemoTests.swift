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

    @Test
    func `A held flag answers as the per-substance read does`() {
        let store = SubstanceStore.shared
        let flags = [
            PharmacologyParameters.Flag.prodrug,
            PharmacologyParameters.Flag.missoldAsMDMA,
            PharmacologyParameters.Flag.suppressesSerotoninSynthesis,
        ]
        var flagged = 0
        for flag in flags {
            for name in store.allNames {
                guard let id = store.substanceID(forNameOrAlias: name) else { continue }
                let read = SubstanceReadModel.hasFlag(flag, substanceID: id, db: store.substancesDB)
                #expect(store.hasFlag(flag, forSubstanceName: name) == read, "\(flag) on \(name)")
                if read { flagged += 1 }
            }
        }
        #expect(flagged > 0)
    }

    @Test
    func `Held clearance enzymes match the ones read from the metabolism rows`() {
        let store = SubstanceStore.shared
        var withEnzymes = 0
        for name in store.allNames.prefix(400) + ["MDMA", "Lisdexamfetamine", "Codeine"] {
            let held = MetabolicModulation.clearanceEnzymes(forSubstanceName: name, store: store)
            let read = MetabolicModulation.clearanceEnzymes(
                of: name,
                metabolism: store.metabolism(forSubstanceName: name),
                isProdrug: SubstanceReadModel.hasFlag(
                    PharmacologyParameters.Flag.prodrug,
                    substanceID: store.substanceID(forNameOrAlias: name) ?? -1,
                    db: store.substancesDB,
                ),
                metaboliteMetabolism: { store.metabolism(forSubstanceName: $0) },
            )
            #expect(held == read, "\(name)")
            #expect(MetabolicModulation.clearanceEnzymes(forSubstanceName: name.uppercased(), store: store) == read)
            if !read.isEmpty { withEnzymes += 1 }
        }
        #expect(withEnzymes > 0)
    }

    @Test
    func `A held dose.wiki slug and representative list match a second read`() {
        let store = SubstanceStore.shared
        for name in store.allNames.prefix(300) {
            let first = store.dosewikiSlug(forNameOrAlias: name)
            #expect(store.dosewikiSlug(forNameOrAlias: name) == first)
            #expect(first?.isEmpty != true)
        }
        let representatives = store.classRepresentativeNames()
        #expect(!representatives.isEmpty)
        #expect(store.classRepresentativeNames() == representatives)
    }
}
