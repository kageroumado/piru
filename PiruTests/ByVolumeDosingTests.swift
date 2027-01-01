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

    @Test
    func `formatTrimmed takes the locale's decimal while the breadcrumb keeps a dot`() {
        let french = Locale(identifier: "fr_FR")
        #expect(ByVolumeDosing.formatTrimmed(5.2, locale: french) == "5,2")
        #expect(ByVolumeDosing.formatTrimmed(0.12, locale: french) == "0,12")
        #expect(ByVolumeDosing.formatTrimmed(1_500.5, locale: french) == "1500,5")
        #expect(ByVolumeBreadcrumb.parse(ByVolumeBreadcrumb.make(volumeML: 568.25, abv: 5.2))?.volumeML == 568.25)
    }

    // MARK: - Alcohol clearance band & Quick Log search row copy

    @Test
    func `Alcohol clearance band spans an 80% inter-individual window around median clearance`() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 0.90, vmaxMgPerMin: 95, ka: 0.026)
        let band = try #require(AlcoholClearanceBand.make(grams: 13, start: start, kinetics: kinetics))
        let median = try #require(
            PKModel.ZeroOrderCourse(doses: [.init(timestamp: start, amountMg: 13_000)], kinetics: kinetics).circulationEnd,
        )
        #expect(band.earliest > start)
        #expect(band.earliest < median)
        #expect(median < band.latest)
        // Roughly 1.3–2.7 h at 60 kg for one 13 g beer.
        #expect(band.earliest.timeIntervalSince(start) > 60 * 60)
        #expect(band.latest.timeIntervalSince(start) < 4 * 3_600)
    }

    @Test
    func `Over-time consumption stretch shifts the clearance band forward`() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 0.90, vmaxMgPerMin: 95, ka: 0.026)
        let bolus = try #require(AlcoholClearanceBand.make(grams: 74, start: start, kinetics: kinetics))
        let stretched = try #require(
            AlcoholClearanceBand.make(grams: 74, start: start, end: start.addingTimeInterval(2 * 3_600), kinetics: kinetics),
        )
        #expect(stretched.earliest > bolus.earliest)
        #expect(stretched.latest > bolus.latest)
    }

    @Test
    func `Alcohol clearance band scales inversely with body weight and rejects invalid or sub-threshold inputs`() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let light = PKModel.zeroOrderKinetics(vmaxMgPerMin: 95, referenceWeightKg: 60, kaPerMin: 0.026, bioavailability: 0.9, weightKg: 60)
        let heavy = PKModel.zeroOrderKinetics(vmaxMgPerMin: 95, referenceWeightKg: 60, kaPerMin: 0.026, bioavailability: 0.9, weightKg: 100)
        let bandLight = try #require(AlcoholClearanceBand.make(grams: 28, start: start, kinetics: light))
        let bandHeavy = try #require(AlcoholClearanceBand.make(grams: 28, start: start, kinetics: heavy))
        #expect(bandHeavy.latest < bandLight.latest)

        #expect(AlcoholClearanceBand.make(grams: 0, start: start, kinetics: light) == nil)
        #expect(AlcoholClearanceBand.make(grams: -10, start: start, kinetics: light) == nil)
        #expect(AlcoholClearanceBand.make(grams: .nan, start: start, kinetics: light) == nil)
        #expect(AlcoholClearanceBand.make(grams: 1, start: start, kinetics: light) == nil)
    }

    @Test
    func `Alcohol clearance band formats compact local times with en-dash`() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let kinetics = PKModel.ZeroOrderKinetics(bioavailability: 0.90, vmaxMgPerMin: 95, ka: 0.026)
        let band = try #require(AlcoholClearanceBand.make(grams: 13, start: start, kinetics: kinetics))
        let formatted = band.formattedRange(locale: Locale(identifier: "en_US"))
        #expect(formatted.contains("–"))
        #expect(formatted.split(separator: "–").count == 2)
    }

    @Test
    @MainActor
    func `Quick Log search row shows By glass or g for Alcohol and keeps common dose band for Caffeine`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let alcohol = try #require(SubstanceLibrary.lookup("Alcohol"))
        let alcoholDetail = try #require(QuickLogSearchResults.substanceDetail(alcohol))
        #expect(alcoholDetail.hasSuffix(" · By glass or g"))

        // An alias match still identifies the canonical substance rather than the dose hint.
        let aliasDetail = try #require(QuickLogSearchResults.substanceDetail(alcohol, matchedAlias: "Ethanol"))
        #expect(aliasDetail == alcohol.displayTitle)

        // Caffeine has coffee/tea presets (mass-per-volume) and keeps its common mg band.
        let caffeine = try #require(SubstanceLibrary.lookup("Caffeine"))
        let caffeineDetail = try #require(QuickLogSearchResults.substanceDetail(caffeine))
        #expect(!caffeineDetail.contains("By glass or g"))
        #expect(caffeineDetail.contains("mg"))

        // A branded recent card ("Ozempic") must pair with its generic name
        // ("Semaglutide · Peptide") rather than repeating "Ozempic · Peptide".
        let semaglutide = try #require(SubstanceLibrary.lookup("Semaglutide"))
        let ozempicDetail = try #require(QuickLogSearchResults.substanceDetail(semaglutide, displayedTitle: "Ozempic"))
        #expect(ozempicDetail.hasPrefix("Semaglutide · "))
        #expect(!ozempicDetail.hasPrefix("Ozempic · "))
    }

    @Test
    @MainActor
    func `Searching coffee lists the coffee drinks of caffeine, its own name first`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let hits = DrinkDose.matching("coffee")
        #expect(hits.prefix(2).map(\.0.preset.kind) == [.filterCoffee, .espresso])
        #expect(hits.allSatisfy { $0.1.name == "Caffeine" })
        #expect(DrinkDose.matching("tea").map(\.0.preset.kind).contains(.greenTea))
        #expect(DrinkDose.matching("beer").first?.1.name == "Alcohol")
        #expect(DrinkDose.matching("co").isEmpty, "a two-letter query stays on substances")
    }

    // MARK: - Caffeine beverage presets (energy drink & cola)

    @Test
    func `Energy drink and cola presets calculate expected caffeine milligrams and round-trip volume`() throws {
        let presets = DrinkPreset.supplementalCaffeinePresets
        let energy250 = try #require(presets.first { $0.kind == .energyDrink })
        let energy500 = try #require(presets.first { $0.kind == .largeEnergyDrink })
        let cola = try #require(presets.first { $0.kind == .cola })

        let cap = ByVolumeDosing(
            concentration: .massPerVolume,
            canonicalUnit: "mg",
            standardUnitMass: 0,
            standardUnitLabel: "",
            drinkPresets: presets,
        )

        let mg250 = cap.canonicalAmount(
            volumeML: energy250.volume.converted(to: .milliliters).value,
            strength: energy250.defaultABV,
        )
        let mg500 = cap.canonicalAmount(
            volumeML: energy500.volume.converted(to: .milliliters).value,
            strength: energy500.defaultABV,
        )
        let mgCola = cap.canonicalAmount(
            volumeML: cola.volume.converted(to: .milliliters).value,
            strength: cola.defaultABV,
        )
        #expect(abs(mg250 - 80.0) < 1e-6)
        #expect(abs(mg500 - 160.0) < 1e-6)
        #expect(abs(mgCola - 33.0) < 1e-6)
        #expect(abs(cap.volumeML(forAmount: 80.0, strength: energy250.defaultABV) - 250.0) < 1e-6)
        #expect(abs(cap.volumeML(forAmount: 33.0, strength: cola.defaultABV) - 330.0) < 1e-6)
    }
}
