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

    @Test(arguments: ["コンサータ", "こんさーた", "ｺﾝｻｰﾀ", "こんさー"])
    func `Japanese product searches pass the catalog key to Quick Log`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches(query, limit: 5).first)
        let product = try #require(match.matchedAlias)
        #expect(match.substance.name == "Methylphenidate")
        #expect(product == "Concerta")
        #expect(match.matchedBrand == product)
        #expect(SubstanceLibrary.releaseForm(for: product) == "XR")
    }

    @Test(arguments: ["レクサプロ", "れくさぷろ", "ﾚｸｻﾌﾟﾛ"])
    func `Japanese Lexapro search resolves the S isomer alias`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches(query, limit: 5).first)
        let product = try #require(match.matchedAlias)
        #expect(product == "Lexapro")
        #expect(match.displayName == "レクサプロ")
        #expect(SubstanceLibrary.isomer(for: product) == "S")
    }

    @Test(arguments: ["エビリファイ", "えびりふぁい", "ｴﾋﾞﾘﾌｧｲ"])
    func `Japanese Abilify search keeps the product and its Japanese title`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches(query, limit: 5).first)
        #expect(match.substance.name == "Aripiprazole")
        #expect(match.matchedAlias == "Abilify")
        #expect(match.displayName == "エビリファイ")
    }

    @Test(arguments: ["セディール", "せでぃーる", "ｾﾃﾞｨｰﾙ"])
    func `Sediel search uses its catalog ingredient and label`(query: String) throws {
        let ingredient = Substance(name: "Tandospirone", aliases: [], category: .other, defaultRoute: .oral, routes: [], effects: [])
        let matches = SubstanceStore.rankedSearch(
            query, nameIndex: ["tandospirone": 1],
            aliasIndex: ["sediel": 1, "セディール": 1],
            aliasDisplayIndex: ["sediel": "Sediel", "セディール": "セディール"],
            idToSubstance: [1: ingredient], limit: 1,
        )
        let match = try #require(matches.first)
        #expect(match.substance.name == "Tandospirone")
        #expect(match.matchedAlias == "Sediel")
        #expect(match.displayName == "セディール")
    }

    @Test
    func `Japanese brands match full width Latin characters in a kana query`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches("ぱきしるＣＲ", limit: 1).first)
        #expect(match.matchedAlias == "Paxil CR")
        #expect(match.displayName == "パキシルCR")
    }

    @Test(arguments: ["ボルズィ", "ぼるずぃ", "ﾎﾞﾙｽﾞｨ"])
    func `Vorzzz is searchable under its Japanese product name`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches(query, limit: 5).first)
        #expect(match.substance.name == "Vornorexant")
        #expect(match.matchedAlias == "Vorzzz")
    }

    @Test(arguments: ["ソラナックス", "そらなっくす", "ｿﾗﾅｯｸｽ"])
    func `The Japanese catalog name of an oral product stays searchable`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches(query, limit: 5).first)
        #expect(match.substance.name == "Alprazolam")
        #expect(match.substance.defaultRoute == .oral)
        #expect(match.matchedAlias == "ソラナックス")
    }

    @Test
    func `Meilax retains the released catalog identity of ethyl loflazepate`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let match = try #require(SubstanceLibrary.searchMatches("メイラックス", limit: 5).first)
        #expect(match.substance.name == "Ronlax")
        #expect(match.matchedAlias == "Meilax")
    }

    @Test
    func `An explicit oral product cannot replace a catalog alias owner or select a nonoral default`() {
        let oral = Substance(name: "Diazepam", aliases: [], category: .depressant, defaultRoute: .oral, routes: [], effects: [])
        let nonoral = Substance(name: "Diazepam", aliases: [], category: .depressant, defaultRoute: .intravenous, routes: [], effects: [])
        let names: [String: Int64] = ["diazepam": 1]
        let wrongOwner = SubstanceStore.rankedSearch(
            "セルシン", nameIndex: names, aliasIndex: ["cercine tablets": 2], aliasDisplayIndex: ["cercine tablets": "Cercine Tablets"],
            idToSubstance: [1: oral], limit: 5,
        )
        let wrongRoute = SubstanceStore.rankedSearch(
            "セルシン", nameIndex: names, aliasIndex: [:], aliasDisplayIndex: [:], idToSubstance: [1: nonoral], limit: 5,
        )
        #expect(wrongOwner.isEmpty)
        #expect(wrongRoute.isEmpty)
    }

    @Test
    func `Product labels depend on the selected language and the substance`() {
        #expect(LocalizedProductName.displayName("Concerta", for: "Methylphenidate", inJapanese: true) == "コンサータ")
        #expect(LocalizedProductName.displayName("Concerta", for: "Methylphenidate", inJapanese: false) == "Concerta")
        #expect(LocalizedProductName.displayName("Concerta", for: "Citalopram", inJapanese: true) == "Concerta")
        #expect(LocalizedProductName.displayName("Lexapro", for: "Citalopram", inJapanese: true) == "レクサプロ")
        #expect(LocalizedProductName.displayName("Abilify", for: "Aripiprazole", inJapanese: true) == "エビリファイ")
        #expect(LocalizedProductName.displayName("Ritalin LA", for: "Methylphenidate", inJapanese: true) == "Ritalin LA")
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
}
