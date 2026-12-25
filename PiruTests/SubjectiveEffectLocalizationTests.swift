import Testing
@testable import Piru

@MainActor
@Suite("SubjectiveEffectOntology localization")
struct SubjectiveEffectLocalizationTests {
    @Test
    func `Every SubFxOnEx rollup and domain resolves to a non-empty localized label`() {
        let ontology = SubjectiveEffectOntology.shared
        let rollups = ontology.rollups
        #expect(rollups.count == 21)

        for rollup in rollups {
            #expect(!rollup.localizedName.isEmpty)
            #expect(rollup.localizedName == rollup.name)
            #expect(!rollup.localizedDomain.isEmpty)
            #expect(rollup.localizedDomain == rollup.domain)
        }
    }

    @Test
    func `Every curated check-in highlight and side-effect slug resolves cleanly`() {
        let ontology = SubjectiveEffectOntology.shared
        var allSlugs = Set<String>()
        for category in SubstanceCategory.allCases {
            let lens = CheckInLenses.lenses(for: category)
            allSlugs.formUnion(lens.highlights)
            allSlugs.formUnion(lens.sideEffects)
        }
        #expect(!allSlugs.isEmpty)

        for slug in allSlugs {
            let concept = ontology.concept(slug: slug)
            #expect(concept != nil, "Missing ontology concept for check-in slug '\(slug)'")
            if let concept {
                #expect(concept.localizedName == concept.name)
                #expect(ontology.localizedName(for: concept.id) == concept.name)
            }
        }
    }

    @Test
    func `Unknown concept slugs and domains fall back cleanly`() {
        #expect(SubjectiveEffectOntology.localizedDomain("custom-domain") == "custom-domain")
        #expect(
            SubjectiveEffectOntology.localizedConceptName(slug: "unlisted-atomic", fallback: "unlisted atomic")
                == "unlisted atomic",
        )
    }
}
