import Foundation
import SwiftData
import Testing
@testable import Piru

/// The headless restock behind Restock Inventory and Restock All Inventory: the
/// restock form's write, through the inventory service, with no form.
@MainActor
@Suite("Restock Inventory intent")
struct RestockInventoryIntentTests {
    /// Held for the test's lifetime: a `ModelContext` does not retain its container.
    private let container: ModelContainer

    /// Names absent from the substance library, so nothing depends on bundled data.
    private let first = "ZZRestockIntentFirst"
    private let second = "ZZRestockIntentSecond"

    init() throws {
        container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    /// A tracked item that started with `initial` a day ago (no events when 0).
    private func track(
        _ substance: String,
        unit: String = "mg",
        initial: Double = 0,
        threshold: Double? = nil,
    ) -> InventoryItem {
        let start = Date.now.addingTimeInterval(-86_400)
        let item = InventoryItem(
            substance: substance,
            unit: unit,
            trackingStart: start,
            lowStockThreshold: threshold,
            manualEvents: initial == 0 ? [] : [ManualEvent(kind: .initial, amount: initial, date: start)],
        )
        container.mainContext.insert(item)
        InventoryService.recompute(item, in: container.mainContext, notify: false)
        return item
    }

    @Test
    func `A given amount is added in the item's unit and the new stock comes back`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let item = track(first, unit: "tabs", initial: 30)

        let report = try InventoryRestocker.restock(ids: [item.id], amount: 60, marksFull: false, in: context)

        #expect(report.restocked.map(\.id) == [item.id])
        #expect(report.skipped.isEmpty)
        #expect(item.currentQuantity == 90)
        #expect(item.manualEvents.last?.kind == .restock)
        #expect(item.manualEvents.last?.amount == 60)
        #expect(item.baselineQuantity == nil)
        #expect(report.dialog == "\(first): 90 tabs on hand")
        let entity = InventoryItemEntity(item)
        #expect(entity.quantity == 90)
        #expect(entity.unit == "tabs")
        #expect(!entity.isLow)
        #expect(!context.hasChanges)
    }

    @Test
    func `With no amount, each item repeats its last refill`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let a = track(first, initial: 100)
        let b = track(second, unit: "mL", initial: 5)

        let report = try InventoryRestocker.restock(ids: [a.id, b.id], amount: nil, marksFull: false, in: context)

