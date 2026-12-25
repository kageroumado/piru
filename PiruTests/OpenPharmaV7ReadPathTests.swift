import Foundation
import SQLite3
import Testing
@testable import Piru

/// Read-path, search, combination-staging, F294 starter-list, and legacy-schema
/// degradation tests for all Schema v7 tables and columns in `piru-substances.sqlite`.
@Suite("Schema v7 read paths")
@MainActor
struct OpenPharmaV7ReadPathTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    // MARK: - Dual-Framing, ATC & Per-Country Regulatory

    @Test
    func `Dual-framing fields load in both batch and detail paths`() throws {
        let batchKetamine = try #require(SubstanceLibrary.lookup("Ketamine"))
        #expect(batchKetamine.isApprovedMedicine)
        #expect(batchKetamine.medicalCategory == "Anesthetic")
        #expect(batchKetamine.atcPrimary == "N01AX03")
        #expect(batchKetamine.whoEssential)

        let fullKetamine = try #require(SubstanceLibrary.resolveFull("Ketamine"))
        #expect(fullKetamine.isApprovedMedicine)
        #expect(fullKetamine.medicalCategory == "Anesthetic")
        #expect(fullKetamine.atcPrimary == "N01AX03")
        #expect(fullKetamine.whoEssential)
        #expect(fullKetamine.atcCodes.contains { $0.code == "N01AX03" && $0.isPrimary })
        #expect(!fullKetamine.regulatoryByCountry.isEmpty)
    }

    @Test
    func `Applying a personal override preserves Schema v7 fields`() throws {
        let fullKetamine = try #require(SubstanceLibrary.resolveFull("Ketamine"))
        let custom = CustomSubstanceEntry(name: "Ketamine", displayName: "K (clinical)")
        let merged = fullKetamine.applyingOverride(from: custom)
        #expect(merged.displayName == "K (clinical)")
        #expect(merged.isApprovedMedicine == fullKetamine.isApprovedMedicine)
        #expect(merged.medicalCategory == fullKetamine.medicalCategory)
        #expect(merged.atcPrimary == fullKetamine.atcPrimary)
        #expect(merged.whoEssential == fullKetamine.whoEssential)
        #expect(merged.atcCodes == fullKetamine.atcCodes)
        #expect(merged.regulatoryByCountry == fullKetamine.regulatoryByCountry)
    }

    @Test
    func `Per-country regulatory entries and WHO ATC codes load for prescription medicines`() throws {
        let sertralineReg = SubstanceStore.shared.regulatoryEntries(forSubstanceName: "Sertraline")
        #expect(!sertralineReg.isEmpty)
        let sertralineATC = SubstanceStore.shared.atcCodes(forSubstanceName: "Sertraline")
        #expect(sertralineATC.contains { $0.code == "N06AB06" })

        let fullSertraline = try #require(SubstanceLibrary.resolveFull("Sertraline"))
        let firstCountry = try #require(sertralineReg.first?.countryCode)
        #expect(fullSertraline.regulatoryEntry(forCountry: firstCountry) != nil)
    }

    @Test
    func `Medical library summary groups approved medicines by clinical class`() {
        let medicines = SubstanceStore.shared.approvedMedicines()
        #expect(medicines.count > 500)
        let summary = SubstanceStore.shared.medicalCategorySummary()
        #expect((summary["Anesthetic"] ?? 0) > 0)
        #expect((summary["Cardiovascular"] ?? 0) > 0)
        let anesthetics = SubstanceStore.shared.substances(inMedicalCategory: "Anesthetic")
        #expect(anesthetics.contains { $0.name == "Ketamine" })
    }

    // MARK: - Combination Products (Search, Bridge & Multi-Component Staging)

    @Test
    func `Bundled combination catalog loads flagship multi-ingredient products`() {
        let products = SubstanceStore.shared.combinationProducts()
        #expect(products.count >= 500)

        for query in ["Vicodin", "Percocet", "Ultracet", "Augmentin", "Combiflam", "Excedrin", "イブA"] {
            let hits = SubstanceStore.shared.searchCombinationProducts(query, limit: 5)
            #expect(!hits.isEmpty, "Expected bundled combination product hit for \(query)")
            if let first = hits.first {
                #expect(first.components.count >= 2, "\(query) should carry at least 2 components")
            }
        }
    }

    @Test
    func `Quantified bundled combination resolves via CustomSubstanceStore and stages all components`() throws {
        let entry = try #require(
            CustomSubstanceStore.shared.combination(named: "Vicodin"),
            "Vicodin should resolve as a quantified bundled combination product",
        )
        #expect(entry.isCombination)
        let components = try #require(entry.components)
        #expect(components.count == 2)
        let names = Set(components.map(\.substance))
        #expect(names.contains("Hydrocodone"))
        #expect(names.contains("Acetaminophen"))

        let tray = DoseTrayModel()
        tray.stage(combination: entry, quantity: 2, colorLookup: [:])
        #expect(tray.staged.count == 2)
        #expect(tray.staged.allSatisfy { $0.combinationName == entry.name })
        let hydro = try #require(tray.staged.first { $0.substanceName == "Hydrocodone" })
        let apap = try #require(tray.staged.first { $0.substanceName == "Acetaminophen" })
        #expect(hydro.amount == (components.first { $0.substance == "Hydrocodone" }?.amountPerUnit ?? 0) * 2)
        #expect(apap.amount == (components.first { $0.substance == "Acetaminophen" }?.amountPerUnit ?? 0) * 2)
    }

    // MARK: - Alias exact_match_only Guard

    @Test
    func `Aliases flagged exact_match_only match only on exact query`() throws {
        let meta = SubstanceStore.shared.aliasSearchMetadata()
        #expect(!meta.exactMatchOnlyKeys.isEmpty)
        let exactOnlyKey = try #require(meta.exactMatchOnlyKeys.first { $0.count >= 3 })
        let prefix = String(exactOnlyKey.prefix(exactOnlyKey.count - 1))

        let exactHits = SubstanceStore.shared.searchMatches(exactOnlyKey, limit: 50)
        #expect(!exactHits.isEmpty)

        // Prefix query must never surface the exact_match_only alias as its matchedAlias.
        let prefixHits = SubstanceStore.shared.searchMatches(prefix, limit: 50)
        let leaked = prefixHits.contains { hit in
            guard let alias = hit.matchedAlias else { return false }
            return SubstanceStore.searchKey(alias) == exactOnlyKey
        }
        #expect(!leaked, "exact_match_only alias '\(exactOnlyKey)' leaked on prefix '\(prefix)'")
    }

    // MARK: - F294 Common Medications by Country

    @Test
    func `Common medications by country load for FR, GB, US, and JP and power StarterList`() {
        for cc in ["FR", "GB", "US", "JP"] {
            let meds = SubstanceStore.shared.commonMedications(forCountry: cc)
            #expect(meds.count >= 50, "Expected >=50 common medications for \(cc), got \(meds.count)")
            #expect(meds.first?.rank == 1, "Expected rank 1 entry for \(cc)")
        }

        let ukChoices = StarterList.choices(for: .medication, region: "GB")
        #expect(ukChoices.count == 6)
        #expect(StarterList.title(for: .medication, region: "GB") == "Common in the UK")

        let jpChoices = StarterList.choices(for: .medication, region: "JP")
        #expect(jpChoices.count == 6)
        #expect(StarterList.title(for: .medication, region: "JP") == "Common in Japan")

        // Every choice resolves in the catalog and belongs to a distinct category.
        for choices in [ukChoices, jpChoices] {
            let categories = choices.compactMap { SubstanceLibrary.lookup($0.substance)?.category }
            #expect(categories.count == choices.count)
            #expect(Set(categories).count == categories.count)
        }
    }

    // MARK: - Legacy Schema v6 Degradation

    @Test
    func `A pre-v7 database missing v7 tables and columns still opens and degrades cleanly`() throws {
        let fm = FileManager.default
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("piru-v7-legacy-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bundled = try #require(
            Bundle(for: SubstanceStore.self).url(forResource: "piru-substances", withExtension: "sqlite"),
        )
        let legacyDB = tempDir.appendingPathComponent("legacy-v6.sqlite")
        try fm.copyItem(at: bundled, to: legacyDB)

        var handle: OpaquePointer?
        #expect(sqlite3_open(legacyDB.path, &handle) == SQLITE_OK)
        let dropSQL = """
            DROP TABLE IF EXISTS combination_product_aliases;
            DROP TABLE IF EXISTS combination_components;
            DROP TABLE IF EXISTS combination_products;
            DROP TABLE IF EXISTS enzyme_transporter_roles;
            DROP TABLE IF EXISTS pd_risk_profiles;
            DROP TABLE IF EXISTS pd_interaction_rules;
            DROP TABLE IF EXISTS pair_interaction_overrides;
            DROP TABLE IF EXISTS substance_atc;
            DROP TABLE IF EXISTS substance_regulatory;
            DROP TABLE IF EXISTS common_medications_by_country;
            ALTER TABLE substances DROP COLUMN medical_category;
            ALTER TABLE substances DROP COLUMN atc_primary;
        """
        var errmsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, dropSQL, nil, nil, &errmsg)
        let detail = errmsg.map { String(cString: $0) } ?? "ok"
        sqlite3_free(errmsg)
        sqlite3_close(handle)
        #expect(rc == SQLITE_OK, "Failed to strip v7 schema: \(detail)")

        let store = SubstanceStore(
            substancesDBURL: legacyDB,
            userPrefsDBURL: tempDir.appendingPathComponent("prefs.sqlite"),
            prewarmsAllCache: false,
        )

        let ketamine = try #require(store.lookup("Ketamine"))
        #expect(ketamine.medicalCategory == nil)
        #expect(ketamine.atcPrimary == nil)
        #expect(ketamine.atcCodes.isEmpty)
        #expect(ketamine.regulatoryByCountry.isEmpty)
        #expect(store.combinationProducts().isEmpty)
        #expect(store.mechanisticDDITables().isEmpty)
        #expect(store.commonMedications(forCountry: "GB").isEmpty)
    }
}
