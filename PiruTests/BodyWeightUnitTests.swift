import Foundation
import Testing
@testable import Piru

@Suite("Body-weight units")
struct BodyWeightUnitTests {
    @Test
    func `Pounds under the US and UK systems, kilograms elsewhere`() {
        #expect(UnitMass.bodyWeightEntry(for: Locale(identifier: "en_US")) == .pounds)
        #expect(UnitMass.bodyWeightEntry(for: Locale(identifier: "en_GB")) == .pounds)
        #expect(UnitMass.bodyWeightEntry(for: Locale(identifier: "fr_FR")) == .kilograms)
        #expect(UnitMass.bodyWeightEntry(for: Locale(identifier: "zh_CN")) == .kilograms)
    }

    @Test
    func `The stepper shows the stored kilograms to a tenth of the shown unit`() {
        #expect(BodyWeightStepper.shown(75, in: .pounds) == 165.3)
        #expect(BodyWeightStepper.shown(75, in: .kilograms) == 75)
        #expect(BodyWeightStepper.shown(60.04, in: .kilograms) == 60)
    }

    @Test
    func `The unit symbol reads in the locale's language`() {
        #expect(BodyWeightStepper.symbol(of: .pounds, locale: Locale(identifier: "en_US")) == "lb")
        #expect(BodyWeightStepper.symbol(of: .kilograms, locale: Locale(identifier: "ru_RU")) == "кг")
    }

    @Test
    func `Formatted display rounds to one decimal place without floating-point noise`() {
        let us = Locale(identifier: "en_US")
        let fr = Locale(identifier: "fr_FR")
        // 60 kg in pounds is ~132.277 lb -> "132.3 lb", never "132.3000030517578".
        #expect(BodyWeightStepper.formattedDisplay(60, in: .pounds, locale: us) == "132.3 lb")
        #expect(BodyWeightStepper.formattedDisplay(75, in: .kilograms, locale: fr) == "75 kg")
    }
}
