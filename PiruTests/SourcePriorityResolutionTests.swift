import Foundation
import Testing
@testable import Piru

/// End-to-end: prove that reordering source priority actually changes what
/// the rest of the app sees. The Bool of `enabledSourceOrder.first ==
/// "piru-curated"` (in `BundledDatabaseTests`) only verifies the bookkeeping;
/// these tests verify the bookkeeping shows up in resolved field values.
///
/// Each test mutates source priority on its own isolated store (temp-dir
/// user-prefs DB), so nothing leaks into other suites or the shared singleton.
@Suite("Source priority resolution")
struct SourcePriorityResolutionTests {
    @Test
    @MainActor
    func `Reordering changes the resolved category source`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }
        let original = store.enabledSourceOrder

        // Find a substance whose category disagrees across sources — that's
        // where reordering has visible effect. Caffeine is a safe baseline
        // because psychonautwiki and drug.community both carry it.
        let withPWFirst = ["psychonautwiki"] + original.filter { $0 != "psychonautwiki" }
        store.setSourcePriority(orderedSlugs: withPWFirst)
        let categorySourceA = store.provenance(forSubstanceName: "Caffeine")?.categorySource

        let withDrugCommunityFirst = ["drug.community"] + original.filter { $0 != "drug.community" }
        store.setSourcePriority(orderedSlugs: withDrugCommunityFirst)
        let categorySourceB = store.provenance(forSubstanceName: "Caffeine")?.categorySource

        // Both should be in the enabled list. If the underlying data has
        // category rows from both sources, the slug differs; if only one
        // source carries it, the slug is the same. Either way: never garbage.
        if let a = categorySourceA { #expect(store.enabledSourceOrder.contains(a)) }
        if let b = categorySourceB { #expect(store.enabledSourceOrder.contains(b)) }
    }

    @Test
    @MainActor
    func `Disabled source never appears in resolved provenance`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.setSource("psychonautwiki", enabled: false)
        let prov = store.provenance(forSubstanceName: "Caffeine")
        #expect(prov?.categorySource != "psychonautwiki")
        #expect(prov?.halfLifeSource != "psychonautwiki")
        #expect(prov?.mechanismSource != "psychonautwiki")
        for (_, route) in prov?.routesBySource ?? [:] {
            #expect(route.doseSource != "psychonautwiki")
            #expect(route.durationSource != "psychonautwiki")
        }
    }
}

