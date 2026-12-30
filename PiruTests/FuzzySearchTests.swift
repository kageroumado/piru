import Foundation
import Testing
@testable import Piru

@Suite("Fuzzy Search")
struct FuzzySearchTests {
    // MARK: - Levenshtein Distance (tested via search behavior)

    @Test
    func `Fuzzy matches single-character typo`() {
        // "Sertrline" (missing 'a') should fuzzy-match "Sertraline"
        let results = SubstanceLibrary.search("sertrline")
        let hasSertraline = results.contains { $0.name.lowercased() == "sertraline" }
        #expect(hasSertraline, "Expected fuzzy match for 'sertrline' -> 'Sertraline'")
    }

    @Test
    func `Fuzzy matches transposed characters`() {
        // "Caffiene" (i/e transposed) should fuzzy-match "Caffeine"
        let results = SubstanceLibrary.search("caffiene")
        let hasCaffeine = results.contains { $0.name.lowercased() == "caffeine" }
        #expect(hasCaffeine, "Expected fuzzy match for 'caffiene' -> 'Caffeine'")
    }

    @Test
    func `Short queries only use exact/prefix/contains, not fuzzy`() {
        // "qqq" is 3 chars and doesn't substring-match any substance name
        // It should NOT fuzzy match because fuzzy requires >= 4 chars
        let results = SubstanceLibrary.search("qqq")
        #expect(results.isEmpty)
    }

    @Test
    func `Exact match still preferred over fuzzy`() {
        let results = SubstanceLibrary.search("caffeine")
        guard let first = results.first else {
            #expect(Bool(false), "Expected at least one result for 'caffeine'")
            return
        }
        #expect(first.name.lowercased() == "caffeine")
    }

    @Test
    func `Fuzzy does not match completely unrelated substances`() {
        let results = SubstanceLibrary.search("xyzzyplugh")
        #expect(results.isEmpty, "Completely unrelated query should match nothing")
    }

    // MARK: - Deterministic tier order

    @Test(arguments: ["ibuprofen", "İbuprofen", "İBU"])
    func `A dotted capital I finds the name`(query: String) {
        let substance = Substance(name: "ibuprofen", aliases: [], category: .stimulant, defaultRoute: .oral, routes: [], effects: [])
        let ranked = SubstanceStore.rankedSearch(
            query, nameIndex: ["ibuprofen": 1], aliasIndex: [:], aliasDisplayIndex: [:],
            idToSubstance: [1: substance], limit: 5,
        )
        #expect(ranked.map(\.substance.name) == ["ibuprofen"])
    }

    @Test(arguments: ["ジアゼパム", "じあぜぱむ", "ｼﾞｱｾﾞﾊﾟﾑ", "じあぜ", "あぜ"])
    func `Japanese title searches accept hiragana and either width of katakana`(query: String) {
        let substance = Substance(name: "Diazepam", aliases: [], category: .depressant, defaultRoute: .oral, routes: [], effects: [])
        let alias = "ジアゼパム"
        let ranked = SubstanceStore.rankedSearch(
            query, nameIndex: ["diazepam": 1], aliasIndex: [alias: 1], aliasDisplayIndex: [alias: alias],
            idToSubstance: [1: substance], limit: 5,
        )
        #expect(ranked.map(\.substance.name) == ["Diazepam"])
    }

    @Test(arguments: ["ボルズィ", "ぼるずぃ", "ボルズイ", "ぼるずい", "ﾎﾞﾙｽﾞｨ", "ルズイ"])
    func `A small kana typed full size still finds the name`(query: String) {
        let substance = Substance(name: "Vornorexant", aliases: [], category: .depressant, defaultRoute: .oral, routes: [], effects: [])
        let alias = "ボルズィ"
        let ranked = SubstanceStore.rankedSearch(
            query, nameIndex: ["vornorexant": 1], aliasIndex: [alias: 1], aliasDisplayIndex: [alias: alias],
            idToSubstance: [1: substance], limit: 5,
        )
        #expect(ranked.map(\.substance.name) == ["Vornorexant"])
        #expect(KanaQuery.looseKey(for: "diazepam") == nil)
    }

    @Test
    func `KanaQuery folds hiragana, katakana, halfwidth, and NFD combining marks via pure scalar math`() {
        #expect(KanaQuery.alternatives(for: "じあぜ") == ["ジアゼ"])
        #expect(KanaQuery.alternatives(for: "ジアゼ") == ["じあぜ"])
        #expect(KanaQuery.alternatives(for: "ｼﾞｱｾﾞﾊﾟﾑ") == ["ジアゼパム", "じあぜぱむ"])
        #expect(KanaQuery.alternatives(for: "こーひー") == ["コーヒー"])
        // NFD decomposed じ (し + U+3099) folds into precomposed katakana; Swift
        // String canonical equivalence already treats NFD and NFC hiragana as equal.
        #expect(KanaQuery.alternatives(for: "し\u{3099}あせ\u{3099}") == ["ジアゼ"])
        // Voicing stays distinct: タ never folds into ダ/だ.
        #expect(KanaQuery.alternatives(for: "タ") == ["た"])
        #expect(KanaQuery.alternatives(for: "ダ") == ["だ"])
        // Non-kana text produces no alternatives.
        #expect(KanaQuery.alternatives(for: "diazepam").isEmpty)
    }

