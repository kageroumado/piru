import Foundation
import Testing
@testable import Piru

/// The parts of a substance page that treat Japanese prose differently from English.
@Suite("Japanese prose")
@MainActor
struct JapaneseProseTests {
    @Test
    func `A Japanese character counts as two letters of room`() {
        #expect(ProseLength.width("MDMA") == 4)
        #expect(ProseLength.width("ケタミン") == 8)
        #expect(ProseLength.width("5-HT2A受容体") == 12)
        #expect(!ProseLength.exceeds(8, "ケタミン"))
        #expect(ProseLength.exceeds(7, "ケタミン"))
    }

    @Test
    func `A long headline splits at the semicolon in English and the full stop in Japanese`() {
        let english = HowItWorksSection.splitHeadline(
            "Serotonin-norepinephrine-dopamine releasing agent; also a weak 5-HT2A agonist",
        )
        #expect(english?.lead == "Serotonin-norepinephrine-dopamine releasing agent")
        #expect(english?.rest == "also a weak 5-HT2A agonist")

        let japanese = HowItWorksSection.splitHeadline(
            "セロトニン・ノルアドレナリン・ドパミンの放出薬です。5-HT2A受容体にも弱い作動作用を示します。",
        )
        #expect(japanese?.lead == "セロトニン・ノルアドレナリン・ドパミンの放出薬です。")
        #expect(japanese?.rest == "5-HT2A受容体にも弱い作動作用を示します。")
    }

    @Test
    func `A short headline, or one long sentence, stays whole`() {
        #expect(HowItWorksSection.splitHeadline("GABA-A agonist; sedative") == nil)
        #expect(HowItWorksSection.splitHeadline(String(repeating: "薬", count: 60) + "。") == nil)
    }

    @Test
    func `A safety note is not cut inside a number`() {
        let note = "Four deaths were reported with 5-IT at 0.4-1.2 mg/L in blood. Three involved others."
        #expect(SubstanceReadModel.firstSentence(note) == "Four deaths were reported with 5-IT at 0.4-1.2 mg/L in blood.")
        #expect(SubstanceReadModel.firstSentence("Life-threatening serotonin toxicity. Do not combine.")
            == "Life-threatening serotonin toxicity.")
    }

    @Test
    func `The pharma table is searched by the shown title and the canonical name`() {
        let row = PharmaTableRow(
            name: "Ketamine", title: "ケタミン", category: .dissociative, mechanismLabel: nil, halfLifeMin: nil,
            tmaxMin: nil, bioavailabilityPct: nil, cmaxNgPerMl: nil, proteinBindingPct: nil, vdLPerKg: nil,
            clearanceMlPerMinPerKg: nil,
        )
        #expect(row.matches("ケタ"))
        #expect(row.matches("keta"))
        #expect(!row.matches("MDMA"))
    }

    @Test
    func `Receptor search finds a substance by a canonical name passed beside the query`() {
        let hits = SubstanceStore.shared.bindings(substanceContains: "ケタミン", orNamed: ["Ketamine"])
        #expect(!hits.isEmpty)
        #expect(hits.allSatisfy { $0.substanceName == "Ketamine" })
        #expect(SubstanceStore.shared.bindings(substanceContains: "ケタミン").isEmpty)
    }

    @Test
    func `Reference prose ships in Japanese and leaves an unknown text alone`() throws {
        let path = try #require(Bundle.main.path(forResource: "ja", ofType: "lproj"))
        let japanese = try #require(Bundle(path: path))
        let shown = japanese.localizedString(forKey: "lucid dreams", value: nil, table: "SubstanceReference")
        #expect(shown == "明晰夢")
        #expect(ReferenceProse.localized("not a text of the database") == "not a text of the database")
    }
}
