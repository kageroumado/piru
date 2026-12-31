import Foundation
import GRDB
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

    @Test
    func `Two-axis shortBadge and fullDescription keep dispensing, legal status, and schedule distinct`() {
        let usAdderall = SubstanceRegulatoryEntry(
            countryCode: "US",
            status: "controlled_rx",
            legalStatus: .controlled,
            dispensingStatus: .rx,
            schedule: "Schedule II",
            dispensingRegulatorSlug: "openfda-ndc",
            legalSourceSlug: "dosewiki",
            dataDate: "2026-12-31",
        )
        #expect(usAdderall.shortBadge == "Rx · Schedule II")
        #expect(usAdderall.localizedFullDescription.contains("Controlled prescription"))
        #expect(usAdderall.localizedFullDescription.contains("Schedule II"))
        #expect(usAdderall.attributionLine == "FDA (openFDA NDC) · dose.wiki · 2026-12-31")

        let ukDiamorphine = SubstanceRegulatoryEntry(
            countryCode: "GB",
            status: "controlled_rx",
            legalStatus: .controlled,
            dispensingStatus: .rx,
            schedule: "Class A",
        )
        #expect(ukDiamorphine.shortBadge == "POM · Class A")
        #expect(ukDiamorphine.localizedFullDescription.contains("POM"))
        #expect(ukDiamorphine.localizedFullDescription.contains("Class A"))

        let usMDMA = SubstanceRegulatoryEntry(
            countryCode: "US",
            status: "prohibited",
            legalStatus: .prohibited,
            dispensingStatus: .notDispensed,
            schedule: "Schedule I",
            legalSourceSlug: "dosewiki",
        )
        #expect(usMDMA.shortBadge == "Prohibited · Schedule I")
        #expect(usMDMA.shortBadge?.localizedCaseInsensitiveContains("Controlled") != true)
        #expect(usMDMA.localizedFullDescription == "Prohibited (Schedule I)")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "prohibited", countryCode: "US") == "Prohibited")
        #expect(SubstanceRegulatoryStatusFormatter.shortBadge(status: "prohibited", countryCode: "GB") == "Prohibited")
        #expect(SubstanceRegulatoryStatusFormatter.fullDescription(status: "prohibited", countryCode: "US") == "Prohibited")

        let deAnalog = SubstanceRegulatoryEntry(
            countryCode: "DE",
            status: "analog_covered",
            legalStatus: .analogCovered,
            dispensingStatus: .notDispensed,
            schedule: "NpSG",
        )
        #expect(deAnalog.shortBadge == "Analog ban · NpSG")

        let ptDecrim = SubstanceRegulatoryEntry(
            countryCode: "PT",
            status: "decriminalized",
            legalStatus: .decriminalized,
            dispensingStatus: .notDispensed,
        )
        #expect(ptDecrim.shortBadge == "Decriminalized")

        let otcPrecursor = SubstanceRegulatoryEntry(
            countryCode: "US",
            status: "otc",
            legalStatus: .precursorControlled,
            dispensingStatus: .otc,
        )
        #expect(otcPrecursor.shortBadge == "OTC · Precursor")

        let ukPharmacyScheduled = SubstanceRegulatoryEntry(
            countryCode: "GB",
            status: "pharmacy_only",
            legalStatus: .controlled,
            dispensingStatus: .pharmacyOnly,
            schedule: "Group 2",
        )
        #expect(ukPharmacyScheduled.shortBadge == "P · Group 2")

        let unscheduled = SubstanceRegulatoryEntry(
            countryCode: "US",
            status: "unscheduled",
            legalStatus: .legal,
            dispensingStatus: .notDispensed,
        )
        #expect(unscheduled.shortBadge == "Unscheduled")

        #expect(SubstanceRegulatoryStatusFormatter.regulatorDisplayName(slug: "dosewiki", displayName: nil) == "dose.wiki")
        #expect(SubstanceRegulatoryStatusFormatter.regulatorDisplayName(slug: "piru-curated", displayName: nil) == "Piru")
    }

    @Test
    func `Regulatory reader probes optional two-axis columns on amended and legacy schemas`() throws {
        // Amended Schema v7 with two-axis columns and dual source joins.
        let amended = try DatabaseQueue()
        try amended.write { db in
            try db.execute(sql: """
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT NOT NULL, display_name TEXT NOT NULL);
                CREATE TABLE manifest (key TEXT PRIMARY KEY, value TEXT);
                CREATE TABLE substance_regulatory (
                    substance_id INTEGER NOT NULL,
                    country_code TEXT NOT NULL,
                    legal_status TEXT,
                    dispensing_status TEXT,
                    status TEXT NOT NULL,
                    schedule TEXT,
                    approved_generic_name TEXT,
                    legal_note TEXT,
                    source_id INTEGER NOT NULL,
                    dispensing_source_id INTEGER,
                    legal_source_id INTEGER,
                    PRIMARY KEY (substance_id, country_code)
                );
                INSERT INTO manifest VALUES ('generated_at', '2026-12-31T00:00:00Z');
                INSERT INTO sources VALUES (1, 'openfda-ndc', 'openFDA NDC'), (2, 'dosewiki', 'dose.wiki');
                INSERT INTO substance_regulatory VALUES
                    (1, 'US', 'controlled', 'rx', 'controlled_rx', 'Schedule II', 'Amphetamine', 'Prescription stimulant', 1, 1, 2),
                    (1, 'PT', 'decriminalized', 'none', 'decriminalized', NULL, NULL, 'Personal possession decriminalized', 2, NULL, 2);
            """)
        }

        try amended.read { db in
            let us = try #require(try SubstanceReadModel.regulatoryEntry(db: db, substanceID: 1, countryCode: "us"))
            #expect(us.legalStatus == .controlled)
            #expect(us.dispensingStatus == .rx)
            #expect(us.schedule == "Schedule II")
            #expect(us.legalNote == "Prescription stimulant")
            #expect(us.dispensingRegulatorSlug == "openfda-ndc")
            #expect(us.legalSourceSlug == "dosewiki")
            #expect(us.shortBadge == "Rx · Schedule II")
            #expect(us.attributionLine == "FDA (openFDA NDC) · dose.wiki · 2026-12-31")

            let dummySubstance = Substance(
                name: "Amphetamine",
                aliases: [],
                category: .stimulant,
                defaultRoute: .oral,
                routes: [],
                effects: [],
            )
            // Local region checked first; falls back to US only when local region has no row.
            #expect(SubstanceReadModel.loadRegulatorySummary(db: db, substanceID: 1, substance: dummySubstance, regionCode: "PT") == "Decriminalized")
            #expect(SubstanceReadModel.loadRegulatorySummary(db: db, substanceID: 1, substance: dummySubstance, regionCode: "JP") == "Rx · Schedule II")
        }

        // Legacy Schema v7 without the 5 new optional columns.
        let legacy = try DatabaseQueue()
        try legacy.write { db in
            try db.execute(sql: """
                CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT NOT NULL, display_name TEXT NOT NULL);
                CREATE TABLE substance_regulatory (
                    substance_id INTEGER NOT NULL,
                    country_code TEXT NOT NULL,
                    status TEXT NOT NULL,
                    schedule TEXT,
                    approved_generic_name TEXT,
                    source_id INTEGER NOT NULL,
                    PRIMARY KEY (substance_id, country_code)
                );
                INSERT INTO sources VALUES (1, 'ansm-bdpm', 'ANSM BDPM');
                INSERT INTO substance_regulatory VALUES (1, 'FR', 'rx', NULL, 'Sertaline', 1);
            """)
        }

        try legacy.read { db in
            let entries = try SubstanceReadModel.regulatoryEntries(db: db, substanceID: 1)
            #expect(entries.count == 1)
            #expect(entries.first?.countryCode == "FR")
            #expect(entries.first?.legalStatus == nil)
            #expect(entries.first?.dispensingStatus == nil)
            #expect(entries.first?.shortBadge == "Rx")
        }
    }
}
