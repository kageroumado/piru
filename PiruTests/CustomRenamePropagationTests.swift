import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("CustomSubstanceRenameService")
@MainActor
struct CustomRenamePropagationTests {
    private struct TestEnv {
        let container: ModelContainer
        let context: ModelContext
        let customStore: CustomSubstanceStore
    }

    private func makeEnv() throws -> TestEnv {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        let context = ModelContext(container)
        let customStore = CustomSubstanceStore.forTesting(context: container.mainContext)
        return TestEnv(container: container, context: context, customStore: customStore)
    }

    @Test
    func `Renaming a combination product updates past entries' combinationName while preserving logged strengths`() throws {
        let env = try makeEnv()
        let context = env.context
        let t1 = Date(timeIntervalSince1970: 1_711_200_000)

        let paracetamol = DoseEntry(
            substance: "Paracetamol",
            amount: 500,
            unit: "mg",
            route: .oral,
            substanceUID: "paracetamol-uid",
            timestamp: t1,
            combinationName: "Co-codamol 30/500",
        )
        let codeine = DoseEntry(
            substance: "Codeine",
            amount: 30,
            unit: "mg",
            route: .oral,
            substanceUID: "codeine-uid",
            timestamp: t1,
            combinationName: "Co-codamol 30/500",
        )
        // A direct single-entry dose logged from Watch/widget under the product name.
        let watchDose = DoseEntry(
            substance: "Co-codamol 30/500",
            amount: 1,
            unit: "tablet",
            route: .oral,
            timestamp: t1.addingTimeInterval(3_600),
        )
        // An unrelated dose stays untouched.
        let unrelated = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            substanceUID: "caffeine-uid",
            timestamp: t1,
        )
        let med = DailyDoseItem(substance: "Co-codamol 30/500", amount: 2, unit: "tablet", route: .oral)
        let occurrence = RoutineOccurrence(substance: "Co-codamol 30/500", route: .oral, dueDay: t1)
        let favorite = FavoriteSubstance(substance: "Co-codamol 30/500")
        let color = SubstanceColor(substance: "Co-codamol 30/500", tint: P3Color(red: 0.4, green: 0.5, blue: 0.6), usesDefault: false)

        for model in [paracetamol, codeine, watchDose, unrelated] { context.insert(model) }
        context.insert(med)
        context.insert(occurrence)
        context.insert(favorite)
        context.insert(color)
        try context.save()

        let revisionBefore = DoseLogService.shared.revision
        let outcome = CustomSubstanceRenameService.renameProduct(
            from: "Co-codamol 30/500",
            to: "Zapain",
            in: context,
            notify: false,
        )

        #expect(outcome.combinationDosesRenamed == 2)
        #expect(outcome.dosesRenamed == 1)
        #expect(outcome.dailyItemsRenamed == 1)
        #expect(outcome.occurrencesRenamed == 1)
        #expect(outcome.favoritesRenamed == 1)
        #expect(outcome.colorsRenamed == 1)
        #expect(DoseLogService.shared.revision == revisionBefore + 1)

        #expect(paracetamol.substance == "Paracetamol")
        #expect(paracetamol.combinationName == "Zapain")
        #expect(paracetamol.amount == 500)
        #expect(paracetamol.unit == "mg")

        #expect(codeine.substance == "Codeine")
        #expect(codeine.combinationName == "Zapain")
        #expect(codeine.amount == 30)
        #expect(codeine.unit == "mg")

        #expect(watchDose.substance == "Zapain")
        #expect(watchDose.amount == 1)
        #expect(watchDose.unit == "tablet")

