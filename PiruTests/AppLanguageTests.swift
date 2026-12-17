import Foundation
import Testing
@testable import Piru

@Suite("AppLanguage")
struct AppLanguageTests {
    /// A throwaway defaults domain standing in for both the app's own defaults
    /// and the app group.
    private func scratchDefaults() -> (UserDefaults, String) {
        let name = "piru.tests.language.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test
    func `Offers exactly the localizations the catalogs ship`() {
        let offered = AppLanguage.allCases.compactMap(\.localization)
        #expect(offered == ["en", "zh-Hans", "zh-Hant", "es", "es-ES", "ko", "ja", "fr", "pt-BR", "ru", "tr"])
        let shipped = Set(Bundle.main.localizations).subtracting(["Base"])
        #expect(Set(offered).isSubset(of: shipped))
    }

    @Test
    func `Each language is named in itself; System is named by the caller`() {
        #expect(AppLanguage.system.nativeName == nil)
        #expect(AppLanguage.simplifiedChinese.nativeName == "简体中文")
        #expect(AppLanguage.spanish.nativeName == "Español")
        #expect(AppLanguage.korean.nativeName == "한국어")
        #expect(AppLanguage.japanese.nativeName == "日本語")
        #expect(AppLanguage.portugueseBrazil.nativeName == "Português (Brasil)")
        #expect(AppLanguage.russian.nativeName == "Русский")
        #expect(AppLanguage.turkish.nativeName == "Türkçe")
    }

    @Test
    func `An AppleLanguages list reads as a choice only for an exact shipped localization`() {
        #expect(AppLanguage(appleLanguages: nil) == .system)
        #expect(AppLanguage(appleLanguages: []) == .system)
        #expect(AppLanguage(appleLanguages: ["zh-Hans"]) == .simplifiedChinese)
        #expect(AppLanguage(appleLanguages: ["es-ES", "en"]) == .spanishSpain)
        #expect(AppLanguage(appleLanguages: ["pt-BR"]) == .portugueseBrazil)
        #expect(AppLanguage(appleLanguages: ["ru"]) == .russian)
        #expect(AppLanguage(appleLanguages: ["tr"]) == .turkish)
        #expect(AppLanguage(appleLanguages: ["fr-FR", "en"]) == .system)
    }

    @Test
    func `System resolves to the device's best shipped language; a choice resolves to itself`() {
        let shipped = ["Base", "en", "zh-Hans", "zh-Hant", "es", "es-ES", "ja", "fr", "pt-BR", "ru", "tr"]
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["zh-Hans-FR", "en"], available: shipped) == "zh-Hans")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["es-MX"], available: shipped) == "es")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["fr-FR"], available: shipped) == "fr")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["ja-JP"], available: shipped) == "ja")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["pt-BR"], available: shipped) == "pt-BR")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["ru-RU"], available: shipped) == "ru")
        #expect(AppLanguage.resolvedLocalization(for: .system, preferred: ["tr-TR"], available: shipped) == "tr")
        #expect(AppLanguage.resolvedLocalization(for: .spanish, preferred: ["zh-Hans"], available: shipped) == "es")
    }

    @Test
    func `Saving writes AppleLanguages and the mirror; System clears both`() {
        let (own, ownName) = scratchDefaults()
        let (group, groupName) = scratchDefaults()
        defer {
            own.removePersistentDomain(forName: ownName)
            group.removePersistentDomain(forName: groupName)
        }

        AppLanguageStore.save(.traditionalChinese, in: own, group: group)
        #expect(own.stringArray(forKey: AppLanguageStore.appleLanguagesKey) == ["zh-Hant"])
        #expect(AppLanguageStore.storedChoice(in: own, domain: ownName, launchArgument: nil) == .traditionalChinese)
        #expect(AppLanguageStore.mirroredChoice(in: group) == .traditionalChinese)

        AppLanguageStore.save(.system, in: own, group: group)
        #expect(AppLanguageStore.storedChoice(in: own, domain: ownName, launchArgument: nil) == .system)
        #expect(AppLanguageStore.mirroredChoice(in: group) == .system)
    }

    @Test
    func `A launch argument outranks the stored choice`() {
        let (own, name) = scratchDefaults()
        defer { own.removePersistentDomain(forName: name) }
        AppLanguageStore.save(.english, in: own, group: nil)
        #expect(AppLanguageStore.storedChoice(in: own, domain: name, launchArgument: ["zh-Hant"]) == .traditionalChinese)
        #expect(AppLanguageStore.storedChoice(in: own, domain: name, launchArgument: nil) == .english)
    }

    @Test
    func `A missing or unknown mirror reads as System`() {
        let (group, name) = scratchDefaults()
        defer { group.removePersistentDomain(forName: name) }
        #expect(AppLanguageStore.mirroredChoice(in: nil) == .system)
        group.set("klingon", forKey: AppLanguageStore.mirrorKey)
        #expect(AppLanguageStore.mirroredChoice(in: group) == .system)
    }

    @Test
    func `The runtime locale swaps the language and keeps the region`() {
        let locale = AppLanguageRuntime.locale(for: "es", base: Locale(identifier: "en_FR"))
        #expect(locale.language.languageCode == .spanish)
        #expect(locale.region == .france)
    }

    @Test
    func `Every offered language maps to its content language`() {
        #expect(ContentLanguage(localization: "es-ES") == .es)
        #expect(ContentLanguage(localization: "zh-Hant") == .zhHant)
        #expect(ContentLanguage(localization: "zh-Hans") == .zhHans)
        #expect(ContentLanguage(localization: "en") == .en)
        // Korean, French, Portuguese, Russian and Turkish read the English substance text (the
        // database carries no prose in them); only the substance titles are localized.
        #expect(ContentLanguage(localization: "ko") == .ko)
        #expect(ContentLanguage(localization: "ko-KR") == .ko)
        #expect(ContentLanguage(localization: "ja-JP") == .ja)
        #expect(ContentLanguage(localization: "fr") == .fr)
        #expect(ContentLanguage(localization: "fr-CA") == .fr)
        #expect(ContentLanguage(localization: "pt-BR") == .ptBR)
        #expect(ContentLanguage(localization: "ru") == .ru)
        #expect(ContentLanguage(localization: "ru-UA") == .ru)
        #expect(ContentLanguage(localization: "tr") == .tr)
        #expect(ContentLanguage(localization: "tr-TR") == .tr)
        for language in [ContentLanguage.ko, .ja, .fr, .ptBR, .ru, .tr] {
            #expect(!language.isChinese)
            #expect(language.clauses(column: "language") == ContentLanguage.en.clauses(column: "language"))
        }
    }

    @Test
    func `Japanese accepts kana and Han in readable aliases`() {
        #expect(ContentLanguage.ja.writesScript(of: "アセトアミノフェン"))
        #expect(ContentLanguage.ja.writesScript(of: "くすり"))
        #expect(ContentLanguage.ja.writesScript(of: "漢方"))
        #expect(!ContentLanguage.en.writesScript(of: "アセトアミノフェン"))
        #expect(!ContentLanguage.ja.writesScript(of: "케타민"))
    }
}
