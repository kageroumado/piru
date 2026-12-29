import Foundation
import SwiftData
import Testing
@testable import Piru

extension InventoryTests {
    @MainActor
    @Suite("Pens")
    struct PensTests {
        // MARK: - Pens step size, Ozempic pen deduction, and unit switching (QA3-05 / QA3-08)

        @Test
        func `InventoryStep increments count-like units by whole 1 while keeping continuous units relative`() {
            for unit in ["pens", "pen", "tabs", "caps", "drops", "pumps", "packs"] {
                #expect(InventoryStep.step(for: 0, unit: unit) == 1)
                #expect(InventoryStep.step(for: 0.4, unit: unit) == 1)
                #expect(InventoryStep.step(for: 4, unit: unit) == 1)
            }
            #expect(InventoryStep.step(for: 5, unit: "g") == 0.5)
            #expect(InventoryStep.step(for: 100, unit: "mg", stepBasis: 50) == 5)
            #expect(InventoryStep.step(for: 10, unit: "pens", fixedStep: 2) == 2)
        }

        @Test
        func `Ozempic tracked in pens deducts whole pens on 1 pen and 0.5 mg doses without explicit strength`() throws {
            _ = SubstanceStore.shared
            let ctx = try makeContext()
            let item = InventoryItem(
                substance: "Semaglutide",
                productName: "Ozempic",
                unit: "pens",
                trackingStart: now,
                unitStrengthMG: nil,
                manualEvents: [ManualEvent(kind: .initial, amount: 4, date: now)],
            )
            ctx.insert(item)

            // Logging "Ozempic 0.5 mg (1 pen)" from Quick Log saves 0.5 mg with productName "Ozempic".
            let mgDose = DoseEntry(
                substance: "Semaglutide",
                amount: 0.5,
                unit: "mg",
                route: .subcutaneous,
                productName: "Ozempic",
                timestamp: now.addingTimeInterval(3_600),
            )
            // Logging "1 pen" directly also deducts 1 pen.
            let penDose = DoseEntry(
                substance: "Semaglutide",
                amount: 1,
                unit: "pen",
                route: .subcutaneous,
                productName: "Ozempic",
                timestamp: now.addingTimeInterval(7_200),
            )
            ctx.insert(mgDose)
            ctx.insert(penDose)

            InventoryService.recomputeAll(in: ctx, notify: false)
            #expect(item.currentQuantity == 2)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 2)
        }

        @Test
        func `Ozempic tracked in pens with explicit strength deducts doseMg divided by unitStrengthMG`() throws {
            _ = SubstanceStore.shared
            let ctx = try makeContext()

            // Single-dose 0.5 mg pen: 0.5 mg deducts 1 full pen.
            let fixedPen = InventoryItem(
                substance: "Semaglutide",
                productName: "Ozempic",
                unit: "pens",
                trackingStart: now,
                unitStrengthMG: 0.5,
                manualEvents: [ManualEvent(kind: .initial, amount: 4, date: now)],
            )
            ctx.insert(fixedPen)
            ctx.insert(DoseEntry(
                substance: "Semaglutide",
                amount: 0.5,
                unit: "mg",
                route: .subcutaneous,
                productName: "Ozempic",
                timestamp: now.addingTimeInterval(3_600),
            ))
            InventoryService.recompute(fixedPen, in: ctx, notify: false)
            #expect(fixedPen.currentQuantity == 3)

            // Multi-dose 2 mg pen (4 weekly 0.5 mg doses): each 0.5 mg dose deducts 0.25 pen.
            let multiPen = InventoryItem(
                substance: "ZZMultiDosePen",
                unit: "pens",
                trackingStart: now,
                unitStrengthMG: 2,
                manualEvents: [ManualEvent(kind: .initial, amount: 2, date: now)],
            )
            ctx.insert(multiPen)
            ctx.insert(DoseEntry(
                substance: "ZZMultiDosePen",
                amount: 0.5,
                unit: "mg",
                route: .subcutaneous,
                timestamp: now.addingTimeInterval(3_600),
            ))
            InventoryService.recompute(multiPen, in: ctx, notify: false)
            #expect(multiPen.currentQuantity == 1.75)
        }

        @Test
        func `InventoryAmountDraft switchUnit resets or converts mass amounts instead of carrying 480 onto tabs or pens`() {
            let draft = InventoryAmountDraft(prefill: nil, existingItem: nil)
            draft.unit = "mg"
            draft.amount = 480

            // Mass -> count without strength resets to a sensible count default.
            draft.switchUnit(to: "tabs", substanceName: drug, saltForm: nil)
            #expect(draft.unit == "tabs")
            #expect(draft.amount == 30)

            // Mass -> pens without strength resets to 1 pen.
            draft.unit = "mg"
            draft.amount = 480
            draft.switchUnit(to: "pens", substanceName: drug, saltForm: nil)
            #expect(draft.unit == "pens")
            #expect(draft.amount == 1)

            // Mass -> count WITH strength converts accurately (480 mg / 20 mg = 24 tabs).
            draft.unit = "mg"
            draft.amount = 480
            draft.strengthMG = 20
            draft.switchUnit(to: "tabs", substanceName: drug, saltForm: nil)
            #expect(draft.amount == 24)

            // Mass -> mass converts within family (480 mg -> 0.48 g).
            draft.unit = "mg"
            draft.amount = 480
            draft.strengthMG = 0
            draft.switchUnit(to: "g", substanceName: drug, saltForm: nil)
            #expect(abs(draft.amount - 0.48) < 1e-9)
        }
    }
}
