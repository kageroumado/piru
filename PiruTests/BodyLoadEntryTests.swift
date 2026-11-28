import Foundation
import Testing
@testable import Piru

/// The body-load trail resolves value snapshots of the dose log, fetched off the main
/// actor. Every answer a snapshot gives must be the one its `DoseEntry` gives, or the
/// warmed trail would differ from the one the graph computes from its `@Query`.
@Suite("BodyLoadEntry")
struct BodyLoadEntryTests {
    private let base = DurationProfile(
        onset: DurationRange(min: 20, max: 40),
        comeup: DurationRange(min: 30, max: 30),
        peak: DurationRange(min: 120, max: 180),
        offset: DurationRange(min: 60, max: 60),
        afterglow: nil,
        total: DurationRange(min: 240, max: 300),
    )

    private var entries: [DoseEntry] {
        [
            DoseEntry(substance: "MDMA", amount: 100, route: .oral, meal: .full),
            DoseEntry(substance: "MDMA", amount: 100, route: .insufflation, meal: .full),
            DoseEntry(substance: "Caffeine", amount: 0, isUnknownDose: true),
            DoseEntry(substance: "Alcohol", amount: 2, unit: "drinks"),
            DoseEntry(substance: "Methylphenidate", amount: 36, releaseForm: "XR", productName: "Concerta"),
            DoseEntry(substance: "Methylphenidate", amount: 20, releaseForm: "XR"),
            DoseEntry(substance: "Estradiol", amount: 5, route: .intramuscular, saltForm: "Valerate"),
            DoseEntry(substance: "Paliperidone", amount: 100, route: .intramuscular, releaseForm: "DEP"),
            DoseEntry(substance: "Something nobody catalogued", amount: 3, unit: "g"),
        ]
    }

    @Test
    func `A snapshot answers every plan question as its entry does`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        for entry in entries {
            let snapshot = BodyLoadEntry(entry)
            let substance = SubstanceLibrary.lookup(entry.substance)
            let isDepot = PKResolver.isDepot(entry: entry)
            #expect(snapshot.quantity(using: substance) == (substance?.quantity(of: entry) ?? entry.quantity), "\(entry.substance)")
            #expect(snapshot.namesUnmodeledForm == entry.namesUnmodeledForm, "\(entry.substance)")
            #expect(snapshot.hasModeledRelease == entry.hasModeledRelease, "\(entry.substance)")
            #expect(snapshot.isDepot == isDepot, "\(entry.substance)")
            #expect(
                snapshot.halfLifeMinutes(substance: substance, isDepot: isDepot)
                    == PKResolver.halfLifeMinutes(for: entry, substance: substance),
                "\(entry.substance)",
            )
            if let halfLife = PKResolver.halfLifeMinutes(for: entry, substance: substance) {
                #expect(
                    PKResolver.kinetics(for: snapshot.releaseFields, substance: substance, halfLifeMinutes: halfLife, isDepot: isDepot)
                        == PKResolver.kinetics(for: entry.releaseFields, substance: substance, halfLifeMinutes: halfLife, isDepot: isDepot),
                    "\(entry.substance)",
                )
            }
        }
    }

    @Test
    func `The fixtures reach the depot, product, meal and unknown-dose branches`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let snapshots = entries.map(BodyLoadEntry.init)
        #expect(snapshots.contains { $0.isDepot })
        #expect(snapshots.contains { DoseEntry.productDuration(named: $0.productName, releaseForm: $0.releaseForm) != nil })
        #expect(snapshots.contains {
            MealState.shifting(base, by: $0.meal, substance: $0.substance, product: $0.productName, route: $0.route) != base
        })
        #expect(snapshots.contains { $0.quantity(using: nil) == nil })
        #expect(snapshots.contains { $0.namesUnmodeledForm && !$0.hasModeledRelease })
    }
}
