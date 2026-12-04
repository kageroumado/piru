import Foundation
import Testing
@testable import Piru

@Suite("InflectedString")
struct InflectedStringTests {
    private let english = Locale(identifier: "en_US")

    @Test
    func `Inflection markup resolves to agreeing English`() {
        let count = 2
        #expect(String(inflecting: "^[\(count) item](inflect: true)", locale: english) == "2 items")
        let one = 1
        #expect(String(inflecting: "^[\(one) item](inflect: true)", locale: english) == "1 item")
    }

    @Test
    func `No markup survives into the string`() {
        let count = 3
        let text = String(inflecting: "^[\(count) item](inflect: true), all logged today", locale: english)
        #expect(text == "3 items, all logged today")
        #expect(!text.contains("inflect"))
    }

    /// Foundation's inflection engine leaves Russian as written, so the Russian
    /// catalog spells each counted phrase out as CLDR plural forms.
    @Test(arguments: [
        (1, "1 доза"), (2, "2 дозы"), (5, "5 доз"), (11, "11 доз"), (21, "21 доза"), (22, "22 дозы"), (25, "25 доз"),
    ])
    func `Russian counts agree in their three forms`(count: Int, expected: String) throws {
        let path = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try #require(Bundle(path: path))
        let text = AttributedString(
            localized: "^[\(count) dose](inflect: true)", bundle: russian, locale: Locale(identifier: "ru_RU"),
        )
        #expect(String(text.characters) == expected)
    }

    /// A Turkish noun after a number stays singular, so the catalog writes each
    /// counted phrase plainly.
    @Test(arguments: [(1, "1 doz"), (3, "3 doz")])
    func `Turkish counts keep the noun singular`(count: Int, expected: String) throws {
        let path = try #require(Bundle.main.path(forResource: "tr", ofType: "lproj"))
        let turkish = try #require(Bundle(path: path))
        let text = AttributedString(
            localized: "^[\(count) dose](inflect: true)", bundle: turkish, locale: Locale(identifier: "tr_TR"),
        )
        #expect(String(text.characters) == expected)
    }
}