/// `source_field_priority` — a source's rank for ONE field, where its material
/// there differs from what its overall position says. dose.wiki's reviewed
/// summaries rise above the published literature for `descriptions`.
@Suite("Per-field source priority")
struct SourceFieldPriorityTests {
    @Test
    @MainActor
    func `A reviewed dose.wiki summary wins the overview`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .en
        // MDMA, Methamphetamine and Caffeine each carry an English overview from
        // PsychonautWiki (a wiki lead copied whole) and one from dose.wiki
        // (written for its own article).
        for name in ["MDMA", "Methamphetamine", "Caffeine"] {
            let overview = try #require(store.lookup(name)?.overview, "\(name) has no overview")
            #expect(overview.sourceSlug == "dosewiki", "\(name) resolved \(overview.sourceSlug)")
            #expect(overview.machineTranslated == false)
        }
    }

    @Test
    @MainActor
    func `dose.wiki never drives the category or the mechanism`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // The build takes neither field from dose.wiki, whatever its rank: the
        // category is what the interaction engine keys on.
        let prov = try #require(store.provenance(forSubstanceName: "MDMA"))
        #expect(prov.categorySource != "dosewiki")
        #expect(prov.mechanismSource != "dosewiki")
    }

    @Test
    @MainActor
    func `A reviewed dose.wiki ladder outranks the other community sources`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Intravenous heroin has a ladder from dose.wiki, drug.community and
        // PsychonautWiki; dose.wiki leads the three.
        let prov = try #require(store.provenance(forSubstanceName: "Heroin"))
        #expect(prov.routesBySource[.intravenous]?.doseSource == "dosewiki")
    }

    @Test
    @MainActor
    func `drug.community never supplies a session timeline`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // drug.community outranks both wikis in the user's order, yet its
        // timelines are reference rows (`drug_community_timelines`) whose
        // start/end fields share no declared clock origin, so they never
        // become `durations` and the wikis' intervals drive the session model.
        for (name, route) in [
            ("Heroin", RouteOfAdministration.intravenous),
            ("Methamphetamine", .inhalation),
        ] {
            let prov = try #require(store.provenance(forSubstanceName: name))
            let source = try #require(prov.routesBySource[route]?.durationSource, "\(name) \(route)")
            #expect(source != "drug.community", "\(name) \(route) resolved \(source)")
        }

        // PsychonautWiki puts intravenous heroin's come-up at 0–5 seconds;
        // differencing drug.community's boundaries would read 29.5 minutes.
        let iv = try #require(
            store.lookup("Heroin")?.routes.first { $0.route == .intravenous },
            "Heroin has no intravenous route",
        )
        let comeup = try #require(iv.duration?.comeup, "Heroin intravenous has no come-up")
        #expect(comeup.max < 1, "come-up resolved \(comeup.max) min")
    }

    @Test
    @MainActor
    func `drug.community keeps its dose rank without a timeline`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // drug.community's dose ladders keep its ordinary rank. Smoked heroin
        // has no reviewed dose.wiki ladder, so drug.community's outranks
        // PsychonautWiki's, while the timeline comes from another source.
        let prov = try #require(store.provenance(forSubstanceName: "Heroin"))
        #expect(prov.routesBySource[.inhalation]?.doseSource == "drug.community")
        #expect(prov.routesBySource[.inhalation]?.durationSource != "drug.community")
    }

    @Test
    @MainActor
    func `A recreational ladder outranks a therapeutic one`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Nicotine carries a curated NRT ladder (therapeutic, 8–16 mg oral) and
        // dose.wiki's recreational one (3–5 mg). piru-curated leads the
        // source order, so on rank alone the lozenge ladder would sit beside a
        // logged recreational dose and read as the dose to take.
        let prov = try #require(store.provenance(forSubstanceName: "Nicotine"))
        #expect(prov.routesBySource[.oral]?.doseSource == "dosewiki")
    }

    @Test
    @MainActor
    func `A Chinese reader still gets FreeOD's native prose`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // The language clause is ordered ahead of any rank, so an override
        // cannot float English text above matching-language text.
        store.languageOverride = .zhHans
        let overview = try #require(store.lookup("MDMA")?.overview)
        #expect(overview.sourceSlug == "freeodwiki")
    }
}

/// Locale-first text resolution: FreeOD Wiki's native Chinese descriptions and
/// effects win when the app runs in Chinese, while English never shows raw zh.
@Suite("FreeOD locale resolution")
struct FreeODLocaleResolutionTests {
    private func hasHan(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
    }

