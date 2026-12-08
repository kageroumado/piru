import Foundation
import Testing
@testable import Piru

@Suite("Blood-alcohol units")
struct BloodAlcoholUnitTests {
    @Test
    func `Each region gets the unit its drink-driving law reads`() {
        #expect(UnitConcentrationMass.bloodAlcohol(in: Locale.Region("US")) == .gramsPerDeciliter)
        #expect(UnitConcentrationMass.bloodAlcohol(in: Locale.Region("GB")) == .milligramsPerHundredMilliliters)
        #expect(UnitConcentrationMass.bloodAlcohol(in: Locale.Region("DE")) == .perMilleBloodAlcohol)
        #expect(UnitConcentrationMass.bloodAlcohol(in: Locale.Region("FR")) == .gramsPerLiter)
        #expect(UnitConcentrationMass.bloodAlcohol(in: Locale.Region("RU")) == .gramsPerLiter)
        #expect(UnitConcentrationMass.bloodAlcohol(in: nil) == .gramsPerLiter)
    }

    @Test
    func `One reading converts to the same figure in every unit`() {
        let reading = Measurement(value: 0.031, unit: UnitConcentrationMass.gramsPerDeciliter)
        #expect(abs(reading.converted(to: .gramsPerLiter).value - 0.31) < 1e-9)
        #expect(abs(reading.converted(to: .milligramsPerHundredMilliliters).value - 31) < 1e-9)
        #expect(abs(reading.converted(to: .perMilleBloodAlcohol).value - 0.31) < 1e-9)
    }
}
