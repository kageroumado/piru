import Foundation
import Testing
@testable import Piru

@Suite("Double.doseFormatted")
struct DoseFormattedTests {
    @Test
    func zero() {
        #expect(0.0.doseFormatted == "0")
    }

    @Test
    func `Large values (>=100) round to integer`() {
        #expect(100.0.doseFormatted == "100")
        #expect(250.7.doseFormatted == "251")
        #expect(9_999.0.doseFormatted == "9999")
        #expect(10_000.0.doseFormatted == "10000")
    }

    @Test
    func `Medium values (10–99) show up to 1 decimal`() {
        #expect(10.0.doseFormatted == "10")
        #expect(10.5.doseFormatted == "10.5")
        #expect(44.664389.doseFormatted == "44.7")
    }

    @Test
    func `Small values (1–9) show up to 2 decimals`() {
        #expect(1.0.doseFormatted == "1")
        #expect(3.339983.doseFormatted == "3.34")
        #expect(5.10.doseFormatted == "5.1")
    }

    @Test
    func `Sub-unit values (<1) show up to 2 decimals`() {
        #expect(0.677132.doseFormatted == "0.68")
        #expect(0.5.doseFormatted == "0.5")
        #expect(0.10.doseFormatted == "0.1")
    }

    @Test
    func `Doses below 0.1 keep two significant figures`() {
        #expect(0.005.doseFormatted == "0.005")
        #expect(0.0025.doseFormatted == "0.0025")
        #expect(0.0333.doseFormatted == "0.033")
        #expect(0.05.doseFormatted == "0.05")
        #expect(0.099.doseFormatted == "0.099")
        #expect(0.0000001.doseFormatted == "0")
        #expect((-0.005).doseFormatted == "-0.005")
        #expect((-0.0000001).doseFormatted == "0")
        #expect(0.005.inventoryFormatted.hasSuffix("005"))
    }

    @Test
    func `Negative values`() {
        #expect((-5.0).doseFormatted == "-5")
        #expect((-0.677).doseFormatted == "-0.68")
    }

    @Test
    func `A comma-decimal locale gets its separator and no grouping`() {
        let french = Locale(identifier: "fr_FR")
        #expect(44.664389.doseFormatted(locale: french) == "44,7")
        #expect(0.005.doseFormatted(locale: french) == "0,005")
        #expect(10_000.0.doseFormatted(locale: french) == "10000")
        #expect((-0.0000001).doseFormatted(locale: french) == "0")
    }
}

@Suite("String.unitDisplay")
struct UnitDisplayTests {
    @Test
    func `A count unit reads singular at exactly one`() {
        #expect("tabs".unitDisplay(for: 1) == "tab")
        #expect("caps".unitDisplay(for: 1) == "cap")
        #expect("units".unitDisplay(for: 1) == "unit")
        #expect("drops".unitDisplay(for: 1) == "drop")
    }

    @Test
    func `A count unit stays plural at zero and two`() {
        #expect("tabs".unitDisplay(for: 0) == "tabs")
        #expect("tabs".unitDisplay(for: 2) == "tabs")
        #expect("caps".unitDisplay(for: 0.5) == "caps")
    }

    @Test
    func `A picker lists a count unit in its plural`() {
        #expect("tabs".unitChoiceLabel == "tabs")
        #expect("mg".unitChoiceLabel == "mg")
    }

    @Test
    func `A count agrees with the amount as printed`() {
        #expect(String.takesSingular(0.9996, singularBelowTwo: false))
        #expect(!String.takesSingular(1.5, singularBelowTwo: false))
        #expect(!String.takesSingular(0.5, singularBelowTwo: false))
    }

    @Test
    func `French and Portuguese take the singular below two`() {
        #expect(String.takesSingular(0.5, singularBelowTwo: true))
        #expect(String.takesSingular(1.5, singularBelowTwo: true))
        #expect(!String.takesSingular(2, singularBelowTwo: true))
    }

    @Test
    func `The stored casing is kept`() {
        #expect("Tabs".unitDisplay(for: 1) == "Tab")
        #expect("CAPS".unitDisplay(for: 1) == "CAP")
    }

    @Test
    func `Mass, volume and other units pass through`() {
        #expect("mg".unitDisplay(for: 1) == "mg")
        #expect("g".unitDisplay(for: 1) == "g")
        #expect("mL".unitDisplay(for: 1) == "mL")
    }

    @Test
    func `Every inventory count unit is singularized`() {
        #expect(InventoryMath.countUnits.isSubset(of: String.singularizableCountUnits))
        for unit in InventoryMath.countUnits {
            #expect(unit.unitDisplay(for: 1) == String(unit.dropLast()))
        }
    }

    /// The one relative-time grammar the entry row and the dose detail share.
    @Suite("Entry relative time")
    struct EntryDoseFormatTests {
        private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

        @Test
        func `A dose already taken counts up`() {
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(-30), now: now) == "just now")
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(-45 * 60), now: now) == "45m ago")
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(-(3 * 3_600 + 21 * 60)), now: now) == "3h 21m ago")
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(-2 * 86_400), now: now) == "2d ago")
        }

        @Test
        func `A dose logged for later counts down`() {
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(3 * 3_600 + 30 * 60), now: now) == "in 3h 30m")
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(20 * 60), now: now) == "in 20m")
            // Under a minute either way is "just now": a countdown of seconds would
            // tick in the row for no one's benefit.
            #expect(EntryDoseFormat.relativeText(from: now.addingTimeInterval(30), now: now) == "just now")
        }
    }
}
