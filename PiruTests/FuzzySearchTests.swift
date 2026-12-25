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
}