    @Test
    func `Ranked search orders each tier by length then name`() {
        let names = ["methylphenidate", "methadone", "meth", "methamphetamine", "dimethyltryptamine", "trimethoprim", "methylone"]
        var nameIndex: [String: Int64] = [:]
        var byID: [Int64: Substance] = [:]
        for (offset, name) in names.enumerated() {
            let id = Int64(offset)
            nameIndex[name] = id
            byID[id] = Substance(name: name, aliases: [], category: .stimulant, defaultRoute: .oral, routes: [], effects: [])
        }
        let ranked = SubstanceStore.rankedSearch(
            "meth", nameIndex: nameIndex, aliasIndex: [:], aliasDisplayIndex: [:],
            idToSubstance: byID, limit: 50,
        ).map(\.substance.name)
        #expect(ranked == [
            "meth", "methadone", "methylone", "methamphetamine", "methylphenidate",
            "trimethoprim", "dimethyltryptamine",
        ])
    }

    // MARK: - Hyphen-insensitive matching & chemical-code fuzzy guard

    @Test(arguments: [
        ("2cg5", "2C-G-5"),
        ("2c g 5", "2C-G-5"),
        ("2ct7", "2C-T-7"),
        ("2cb", "2C-B"),
        ("5mapb", "5-MAPB"),
        ("4acodmt", "4-AcO-DMT"),
    ])
    @MainActor
    func `Hyphenless chemical queries match canonical substances and keep canonical display names`(
        query: String,
        expected: String,
    ) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hits = SubstanceLibrary.searchMatches(query, limit: 10)
        let first = try #require(hits.first, "Expected a hit for '\(query)'")
        #expect(first.substance.name == expected)
        #expect(first.displayName == expected)
        #expect(first.matchedAlias == nil)
    }

    @Test
    @MainActor
    func `Chemical codes do not fuzzy-match distinct neighboring molecules`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let twoCG5 = SubstanceLibrary.searchMatches("2c-g-5", limit: 20).map(\.substance.name)
        #expect(twoCG5 == ["2C-G-5"])

        let twoCG5Compact = SubstanceLibrary.searchMatches("2cg5", limit: 20).map(\.substance.name)
        #expect(twoCG5Compact == ["2C-G-5"])

        // An unknown chemical code must stay empty instead of suggesting another molecule.
        #expect(SubstanceLibrary.searchMatches("2c-g-9", limit: 10).isEmpty)

        let twoCB = SubstanceLibrary.searchMatches("2c-b", limit: 20).map(\.substance.name)
        #expect(twoCB.first == "2C-B")
        #expect(!twoCB.contains("2C-I"))
        #expect(!twoCB.contains("2C-E"))

        let fiveAPB = SubstanceLibrary.searchMatches("5-apb", limit: 20).map(\.substance.name)
        #expect(fiveAPB.first == "5-APB")
        #expect(!fiveAPB.contains("6-APB"))
    }

    // MARK: - Generic chemical class affixes

    @Test
    func `A shared chemical class affix alias does not replace the substance title`() {
        let names = ["25B-NBOMe", "25C-NBOMe", "25I-NBOMe", "25N-NBOMe", "2C-P-NBOMe"]
        var nameIndex: [String: Int64] = [:]
        var byID: [Int64: Substance] = [:]
        for (offset, name) in names.enumerated() {
            let id = Int64(offset + 1)
            nameIndex[name.lowercased()] = id
            byID[id] = Substance(
                name: name,
                aliases: name == "2C-P-NBOMe" ? ["NBOMe"] : [],
                category: .psychedelic,
                defaultRoute: .sublingual,
                routes: [],
                effects: [],
            )
        }
        let hits = SubstanceStore.rankedSearch(
            "NBOMe",
            nameIndex: nameIndex,
            aliasIndex: ["nbome": 5],
            aliasDisplayIndex: ["nbome": "NBOMe"],
            idToSubstance: byID,
            limit: 20,
        )
        #expect(hits.count == 5)
        #expect(hits.allSatisfy { $0.displayName != "NBOMe" && $0.matchedAlias == nil })
        #expect(hits.first { $0.substance.name == "2C-P-NBOMe" }?.displayName == "2C-P-NBOMe")
    }

    @Test(arguments: ["NBOMe", "nbome"])
    @MainActor
    func `Searching NBOMe never titles 2C-P-NBOMe as bare NBOMe`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hits = SubstanceLibrary.searchMatches(query, limit: 30)
        #expect(!hits.isEmpty)
        for hit in hits {
            #expect(hit.displayName.caseInsensitiveCompare("NBOMe") != .orderedSame, "unexpected bare NBOMe title on \(hit.substance.name)")
        }
        let twoCP = try #require(hits.first { $0.substance.name == "2C-P-NBOMe" })
        #expect(twoCP.displayName == "2C-P-NBOMe")
        #expect(twoCP.matchedAlias == nil)
    }

    // MARK: - Pharmacopeia impurity filtering, cross-word boundary guard & exact canonical ranking

    @Test
    @MainActor
    func `Pharmacopeia impurity and related-compound aliases are excluded from search suggestions`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let caffeineHits = SubstanceLibrary.searchMatches("Caffeine", limit: 20)
        #expect(caffeineHits.first?.substance.name == "Caffeine")
        #expect(!caffeineHits.contains { ($0.matchedAlias ?? "").localizedCaseInsensitiveContains("impurity") })
        #expect(!caffeineHits.contains { $0.substance.name == "Theophylline" && ($0.matchedAlias ?? "").localizedCaseInsensitiveContains("caffeine") })

        #expect(SubstanceStore.isPharmacopeiaStandardAlias("caffeine impurity a"))
        #expect(SubstanceStore.isPharmacopeiaStandardAlias("candesartan cilexetil related compound g"))
        #expect(!SubstanceStore.isPharmacopeiaStandardAlias("caffeine"))
        #expect(!SubstanceStore.isPharmacopeiaStandardAlias("concerta"))
    }

    @Test
    func `Compact word matching never bridges across whitespace word boundaries`() {
        #expect(!SubstanceStore.compactWordContains("lsd", in: "methizol sd", rawQuery: "lsd"))
        #expect(!SubstanceStore.compactWordContains("thc", in: "numark max strength congestion relief", rawQuery: "thc"))
        #expect(!SubstanceStore.compactWordContains("thc", in: "apremilast hcs", rawQuery: "thc"))
        #expect(!SubstanceStore.compactWordContains("pcp", in: "acido tranexamico apc pharmlog", rawQuery: "pcp"))

        // Intra-word hyphenated chemical tokens still match cleanly at token boundaries.
        #expect(SubstanceStore.compactWordContains("2cb", in: "bk-2c-b", rawQuery: "2cb"))
        #expect(SubstanceStore.compactWordContains("acodmt", in: "4-aco-dmt", rawQuery: "acodmt"))
        #expect(SubstanceStore.compactWordContains("2cg", in: "2c-g-5", rawQuery: "2c g"))
    }

    @Test(arguments: ["Caffeine", "Alcohol", "Clotrimazole"])
    @MainActor
    func `Exact canonical substance always outranks combination products in Quick Log search`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()

        let libraryMatches = SubstanceLibrary.searchMatches(query, limit: 10)
        let bundledCombos: [(entry: CustomSubstanceEntry, isExact: Bool)] = SubstanceStore.shared
            .searchCombinationProductMatches(query, limit: 3)
            .compactMap { match in
                match.product.asCustomSubstanceEntry().map { (entry: $0, isExact: match.isExact) }
            }

        let merged = QuickLogSearchMerger.merge(
            query: query,
            recentCards: [],
            userCombinations: [],
            bundledCombinations: bundledCombos,
            everydayHits: [],
            libraryMatches: libraryMatches,
            customSubstances: [],
        )

        let first = try #require(merged.first, "Expected Quick Log results for '\(query)'")
        guard case let .library(match) = first else {
            Issue.record("Expected exact canonical library hit at #1 for '\(query)', got \(first)")
            return
        }
        #expect(match.substance.name.caseInsensitiveCompare(query) == .orderedSame)
    }

    @Test
    @MainActor
    func `Quick Log's combination matches equal a fresh search for each query, repeated or returned to`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let content = QuickLogContentModel()
        #expect(!content.combinationProductMatches(for: "Excedrin").isEmpty)

        for query in ["Excedrin", "Excedrin", "exc", "Caffeine", "Excedrin", "", "zzqx", "exc"] {
            let fresh = SubstanceStore.shared.searchCombinationProductMatches(query, limit: 3)
            let kept = content.combinationProductMatches(for: query)
            #expect(kept.map(\.product) == fresh.map(\.product), "products for '\(query)'")
            #expect(kept.map(\.tier) == fresh.map(\.tier), "tiers for '\(query)'")
        }
    }

    @Test
    @MainActor
    func `All seven chemical hardening queries still resolve cleanly`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        for (query, expected) in [
            ("2cb", "2C-B"),
            ("2cg5", "2C-G-5"),
            ("4acodmt", "4-AcO-DMT"),
            ("5mapb", "5-MAPB"),
            ("2c-g-5", "2C-G-5"),
        ] {
            let first = try #require(SubstanceLibrary.searchMatches(query, limit: 10).first)
            #expect(first.substance.name == expected)
        }
        let nbomeHits = SubstanceLibrary.searchMatches("NBOMe", limit: 20).map(\.substance.name)
        #expect(nbomeHits.contains("25I-NBOMe"))
        let twentyFiveIHits = SubstanceLibrary.searchMatches("25I", limit: 20).map(\.substance.name)
        #expect(twentyFiveIHits.contains("25I-NBOMe"))
    }
}
