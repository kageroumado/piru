import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Pharmacogenetics metabolizer status", .serialized)
@MainActor
struct PharmacogeneticsStatusTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    // MARK: - Enum stability

    @Test
    func `MetabolizerStatus wire values and Codable round-trip are stable`() throws {
        #expect(MetabolizerStatus.allCases.map(\.rawValue) == [
            "poor", "intermediate", "normal", "rapid", "ultrarapid",
        ])
        for status in MetabolizerStatus.allCases {
            let data = try JSONEncoder().encode(status)
            let decoded = try JSONDecoder().decode(MetabolizerStatus.self, from: data)
            #expect(decoded == status)
        }
    }

    // MARK: - Store persistence

    @Test
    func `CYP2D6, CYP2C19, and CYP2C9 default to nil and persist across store instances`() throws {
        let container = try makeContainer()
        let first = UserProfileStore()
        first.configure(container: container, legacyPrefsDBURL: nil)
        #expect(first.cyp2d6Status == nil)
        #expect(first.cyp2c19Status == nil)
        #expect(first.cyp2c9Status == nil)

        first.setCYP2D6Status(.poor)
        first.setCYP2C19Status(.rapid)
        first.setCYP2C9Status(.intermediate)

        let second = UserProfileStore()
        second.configure(container: container, legacyPrefsDBURL: nil)
        #expect(second.cyp2d6Status == .poor)
        #expect(second.cyp2c19Status == .rapid)
        #expect(second.cyp2c9Status == .intermediate)

        second.setCYP2D6Status(nil)
        let third = UserProfileStore()
        third.configure(container: container, legacyPrefsDBURL: nil)
        #expect(third.cyp2d6Status == nil)
        #expect(third.cyp2c19Status == .rapid)
        #expect(third.cyp2c9Status == .intermediate)
    }

    // MARK: - Backup wire round-trip & backward compatibility

    @Test
    func `PiruProfileData round-trips metabolizer statuses and decodes older backups as nil`() throws {
        let source = UserProfileRecord(
            cyp2d6StatusRaw: MetabolizerStatus.ultrarapid.rawValue,
            cyp2c19StatusRaw: MetabolizerStatus.poor.rawValue,
            cyp2c9StatusRaw: MetabolizerStatus.normal.rawValue,
        )
        let encoded = try JSONEncoder().encode(PiruProfileData(source))
        let decoded = try JSONDecoder().decode(PiruProfileData.self, from: encoded)
        let restored = UserProfileRecord()
        decoded.apply(to: restored)
        #expect(restored.cyp2d6StatusRaw == "ultrarapid")
        #expect(restored.cyp2c19StatusRaw == "poor")
        #expect(restored.cyp2c9StatusRaw == "normal")

        let legacyJSON = """
        {"disclosureTier":"harm-reduction","weightSource":"estimated","grapefruitLoggingEnabled":false,"aldh2Deficient":false}
        """
        let legacyDecoded = try JSONDecoder().decode(PiruProfileData.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.cyp2d6Status == nil)
        #expect(legacyDecoded.cyp2c19Status == nil)
        #expect(legacyDecoded.cyp2c9Status == nil)
    }

    // MARK: - Gene matching

    @Test
    func `Gene matching handles exact, annotated, allele, and combined rows without CYP2C19/CYP2C9 collisions`() {
        let profile = PharmacogeneticProfile(cyp2d6: .poor, cyp2c19: .rapid, cyp2c9: .intermediate)

        #expect(PharmacogeneticMatch.matches(gene: "CYP2D6", profile: profile) == [
            PharmacogeneticMatch(enzyme: .cyp2d6, status: .poor),
        ])
        #expect(PharmacogeneticMatch.matches(gene: "CYP2D6 (codeine→morphine)", profile: profile) == [
            PharmacogeneticMatch(enzyme: .cyp2d6, status: .poor),
        ])
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C19", profile: profile) == [
            PharmacogeneticMatch(enzyme: .cyp2c19, status: .rapid),
        ])
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C9*3/*3", profile: profile) == [
            PharmacogeneticMatch(enzyme: .cyp2c9, status: .intermediate),
        ])
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C19 · CYP2D6", profile: profile) == [
            PharmacogeneticMatch(enzyme: .cyp2d6, status: .poor),
            PharmacogeneticMatch(enzyme: .cyp2c19, status: .rapid),
        ])
        #expect(PharmacogeneticMatch.matches(gene: "CYP3A4", profile: profile).isEmpty)

        // Setting only CYP2C9 must never trigger on a CYP2C19 row.
        let cyp2c9Only = PharmacogeneticProfile(cyp2d6: nil, cyp2c19: nil, cyp2c9: .poor)
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C19", profile: cyp2c9Only).isEmpty)
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C9", profile: cyp2c9Only) == [
            PharmacogeneticMatch(enzyme: .cyp2c9, status: .poor),
        ])

        // Clopidogrel (CYP2C19) & Warfarin (CYP2C9) rows match their respective enzymes cleanly.
        let clopidogrelProfile = PharmacogeneticProfile(cyp2d6: nil, cyp2c19: .poor, cyp2c9: nil)
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C19*2", profile: clopidogrelProfile) == [
            PharmacogeneticMatch(enzyme: .cyp2c19, status: .poor),
        ])
        let warfarinProfile = PharmacogeneticProfile(cyp2d6: nil, cyp2c19: nil, cyp2c9: .poor)
        #expect(PharmacogeneticMatch.matches(gene: "CYP2C9 · VKORC1", profile: warfarinProfile) == [
            PharmacogeneticMatch(enzyme: .cyp2c9, status: .poor),
        ])
    }

    @Test
    func `Bundled DB pharmacogenetics rows for DXM, Codeine, Tramadol, Citalopram, and Cannabis match configured profile`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let profile = PharmacogeneticProfile(cyp2d6: .poor, cyp2c19: .poor, cyp2c9: .intermediate)

        let dxmRows = SubstanceStore.shared.pharmacogenetics(forSubstanceName: "Dextromethorphan")
        #expect(dxmRows.contains { !PharmacogeneticMatch.matches(gene: $0.gene, profile: profile).isEmpty })

        let codeineRows = SubstanceStore.shared.pharmacogenetics(forSubstanceName: "Codeine")
        #expect(codeineRows.contains {
            PharmacogeneticMatch.matches(gene: $0.gene, profile: profile)
                .contains(PharmacogeneticMatch(enzyme: .cyp2d6, status: .poor))
        })

        let tramadolRows = SubstanceStore.shared.pharmacogenetics(forSubstanceName: "Tramadol")
        #expect(tramadolRows.contains {
            PharmacogeneticMatch.matches(gene: $0.gene, profile: profile)
                .contains(PharmacogeneticMatch(enzyme: .cyp2d6, status: .poor))
        })

        let citalopramRows = SubstanceStore.shared.pharmacogenetics(forSubstanceName: "Citalopram")
        #expect(citalopramRows.contains {
            PharmacogeneticMatch.matches(gene: $0.gene, profile: profile)
                .contains(PharmacogeneticMatch(enzyme: .cyp2c19, status: .poor))
        })

        let cannabisRows = SubstanceStore.shared.pharmacogenetics(forSubstanceName: "Cannabis")
        #expect(cannabisRows.contains {
            PharmacogeneticMatch.matches(gene: $0.gene, profile: profile)
                .contains(PharmacogeneticMatch(enzyme: .cyp2c9, status: .intermediate))
        })
    }
}
