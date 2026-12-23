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
    func `UserProfileStore persists libraryMode across launches and defaults to standard`() throws {
        let container = try makeInMemoryContainer()
        let store = UserProfileStore()
        store.configure(container: container, legacyPrefsDBURL: nil)
        #expect(store.libraryMode == .standard)

        store.setLibraryMode(.medical)
        #expect(store.libraryMode == .medical)

        // Fresh store against the same container reads back the persisted choice.
        let reloaded = UserProfileStore()
        reloaded.configure(container: container, legacyPrefsDBURL: nil)
        #expect(reloaded.libraryMode == .medical)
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
        for excluded in ["Heroin", "MDMA", "LSD", "Cocaine", "Methaqualone", "Opium", "Alcohol", "THC"] {
            #expect(!allMedicalNames.contains(excluded), "\(excluded) should not appear in Medical Library browse")
        }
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