        #expect(Set(report.restocked.map(\.id)) == [a.id, b.id])
        #expect(a.currentQuantity == 200)
        #expect(b.currentQuantity == 10)
    }

    @Test
    func `With no amount and no earlier refill, nothing is written`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let refilled = track(first, initial: 100)
        let fresh = track(second)
        try context.save()

        #expect(throws: InventoryRestocker.Failure.self) {
            try InventoryRestocker.restock(ids: [refilled.id, fresh.id], amount: nil, marksFull: false, in: context)
        }
        #expect(refilled.currentQuantity == 100)
        #expect(refilled.manualEvents.count == 1)
        #expect(fresh.manualEvents.isEmpty)
    }

    @Test
    func `An amount of zero or less is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let item = track(first, initial: 100)
        #expect(throws: InventoryRestocker.Failure.self) {
            try InventoryRestocker.restock(ids: [item.id], amount: 0, marksFull: false, in: container.mainContext)
        }
        #expect(item.manualEvents.count == 1)
    }

    @Test
    func `Restock All repeats every refill and names the items it skipped`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let refilled = track(first, initial: 40)
        let fresh = track(second)

        let report = try InventoryRestocker.restockAll(marksFull: true, in: context)

        #expect(report.restocked.map(\.id) == [refilled.id])
        #expect(report.skipped.map(\.id) == [fresh.id])
        #expect(refilled.currentQuantity == 80)
        #expect(refilled.baselineQuantity == 80)
        #expect(fresh.manualEvents.isEmpty)
        #expect(report.dialog == "\(first): 80 mg on hand\nSkipped \(second): no earlier refill to repeat.")
    }

    @Test
    func `Restock All with nothing tracked fails`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(throws: InventoryRestocker.Failure.self) {
            try InventoryRestocker.restockAll(marksFull: false, in: container.mainContext)
        }
    }

    @Test
    func `A restock that leaves the item at its low-stock level says so`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        // Tracked below its threshold, so the dip is already acknowledged and
        // the restock raises no alert.
        let item = track(first, unit: "tabs", initial: 2, threshold: 10)

        let report = try InventoryRestocker.restock(ids: [item.id], amount: 5, marksFull: false, in: container.mainContext)

        #expect(item.currentQuantity == 7)
        #expect(report.dialog == "\(first): 7 tabs on hand, still low")
        #expect(InventoryItemEntity(item).isLow)
    }

    @Test
    func `An item no longer tracked is reported, not invented`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        _ = track(first, initial: 10)
        #expect(throws: InventoryRestocker.Failure.self) {
            try InventoryRestocker.restock(ids: [UUID()], amount: 5, marksFull: false, in: container.mainContext)
        }
    }

    @Test
    func `While Piru is locked nothing is listed and nothing is restocked`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let item = track(first, unit: "tabs", initial: 30)
        try context.save()
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let lock = fixture.launch()
        #expect(lock.isLocked)

        // The entity picker reads this list: no names, no amounts.
        #expect(InventoryRestocker.trackedItems(in: context, lock: lock).isEmpty)
        #expect(throws: DoseIntentLogger.Failure.self) {
            try InventoryRestocker.restock(ids: [item.id], amount: 60, marksFull: false, in: context, lock: lock)
        }
        #expect(throws: DoseIntentLogger.Failure.self) {
            try InventoryRestocker.restockAll(marksFull: false, in: context, lock: lock)
        }
        #expect(item.currentQuantity == 30)
        #expect(item.manualEvents.count == 1)

        #expect(await lock.submit("111111") == .accepted)
        #expect(InventoryRestocker.trackedItems(in: context, lock: lock).map(\.id) == [item.id])
        _ = try InventoryRestocker.restock(ids: [item.id], amount: 60, marksFull: false, in: context, lock: lock)
        #expect(item.currentQuantity == 90)
    }

    @Test
    func `A restock run in the background past Lock After finds Piru locked`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let item = track(first, unit: "tabs", initial: 30)
        try context.save()
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        lock.setLockDelay(.fifteenMinutes)
        lock.movedToBackground()

        // Piru has not come back to the foreground, so nothing has set the
        // lock yet; the Lock After time has run out all the same.
        fixture.wait(TimeInterval(AppLockStore.LockDelay.fifteenMinutes.rawValue) + 1)
        #expect(!lock.isLocked)
        #expect(InventoryRestocker.trackedItems(in: context, lock: lock).isEmpty)
        #expect(throws: DoseIntentLogger.Failure.self) {
            try InventoryRestocker.restockAll(marksFull: false, in: context, lock: lock)
        }
        #expect(item.currentQuantity == 30)
        #expect(lock.isLocked)
    }

    @Test
    func `The last refill is the most recent restock or initial amount`() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let item = InventoryItem(
            substance: first,
            manualEvents: [
                ManualEvent(kind: .initial, amount: 30, date: start),
                ManualEvent(kind: .restock, amount: 90, date: start.addingTimeInterval(86_400)),
                ManualEvent(kind: .adjustment, amount: -4, date: start.addingTimeInterval(2 * 86_400)),
            ],
        )
        #expect(InventoryMath.lastRefill(of: item) == 90)
        #expect(InventoryMath.lastRefill(of: InventoryItem(substance: first)) == nil)
    }

    @Test
    func `Multiple strengths of the same substance carry distinct titles and restock independently`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = container.mainContext
        let start = Date.now.addingTimeInterval(-86_400)
        let tenMG = InventoryItem(
            substance: first, unit: "tabs", trackingStart: start, unitStrengthMG: 10, packSize: 30,
            manualEvents: [ManualEvent(kind: .initial, amount: 30, date: start)],
        )
        let twentyMG = InventoryItem(
            substance: first, unit: "tabs", trackingStart: start, unitStrengthMG: 20, packSize: 60,
            manualEvents: [ManualEvent(kind: .initial, amount: 60, date: start)],
        )
        context.insert(tenMG)
        context.insert(twentyMG)
        InventoryService.recomputeAll(in: context, notify: false)

        let tracked = InventoryRestocker.trackedItems(in: context)
        #expect(tracked.map(\.displayTitle) == ["\(first) · 10 mg", "\(first) · 20 mg"])

        let report = try InventoryRestocker.restock(ids: [twentyMG.id], amount: 60, marksFull: false, in: context)
        #expect(report.restocked.map(\.id) == [twentyMG.id])
        #expect(tenMG.currentQuantity == 30)
        #expect(twentyMG.currentQuantity == 120)
        #expect(report.dialog == "\(first) · 20 mg: 120 tabs on hand")
    }
}
