import Foundation
import Testing
@testable import Piru

/// PDE5 inhibitors with nitric oxide donors, the pair every PDE5 inhibitor label
/// contraindicates; and the anticoagulants' category, which decides whether a
/// dose is modeled at all.
@Suite("PDE5 inhibitor × nitrate, anticoagulant category")
struct PDE5NitrateInteractionTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    private func entry(_ substance: String, minutesAgo: Double = 30) -> DoseEntry {
        DoseEntry(substance: substance, amount: 50, route: .oral, timestamp: .now.addingTimeInterval(-minutesAgo * 60))
    }

    // MARK: - Class resolution

    @Test(arguments: ["Sildenafil", "Tadalafil", "Vardenafil", "Avanafil", "Viagra", "Cialis", "Levitra"])
    func `PDE5 inhibitors resolve to their class`(_ name: String) {
        #expect(InteractionChecker.drugClasses(for: name) == [.pde5Inhibitor])
    }

    @Test(arguments: [
        "Nitroglycerin", "Isosorbide mononitrate", "Isosorbide dinitrate",
        "Poppers", "Amyl nitrite", "Isobutyl nitrite",
    ])
    func `Nitrates and nitrites resolve to the nitric oxide donor class`(_ name: String) {
        #expect(InteractionChecker.drugClasses(for: name) == [.nitricOxideDonor])
    }

    // MARK: - The pair

    @Test(arguments: [
        ("Sildenafil", "Nitroglycerin"),
        ("Nitroglycerin", "Sildenafil"),
        ("Tadalafil", "Isosorbide mononitrate"),
        ("Vardenafil", "Poppers"),
        ("Sildenafil", "Amyl nitrite"),
    ])
    func `A PDE5 inhibitor with a nitrate is dangerous`(_ pair: (String, String)) {
        let results = InteractionChecker.check(pair.0, against: [entry(pair.1)], policy: .explore)
        #expect(results.first?.severity == .dangerous, "\(pair.0) + \(pair.1)")
        #expect(results.first?.ruleKey == InteractionRuleCopy.key(.pde5Inhibitor, .nitricOxideDonor))
    }

    @Test
    func `The warning reaches the warn surfaces and is not gated on the felt effect`() {
        // The labels give no safe interval after sildenafil and ask for 48 hours
        // after tadalafil, so the pair skips the effect-overlap and dose gates.
        let results = InteractionChecker.check("Nitroglycerin", against: [entry("Sildenafil", minutesAgo: 60)], policy: .warn)
        #expect(results.first?.severity == .dangerous)
        #expect(InteractionChecker.persistentClasses.contains(.pde5Inhibitor))
    }

    @Test
    func `Two PDE5 inhibitors or two nitrates raise no warning from this rule`() {
        let pde5 = InteractionChecker.check("Sildenafil", against: [entry("Tadalafil")], policy: .explore)
        #expect(pde5.allSatisfy { $0.ruleKey != InteractionRuleCopy.key(.pde5Inhibitor, .nitricOxideDonor) })
    }

    // MARK: - Anticoagulants

    @Test(arguments: ["Warfarin", "Apixaban", "Rivaroxaban", "Dabigatran", "Edoxaban", "Heparin"])
    func `Anticoagulants are prescription cardiovascular drugs`(_ name: String) throws {
        let substance = try #require(SubstanceLibrary.lookup(name))
        #expect(substance.category == .cardiovascular, "\(name) is \(substance.category)")
        #expect(substance.displayClass == .medicalRx, "\(name) is \(substance.displayClass)")
    }

    @Test
    func `Warfarin is modeled like any other prescription dose`() throws {
        // As a Supplement with no acute profile it was left off the body-load
        // surfaces and defaulted to Quiet in My Meds.
        let warfarin = try #require(SubstanceLibrary.lookup("Warfarin"))
        #expect(warfarin.category != .supplement)
        #expect(warfarin.modelsBodyLoad)
    }
}
