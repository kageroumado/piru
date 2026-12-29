import Foundation
import Testing
@testable import Piru

@Suite("Label Matcher")
struct LabelMatcherTests {
    // MARK: - Strength parsing

    @Test
    func `Parses whole-milligram strength`() {
        let s = LabelMatcher.parseStrength("36 mg")
        #expect(s?.amount == 36)
        #expect(s?.unit == "mg")
    }

    @Test
    func `Parses decimal strength with no space`() {
        let s = LabelMatcher.parseStrength("0.5mg")
        #expect(s?.amount == 0.5)
        #expect(s?.unit == "mg")
    }

    @Test
    func `Normalizes mcg to micrograms`() {
        #expect(LabelMatcher.parseStrength("500 mcg")?.unit == "µg")
        #expect(LabelMatcher.parseStrength("500 µg")?.unit == "µg")
    }

    @Test
    func `Reads strength from an openFDA per-unit string`() {
        let s = LabelMatcher.parseStrength("36 mg/1")
        #expect(s?.amount == 36)
        #expect(s?.unit == "mg")
    }

    @Test
    func `Finds strength embedded in a label line`() {
        let s = LabelMatcher.parseStrength("Concerta 36 mg extended release")
        #expect(s?.amount == 36)
        #expect(s?.unit == "mg")
    }

    @Test
    func `No strength returns nil`() {
        #expect(LabelMatcher.parseStrength("Concerta tablets") == nil)
    }

    @Test
    func `Does not misread a number glued to letters`() {
        #expect(LabelMatcher.parseStrength("lot AB12mg9") == nil)
    }

    // MARK: - Route mapping

    @Test
    func `Maps openFDA routes to Piru routes`() {
        #expect(LabelMatcher.route(fromOpenFDA: ["ORAL"]) == .oral)
        #expect(LabelMatcher.route(fromOpenFDA: ["NASAL"]) == .insufflation)
        #expect(LabelMatcher.route(fromOpenFDA: ["SUBLINGUAL"]) == .sublingual)
        #expect(LabelMatcher.route(fromOpenFDA: []) == nil)
        #expect(LabelMatcher.route(fromOpenFDA: ["UNKNOWNBODYSITE"]) == nil)
    }

    // MARK: - OCR resolution

    @Test
    func `Resolves a brand name to its canonical substance, keeping the brand`() {
        let resolved = LabelMatcher.resolve(ocrText: "Concerta 36 mg")
        #expect(resolved?.canonicalName == "Methylphenidate")
        #expect(resolved?.brandName == "Concerta")
        #expect(resolved?.strength == 36)
        #expect(resolved?.unit == "mg")
    }

    @Test
    func `Resolves a canonical name with no brand tag`() {
        let resolved = LabelMatcher.resolve(ocrText: "Caffeine")
        #expect(resolved?.canonicalName.lowercased() == "caffeine")
        #expect(resolved?.brandName == nil)
    }

    @Test
    func `Unknown text does not resolve`() {
        #expect(LabelMatcher.resolve(ocrText: "Nutrition Facts") == nil)
    }

    @Test
    func `Best candidate strips strength for a manual-search fallback`() {
        #expect(LabelMatcher.bestCandidate(in: "Rilatine 20 mg") == "Rilatine")
    }

    @Test
    func `A leading number that is part of the name is not stripped`() {
        // Only a number *with a unit* is a strength; "5" here belongs to "5-HTP".
        #expect(LabelMatcher.bestCandidate(in: "5-HTP 100 mg") == "5-HTP")
    }

    // MARK: - One compiled strength pattern

    @Test(arguments: [
        "Concerta 36 mg", "5-HTP 100 mg", "Vitamin D3 1000 IU", "Melatonin 0.5mg tablets", "B12 500 mcg",
        "Amoxicillin 250mg/5ml", "1.5 g", "Ibuprofen 200MG", "Diazepam 2 mg 10 mg", "x36 mg", "36 mgs",
        "Ritalin LA 20 µg", "", "   ",
    ])
    func `The best candidate matches stripping strengths with a fresh pattern`(text: String) {
        let stripped = text.replacingOccurrences(
            of: #"(?<![\w.])\d+(?:\.\d+)?\s*(µg|mcg|ug|mg|g|ml|iu)(?![\w])"#,
            with: " ",
            options: [.regularExpression, .caseInsensitive],
        )
        let cleaned = stripped.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let whole = cleaned.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let words = cleaned
            .map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { $0.count >= 4 && $0.rangeOfCharacter(from: .letters) != nil }
            .sorted { $0.count > $1.count }
        let expected = whole.count >= 3 ? whole : words.first ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(LabelMatcher.bestCandidate(in: text) == expected)
    }

    @Test(arguments: ["Methylphenidat 36 mg", "Concertta", "Ibuprofn 200 mg", "Seroquell", "zzzz qqqq"])
    @MainActor
    func `The fuzzy pass alone resolves text with no exact hit as the full cascade does`(text: String) async {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(LabelMatcher.resolve(ocrText: text, matching: .exact) == nil)
        let fuzzy = LabelMatcher.resolve(ocrText: text, matching: .fuzzy)
        let cascade = LabelMatcher.resolve(ocrText: text, matching: .exactThenFuzzy)
        #expect(fuzzy?.substance.name == cascade?.substance.name)
        #expect(fuzzy?.brandName == cascade?.brandName)
    }
}
