import Foundation
import Testing
@testable import Piru

@Suite("ByVolumeDosing")
struct ByVolumeDosingTests {
    // MARK: - Worked examples (exact arithmetic)

    @Test
    func `330 mL can at 5% ABV is ~13 g ethanol`() {
        let g = ByVolumeDosing.grams(volumeML: 330, abv: 5)
        #expect(abs(g - 330 * 0.05 * ByVolumeDosing.ethanolDensityGramsPerML) < 1e-9)
        #expect(abs(g - 13.02) < 0.01)
    }

    @Test
    func `175 mL wine at 13% ABV is ~17.9 g ethanol`() {
        let g = ByVolumeDosing.grams(volumeML: 175, abv: 13)
        #expect(abs(g - 17.95) < 0.01)
    }

    @Test
    func `44 mL shot at 40% ABV is ~13.9 g ethanol`() {
        let g = ByVolumeDosing.grams(volumeML: 44, abv: 40)
        #expect(abs(g - 13.89) < 0.01)
    }

    @Test
    func `568 mL pint at 5.2% ABV is ~23.3 g ethanol`() {
        let g = ByVolumeDosing.grams(volumeML: 568, abv: 5.2)
        #expect(abs(g - 23.30) < 0.01)
    }

    // MARK: - Density override

    @Test
    func `density override changes the result proportionally`() {
        let standard = ByVolumeDosing.grams(volumeML: 100, abv: 10)
        let denser = ByVolumeDosing.grams(volumeML: 100, abv: 10, densityGramsPerML: 1.0)
        #expect(abs(standard - 7.89) < 1e-9)
        #expect(abs(denser - 10.0) < 1e-9)
    }

    // MARK: - Guards

    @Test
    func `non-positive and non-finite inputs yield zero`() {
        #expect(ByVolumeDosing.grams(volumeML: 0, abv: 5) == 0)
        #expect(ByVolumeDosing.grams(volumeML: 330, abv: 0) == 0)
        #expect(ByVolumeDosing.grams(volumeML: -100, abv: 5) == 0)
        #expect(ByVolumeDosing.grams(volumeML: 330, abv: -5) == 0)
        #expect(ByVolumeDosing.grams(volumeML: .nan, abv: 5) == 0)
        #expect(ByVolumeDosing.grams(volumeML: 330, abv: .infinity) == 0)
        #expect(ByVolumeDosing.grams(volumeML: 330, abv: 5, densityGramsPerML: 0) == 0)
    }

    // MARK: - Inverse (grams → volume)

    @Test
    func `volumeML inverts grams at a held ABV`() {
        let g = ByVolumeDosing.grams(volumeML: 330, abv: 5)
        let ml = ByVolumeDosing.volumeML(grams: g, abv: 5)
        #expect(abs(ml - 330) < 1e-6)
    }

    @Test
    func `volumeML round-trips a range of drinks`() {
        for (vol, abv) in [(150.0, 13.0), (44.0, 40.0), (500.0, 8.0)] {
            let g = ByVolumeDosing.grams(volumeML: vol, abv: abv)
            #expect(abs(ByVolumeDosing.volumeML(grams: g, abv: abv) - vol) < 1e-6)
        }
    }

    @Test
    func `volumeML guards non-positive and non-finite inputs`() {
        #expect(ByVolumeDosing.volumeML(grams: 0, abv: 5) == 0)
        #expect(ByVolumeDosing.volumeML(grams: 13, abv: 0) == 0)
        #expect(ByVolumeDosing.volumeML(grams: .nan, abv: 5) == 0)
        #expect(ByVolumeDosing.volumeML(grams: 13, abv: .infinity) == 0)
    }

    // MARK: - Standard-drink gloss

    @Test
    func `standard drinks divides grams by 14`() {
        #expect(abs(ByVolumeDosing.standardDrinks(grams: 14) - 1.0) < 1e-9)
        #expect(abs(ByVolumeDosing.standardDrinks(grams: 28) - 2.0) < 1e-9)
        #expect(abs(ByVolumeDosing.standardDrinks(grams: 19.7) - 1.407) < 0.001)
        #expect(ByVolumeDosing.standardDrinks(grams: 0) == 0)
        #expect(ByVolumeDosing.standardDrinks(grams: -5) == 0)
    }

    // MARK: - Regional measure

    @Test(arguments: [
        ("GB", AlcoholMeasure.ukUnit), ("JE", .ukUnit), ("GG", .ukUnit), ("IM", .ukUnit),
        ("US", .usStandardDrink), ("IE", .usStandardDrink), ("AU", .usStandardDrink),
    ])
    func `Each region counts alcohol in its own measure`(region: String, measure: AlcoholMeasure) {
        #expect(AlcoholMeasure.inRegion(Locale.Region(region)) == measure)
    }

    @Test
    func `No region reads as US standard drinks`() {
        #expect(AlcoholMeasure.inRegion(nil) == .usStandardDrink)
    }

