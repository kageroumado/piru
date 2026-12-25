import Foundation
import Testing
@testable import Piru

@Suite("Nervewing & Substance Detail Insights")
@MainActor
struct NervewingAndDetailInsightsTests {
    init() {
        _ = SubstanceStore.shared
    }

    // MARK: - Nervewing DB integration

    @Test
    func `2-FXiPr carries Nervewing field reports, overview, and isolated n=1 fallback estimates`() throws {
        let substance = try #require(SubstanceLibrary.resolveFull("2-FXiPr"))
        let data = try #require(SubstanceStore.shared.nervewingData(forSubstanceName: substance.name))

        #expect(!data.reports.isEmpty)
        #expect(data.leadReport != nil)
        #expect(data.leadArticleURL?.host?.contains("nervewing.blogspot.com") == true)
        #expect(data.hasFallbackDoseOrDuration)
        #expect(data.fallbackDose != nil)
        #expect(data.fallbackDuration != nil)

        // Isolated n=1 estimates must never contaminate standard dose_ranges or durations.
        #expect(substance.routes.allSatisfy { !$0.doses.hasAnyValue && $0.duration == nil })

        // Overview is filled from Nervewing with a deep link to the lead post.
        #expect(substance.overview?.sourceSlug == AppSources.nervewingSlug)
        let deepLink = SubstanceSourceLinks.deepLink(AppSources.nervewingSlug, substance: substance)
        #expect(deepLink?.host?.contains("nervewing.blogspot.com") == true)
    }

    @Test
    func `Disabling Nervewing source hides its reports and fallback estimates`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        #expect(store.nervewingData(forSubstanceName: "2-FXiPr") != nil)