        #expect(unrelated.substance == "Caffeine")
        #expect(unrelated.combinationName == nil)
        #expect(med.substance == "Zapain")
        #expect(med.amount == 2)
        #expect(occurrence.substance == "Zapain")
        #expect(favorite.substance == "Zapain")
        #expect(color.substance == "Zapain")
    }

    @Test
    func `Renaming a custom substance propagates across journal, meds, inventory, favorites, colors, units, and product components`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let context = env.context
        let start = Date(timeIntervalSince1970: 1_711_200_000)

        let dose1 = DoseEntry(
            substance: "ZZ Old Blend",
            amount: 15,
            unit: "mg",
            route: .oral,
            displayNameSnapshot: "ZZ Old Blend",
            timestamp: start,
        )
        let dose2 = DoseEntry(
            substance: "zz old blend",
            amount: 25,
            unit: "mg",
            route: .sublingual,
            timestamp: start.addingTimeInterval(7_200),
        )
        let med = DailyDoseItem(substance: "ZZ Old Blend", amount: 20, unit: "mg", route: .oral)
        let occurrence = RoutineOccurrence(substance: "ZZ Old Blend", route: .oral, dueDay: start)
        let inventory = InventoryItem(
            substance: "ZZ Old Blend",
            displayNameSnapshot: "ZZ Old Blend",
            unit: "mg",
            trackingStart: start.addingTimeInterval(-3_600),
            manualEvents: [ManualEvent(kind: .initial, amount: 200, date: start.addingTimeInterval(-3_600))],
        )
        let favorite = FavoriteSubstance(substance: "ZZ Old Blend")
        let color = SubstanceColor(substance: "ZZ Old Blend", tint: P3Color(red: 0.2, green: 0.7, blue: 0.4), usesDefault: false)
        let preset = CustomUnitPreset(substanceName: "ZZ Old Blend", label: "scoop", amountPerUnit: 15, unit: "mg")
        let quickLogDose = QuickLogDose(substance: "ZZ Old Blend", route: .oral, amount: 15, unit: "mg", sortOrder: 0)

        context.insert(dose1)
        context.insert(dose2)
        context.insert(med)
        context.insert(occurrence)
        context.insert(inventory)
        context.insert(favorite)
        context.insert(color)
        context.insert(preset)
        context.insert(quickLogDose)
        try context.save()

        env.customStore.add(CustomSubstanceEntry(
            name: "ZZ Stack Cap",
            unit: "capsule",
            components: [
                CombinationComponent(substance: "ZZ Old Blend", amountPerUnit: 15, unit: "mg", route: .oral),
            ],
        ))

        let outcome = CustomSubstanceRenameService.renameCustomSubstance(
            from: "ZZ Old Blend",
            to: "ZZ Morning Blend",
            in: context,
            customStore: env.customStore,
            notify: false,
        )

        #expect(outcome.dosesRenamed == 2)
        #expect(outcome.dailyItemsRenamed == 1)
        #expect(outcome.occurrencesRenamed == 1)
        #expect(outcome.inventoryItemsRenamed == 1)
        #expect(outcome.favoritesRenamed == 1)
        #expect(outcome.colorsRenamed == 1)
        #expect(outcome.unitPresetsRenamed == 1)
        #expect(outcome.quickLogDosesRenamed == 1)
        #expect(outcome.componentsRenamed == 1)

        // Past doses are renamed while keeping their original amounts and units.
        #expect(dose1.substance == "ZZ Morning Blend")
        #expect(dose1.displayNameSnapshot == "ZZ Morning Blend")
        #expect(dose1.amount == 15)
        #expect(dose1.unit == "mg")

        #expect(dose2.substance == "ZZ Morning Blend")
        #expect(dose2.amount == 25)
        #expect(dose2.route == .sublingual)

        #expect(med.substance == "ZZ Morning Blend")
        #expect(occurrence.substance == "ZZ Morning Blend")
        #expect(inventory.substance == "ZZ Morning Blend")
        #expect(inventory.displayNameSnapshot == "ZZ Morning Blend")
        #expect(abs(inventory.currentQuantity - 160) < 0.001)
        #expect(favorite.substance == "ZZ Morning Blend")
        #expect(color.substance == "ZZ Morning Blend")
        #expect(preset.substanceName == "zz morning blend")
        #expect(quickLogDose.substance == "ZZ Morning Blend")

        let quickLogModel = QuickLogContentModel()
        quickLogModel.rebuildCards(quickLogDoses: [quickLogDose], favorites: [favorite])
        #expect(quickLogModel.cachedCards.map(\.substanceName) == ["ZZ Morning Blend"])

        let stack = try #require(env.customStore.first(whereName: "ZZ Stack Cap"))
        #expect(stack.components?.first?.substance == "ZZ Morning Blend")
    }

    @Test
    func `Shipped catalog substances and entries with substanceUID are never rewritten`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let context = env.context

        let catalogDose = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            substanceUID: SubstanceLibrary.substanceUID(for: "Caffeine"),
            timestamp: .now,
        )
        let customWithUID = DoseEntry(
            substance: "ZZ Custom Name",
            amount: 10,
            unit: "mg",
            route: .oral,
            substanceUID: "some-catalog-uid",
            timestamp: .now,
        )
        context.insert(catalogDose)
        context.insert(customWithUID)
        try context.save()

        let catalogOutcome = CustomSubstanceRenameService.renameCustomSubstance(
            from: "Caffeine",
            to: "Not Caffeine",
            in: context,
            notify: false,
        )
        #expect(catalogOutcome == CustomSubstanceRenameService.Outcome())
        #expect(catalogDose.substance == "Caffeine")

        let uidOutcome = CustomSubstanceRenameService.renameCustomSubstance(
            from: "ZZ Custom Name",
            to: "ZZ Renamed",
            in: context,
            notify: false,
        )
        #expect(uidOutcome.dosesRenamed == 0)
        #expect(customWithUID.substance == "ZZ Custom Name")
    }

    @Test
    func `Case-only renames and existing target favorites or colors do not collide`() throws {
        let env = try makeEnv()
        let context = env.context

        let dose = DoseEntry(substance: "zz drops", amount: 5, unit: "drops", route: .sublingual, timestamp: .now)
        let fav = FavoriteSubstance(substance: "zz drops")
        let color = SubstanceColor(substance: "zz drops", tint: P3Color(red: 0.5, green: 0.3, blue: 0.8), usesDefault: false)
        context.insert(dose)
        context.insert(fav)
        context.insert(color)
        try context.save()

        let caseOutcome = CustomSubstanceRenameService.renameCustomSubstance(
            from: "zz drops",
            to: "ZZ Drops",
            in: context,
            notify: false,
        )
        #expect(caseOutcome.dosesRenamed == 1)
        #expect(caseOutcome.favoritesRenamed == 1)
        #expect(caseOutcome.colorsRenamed == 1)
        #expect(dose.substance == "ZZ Drops")
        #expect(fav.substance == "ZZ Drops")
        #expect(color.substance == "ZZ Drops")

        // Pre-existing target favorite and color survive when renaming into them.
        let targetFav = FavoriteSubstance(substance: "ZZ Target")
        let targetColor = SubstanceColor(substance: "ZZ Target", tint: P3Color(red: 0.9, green: 0.1, blue: 0.1), usesDefault: false)
        context.insert(targetFav)
        context.insert(targetColor)
        try context.save()

        let mergeOutcome = CustomSubstanceRenameService.renameCustomSubstance(
            from: "ZZ Drops",
            to: "ZZ Target",
            in: context,
            notify: false,
        )
        #expect(mergeOutcome.dosesRenamed == 1)
        #expect(dose.substance == "ZZ Target")
        #expect(try context.fetchCount(FetchDescriptor<FavoriteSubstance>()) == 1)
        #expect(try context.fetch(FetchDescriptor<FavoriteSubstance>()).first?.substance == "ZZ Target")
        #expect(targetColor.red == 0.9)
    }

    @Test
    func `Liquid combination rename preserves recorded volumeML and per-mL concentration on past entries`() throws {
        let env = try makeEnv()
        let context = env.context

        let entry = DoseEntry(
            substance: "Morphine",
            amount: 10,
            unit: "mg",
            route: .oral,
            substanceUID: "morphine-uid",
            timestamp: .now,
            volumeML: 5,
            abv: 2,
            combinationName: "Morphine 2 mg/mL",
        )
        context.insert(entry)
        try context.save()

        CustomSubstanceRenameService.renameProduct(
            from: "Morphine 2 mg/mL",
            to: "Oral Morphine Solution",
            in: context,
            notify: false,
        )

        #expect(entry.combinationName == "Oral Morphine Solution")
        #expect(entry.substance == "Morphine")
        #expect(entry.amount == 10)
        #expect(entry.volumeML == 5)
        #expect(entry.abv == 2)
    }
}