    /// The units printed on a UK label are volume (mL) × ABV ÷ 1,000, to the tenth.
    @Test(arguments: [
        (25.0, 40.0, 1.0), (175, 13, 2.3), (330, 5, 1.7), (440, 5, 2.2), (568, 5, 2.8), (568, 5.2, 3.0), (750, 13.5, 10.1),
    ])
    func `UK units match the label on the drink`(volumeML: Double, abv: Double, units: Double) {
        let grams = ByVolumeDosing.grams(volumeML: volumeML, abv: abv)
        #expect(AlcoholMeasure.ukUnit.count(ethanolGrams: grams) == units)
    }

    @Test
    func `The US measure counts 14 g drinks to the tenth`() {
        #expect(AlcoholMeasure.usStandardDrink.count(ethanolGrams: 14) == 1)
        #expect(AlcoholMeasure.usStandardDrink.count(ethanolGrams: 19.7) == 1.4)
    }

    @Test(arguments: [AlcoholMeasure.usStandardDrink, .ukUnit])
    func `No ethanol counts as zero`(measure: AlcoholMeasure) {
        for grams in [0, -5, .nan, .infinity] {
            #expect(measure.count(ethanolGrams: grams) == 0)
        }
    }

    // MARK: - Breadcrumb codec (Stage 1 storage / Stage 2 round-trip)

    @Test
    func `breadcrumb formats canonical mL and ABV`() {
        #expect(ByVolumeBreadcrumb.make(volumeML: 330, abv: 5) == "330 mL · 5% ABV")
        #expect(ByVolumeBreadcrumb.make(volumeML: 568, abv: 5.2) == "568 mL · 5.2% ABV")
    }

    @Test
    func `breadcrumb with a name prefixes it`() {
        #expect(ByVolumeBreadcrumb.make(name: "IPA", volumeML: 568, abv: 6) == "IPA · 568 mL · 6% ABV")
        #expect(ByVolumeBreadcrumb.make(name: "  ", volumeML: 330, abv: 5) == "330 mL · 5% ABV")
        #expect(ByVolumeBreadcrumb.make(name: nil, volumeML: 330, abv: 5) == "330 mL · 5% ABV")
    }

    @Test
    func `breadcrumb round-trips through parse`() {
        let crumb = ByVolumeBreadcrumb.make(volumeML: 175, abv: 13)
        let parsed = ByVolumeBreadcrumb.parse(crumb)
        #expect(parsed?.name == nil)
        #expect(parsed?.volumeML == 175)
        #expect(parsed?.abv == 13)
    }

    @Test
    func `named breadcrumb round-trips with its name`() {
        let crumb = ByVolumeBreadcrumb.make(name: "IPA", volumeML: 568, abv: 6)
        let parsed = ByVolumeBreadcrumb.parse(crumb)
        #expect(parsed?.name == "IPA")
        #expect(parsed?.volumeML == 568)
        #expect(parsed?.abv == 6)
    }

    @Test
    func `parse finds the breadcrumb as the leading line above a user note`() {
        let notes = "330 mL · 5% ABV\nfelt relaxed, #chill"
        let parsed = ByVolumeBreadcrumb.parse(notes)
        #expect(parsed?.volumeML == 330)
        #expect(parsed?.abv == 5)
    }

    @Test
    func `parse is case-insensitive and whitespace-tolerant`() {
        let parsed = ByVolumeBreadcrumb.parse("500 ml·12.5 % abv")
        #expect(parsed?.volumeML == 500)
        #expect(parsed?.abv == 12.5)
    }

    @Test
    func `parse returns nil for notes without a breadcrumb`() {
        #expect(ByVolumeBreadcrumb.parse("just a normal note") == nil)
        #expect(ByVolumeBreadcrumb.parse("") == nil)
    }

    @Test
    func `strip removes the breadcrumb line and keeps the user note`() {
        let notes = "330 mL · 5% ABV\nfelt relaxed"
        #expect(ByVolumeBreadcrumb.strip(from: notes) == "felt relaxed")
    }

    @Test
    func `strip yields empty when the breadcrumb is the only content`() {
        #expect(ByVolumeBreadcrumb.strip(from: "330 mL · 5% ABV") == "")
    }

    @Test
    func `formatTrimmed keeps two decimals for caffeine concentrations without altering whole or tenth values`() {
        #expect(ByVolumeDosing.formatTrimmed(5) == "5")
        #expect(ByVolumeDosing.formatTrimmed(5.2) == "5.2")
        #expect(ByVolumeDosing.formatTrimmed(0.4) == "0.4")
        #expect(ByVolumeDosing.formatTrimmed(0.12) == "0.12")
        #expect(ByVolumeDosing.formatTrimmed(0.27) == "0.27")
        #expect(ByVolumeDosing.formatTrimmed(2.12) == "2.12")
    }
}
