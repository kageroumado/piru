import Foundation
import Testing
@testable import Piru

@Suite("SubstanceShareText")
struct SubstanceShareTextTests {
    private let route = SubstanceRoute(
        route: .oral,
        unit: "mg",
        doses: DoseRange(threshold: 5, light: 10 ... 20, common: 20 ... 40, strong: 40 ... 80, heavy: 80),
        duration: DurationProfile(
            onset: DurationRange(min: 15, max: 30),
            comeup: DurationRange(min: 15, max: 30),
            peak: DurationRange(min: 60, max: 120),
            offset: DurationRange(min: 30, max: 60),
            afterglow: nil,
            total: nil,
        ),
    )

    private var substance: Substance {
        Substance(
            name: "TestSubstance",
            aliases: [],
            category: .stimulant,
            defaultRoute: .oral,
            routes: [route],
            effects: [],
            subjectiveEffects: [
                SubjectiveEffect(name: "Stimulation", description: ""),
                SubjectiveEffect(name: "euphoria", description: ""),
            ],
        )
    }

    private func text(_ detail: ShareDetailLevel, route: SubstanceRoute?) -> String {
        SubstanceShareText(SubstanceShareCard(substance: substance, route: route, molecule: nil, detail: detail)).text
    }

    @Test
    func `Every level carries the title, the whole dose ladder and the site`() {
        for detail in ShareDetailLevel.allCases {
            let lines = text(detail, route: route).components(separatedBy: "\n")
            #expect(lines.first?.hasPrefix("TestSubstance · ") == true)
            #expect(lines.count { $0.hasSuffix(" mg") } == 5)
            #expect(lines.last == "piruapp.com")
        }
    }

    @Test
    func `Effects appear from Standard up, as on the card`() {
        #expect(!text(.minimal, route: route).contains("Stimulation"))
        #expect(text(.standard, route: route).contains("Stimulation"))
        #expect(text(.rich, route: route).contains("Stimulation and Euphoria"))
    }

    @Test
    func `A substance with no route has no dose or duration lines`() {
        let shared = text(.minimal, route: nil)
        #expect(!shared.contains("mg"))
        #expect(shared.components(separatedBy: "\n\n").count == 2)
    }
}
