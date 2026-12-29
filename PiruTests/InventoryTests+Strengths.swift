import Foundation
import SwiftData
import Testing
@testable import Piru

extension InventoryTests {
    @MainActor
    @Suite("Opt-out and multiple strengths")
    struct StrengthsTests {
        // MARK: - Per-entry inventory opt-out

        @Test
        func `An opted-out dose is skipped by stock replay, history, and run-out`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 100)
            let normal = logDose(ctx, amount: 25, at: 1)
            let external = DoseEntry(
                substance: drug, amount: 40, unit: "mg",
                timestamp: now.addingTimeInterval(2 * 3_600), isExcludedFromInventory: true,
            )
            ctx.insert(external)

            #expect(InventoryMath.quantity(for: item, in: ctx) == 75)
            #expect(InventoryMath.doses(for: item, in: ctx).map(\.id) == [normal.id])

            // Retrospective toggle: marking the normal dose opted out restores stock;
            // opting the external dose back in deducts it.
            normal.isExcludedFromInventory = true
            InventoryService.recompute(item, in: ctx, notify: false)
            #expect(item.currentQuantity == 100)

            external.isExcludedFromInventory = false
            InventoryService.recompute(item, in: ctx, notify: false)
            #expect(item.currentQuantity == 60)
        }

        @Test
        func `Opted-out doses stay out of the 7-day run-out rate`() throws {
            let ctx = try makeContext()
            let start = now.addingTimeInterval(-8 * 86_400)
            let item = makeItem(ctx, unit: "mg", trackingStart: start, initial: 1_000)
            for day in 1 ... 6 {
                let entry = DoseEntry(
                    substance: drug, amount: 20, unit: "mg",
                    timestamp: now.addingTimeInterval(-Double(day) * 86_400),
                    isExcludedFromInventory: true,
                )
                ctx.insert(entry)
            }
            InventoryService.recompute(item, in: ctx, notify: false)
            #expect(item.currentQuantity == 1_000)
            #expect(InventoryMath.runOut(for: item, in: ctx, now: now) == nil)
        }

        @Test
        func `matchingTrackedItem follows salt, form routing, trackingStart, and shared fallback`() throws {
            let ctx = try makeContext()
            let plain = makeItem(ctx, unit: "mg", trackingStart: now, initial: 100)
            let salted = makeItem(ctx, unit: "mg", trackingStart: now, saltForm: "HCl", initial: 50)
            let sharedOnly = InventoryItem(
                substance: "ZZSharedOnly", unit: "mg", trackingStart: now,
                manualEvents: [ManualEvent(kind: .initial, amount: 50, date: now)],
            )

            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: nil, isomer: nil, productName: nil,
                at: now.addingTimeInterval(60), own: [plain, salted], shared: [sharedOnly],
            ) === plain)
            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: "HCl", isomer: nil, productName: nil,
                at: now.addingTimeInterval(60), own: [plain, salted], shared: [sharedOnly],
            ) === salted)
            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: "Citrate", isomer: nil, productName: nil,
                at: now.addingTimeInterval(60), own: [plain, salted], shared: [sharedOnly],
            ) == nil)
            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: nil, isomer: nil, productName: nil,
                at: now.addingTimeInterval(-60), own: [plain, salted], shared: [sharedOnly],
            ) == nil)
            #expect(InventoryService.matchingTrackedItem(
                substance: "ZZSharedOnly", saltForm: nil, isomer: nil, productName: nil,
                at: now.addingTimeInterval(60), own: [plain, salted], shared: [sharedOnly],
            ) === sharedOnly)
        }

        @Test
        func `InventoryGlance skips opted-out doses when ranking recent stock use`() {
            let older = DoseEntry(
                substance: drug, amount: 25, unit: "mg",
                timestamp: now.addingTimeInterval(-3_600),
            )
            let newerExcluded = DoseEntry(
                substance: drug, amount: 50, unit: "mg",
                timestamp: now, isExcludedFromInventory: true,
            )
            let onlyExcluded = DoseEntry(
                substance: "ZZOnlyExcluded", amount: 10, unit: "mg",
                timestamp: now, isExcludedFromInventory: true,
            )

            // Entries arrive newest first, matching DoseLogEntries.
            let latest = InventoryGlance.latestDoses(of: [onlyExcluded, newerExcluded, older])
            #expect(latest[InventoryMath.matchKey(for: drug)] == older.timestamp)
            #expect(latest[InventoryMath.matchKey(for: "ZZOnlyExcluded")] == nil)
        }

        // MARK: - Multiple strengths per substance & pack restock (F012)

        @Test
        func `create allows multiple strengths of the same substance for pills and solutions`() throws {
            let ctx = try makeContext()
            let tabs10 = InventoryService.create(
                substance: drug, saltForm: nil, productName: "BrandA", unit: "tabs", initial: 30,
                threshold: nil, setBaseline: false, unitStrengthMG: 10, in: ctx,
            )
            let tabs20 = InventoryService.create(
                substance: drug, saltForm: nil, productName: "BrandA", unit: "tabs", initial: 30,
                threshold: nil, setBaseline: false, unitStrengthMG: 20, in: ctx,
            )
            #expect(tabs10.id != tabs20.id)
            #expect(tabs10.displayTitle == "BrandA · 10 mg")
            #expect(tabs20.displayTitle == "BrandA · 20 mg")

            // Creating another 10 mg box restocks the 10 mg item rather than creating a third.
            let tabs10Refill = InventoryService.create(
                substance: drug, saltForm: nil, productName: "BrandA", unit: "tabs", initial: 30,
                threshold: nil, setBaseline: false, unitStrengthMG: 10, in: ctx,
            )
            #expect(tabs10Refill.id == tabs10.id)
            #expect(tabs10.currentQuantity == 60)
            #expect(tabs20.currentQuantity == 30)

            // Two liquid solution concentrations stay distinct too.
            let sol20 = InventoryService.create(
                substance: "ZZSolutionDrug", saltForm: nil, unit: "mL", initial: 10,
                threshold: nil, setBaseline: false, unitStrengthMG: 20, in: ctx,
            )
            let sol40 = InventoryService.create(
                substance: "ZZSolutionDrug", saltForm: nil, unit: "mL", initial: 10,
                threshold: nil, setBaseline: false, unitStrengthMG: 40, in: ctx,
            )
            #expect(sol20.id != sol40.id)
            #expect(sol20.displayTitle == "ZZSolutionDrug · 20 mg/mL")
            #expect(sol40.displayTitle == "ZZSolutionDrug · 40 mg/mL")

            // mergeDuplicateItems leaves distinct strengths intact.
            #expect(InventoryService.mergeDuplicateItems(in: ctx).isEmpty)
            #expect(try allItems(ctx).count == 4)
        }

        @Test
        func `Mass-unit doses disambiguate across multiple tablet strengths by exact match, integer multiple, and half multiple`() throws {
            let ctx = try makeContext()
            let tabs10 = InventoryItem(
                substance: drug, unit: "tabs", trackingStart: now, unitStrengthMG: 10,
                manualEvents: [ManualEvent(kind: .initial, amount: 30, date: now)], createdAt: now,
            )
            let tabs20 = InventoryItem(
                substance: drug, unit: "tabs", trackingStart: now, unitStrengthMG: 20,
                manualEvents: [ManualEvent(kind: .initial, amount: 30, date: now)],
                createdAt: now.addingTimeInterval(60),
            )
            ctx.insert(tabs10)
            ctx.insert(tabs20)

            // 20 mg → exact match to 20 mg tabs (-1 tab).
            logDose(ctx, amount: 20, unit: "mg", at: 1)
            // 10 mg → exact match to 10 mg tabs (-1 tab).
            logDose(ctx, amount: 10, unit: "mg", at: 2)
            // 40 mg → integer multiple of both, prefers fewer pieces: 2 × 20 mg (-2 tabs).
            logDose(ctx, amount: 40, unit: "mg", at: 3)
            // 30 mg → exact integer multiple of 10 mg (3 × 10 mg) beats 1.5 × 20 mg (-3 tabs).
            logDose(ctx, amount: 30, unit: "mg", at: 4)
            // 5 mg → half of 10 mg tab (0.5) beats quarter of 20 mg tab (0.25) (-0.5 tab).
            logDose(ctx, amount: 5, unit: "mg", at: 5)

            InventoryService.recomputeAll(in: ctx, notify: false)
            #expect(tabs20.currentQuantity == 27) // 30 - 1 - 2
            #expect(tabs10.currentQuantity == 25.5) // 30 - 1 - 3 - 0.5

            // matchingTrackedItem disambiguates the exact same way when amount/unit are supplied.
            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: nil, isomer: nil, productName: nil,
                amount: 20, unit: "mg", at: now.addingTimeInterval(3_600), own: [tabs10, tabs20], shared: [],
            ) === tabs20)
            #expect(InventoryService.matchingTrackedItem(
                substance: drug, saltForm: nil, isomer: nil, productName: nil,
                amount: 10, unit: "mg", at: now.addingTimeInterval(3_600), own: [tabs10, tabs20], shared: [],
            ) === tabs10)
        }

        @Test
        func `Liquid doses disambiguate across multiple solution concentrations`() throws {
            let ctx = try makeContext()
            let sol20 = InventoryItem(
                substance: drug, unit: "mL", trackingStart: now, unitStrengthMG: 20,
                manualEvents: [ManualEvent(kind: .initial, amount: 10, date: now)], createdAt: now,
            )
            let sol40 = InventoryItem(
                substance: drug, unit: "mL", trackingStart: now, unitStrengthMG: 40,
                manualEvents: [ManualEvent(kind: .initial, amount: 10, date: now)],
                createdAt: now.addingTimeInterval(60),
            )
            ctx.insert(sol20)
            ctx.insert(sol40)

            // 40 mg in 1 mL → 40 mg/mL bottle (-1 mL).
            ctx.insert(DoseEntry(
                substance: drug, amount: 40, unit: "mg", timestamp: now.addingTimeInterval(3_600), volumeML: 1,
            ))
            // 20 mg in 1 mL → 20 mg/mL bottle (-1 mL).
            ctx.insert(DoseEntry(
                substance: drug, amount: 20, unit: "mg", timestamp: now.addingTimeInterval(7_200), volumeML: 1,
            ))
            // Mass-only 40 mg dose without volumeML → exact strength match to 40 mg/mL (-1 mL).
            ctx.insert(DoseEntry(
                substance: drug, amount: 40, unit: "mg", timestamp: now.addingTimeInterval(10_800),
            ))

            InventoryService.recomputeAll(in: ctx, notify: false)
            #expect(sol40.currentQuantity == 8)
            #expect(sol20.currentQuantity == 9)
        }

        @Test
        func `Count-unit doses route to compatible piece unit and never swallow into mismatched count item`() throws {
            let ctx = try makeContext()
            let tabs = InventoryItem(
                substance: drug, unit: "tabs", trackingStart: now, unitStrengthMG: 10,
                manualEvents: [ManualEvent(kind: .initial, amount: 20, date: now)], createdAt: now,
            )
            let caps = InventoryItem(
                substance: drug, unit: "caps", trackingStart: now, unitStrengthMG: 20,
                manualEvents: [ManualEvent(kind: .initial, amount: 20, date: now)],
                createdAt: now.addingTimeInterval(60),
            )
            ctx.insert(tabs)
            ctx.insert(caps)

            logDose(ctx, amount: 2, unit: "caps", at: 1)
            logDose(ctx, amount: 3, unit: "tabs", at: 2)
            InventoryService.recomputeAll(in: ctx, notify: false)
            #expect(caps.currentQuantity == 18)
            #expect(tabs.currentQuantity == 17)
        }

        @Test
        func `Multiple strengths survive export and idempotent re-import without merging`() throws {
            let ctx = try makeContext()
            InventoryService.create(
                substance: drug, saltForm: nil, unit: "tabs", initial: 30,
                threshold: nil, setBaseline: false, unitStrengthMG: 10, packSize: 30, in: ctx,
            )
            InventoryService.create(
                substance: drug, saltForm: nil, unit: "tabs", initial: 60,
                threshold: nil, setBaseline: false, unitStrengthMG: 20, packSize: 60, in: ctx,
            )
            try ctx.save()

            let data = try DataExportImport.exportJSON(context: ctx)
            try DataExportImport.deleteAll(context: ctx)
            try ctx.save()

            try DataExportImport.importJSON(data: data, context: ctx)
            try DataExportImport.importJSON(data: data, context: ctx)

            let items = try allItems(ctx).sorted { ($0.unitStrengthMG ?? 0) < ($1.unitStrengthMG ?? 0) }
            #expect(items.count == 2)
            #expect(items[0].unitStrengthMG == 10)
            #expect(items[0].packSize == 30)
            #expect(items[0].currentQuantity == 30)
            #expect(items[1].unitStrengthMG == 20)
            #expect(items[1].packSize == 60)
            #expect(items[1].currentQuantity == 60)
        }

        @Test
        func `Pack-based restock computes N packs x packSize and persists packSize`() throws {
            let ctx = try makeContext()
            let item = InventoryService.create(
                substance: drug, saltForm: nil, unit: "tabs", initial: 10,
                threshold: nil, setBaseline: false, unitStrengthMG: 10, in: ctx,
            )
            #expect(item.packSize == nil)

            // First restock with packs saves packSize onto the item.
            let draft = InventoryAmountDraft(prefill: nil, existingItem: item)
            #expect(draft.mode == .amount)
            draft.mode = .packs
            draft.packCount = 2
            draft.packSize = 30
            #expect(draft.packTotal == 60)
            #expect(draft.restockAmount(for: item) == 60)
            #expect(draft.stated.packSize == 30)

            InventoryService.restock(
                item,
                amount: draft.restockAmount(for: item) ?? 0,
                note: "2 bottles",
                setBaseline: false,
                packSize: draft.stated.packSize,
                in: ctx,
            )
            #expect(item.currentQuantity == 70)
            #expect(item.packSize == 30)

            // Subsequent restock opens in .packs mode prefilled with 2 × 30 (matching last refill of 60).
            let nextDraft = InventoryAmountDraft(prefill: nil, existingItem: item)
            #expect(nextDraft.mode == .packs)
            #expect(nextDraft.packSize == 30)
            #expect(nextDraft.packCount == 2)
            #expect(nextDraft.packTotal == 60)

            // changeUnit scales packSize within mass family and clears on non-convertible unit.
            let powder = makeItem(ctx, substance: "ZZPackMass", unit: "g", initial: 5)
            InventoryService.setPackSize(powder, value: 1)
            InventoryService.changeUnit(powder, to: "mg", in: ctx)
            #expect(powder.packSize == 1_000)
            InventoryService.changeUnit(powder, to: "mL", in: ctx)
            #expect(powder.packSize == nil)
        }

        @Test
        func `InventoryStepperRow numeric parsing handles live decimal typing and locales`() {
            let enUS = Locale(identifier: "en_US")
            let frFR = Locale(identifier: "fr_FR")
            #expect(InventoryStepperRow.editString(for: 0, locale: enUS).isEmpty)
            #expect(InventoryStepperRow.editString(for: 30, locale: enUS) == "30")
            #expect(InventoryStepperRow.editString(for: 2.5, locale: enUS) == "2.5")

            #expect(InventoryStepperRow.parseAmount("", locale: enUS) == 0)
            #expect(InventoryStepperRow.parseAmount("2.", locale: enUS) == 2)
            #expect(InventoryStepperRow.parseAmount("2.5", locale: enUS) == 2.5)
            #expect(InventoryStepperRow.parseAmount("1,000", locale: enUS) == 1_000)
            #expect(InventoryStepperRow.parseAmount("2,5", locale: frFR) == 2.5)
            #expect(InventoryStepperRow.parseAmount("1,000", locale: frFR) == 1)
            #expect(InventoryStepperRow.parseAmount("abc", locale: enUS) == nil)
        }
    }
}