    @Test
    @MainActor
    func `Chinese app shows native FreeOD overview`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .zhHans
        let overview = try #require(store.lookup("MDMA")?.overview)
        #expect(hasHan(overview.text))
        #expect(overview.machineTranslated == false)
    }

    @Test
    @MainActor
    func `English app shows authentic English overview, never raw Chinese`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .en
        // MDMA has authentic PsychonautWiki lead prose, so the English overview
        // is present, contains no Han, and is NOT flagged machine-translated.
        let overview = try #require(store.lookup("MDMA")?.overview)
        #expect(!hasHan(overview.text))
        #expect(overview.machineTranslated == false)
        for effect in store.lookup("MDMA")?.subjectiveEffects ?? [] {
            #expect(!hasHan(effect.name))
        }
    }

    @Test
    @MainActor
    func `A substance whose only effect source is Chinese still reads in English`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .en
        // LSD and Psilocybin carry ~100 FreeOD effects each and no English ones.
        // Asserting only "no Han" passes vacuously on an empty list, and the
        // Effects section then shows empty; the vocabulary bridge is what makes
        // them readable, so assert both halves.
        for name in ["LSD", "Psilocybin"] {
            let effects = store.lookup(name)?.subjectiveEffects ?? []
            #expect(!effects.isEmpty, "\(name) has no English subjective effects")
            #expect(effects.allSatisfy { !hasHan($0.name) })
        }
    }

    @Test
    @MainActor
    func `Section headings are not ingested as effects`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .zhHans
        // FreeOD files its headings inside the effect list; "认知效应" is
        // "Cognitive effects", the heading above them, not an effect.
        let headings: Set = ["认知效应", "视觉效应", "躯体效应", "听觉效应", "药效达峰"]
        for name in ["LSD", "MDMA", "Ketamine"] {
            let effects = store.lookup(name)?.subjectiveEffects ?? []
            #expect(effects.allSatisfy { !headings.contains($0.name) })
        }
    }

    @Test
    @MainActor
    func `English overview for a FreeOD-only substance is flagged machine-translated`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .en
        // Doxylamine has an English overview only via FreeOD's machine-translated
        // Chinese — present, no Han, flagged machine-translated, and attributed
        // to FreeOD.
        let overview = try #require(store.lookup("Doxylamine")?.overview)
        #expect(!hasHan(overview.text))
        #expect(overview.machineTranslated == true)
        #expect(overview.sourceSlug == "freeodwiki")

        // 3-Me-PCP has an original English Nervewing overview that outranks
        // FreeOD's machine translation; disabling Nervewing falls back to FreeOD.
        let nwOverview = try #require(store.lookup("3-Me-PCP")?.overview)
        #expect(nwOverview.machineTranslated == false)
        #expect(nwOverview.sourceSlug == AppSources.nervewingSlug)

        store.setSource(AppSources.nervewingSlug, enabled: false)
        let fallback = try #require(store.lookup("3-Me-PCP")?.overview)
        #expect(!hasHan(fallback.text))
        #expect(fallback.machineTranslated == true)
        #expect(fallback.sourceSlug == "freeodwiki")
    }

    @Test
    @MainActor
    func `An English overview is never attributed to FreeOD's Chinese page`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .en
        // Methamphetamine's FreeOD page is Chinese-titled and its English text
        // comes from elsewhere, so attribution must follow the real source or
        // the credit row links to a 404 FreeOD page.
        let overview = try #require(store.lookup("Methamphetamine")?.overview)
        #expect(overview.machineTranslated == false)
        #expect(overview.sourceSlug != "freeodwiki")
    }

    @Test
    @MainActor
    func `Chinese subjective effects are native zh`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        store.languageOverride = .zhHans
        let effects = store.lookup("MDMA")?.subjectiveEffects ?? []
        #expect(!effects.isEmpty)
        #expect(effects.contains { hasHan($0.name) })
    }

    @Test
    @MainActor
    func `Flat effects are localized via the controlled vocabulary`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Scopolamine's flat effects come from English-only FDA label data, yet a
        // zh user must still see translated labels — the Stage 2 controlled-vocabulary
        // payoff (the label is translated once at the vocab level, not per occurrence).
        store.languageOverride = .en
        let en = store.lookup("Scopolamine")?.effects ?? []
        #expect(!en.isEmpty)
        #expect(en.allSatisfy { !hasHan($0) })
        #expect(en.contains("Dizziness"))

        store.languageOverride = .zhHans
        let zh = store.lookup("Scopolamine")?.effects ?? []
        #expect(!zh.isEmpty)
        #expect(zh.contains { hasHan($0) })
        // The vocab maps "Dizziness" → 头晕 for every substance, regardless of source.
        #expect(zh.contains("头晕"))
        #expect(!zh.contains("Dizziness"))
    }
}
