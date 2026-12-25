import Testing
@testable import Piru

/// Pure conversion math for the benzo-equivalence converter. The DB loader is
/// exercised by the bundled-database tests; here we pin the arithmetic that turns
/// cited `dose_to_diazepam` rows into diazepam-equivalents.
@Suite("BenzoEquivalence")
struct BenzoEquivalenceTests {
    private func benzo(_ name: String, dose: Double?, diazepam: Double?) -> BenzoEquivalence {
        BenzoEquivalence(
            name: name,
            displayName: name,
            equivalent: DiazepamEquivalent(doseMg: dose, equivalentDiazepamMg: diazepam, displayText: nil),
        )
    }

    /// Real bundled values: alprazolam 0.5 ≈ 10, diazepam 10 ≈ 10, lorazepam 1 ≈ 10.
    private var alprazolam: BenzoEquivalence {
        benzo("Alprazolam", dose: 0.5, diazepam: 10)
    }
    private var diazepam: BenzoEquivalence {
        benzo("Diazepam", dose: 10, diazepam: 10)
    }
    private var lorazepam: BenzoEquivalence {
        benzo("Lorazepam", dose: 1, diazepam: 10)
    }

    @Test
    func `diazepamPerMg is diazepam mg per 1 mg of the benzo`() {
        #expect(alprazolam.diazepamPerMg == 20) // 10 / 0.5
        #expect(diazepam.diazepamPerMg == 1) // 10 / 10
        #expect(lorazepam.diazepamPerMg == 10) // 10 / 1
    }

    @Test
    func `Diazepam-equivalent scales linearly with dose`() {
        #expect(alprazolam.diazepamEquivalent(forDoseMg: 1) == 20)
        #expect(alprazolam.diazepamEquivalent(forDoseMg: 2) == 40)
        #expect(diazepam.diazepamEquivalent(forDoseMg: 5) == 5)
    }

    @Test
    func `Non-positive and unparsed inputs yield nil, never a bogus number`() {
        #expect(alprazolam.diazepamEquivalent(forDoseMg: 0) == nil)
        #expect(alprazolam.diazepamEquivalent(forDoseMg: -1) == nil)
        let unparsed = benzo("Mystery", dose: nil, diazepam: nil)
        #expect(unparsed.diazepamPerMg == nil)
        #expect(unparsed.diazepamEquivalent(forDoseMg: 5) == nil)
        // A zero diazepam-mg row must not divide-by-zero into ±inf.
        let zero = benzo("Zero", dose: 0, diazepam: 10)
        #expect(zero.diazepamPerMg == nil)
    }
}

/// The shipped rows, and the citation gate that decides which of them the tolerance engine is
/// allowed to trust.
///
/// `ToleranceStore` models a PK-less benzodiazepine AS diazepam at an equivalent dose and raises the
/// result's confidence floor from `.unverified` to `.low` on the strength of the ratio — an upgrade
/// only a cited clinical equivalence earns. Every numeric row in `diazepam_equivalents` cites either
/// Ashton Table 1 or primary clinical literature (e.g. Inada & Inagaki 2015), while designer benzos
/// without validated clinical equivalences ship with no numbers and stay out of the engine.
@Suite("BenzoEquivalence · shipped rows")
@MainActor
struct BenzoEquivalenceDataTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    /// Designer benzodiazepines without validated clinical equivalences keep their explanatory
    /// converter row, but carry no numeric factor and must never reach the tolerance engine.
    static let unconvertible: Set<String> = [
        "Diclazepam", "Flubromazepam", "Flubromazolam", "Pyrazolam",
    ]

    /// Clinical benzos absent from Ashton Table 1 that carry primary-literature equivalences
    /// (Inada & Inagaki 2015, Midazolam / Phenazepam primary PK/clinical sources).
    static let supplementalCited: Set<String> = [
        "Brotizolam", "Etizolam", "Flutoprazepam", "Midazolam", "Phenazepam",
    ]

    @Test
    func `Only a cited equivalence reaches the tolerance engine`() {
        let store = SubstanceStore.shared
        for name in Self.unconvertible {
            let params = store.pharmacologyParameters(forSubstanceName: name)
            #expect(
                params.diazepamPerMg == nil,
                "\(name) has no validated clinical equivalence, so it must not reach the engine",
            )
        }
        // Cited Ashton and primary-literature clinical benzos both reach the engine.
        for name in ["Alprazolam", "Lorazepam", "Temazepam", "Clonazepam"] + Array(Self.supplementalCited) {
            #expect(store.pharmacologyParameters(forSubstanceName: name).diazepamPerMg != nil, "\(name)")
        }
    }

    @Test
    func `Every numeric converter row carries a primary citation`() {
        let rows = SubstanceStore.shared.benzoEquivalences()
        #expect(rows.count > 20)
        for row in rows where row.diazepamPerMg != nil {
            #expect(row.equivalent.isCited, "\(row.name) shipped a numeric equivalence without a citation")
        }
        for row in rows where Self.supplementalCited.contains(row.name) {
            #expect(row.equivalent.isCited, "\(row.name) should carry its primary-literature citation")
            #expect(row.diazepamPerMg != nil, "\(row.name) should convert in the tool")
        }
        let citedNumeric = rows.filter { $0.equivalent.isCited && $0.diazepamPerMg != nil }
        #expect(citedNumeric.count >= 28, "found \(citedNumeric.count) cited numeric rows")
    }

    /// Diazepam is the unit this table is expressed in, so it must convert to itself exactly.
    @Test
    func `Diazepam is its own unit`() {
        let rows = SubstanceStore.shared.benzoEquivalences()
        let diazepam = rows.first { $0.name == "Diazepam" }
        #expect(diazepam?.diazepamPerMg == 1)
        #expect(diazepam?.equivalent.isCited == true)
    }
}