        store.setSource(AppSources.nervewingSlug, enabled: false)
        #expect(store.nervewingData(forSubstanceName: "2-FXiPr") == nil)
    }

    // MARK: - SubstanceDetailInsights pharmacological invariants

    @Test
    func `Methylphenidate exposes flagship-first brand timelines, brand-scoped food shift, and DAT/NET targets`() throws {
        let mph = try #require(SubstanceLibrary.resolveFull("Methylphenidate"))
        let insights = SubstanceStore.shared.detailInsights(for: mph)

        #expect(insights.formulations.count >= 10)
        #expect(insights.formulations.prefix(5).contains { $0.name == "Concerta" })

        // Food shift is Concerta-specific and must not leak onto base immediate-release.
        #expect(insights.genericFoodEffect == nil)
        #expect(insights.foodEffects.contains { $0.product?.lowercased() == "concerta" })

        // Conditional combination metabolite (+ Alcohol -> Ethylphenidate) is labeled clearly.
        #expect(insights.activeMetabolites.contains {
            $0.name.localizedCaseInsensitiveContains("ethylphenidate") && $0.combinationTrigger == "Alcohol"
        })

        // Primary measured targets include DAT and NET.
        #expect(insights.targets.contains { $0.name == "DAT" && !$0.isNegligible })
        #expect(insights.targets.contains { $0.name == "NET" && !$0.isNegligible })
    }

    @Test
    func `Fluoxetine captures Norfluoxetine washout, 5-week MAOI wait, and CYP2D6 inhibition`() throws {
        let fluox = try #require(SubstanceLibrary.resolveFull("Fluoxetine"))
        let insights = SubstanceStore.shared.detailInsights(for: fluox)

        // Active metabolite Norfluoxetine drives full washout (~5-6 weeks).
        let longest = try #require(insights.longestActiveMetabolite)
        #expect(longest.name.localizedCaseInsensitiveContains("norfluoxetine"))
        #expect((longest.halfLifeMinutes ?? 0) > (insights.halfLifeMinutes ?? 0))

        // MAOI collision carries the explicit 5-week washout note.
        #expect(insights.bodyCollisions.contains {
            $0.severity == .avoid
                && $0.title.localizedCaseInsensitiveContains("maoi")
                && $0.washoutWeeks == 5
        })

        // CYP2D6 outgoing inhibition carries ~5 week recovery and DXM serotonin co-risk.
        let cyp2d6 = try #require(insights.enzymeHubs.first {
            $0.pathway == "CYP2D6" && $0.direction == .blocksOthers
        })
        #expect(cyp2d6.washoutWeeksOrDays?.isWeeks == true)
        #expect(cyp2d6.washoutWeeksOrDays?.value == 5)
        #expect(cyp2d6.affectedPeers.contains {
            $0.name.caseInsensitiveCompare("Dextromethorphan") == .orderedSame && $0.coRisk == .serotonin
        })
    }

    @Test
    func `MDMA separates releasing targets, keeps DAT non-negligible, tags SSRIs as blunting, and keeps HHMA out of active list`() throws {
        let mdma = try #require(SubstanceLibrary.resolveFull("MDMA"))
        let insights = SubstanceStore.shared.detailInsights(for: mdma)

        let dat = try #require(insights.targets.first { $0.name == "DAT" })
        #expect(!dat.isNegligible)
        #expect(dat.actionKind == .releases)

        #expect(insights.targets.contains { $0.name == "SERT" && $0.actionKind == .releases })
        #expect(!insights.activeMetabolites.contains { $0.name.uppercased().contains("HHMA") })

        let cyp2d6In = insights.enzymeHubs.first { $0.pathway == "CYP2D6" && $0.direction == .clearedBy }
        #expect(cyp2d6In?.slowingPeers.contains { $0.coRisk == .bluntsRoll } == true)
    }

    @Test
    func `Ketamine separates downstream pathways from measured targets and excludes Ciprofloxacin from CYP3A4`() throws {
        let ket = try #require(SubstanceLibrary.resolveFull("Ketamine"))
        let insights = SubstanceStore.shared.detailInsights(for: ket)

        #expect(insights.targets.contains { $0.name.uppercased().contains("NMDA") })
        #expect(!insights.targets.contains { $0.name.uppercased().contains("BDNF") || $0.name.uppercased().contains("MTOR") })
        #expect(insights.offTargets.contains { $0.concernLevel.lowercased() == "high" && $0.target.localizedCaseInsensitiveContains("bladder") })

        let cyp3a4 = insights.enzymeHubs.first { $0.pathway == "CYP3A4" && $0.direction == .clearedBy }
        #expect(cyp3a4?.slowingPeers.contains { $0.name.caseInsensitiveCompare("Ciprofloxacin") == .orderedSame } == false)
    }

    @Test
    func `Ibuprofen reports OTC status and excludes Amitriptyline from SSRI/SNRI bleeding peers`() throws {
        let ibu = try #require(SubstanceLibrary.resolveFull("Ibuprofen"))
        let insights = SubstanceStore.shared.detailInsights(for: ibu)

        #expect(insights.regulatorySummary == "OTC")
        for collision in insights.bodyCollisions where collision.title.contains("SSRI") {
            #expect(!collision.exampleDrugs.contains { $0.caseInsensitiveCompare("Amitriptyline") == .orderedSame })
        }
    }

    @Test
    func `LSD promotes Lithium combination to avoid due to seizure risk`() throws {
        let lsd = try #require(SubstanceLibrary.resolveFull("LSD"))
        let insights = SubstanceStore.shared.detailInsights(for: lsd)

        #expect(insights.bodyCollisions.contains {
            $0.severity == .avoid && $0.title.localizedCaseInsensitiveContains("lithium")
        })
    }

    @Test
    func `Dextromethorphan splits oral bioavailability by CYP2D6 phenotype`() throws {
        let dxm = try #require(SubstanceLibrary.resolveFull("Dextromethorphan"))
        let insights = SubstanceStore.shared.detailInsights(for: dxm)

        let splitRoutes = insights.pkRoutes.filter { $0.phenotypeTag != nil && $0.bioavailabilityPct != nil }
        #expect(splitRoutes.count >= 2)
    }

    @Test
    func `SubstanceDetailModel loads both detailInsights and nervewingData`() throws {
        let substance = try #require(SubstanceLibrary.resolveFull("2-FXiPr"))
        let model = SubstanceDetailModel()
        model.load(
            substanceName: substance.name,
            category: substance.category,
            policy: DisclosurePolicy(profile: .curious),
            substance: substance,
        )

        #expect(model.nervewingData != nil)
        #expect(model.nervewingData?.reports.isEmpty == false)
    }
}
