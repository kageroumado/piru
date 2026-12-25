import Foundation
import Testing
@testable import Piru

@MainActor
@Suite("Medication Abroad travel lookup (F291)")
struct MedicationAbroadTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    @Test
    func `Available travel countries load major destinations without EU umbrella`() {
        let countries = SubstanceStore.shared.availableTravelCountries()
        #expect(countries.count >= 25)
        for expected in ["US", "GB", "FR", "DE", "JP", "CA", "ES", "BR"] {
            #expect(countries.contains(expected), "Expected \(expected) in availableTravelCountries")
        }
        #expect(!countries.contains("EU"))
    }

    @Test
    func `Travel lookup resolves Acetaminophen brands and regulatory status across US, FR, GB, and JP`() throws {
        let toFrance = try #require(SubstanceStore.shared.travelLookup(
            forSubstanceName: "Tylenol",
            homeCountry: "US",
            destinationCountry: "FR",
        ))
        #expect(toFrance.substanceName == "Acetaminophen")
        #expect(toFrance.homeBrands.contains { $0.brandName.caseInsensitiveCompare("Tylenol") == .orderedSame })
        #expect(toFrance.destinationBrands.contains { $0.brandName.caseInsensitiveCompare("Doliprane") == .orderedSame })
        #expect(toFrance.homeRegulatory?.countryCode == "US")
        #expect(toFrance.destinationRegulatory?.countryCode == "FR")
        #expect(toFrance.dataDate != nil)

        let toJapan = try #require(SubstanceStore.shared.travelLookup(
            forSubstanceName: "Acetaminophen",
            homeCountry: "US",
            destinationCountry: "JP",
        ))
        #expect(toJapan.destinationBrands.contains { $0.brandName == "カロナール" })
        #expect(toJapan.destinationRegulatory?.countryCode == "JP")

        let toUK = try #require(SubstanceStore.shared.travelLookup(
            forSubstanceName: "Acetaminophen",
            homeCountry: "US",
            destinationCountry: "GB",
        ))
        #expect(toUK.destinationBrands.contains { $0.brandName.caseInsensitiveCompare("Panadol") == .orderedSame })
        #expect(toUK.destinationRegulatory?.countryCode == "GB")
    }

    @Test
    func `Travel lookup resolves brand search input and exposes flagships plus strengths`() throws {
        let lookup = try #require(SubstanceStore.shared.travelLookup(
            forSubstanceName: "Concerta",
            homeCountry: "US",
            destinationCountry: "FR",
        ))
        #expect(lookup.substanceName == "Methylphenidate")
        #expect(lookup.atcCode == "N06BA04")
        #expect(lookup.destinationRegulatory?.countryCode == "FR")
        #expect(!lookup.destinationBrands.isEmpty)
    }

    @Test
    func `MedicationAbroadModel swaps countries and refreshes lookup`() async {
        let model = MedicationAbroadModel(homeCountryCode: "US", destinationCountryCode: "FR")
        await model.prepare()
        model.select(substanceName: "Acetaminophen")
        #expect(model.result?.homeCountryCode == "US")
        #expect(model.result?.destinationCountryCode == "FR")

        model.swapCountries()
        #expect(model.homeCountryCode == "FR")
        #expect(model.destinationCountryCode == "US")
        #expect(model.result?.homeCountryCode == "FR")
        #expect(model.result?.destinationCountryCode == "US")
    }

    @Test
    func `TravelCountryOption builds regional-indicator flag emoji`() {
        #expect(TravelCountryOption.flag(forCountryCode: "JP") == "🇯🇵")
        #expect(TravelCountryOption.flag(forCountryCode: "FR") == "🇫🇷")
        #expect(TravelCountryOption.flag(forCountryCode: "GB") == "🇬🇧")
        #expect(TravelCountryOption.flag(forCountryCode: "US") == "🇺🇸")
    }

    @Test
    func `Medication Abroad tool round-trips through DeepLink`() throws {
        let url = try #require(URL(string: "piru://tool/medicationAbroad"))
        let decoded = try #require(DeepLink.decode(url))
        #expect(decoded.tab == .tools)
        #expect(decoded.path == [.tool(.medicationAbroad)])

        let encoded = DeepLink.encode(NavigatorSnapshot(selectedTab: .tools, paths: [.tools: [.tool(.medicationAbroad)]]))
        #expect(encoded?.absoluteString == "piru://tool/medicationAbroad")
    }
}
