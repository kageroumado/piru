import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Regional brand subtitles & per-country regulatory status (F289, F290)")
struct RegionalBrandAndRegulatoryTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    // MARK: - F289: Local Brand Subtitles on Non-Medical Surfaces

    @Test
    func `Full-mode secondaryLine includes regional flagship brand without replacing canonical title`() throws {
        let previousActive = LocalBrandName.isActive
        LocalBrandName.setActive(false)
        defer { LocalBrandName.setActive(previousActive) }

        let apap = try #require(SubstanceLibrary.lookup("Acetaminophen"))
        let frSubtitle = apap.secondaryLine(under: "Paracetamol", language: .en, region: "FR")
        #expect(frSubtitle?.contains("Doliprane") == true)

        let usSubtitle = apap.secondaryLine(under: "Acetaminophen", language: .en, region: "US")
        #expect(usSubtitle?.contains("Tylenol") == true)

        let gbSubtitle = apap.secondaryLine(under: "Paracetamol", language: .en, region: "GB")
        #expect(gbSubtitle?.contains("Panadol") == true)

        let jpSubtitle = apap.secondaryLine(under: "Acetaminophen", language: .ja, region: "JP")
        #expect(jpSubtitle?.contains("カロナール") == true)
    }

    @Test
    func `Medical-mode secondaryLine shows generic title without repeating local brand`() throws {
        let previousActive = LocalBrandName.isActive
        LocalBrandName.setActive(true)
        defer { LocalBrandName.setActive(previousActive) }

        let apap = try #require(SubstanceLibrary.lookup("Acetaminophen"))
        let frSubtitle = apap.secondaryLine(under: "Doliprane", language: .en, region: "FR")
        #expect(frSubtitle?.contains("Doliprane") != true)
        #expect(frSubtitle?.lowercased().contains("paracetamol") == true || frSubtitle?.lowercased().contains("acetaminophen") == true)
    }

    @Test
    func `User relabel keeps canonical name visible in secondaryLine and suppresses automatic brand subtitle in DoseTitle`() throws {
        let apap = try #require(SubstanceLibrary.lookup("Acetaminophen"))
        let custom = CustomSubstanceEntry(name: "Acetaminophen", displayName: "Headache Pill")
        let relabeled = apap.applyingOverride(from: custom)
        let secondary = relabeled.secondaryLine(under: "Headache Pill", language: .en, region: "FR")
        #expect(secondary?.contains("Acetaminophen") == true)

        let store = CustomSubstanceStore.shared
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        store.configure(container: container)
        let existing = store.first(whereName: "Acetaminophen")
        store.add(custom)
        defer {
            if let added = store.first(whereName: "Acetaminophen") {
                store.delete(added)
            }
            if let existing {
                store.add(existing)
            }
        }
        #expect(DoseTitle.localBrandSubtitle(forSubstance: "Acetaminophen", displayedTitle: "Headache Pill", region: "FR") == nil)
    }

    @Test
    func `DoseTitle localBrandSubtitle resolves local brand for generic titles and generic for brand titles`() {
        let previousActive = LocalBrandName.isActive
        LocalBrandName.setActive(false)
        defer { LocalBrandName.setActive(previousActive) }

        #expect(DoseTitle.localBrandSubtitle(
            forSubstance: "Acetaminophen",
            displayedTitle: "Paracetamol",
            region: "FR",
            language: .en,
        ) == "Doliprane")

        #expect(DoseTitle.localBrandSubtitle(
            forSubstance: "Methylphenidate",
            displayedTitle: "Concerta",
            region: "US",
            language: .en,
        ) == "Methylphenidate")
    }

    // MARK: - F290: Per-Country Legal Status & Regulator Attribution

    @Test
    func `UK legal status maps to POM, P, and GSL while other countries use Rx and OTC`() {
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "rx", countryCode: "GB") == "POM")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "pharmacy_only", countryCode: "GB") == "P")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "otc", countryCode: "GB") == "GSL")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "rx_otc_dependent", countryCode: "GB") == "POM / P")

        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "rx", countryCode: "US") == "Rx")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "otc", countryCode: "US") == "OTC")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "rx", countryCode: "US", schedule: "Schedule II") == "Schedule II")
    }

    @Test
    func `Regulatory entry composes readout and regulator plus snapshot date`() {
        let frEntry = SubstanceRegulatoryEntry(
            countryCode: "FR",
            status: "rx",
            regulatorSlug: "ansm-bdpm",
            regulatorName: "ANSM BDPM",
            dataDate: "2026-12-25",
        )
        #expect(frEntry.shortBadge == "Rx")
        #expect(frEntry.regulatorDisplayName == "ANSM (BDPM)")
        #expect(frEntry.attributionLine == "ANSM (BDPM) · 2026-12-25")
        #expect(frEntry.countryReadout.contains("(FR)"))
    }

    @Test
    func `BrandProduct legalBadge prefers brand-specific status and falls back to substance regulatory entry`() {
        let baseUS = SubstanceRegulatoryEntry(countryCode: "US", status: "rx", regulatorSlug: "openfda-ndc", dataDate: "2026-12-25")
        let otcBrand = SubstanceStore.BrandProduct(
            name: "Advil",
            releaseForm: nil,
            brandRank: 0,
            hasCurve: false,
            countryCodes: ["US", "CA"],
            rxOTCStatus: "otc",
        )
        let rxBrand = SubstanceStore.BrandProduct(
            name: "Concerta",
            releaseForm: "XR",
            brandRank: 0,
            hasCurve: true,
            countryCodes: ["US", "FR"],
            rxOTCStatus: nil,
        )

        #expect(otcBrand.legalBadge(countryCode: "US", fallbackRegulatory: baseUS) == "OTC")
        #expect(rxBrand.legalBadge(countryCode: "US", fallbackRegulatory: baseUS) == "Rx")
        #expect(rxBrand.legalBadge(countryCode: "GB", fallbackRegulatory: SubstanceRegulatoryEntry(countryCode: "GB", status: "rx")) == "POM")
    }

    @Test
    func `Bundled DB populates regulator name and snapshot date on country regulatory records`() throws {
        let usSertraline = try #require(SubstanceStore.shared.regulatoryEntry(forSubstanceName: "Sertraline", countryCode: "US"))
        #expect(usSertraline.shortBadge != nil)
        #expect(usSertraline.regulatorDisplayName != nil)
        #expect(usSertraline.dataDate != nil)
        #expect(usSertraline.attributionLine?.contains("·") == true)
    }
}
