import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Custom units")
@MainActor
struct CustomUnitTests {
    private func makeStore() throws -> (CustomUnitStore, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (CustomUnitStore.forTesting(context: container.mainContext), container)
    }

    // MARK: - Store

    @Test
    func `Starts empty`() throws {
        let (store, _) = try makeStore()
        #expect(store.all.isEmpty)
        #expect(store.aliases(forSubstanceNamed: "Lisdexamfetamine").isEmpty)
    }

    @Test
    func `Add persists and exposes an alias, matched case-insensitively`() throws {
        let (store, container) = try makeStore()
        store.add(substanceName: "Lisdexamfetamine", label: "capsule", amountPerUnit: 30, unit: "mg")

        let alias = store.aliases(forSubstanceNamed: "lisdexamfetamine").first
        #expect(alias?.label == "capsule")
        #expect(alias?.amountPerUnit == 30)
        #expect(alias?.unit == "mg")

        // Round-trips through the store, not memory.
        let reloaded = CustomUnitStore.forTesting(context: ModelContext(container))
        #expect(reloaded.presets(forSubstanceNamed: "Lisdexamfetamine").count == 1)
    }

    @Test
    func `Duplicate label is detectable`() throws {
        let (store, _) = try makeStore()
        store.add(substanceName: "Amphetamine", label: "pill", amountPerUnit: 20, unit: "mg")
        #expect(store.hasLabel("Pill", forSubstanceNamed: "amphetamine"))
        #expect(!store.hasLabel("scoop", forSubstanceNamed: "amphetamine"))
    }

    @Test
    func `Delete removes the alias`() throws {
        let (store, _) = try makeStore()
        store.add(substanceName: "Caffeine", label: "scoop", amountPerUnit: 200, unit: "mg")
        let preset = try #require(store.presets(forSubstanceNamed: "Caffeine").first)
        store.delete(preset)
        #expect(store.aliases(forSubstanceNamed: "Caffeine").isEmpty)
    }

    // MARK: - Conversion through the Substance merge

    @Test
    func `A custom unit converts to mass, before the curated aliases`() throws {
        var sub = try #require(SubstanceLibrary.resolveFull("Caffeine"))
        sub.customUnitAliases = [UnitAlias(label: "capsule", amountPerUnit: 100, unit: "mg")]

        #expect(sub.unitAliases.contains { $0.label == "capsule" })
        // Half a 100 mg capsule → 50 mg on caffeine's native oral unit.
        #expect(sub.inLadderUnit(0.5, from: "capsule", route: .oral) == 50)
    }

    @Test
    func `Custom aliases lead the curated ones`() throws {
        // Alcohol has a curated "drink" alias; a user alias must sit ahead of it so
        // a colliding label resolves to the user's definition.
        var sub = try #require(SubstanceLibrary.resolveFull("Alcohol"))
        let curatedCount = sub.unitAliases.count
        sub.customUnitAliases = [UnitAlias(label: "can", amountPerUnit: 20, unit: "g")]
        #expect(sub.unitAliases.first?.label == "can")
        #expect(sub.unitAliases.count == curatedCount + 1)
    }

    // MARK: - Quick Log, My Meds, and Inventory

    @Test
    func `mergedAliases puts live custom presets ahead of curated ones and covers off-catalog names`() throws {
        let (store, _) = try makeStore()
        store.add(substanceName: "Alcohol", label: "drink", amountPerUnit: 16, unit: "g")
        store.add(substanceName: "Alcohol", label: "pint", amountPerUnit: 20, unit: "g")
        store.add(substanceName: "MyTincture", label: "dropper", amountPerUnit: 50, unit: "mg")

        let alcohol = try #require(SubstanceLibrary.resolveFull("Alcohol"))
        let merged = store.mergedAliases(for: alcohol, named: "Alcohol")
        // User override of "drink" leads and deduplicates against curated "drink" (14 g).
        #expect(merged.first == UnitAlias(label: "drink", amountPerUnit: 16, unit: "g"))
        #expect(merged.count { $0.label.caseInsensitiveCompare("drink") == .orderedSame } == 1)
        #expect(merged.contains(UnitAlias(label: "pint", amountPerUnit: 20, unit: "g")))

        let offCatalog = store.mergedAliases(for: nil, named: "MyTincture")
        #expect(offCatalog == [UnitAlias(label: "dropper", amountPerUnit: 50, unit: "mg")])
    }

    @Test
    func `Quick Log stages and commits a custom unit alias as canonical mass`() throws {
        var sub = try #require(SubstanceLibrary.resolveFull("Lisdexamfetamine"))
        let alias = UnitAlias(label: "capsule", amountPerUnit: 30, unit: "mg")
        sub.customUnitAliases = [alias]

        var staged = StagedDose(
            substanceName: sub.name, amount: 2, unit: "capsule", route: .oral, librarySubstance: sub,
        )
        staged.isApproximate = true
        staged.amountDeviation = 0.5

        let model = StagedDoseEditorModel()
        #expect(StagedDoseEditorModel.isCountUnit("capsule", aliases: sub.unitAliases))
        #expect(!model.standardUnitChoices(current: "capsule", route: .oral, aliases: sub.unitAliases).contains("capsule"))

        let entry = staged.makeEntry(timestamp: .now)
        #expect(entry.amount == 60)
        #expect(entry.unit == "mg")
        #expect(entry.amountDeviation == 15)
    }

    @Test
    func `My Meds converts an alias unit med to canonical mass when logged`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let med = DailyDoseItem(
            substance: "Alcohol", amount: 2, unit: "drink", route: .oral,
        )
        let entry = DoseEntry.medication(med, at: .now, slotMinutes: 20 * 60)
        #expect(entry.amount == 28)
        #expect(entry.unit == "g")
        #expect(entry.medSlotMinutes == 20 * 60)
    }

    @Test
    func `Inventory math converts and replays stock denominated in a custom unit alias`() throws {
        let aliases = [UnitAlias(label: "scoop", amountPerUnit: 200, unit: "mg")]
        // 1 scoop = 200 mg = 0.2 g
        #expect(try #require(InventoryMath.convert(3, from: "scoop", to: "mg", aliases: aliases)) == 600)
        #expect(try #require(InventoryMath.convert(500, from: "mg", to: "scoop", aliases: aliases)) == 2.5)
        #expect(try #require(InventoryMath.convert(1, from: "g", to: "scoop", aliases: aliases)) == 5)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let events = [ManualEvent(kind: .initial, amount: 10, date: t0)]
        let doses = [
            InventoryMath.DoseSnapshot(amount: 200, unit: "mg", timestamp: t0.addingTimeInterval(60)),
            InventoryMath.DoseSnapshot(amount: 0.4, unit: "g", timestamp: t0.addingTimeInterval(120)),
        ]
        // 10 scoops − 1 scoop (200 mg) − 2 scoops (0.4 g) = 7 scoops remaining.
        let remaining = InventoryMath.replayQuantity(unit: "scoop", aliases: aliases, events: events, doses: doses)
        #expect(remaining == 7)
    }
}
