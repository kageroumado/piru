import Foundation
import Testing
@testable import Piru

@Suite("LocalizedSubstanceName")
struct LocalizedSubstanceNameTests {
    private let names: [String: [String: String]] = [
        "ketamine": ["es": "Ketamina", "ja": "ケタミン", "zh-Hans": "氯胺酮", "zh-Hant": "愷他命"],
        "caffeine": ["es": "Cafeína"],
    ]

    @Test
    func `App localizations map to the table's language tags`() {
        func tag(_ localization: String) -> String? {
            LocalizedSubstanceName.language(for: ContentLanguage(localization: localization))
        }
        #expect(tag("es") == "es")
        #expect(tag("es-419") == "es")
        #expect(tag("zh-Hans") == "zh-Hans")
        #expect(tag("zh-Hant") == "zh-Hant")
        #expect(tag("zh-HK") == "zh-Hant")
        #expect(tag("zh-TW") == "zh-Hant")
        #expect(tag("ko") == "ko")
        #expect(tag("ko-KR") == "ko")
        #expect(tag("ja-JP") == "ja")
        #expect(tag("pt-BR") == "pt-BR")
        #expect(tag("pt-PT") == "pt-BR")
        #expect(tag("ru") == "ru")
        #expect(tag("ru-RU") == "ru")
        #expect(tag("tr") == "tr")
        #expect(tag("tr-TR") == "tr")
        #expect(tag("en") == nil)
        #expect(tag("Base") == nil)
    }

    @Test
    func `Spanish resolves substance text as English`() {
        #expect(!ContentLanguage.es.isChinese)
        #expect(ContentLanguage.es.clauses(column: "language") == ContentLanguage.en.clauses(column: "language"))
    }

    @Test
    func `Each language gets its own name`() {
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "es", in: names) == "Ketamina")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "ja", in: names) == "ケタミン")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "zh-Hans", in: names) == "氯胺酮")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "zh-Hant", in: names) == "愷他命")
    }

    @Test
    func `English and missing languages keep the canonical name`() {
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: nil, in: names) == nil)
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Caffeine", language: "zh-Hans", in: names) == nil)
        #expect(LocalizedSubstanceName.resolve(canonicalName: "2C-B", language: "es", in: names) == nil)
    }

    @Test
    func `Traditional Chinese falls back to Simplified Chinese when no distinct zh-Hant title exists`() {
        let partial: [String: [String: String]] = [
            "ketamine": ["zh-Hans": "氯胺酮", "zh-Hant": "愷他命"],
            "2-aminoindane": ["zh-Hans": "2-氨基茚满"],
            "hant-only": ["zh-Hant": "僅繁體"],
        ]
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "zh-Hant", in: partial) == "愷他命")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "2-Aminoindane", language: "zh-Hant", in: partial) == "2-氨基茚满")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "hant-only", language: "zh-Hans", in: partial) == nil)
    }

    @Test
    func `Lookup is case-insensitive on the canonical name`() {
        #expect(LocalizedSubstanceName.resolve(canonicalName: "KETAMINE", language: "es", in: names) == "Ketamina")
    }

    @Test
    func `An English app language never shows a localized name`() {
        // The test host runs in English, so the installed table is never consulted.
        #expect(LocalizedSubstanceName.appLanguage == nil)
        #expect(!LocalizedSubstanceName.isAvailable)
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine") == nil)
    }

    @Test
    func `The database carries Korean and French titles`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "ko") == "케타민")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Diphenhydramine", language: "ko") == "디펜히드라민")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Ketamine", language: "fr") == "Kétamine")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Acetaminophen", language: "fr") == "Paracétamol")
        // A code name has no title in either language.
        #expect(LocalizedSubstanceName.resolve(canonicalName: "2C-B", language: "ko") == nil)
        #expect(LocalizedSubstanceName.resolve(canonicalName: "2C-B", language: "fr") == nil)
    }

    @Test
    func `The database carries Japanese titles and finds them`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Doxycycline", language: "ja") == "ドキシサイクリン")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "Methadone", language: "ja") == "メサドン")
        #expect(LocalizedSubstanceName.resolve(canonicalName: "2C-B", language: "ja") == nil)
        let hit = try #require(SubstanceLibrary.searchMatches("ドキシサイクリン", limit: 5).first)
        #expect(hit.substance.name == "Doxycycline")
    }

    @Test
    func `Korean titles join the search index and still resolve to the canonical name`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hit = try #require(SubstanceLibrary.searchMatches("디펜히드라민", limit: 5).first)
        #expect(hit.substance.name == "Diphenhydramine")
        #expect(hit.matchedAlias == "디펜히드라민")
        // The English name keeps working.
        let english = try #require(SubstanceLibrary.searchMatches("diphenhydramine", limit: 5).first)
        #expect(english.substance.name == "Diphenhydramine")
    }

    @Test
    func `A Hangul query finds its substance while the last syllable is still being typed`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        // 디펜히드라민, as a Korean keyboard builds it: the open syllable 디페, then
        // 디펜 with its final consonant, then 디펞 while ㅎ waits for its vowel.
        for typed in ["디페", "디펜", "디펞", "디펜ㅎ", "디펜히드"] {
            let names = SubstanceLibrary.searchMatches(typed, limit: 8).map(\.substance.name)
            #expect(names.contains("Diphenhydramine"), "\(typed) found \(names)")
        }
        // A syllable that is complete and different does not match.
        #expect(!SubstanceLibrary.searchMatches("디판", limit: 8).map(\.substance.name).contains("Diphenhydramine"))
    }

    @Test
    func `French titles are searchable`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let accented = try #require(SubstanceLibrary.searchMatches("kétamine", limit: 5).first)
        #expect(accented.substance.name == "Ketamine")
        #expect(accented.matchedAlias == "Kétamine")
        let paracetamol = try #require(SubstanceLibrary.searchMatches("paracétamol", limit: 5).first)
        #expect(paracetamol.substance.name == "Acetaminophen")
    }

    @Test
    func `Localized names are searchable in English but never listed as aliases`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hit = try #require(SubstanceLibrary.searchMatches("Ketamina", limit: 5).first)
        #expect(hit.substance.name == "Ketamine")
        #expect(hit.matchedAlias == "Ketamina")
        let amitriptyline = try #require(SubstanceLibrary.lookup("Amitriptyline"))
        #expect(!amitriptyline.aliases.contains("Amitriptilina"))
        #expect(amitriptyline.secondaryLine(under: amitriptyline.displayTitle)?.contains("Amitriptilina") != true)
    }
}
