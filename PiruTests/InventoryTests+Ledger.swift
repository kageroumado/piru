import Foundation
import SwiftData
import Testing
@testable import Piru

extension InventoryTests {
    @MainActor
    @Suite("Ledger replay")
    struct LedgerTests {
        // MARK: - Replay, floor, forgive

        @Test
        func `Initial minus a converted dose`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "g", initial: 5)
            logDose(ctx, amount: 200, unit: "mg", at: 1) // 0.2 g
            #expect(InventoryMath.quantity(for: item, in: ctx) == 4.8)
        }

        @Test
        func `Over-log floors at 0`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 30)
            logDose(ctx, amount: 50, at: 1)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 0)
        }

        @Test
        func `Overdraw is forgiven before a later restock`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 30)
            logDose(ctx, amount: 50, at: 1) // floors to 0
            InventoryService.restock(item, amount: 100, note: nil, setBaseline: false, in: ctx)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 100)
        }

        @Test
        func `Negative adjustment floors at 0`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 10)
            InventoryService.correctTo(item, exact: 0, note: nil, in: ctx)
            // A further down-adjustment can't go below 0.
            item.manualEvents.append(ManualEvent(kind: .adjustment, amount: -5, date: now.addingTimeInterval(7_200)))
            #expect(InventoryMath.quantity(for: item, in: ctx) == 0)
        }

        // MARK: - Conversion / mismatch

        @Test
        func `Unit-mismatched dose is skipped, not blocked`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 100)
            logDose(ctx, amount: 5, unit: "mL", at: 1) // not mass-convertible → skipped
            #expect(InventoryMath.quantity(for: item, in: ctx) == 100)
        }

        @Test
        func `Exact-unit (count) match decrements`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "caps", initial: 30)
            logDose(ctx, amount: 2, unit: "caps", at: 1)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 28)
        }

        // MARK: - Salt matching

        @Test
        func `Strict salt match: wrong-form dose is not counted`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", saltForm: "Glycinate", initial: 100)
            logDose(ctx, amount: 20, saltForm: "Citrate", at: 1) // different salt
            logDose(ctx, amount: 10, saltForm: nil, at: 2) // base form
            logDose(ctx, amount: 5, saltForm: "Glycinate", at: 3) // matches
            #expect(InventoryMath.quantity(for: item, in: ctx) == 95)
        }

        // MARK: - trackingStart cutoff

        @Test
        func `Doses before trackingStart don't count`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", trackingStart: now, initial: 100)
            logDose(ctx, amount: 40, at: -2) // before tracking start
            logDose(ctx, amount: 10, at: 2) // after
            #expect(InventoryMath.quantity(for: item, in: ctx) == 90)
        }

        // MARK: - Back-dated reorder

        @Test
        func `Back-dated dose is replayed in date order`() throws {
            let ctx = try makeContext()
            // initial 100 @0h, restock +50 @10h, with a dose back-dated to +5h —
            // between the two manual events. Date-sorted replay: 100 → 70 → 120.
            let item = makeItem(ctx, unit: "mg", initial: 100)
            item.manualEvents.append(ManualEvent(
                kind: .restock, amount: 50, date: now.addingTimeInterval(10 * 3_600),
            ))
            logDose(ctx, amount: 30, at: 5)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 120)
        }

        // MARK: - Edit/delete reflected

        @Test
        func `Deleting a dose restores stock on re-query`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 100)
            let dose = logDose(ctx, amount: 25, at: 1)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 75)
            ctx.delete(dose)
            #expect(InventoryMath.quantity(for: item, in: ctx) == 100)
        }

        @Test
        func `Editing a dose amount is reflected on re-query`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 100)
            let dose = logDose(ctx, amount: 25, at: 1)
            dose.amount = 40
            #expect(InventoryMath.quantity(for: item, in: ctx) == 60)
        }

        // MARK: - Cache

        @Test
        func `recompute refreshes the currentQuantity cache`() throws {
            let ctx = try makeContext()
            let item = makeItem(ctx, unit: "mg", initial: 100)
            #expect(item.currentQuantity == 0) // not yet computed
            logDose(ctx, amount: 30, at: 1)
            InventoryService.recompute(item, in: ctx)
            #expect(item.currentQuantity == 70)
        }

        @Test
        func `recomputeAll touches every tracked item`() throws {
            let ctx = try makeContext()
            let a = makeItem(ctx, unit: "mg", initial: 100)
            let b = makeItem(ctx, substance: "ZZOther", unit: "mg", initial: 50)
            logDose(ctx, amount: 10, at: 1)
            logDose(ctx, substance: "ZZOther", amount: 5, at: 1)
            InventoryService.recomputeAll(in: ctx)
            #expect(a.currentQuantity == 90)
            #expect(b.currentQuantity == 45)
        }

        @Test
        func `Batch recompute respects each item's own trackingStart`() throws {
            // Two items on the same substance, started a week apart; the shared
            // batch fetch is bounded by the OLDER start, so the per-item re-filter
            // is what keeps the pre-tracking dose off the newer item.
            let ctx = try makeContext()
            let older = makeItem(ctx, trackingStart: now, initial: 100)
            let newer = makeItem(ctx, trackingStart: now.addingTimeInterval(7 * 86_400), initial: 100)
            logDose(ctx, amount: 10, at: 24) // day 1: after older's start, before newer's
            InventoryService.recomputeAll(in: ctx)
            #expect(older.currentQuantity == 90)
            #expect(newer.currentQuantity == 100)
        }

        @Test
        func `Batch recompute keeps salt buckets strict`() throws {
            // Two items differing only in saltForm share one identity bucket;
            // each must see only its own salt's doses (nil == nil stays strict).
            let ctx = try makeContext()
            let freebase = makeItem(ctx, initial: 100)
            let salted = makeItem(ctx, saltForm: "HCl", initial: 100)
            logDose(ctx, amount: 10, at: 1)
            logDose(ctx, amount: 25, saltForm: "HCl", at: 1)
            InventoryService.recomputeAll(in: ctx)
            #expect(freebase.currentQuantity == 90)
            #expect(salted.currentQuantity == 75)
        }
    }
}
