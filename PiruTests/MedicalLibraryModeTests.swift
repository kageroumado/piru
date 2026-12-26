import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Medical Library Mode")
@MainActor
struct MedicalLibraryModeTests {
    private func makeInMemoryContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: UserProfileRecord.self, configurations: config)
    }

    @Test
    func `UserProfileStore persists libraryMode across launches and defaults to full`() throws {
        let container = try makeInMemoryContainer()
        let store = UserProfileStore()
        store.configure(container: container, legacyPrefsDBURL: nil)
        #expect(store.libraryMode == .full)
        #expect(store.libraryMode.rawValue == "standard")

        store.setLibraryMode(.medical)
        #expect(store.libraryMode == .medical)

        // Fresh store against the same container reads back the persisted choice.
        let reloaded = UserProfileStore()
        reloaded.configure(container: container, legacyPrefsDBURL: nil)
        #expect(reloaded.libraryMode == .medical)

        // Reset shared lock state so parallel tests stay unaffected.
        LocalBrandName.setActive(UserProfileStore.shared.libraryMode == .medical)
    }

    @Test
    func `PiruProfileData round-trips libraryMode and decodes legacy backups without it`() throws {
        let record = UserProfileRecord(libraryModeRaw: LibraryMode.medical.rawValue)
        let exported = PiruProfileData(record)
        #expect(exported.libraryMode == "medical")

        let target = UserProfileRecord()
        exported.apply(to: target)
        #expect(target.libraryModeRaw == "medical")

        // Legacy backup JSON without `libraryMode` decodes with `nil` and leaves the default intact.
        let legacyJSON = Data("""
        {
          "disclosureTier": "harm-reduction",
          "bodyWeightKg": 70.0,
          "weightSource": "manual",
          "grapefruitLoggingEnabled": false,
          "aldh2Deficient": false
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(PiruProfileData.self, from: legacyJSON)
        #expect(decoded.libraryMode == nil)
        let restored = UserProfileRecord()
        decoded.apply(to: restored)
        #expect(restored.libraryModeRaw == "standard")
    }

    @Test
    func `Medical Library taxonomy covers every live medical_category and frames clinical benchmarks accurately`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let summary = SubstanceStore.shared.medicalCategorySummary()
        #expect(!summary.isEmpty)

        let families = LibraryFamily.browsable(for: .medical)
        #expect(!families.isEmpty)

        // Collect every medicalCategory reachable from the Medical Library cards.
        var reachable = Set<String>()
        for family in families {
            if case let .medicalCategory(cat) = family.source {
                reachable.insert(cat)
            }
            for sub in family.subclasses {
                if case let .medicalCategory(cat) = sub.source {
                    reachable.insert(cat)
                }
            }
        }

        // Every live medical_category in the shipped SQLite catalog must be reachable in Medical mode.
        let missing = Set(summary.keys).subtracting(reachable)
        #expect(missing.isEmpty, "Unreachable medical categories: \(missing.sorted())")

        // Clinical framing benchmarks: Ketamine is an Anesthetic; Ibuprofen & Acetaminophen are Analgesics;
        // Amoxicillin is an Antimicrobial; Methylphenidate is an ADHD & CNS Stimulant.
        let anesthetics = Set(SubstanceStore.shared.substances(inMedicalCategory: "Anesthetic").map(\.name))
        #expect(anesthetics.contains("Ketamine"))
        #expect(!anesthetics.contains("Cocaine"))
        #expect(!anesthetics.contains("Chloroform"))

        let analgesics = Set(SubstanceStore.shared.substances(inMedicalCategory: "Analgesic").map(\.name))
        #expect(analgesics.contains("Ibuprofen"))
        #expect(analgesics.contains("Acetaminophen"))
        #expect(analgesics.contains("Naproxen"))

        let antimicrobials = Set(SubstanceStore.shared.substances(inMedicalCategory: "Antimicrobial").map(\.name))
        #expect(antimicrobials.contains("Amoxicillin"))
        #expect(antimicrobials.contains("Metronidazole"))
        #expect(antimicrobials.contains("Clindamycin"))

        let adhd = Set(SubstanceStore.shared.substances(inMedicalCategory: "ADHD & CNS Stimulant").map(\.name))
        #expect(adhd.contains("Methylphenidate"))

        // Recreational and withdrawn compounds stay out of Medical Library browse lists.
        let allMedicalNames = Set(SubstanceStore.shared.approvedMedicines().map(\.name))
        for excluded in ["Heroin", "MDMA", "LSD", "Cocaine", "Methaqualone", "Opium", "Alcohol", "THC", "Etizolam", "N-Ethylpentedrone", "ADB-BUTINACA"] {
            #expect(!allMedicalNames.contains(excluded), "\(excluded) should not appear in Medical Library browse")
        }
    }

    @Test
    func `Medical mode search hides research chemicals and recreational compounds while keeping medicines, supplements, and alcohol`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        for hiddenQuery in ["NEP", "N-Ethylpentedrone", "BUTINACA", "ADB-BUTINACA", "LSD", "MDMA", "Heroin", "Methamphetamine"] {
            let medicalHits = SubstanceLibrary.searchMatches(hiddenQuery, limit: 20, mode: .medical).map(\.substance.name)
            #expect(
                !medicalHits.contains { name in
                    ["N-Ethylpentedrone", "ADB-BUTINACA", "LSD", "MDMA", "Heroin", "Methamphetamine"].contains(name)
                },
                "Medical search for '\(hiddenQuery)' should not surface \(medicalHits)",
            )
            // Full mode still finds them.
            let fullHits = SubstanceLibrary.searchMatches(hiddenQuery, limit: 20, mode: .full)
            #expect(!fullHits.isEmpty, "Full search should still find '\(hiddenQuery)'")
        }

        // Medicines, supplements (even non-Rx OTC ones like Creatine), caffeine, and alcohol stay searchable.
        for (query, expected) in [
            ("Sertraline", "Sertraline"),
            ("Doliprane", "Acetaminophen"),
            ("Ibuprofen", "Ibuprofen"),
            ("Creatine", "Creatine Monohydrate"),
            ("Caffeine", "Caffeine"),
            ("Alcohol", "Alcohol"),
        ] {
            let hits = SubstanceLibrary.searchMatches(query, limit: 10, mode: .medical).map(\.substance.name)
            #expect(hits.contains(expected), "Medical search for '\(query)' should include \(expected), got \(hits)")
        }
    }

    @Test
    func `Local brand-first naming resolves per region in Medical mode and stays off in Full mode`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "US", language: .en, active: true) == "Tylenol")
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "FR", language: .fr, active: true) == "Doliprane")
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "GB", language: .en, active: true) == "Panadol")
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "DE", language: .en, active: true) == "Ben-u-ron")
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "JP", language: .ja, active: true) == "カロナール")
        // Non-Latin local brand stays hidden when the UI language doesn't read that script.
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "JP", language: .en, active: true) == nil)

        #expect(LocalBrandName.resolve(canonicalName: "Amphetamine", region: "US", language: .en, active: true) == "Adderall")
        #expect(LocalBrandName.resolve(canonicalName: "Amphetamine", region: "FR", language: .fr, active: true) == nil)
        #expect(LocalBrandName.resolve(canonicalName: "Lorazepam", region: "FR", language: .fr, active: true) == "Témesta")
        #expect(LocalBrandName.resolve(canonicalName: "Lorazepam", region: "US", language: .en, active: true) == "Ativan")
        #expect(LocalBrandName.resolve(canonicalName: "Lisdexamfetamine", region: "FR", language: .fr, active: true) == "Elvanse")
        #expect(LocalBrandName.resolve(canonicalName: "Lisdexamfetamine", region: "US", language: .en, active: true) == "Vyvanse")

        // Inactive (Full mode) always returns nil so generic names lead.
        #expect(LocalBrandName.resolve(canonicalName: "Acetaminophen", region: "US", language: .en, active: false) == nil)
    }

    @Test
    func `Medical mode search for LSD does not match Methimazole via Methizol Sd`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let lsdMedical = SubstanceLibrary.searchMatches("LSD", limit: 20, mode: .medical).map(\.substance.name)
        #expect(!lsdMedical.contains("Methimazole"), "Medical search for 'LSD' should not match Methimazole via 'Methizol Sd', got \(lsdMedical)")
        #expect(!lsdMedical.contains("LSD"))

        let thcMedical = SubstanceLibrary.searchMatches("THC", limit: 20, mode: .medical).map(\.substance.name)
        #expect(!thcMedical.contains("Phenylephrine"))
        #expect(!thcMedical.contains("Apremilast"))
    }

    @Test
    func `Recently Searched filters hidden recreational compounds in Medical mode and restores them in Full mode`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let activity = SearchActivityModel()
        let history = ["2-FXiPr", "5-APB", "Sertraline", "Ibuprofen"]

        await activity.loadSearched(history, mode: .medical)
        let medicalNames = activity.searched.map(\.name)
        #expect(!medicalNames.contains("2-FXiPr"))
        #expect(!medicalNames.contains("5-APB"))
        #expect(medicalNames.contains("Sertraline"))
        #expect(medicalNames.contains("Ibuprofen"))

        await activity.loadSearched(history, mode: .full)
        let fullNames = activity.searched.map(\.name)
        #expect(fullNames.contains("5-APB"))
        #expect(fullNames.contains("Sertraline"))
    }

    @Test
    func `PushRoute.libraryMedicalCategory behaves as a list level and round-trips Codable`() throws {
        let route = PushRoute.libraryMedicalCategory("Anesthetic")
        #expect(!route.opensBesideList)
        #expect(!route.keepsOwnRecords)
        #expect(!route.namesJournalRow)
        let encoded = try JSONEncoder().encode(route)
        let decoded = try JSONDecoder().decode(PushRoute.self, from: encoded)
        #expect(decoded == route)
    }
}
