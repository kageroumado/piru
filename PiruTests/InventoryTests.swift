import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Inventory")
struct InventoryTests {
    /// An in-memory store with the full current schema.
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    /// A name guaranteed absent from the substance library, so nothing depends on
    /// bundled data.
    private let drug = "ZZTestInventorySubstance"

    /// Fixed clock so date math is deterministic.
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @discardableResult
    private func logDose(
        _ ctx: ModelContext,
        substance: String? = nil,
        amount: Double,
        unit: String = "mg",
        saltForm: String? = nil,
        at offsetHours: Double = 1,
    ) -> DoseEntry {
        let entry = DoseEntry(
            substance: substance ?? drug,
            amount: amount,
            unit: unit,
            saltForm: saltForm,
            timestamp: now.addingTimeInterval(offsetHours * 3_600),
        )
        ctx.insert(entry)
        return entry
    }

    private func makeItem(
        _ ctx: ModelContext,
        substance: String? = nil,
        unit: String = "mg",
        trackingStart: Date? = nil,
        saltForm: String? = nil,
        initial: Double = 0,
    ) -> InventoryItem {
        let start = trackingStart ?? now
        let item = InventoryItem(
            substance: substance ?? drug,
            saltForm: saltForm,
            unit: unit,
            trackingStart: start,
            // The initial amount exists from the start of tracking, so date it at
            // `trackingStart` — otherwise back-dated consumption would floor away
            // before the stock "arrives".
            manualEvents: initial == 0
                ? []
                : [ManualEvent(kind: .initial, amount: initial, date: start)],
        )
        ctx.insert(item)
        return item
    }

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

    // MARK: - find / create

    @Test
    func `find matches case-insensitively on substance + strict salt`() throws {
        let ctx = try makeContext()
        _ = makeItem(ctx, unit: "mg", saltForm: "Glycinate")
        #expect(InventoryService.find(substance: drug.lowercased(), saltForm: "Glycinate", in: ctx) != nil)
        #expect(InventoryService.find(substance: drug, saltForm: nil, in: ctx) == nil)
    }

    @Test
    func `create with setBaseline pins the post-initial total`() throws {
        let ctx = try makeContext()
        let item = InventoryService.create(
            substance: drug, saltForm: nil, unit: "g", initial: 5,
            threshold: nil, setBaseline: true, in: ctx,
        )
        #expect(item.baselineQuantity == 5)
        #expect(item.manualEvents.first?.setsBaseline == true)
    }

    // MARK: - Baseline

    @Test
    func `setBaseline with 0 disables the bar`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", initial: 100)
        InventoryService.setBaseline(item, value: 200, in: ctx)
        #expect(item.baselineQuantity == 200)
        InventoryService.setBaseline(item, value: 0, in: ctx)
        #expect(item.baselineQuantity == nil)
    }

    @Test
    func `restock with setBaseline captures the new full level`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", initial: 20)
        InventoryService.restock(item, amount: 80, note: "refill", setBaseline: true, in: ctx)
        #expect(item.currentQuantity == 100)
        #expect(item.baselineQuantity == 100)
    }

    // MARK: - correctTo

    @Test
    func `correctTo lands the exact amount via a signed adjustment`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", initial: 100)
        logDose(ctx, amount: 30, at: 1) // -> 70
        InventoryService.correctTo(item, exact: 65, note: "recount", in: ctx)
        #expect(InventoryMath.quantity(for: item, in: ctx) == 65)
        #expect(item.currentQuantity == 65)
    }

    // MARK: - Unit change

    @Test
    func `changeUnit converts events + derived fields within the mass family`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "g", initial: 5)
        InventoryService.setBaseline(item, value: 5, in: ctx)
        item.lowStockThreshold = 1
        InventoryService.setDoseSize(item, value: 0.2)

        InventoryService.changeUnit(item, to: "mg", in: ctx)

        #expect(item.unit == "mg")
        #expect(item.baselineQuantity == 5_000)
        #expect(item.lowStockThreshold == 1_000)
        #expect(item.doseSize == 200)
        #expect(item.currentQuantity == 5_000) // 5 g -> 5000 mg
    }

    @Test
    func `changeUnit to a non-convertible unit clears derived fields`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", initial: 100)
        InventoryService.setBaseline(item, value: 200, in: ctx)
        item.lowStockThreshold = 10
        InventoryService.setDoseSize(item, value: 5)

        InventoryService.changeUnit(item, to: "mL", in: ctx)

        #expect(item.unit == "mL")
        #expect(item.baselineQuantity == nil)
        #expect(item.lowStockThreshold == nil)
        #expect(item.doseSize == nil)
    }

    // MARK: - doses left

    @Test
    func `dosesLeft only when a dose size is set`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", initial: 100)
        InventoryService.recompute(item, in: ctx)
        #expect(InventoryMath.dosesLeft(for: item) == nil) // no doseSize
        InventoryService.setDoseSize(item, value: 30)
        #expect(InventoryMath.dosesLeft(for: item) == 3) // floor(100 / 30)
    }

    // MARK: - Last dose

    /// The Out row's "last dose" reads a month, then a year, then everything: each answer is
    /// the newest of the item's whole consumption, as the full read gives it.
    @Test
    func `The last dose matches the newest of the full consumption at every distance`() throws {
        let ctx = try makeContext()
        let start = now.addingTimeInterval(-3 * 365 * 86_400)
        let recent = makeItem(ctx, trackingStart: start, initial: 10_000)
        let lastYear = makeItem(ctx, substance: "ZZTestInventoryLastYear", trackingStart: start, initial: 10_000)
        let older = makeItem(ctx, substance: "ZZTestInventoryOlder", trackingStart: start, initial: 10_000)
        let never = makeItem(ctx, substance: "ZZTestInventoryNever", trackingStart: start, initial: 10_000)
        for days in [900.0, 200, 10, 2] {
            logDose(ctx, amount: 5, at: -days * 24)
        }
        for days in [800.0, 200] {
            logDose(ctx, substance: "ZZTestInventoryLastYear", amount: 5, at: -days * 24)
        }
        logDose(ctx, substance: "ZZTestInventoryOlder", amount: 5, at: -700 * 24)
        try ctx.save()
        for item in [recent, lastYear, older, never] {
            let full = InventoryMath.consumption(for: item, in: ctx).map(\.timestamp).max()
            #expect(InventoryMath.lastConsumption(for: item, in: ctx, now: now) == full)
        }
        #expect(InventoryMath.lastConsumption(for: recent, in: ctx, now: now) == now.addingTimeInterval(-2 * 86_400))
        #expect(InventoryMath.lastConsumption(for: older, in: ctx, now: now) == now.addingTimeInterval(-700 * 86_400))
        #expect(InventoryMath.lastConsumption(for: never, in: ctx, now: now) == nil)
    }

    // MARK: - Run-out gate

    @Test
    func `runOut requires at least 5 of the last 7 days dosed`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", trackingStart: now.addingTimeInterval(-30 * 86_400), initial: 100)
        // Only 3 distinct days in the last week.
        for day in 1 ... 3 {
            logDose(ctx, amount: 10, at: Double(-day) * 24)
        }
        InventoryService.recompute(item, in: ctx)
        #expect(InventoryMath.runOut(for: item, in: ctx, now: now) == nil)
    }

    @Test
    func `runOut computes daily average and days left when the gate passes`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", trackingStart: now.addingTimeInterval(-30 * 86_400), initial: 700)
        // 7 distinct days, 10 mg each -> 70 mg consumed -> dailyAvg 10.
        for day in 0 ... 6 {
            logDose(ctx, amount: 10, at: Double(-day) * 24 - 1)
        }
        InventoryService.recompute(item, in: ctx)
        let result = try #require(InventoryMath.runOut(for: item, in: ctx, now: now))
        #expect(result.dailyAvg == 10)
        // current = 700 - 70 = 630 -> 63 days left.
        #expect(result.daysLeft == 63)
    }

    /// `runOut` reads the item's doses from a week back, where the stock
    /// replay reads them from the start of tracking. The narrower read has to
    /// hold exactly the doses the full one holds in that week.
    @Test
    func `runOut reads the last week, and the same doses the full read holds there`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "mg", trackingStart: now.addingTimeInterval(-60 * 86_400), initial: 5_000)
        // 41 days of one 10 mg dose a day, the newest an hour before `now`.
        for day in 0 ... 40 {
            logDose(ctx, amount: 10, at: Double(-day) * 24 - 1)
        }
        // Another substance's doses in the same week stay out of both reads.
        logDose(ctx, substance: "ZZTestInventoryOther", amount: 99, at: -2)
        InventoryService.recompute(item, in: ctx)

        let result = try #require(InventoryMath.runOut(for: item, in: ctx, now: now))
        #expect(result.dailyAvg == 10)
        // current = 5000 - 410 = 4590 -> 459 days left.
        #expect(result.daysLeft == 459)

        let weekAgo = try #require(Calendar.current.date(byAdding: .day, value: -7, to: now))
        let all = InventoryMath.doses(for: item, in: ctx)
        let recent = InventoryMath.doses(for: item, in: ctx, since: weekAgo)
        #expect(all.count == 41)
        #expect(recent.count == 7)
        #expect(Set(recent.map(\.id)) == Set(all.filter { $0.timestamp >= weekAgo }.map(\.id)))
        // A start before tracking began reads from tracking's start.
        #expect(InventoryMath.doses(for: item, in: ctx, since: .distantPast).count == 41)
    }

    /// A read for one item fetches only the doses that can land in its
    /// bucket. That bucket has to hold exactly the doses the whole fetch files
    /// there: by captured PSID, by name, and by combination name.
    @Test
    func `The one-bucket fetch holds the doses the whole fetch files under that key`() throws {
        let ctx = try makeContext()
        let key = InventoryMath.matchKey(for: drug)
        let byName = logDose(ctx, amount: 10, at: 1)
        let byPSID = DoseEntry(
            substance: "ZZTestInventoryAlias", amount: 20, substanceUID: key,
            timestamp: now.addingTimeInterval(2 * 3_600),
        )
        let byCombination = DoseEntry(
            substance: "ZZTestInventoryLead", amount: 30, substanceUID: "ZZ-TEST-LEAD",
            timestamp: now.addingTimeInterval(3 * 3_600), combinationName: drug,
        )
        let otherPSID = DoseEntry(
            substance: "ZZTestInventoryOther", amount: 40, substanceUID: "ZZ-TEST-OTHER",
            timestamp: now.addingTimeInterval(4 * 3_600),
        )
        for dose in [byPSID, byCombination, otherPSID] {
            ctx.insert(dose)
        }
        // Another substance by name, and a dose from before the read starts.
        logDose(ctx, substance: "ZZTestInventoryOther", amount: 50, at: 5)
        logDose(ctx, amount: 60, at: -1)
        let expected = Set([byName.id, byPSID.id, byCombination.id])

        // Unsaved doses are matched in memory, saved ones by the store.
        for saved in [false, true] {
            if saved { try ctx.save() }
            let whole = InventoryMath.dosesByMatchKey(since: now, in: ctx)[key] ?? []
            let narrowed = InventoryMath.dosesByMatchKey(since: now, matching: key, in: ctx)[key] ?? []
            #expect(Set(whole.map(\.id)) == expected)
            #expect(Set(narrowed.map(\.id)) == expected)
            #expect(narrowed.count == whole.count)
        }

        let item = makeItem(ctx, initial: 100)
        #expect(Set(InventoryMath.doses(for: item, in: ctx).map(\.id)) == Set([byName.id, byPSID.id]))
    }

    // MARK: - Scoped recompute (log-path optimization)

    /// The log path's `recompute(forSubstances:)` must land the **affected**
    /// item's cache on the same value the blanket `recomputeAll` does, and must
    /// leave items for *other* substances untouched (that's the whole point —
    /// O(affected × doses), not O(all-items × doses)).
    @Test
    func `Scoped recompute equals recomputeAll for the affected item, skips others`() throws {
        let ctx = try makeContext()
        let other = "ZZOtherInventorySubstance"
        let affected = makeItem(ctx, unit: "mg", initial: 100)
        let untouched = makeItem(ctx, substance: other, unit: "mg", initial: 100)
        logDose(ctx, amount: 30, at: 1)
        logDose(ctx, substance: other, amount: 40, at: 1)

        // Baseline from the blanket recompute.
        InventoryService.recomputeAll(in: ctx)
        let affectedExpected = affected.currentQuantity // 70
        let untouchedExpected = untouched.currentQuantity // 60

        // Poison both caches so the scoped pass has to write the affected one.
        affected.currentQuantity = -1
        untouched.currentQuantity = -1
        InventoryService.recompute(forSubstances: [drug], in: ctx)

        #expect(affected.currentQuantity == affectedExpected)
        #expect(untouched.currentQuantity == -1) // never recomputed
        #expect(untouchedExpected == 60) // sanity on the baseline
    }

    /// The off-main scoped recompute (deferred log bookkeeping) must produce the
    /// same cached quantity as the synchronous path — same affected items, same
    /// `replayQuantity` math, just moved off the actor.
    @Test
    func `Off-main scoped recompute matches the on-main recompute`() async throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "g", initial: 5)
        logDose(ctx, amount: 200, unit: "mg", at: 1) // 0.2 g

        InventoryService.recomputeAll(in: ctx)
        let expected = item.currentQuantity // 4.8

        item.currentQuantity = -1
        await InventoryService.recompute(forSubstances: [drug], replayingOffMainIn: ctx)
        #expect(item.currentQuantity == expected)
    }

    // MARK: - One identity per substance

    private func allItems(_ ctx: ModelContext) throws -> [InventoryItem] {
        try ctx.fetch(FetchDescriptor<InventoryItem>())
    }

    @Test
    func `create twice is one item with a restock, and the box note stays on the event`() throws {
        let ctx = try makeContext()
        let first = InventoryService.create(
            substance: drug, saltForm: nil, unit: "mg", initial: 180,
            threshold: nil, setBaseline: false, note: "Box · 60 tablets", in: ctx,
        )
        let second = InventoryService.create(
            substance: drug.uppercased(), saltForm: nil, unit: "mg", initial: 270,
            threshold: nil, setBaseline: false, note: "Box · 90 tablets", in: ctx,
        )
        #expect(second.id == first.id)
        #expect(try allItems(ctx).count == 1)
        #expect(first.currentQuantity == 450)
        #expect(first.manualEvents.map(\.kind) == [.initial, .restock])
        #expect(first.manualEvents.map(\.note) == ["Box · 60 tablets", "Box · 90 tablets"])
    }

    @Test
    func `create keeps salts apart`() throws {
        let ctx = try makeContext()
        InventoryService.create(substance: drug, saltForm: nil, unit: "mg", initial: 10, threshold: nil, setBaseline: false, in: ctx)
        InventoryService.create(substance: drug, saltForm: "HCl", unit: "mg", initial: 10, threshold: nil, setBaseline: false, in: ctx)
        #expect(try allItems(ctx).count == 2)
    }

    @Test
    func `A counted box with a strength stays its own item beside a milligram item, and each dose goes to one`() throws {
        let ctx = try makeContext()
        let loose = InventoryService.create(substance: drug, saltForm: nil, unit: "mg", initial: 90, threshold: nil, setBaseline: false, in: ctx)
        let tablets = InventoryService.create(
            substance: drug, saltForm: nil, unit: "tabs", initial: 30,
            threshold: nil, setBaseline: false, unitStrengthMG: 20, in: ctx,
        )
        #expect(tablets.id != loose.id)
        #expect(loose.currentQuantity == 90)
        #expect(tablets.currentQuantity == 30)

        // A second box of the same strength restocks the tablets, and another
        // strength is a third item.
        InventoryService.create(
            substance: drug, saltForm: nil, unit: "tabs", initial: 30,
            threshold: nil, setBaseline: false, unitStrengthMG: 20, in: ctx,
        )
        let weaker = InventoryService.create(
            substance: drug, saltForm: nil, unit: "tabs", initial: 30,
            threshold: nil, setBaseline: false, unitStrengthMG: 10, in: ctx,
        )
        #expect(tablets.currentQuantity == 60)
        #expect(try allItems(ctx).count == 3)

        let later = Date.now.addingTimeInterval(60)
        func owner(of amount: Double) throws -> UUID? {
            try InventoryMath.owner(isomer: nil, productName: nil, amount: amount, unit: "mg", at: later, among: allItems(ctx))?.id
        }
        #expect(try owner(of: 20) == tablets.id)
        #expect(try owner(of: 10) == weaker.id)
        #expect(try owner(of: 13.5) == loose.id)
    }

    @Test
    func `create folds a milligram box into a counted item through its strength`() throws {
        let ctx = try makeContext()
        let item = InventoryService.create(
            substance: drug, saltForm: nil, unit: "tabs", initial: 30,
            threshold: nil, setBaseline: false, unitStrengthMG: 3, in: ctx,
        )
        InventoryService.create(substance: drug, saltForm: nil, unit: "mg", initial: 90, threshold: nil, setBaseline: false, in: ctx)
        #expect(try allItems(ctx).count == 1)
        #expect(item.unit == "tabs")
        #expect(item.unitStrengthMG == 3)
        #expect(item.currentQuantity == 60)
    }

    @Test
    func `Counted stock is drawn down by a milligram dose through its strength`() throws {
        let ctx = try makeContext()
        let item = makeItem(ctx, unit: "tabs", initial: 28)
        item.unitStrengthMG = 36
        logDose(ctx, amount: 36, at: 1)
        logDose(ctx, amount: 18, at: 2)
        #expect(InventoryMath.quantity(for: item, in: ctx) == 26.5)
    }

    @Test
    func `Import of the same file twice is one item with its events once`() throws {
        let ctx = try makeContext()
        InventoryService.create(substance: drug, saltForm: nil, unit: "mg", initial: 180, threshold: nil, setBaseline: false, in: ctx)
        try ctx.save()
        let data = try DataExportImport.exportJSON(context: ctx)
        try DataExportImport.deleteAll(context: ctx)
        try ctx.save()

        try DataExportImport.importJSON(data: data, context: ctx)
        try DataExportImport.importJSON(data: data, context: ctx)

        let items = try allItems(ctx)
        #expect(items.count == 1)
        #expect(items.first?.manualEvents.count == 1)
        #expect(items.first?.currentQuantity == 180)
    }

    @Test
    func `Import folds two rows of one identity into one item`() throws {
        let ctx = try makeContext()
        // Two rows for one identity, as a store written before `create`
        // enforced it would export them.
        _ = makeItem(ctx, substance: drug, initial: 180)
        _ = makeItem(ctx, substance: drug.lowercased(), initial: 270)
        try ctx.save()
        let data = try DataExportImport.exportJSON(context: ctx)
        try DataExportImport.deleteAll(context: ctx)
        try ctx.save()

        try DataExportImport.importJSON(data: data, context: ctx)

        let items = try allItems(ctx)
        #expect(items.count == 1)
        #expect(items.first?.currentQuantity == 450)
    }

    @Test
    func `mergeDuplicateItems keeps the older id, concatenates events, and counts each dose once`() throws {
        let ctx = try makeContext()
        let older = makeItem(ctx, substance: drug, trackingStart: now, initial: 180)
        older.createdAt = now
        let newer = makeItem(ctx, substance: drug.uppercased(), trackingStart: now.addingTimeInterval(3_600), initial: 270)
        newer.createdAt = now.addingTimeInterval(3_600)
        newer.baselineQuantity = 450
        let olderID = older.id
        logDose(ctx, amount: 3, at: 2)

        let newerID = newer.id
        #expect(InventoryService.mergeDuplicateItems(in: ctx) == [newerID])

        let items = try allItems(ctx)
        #expect(items.count == 1)
        let kept = try #require(items.first)
        #expect(kept.id == olderID)
        #expect(kept.trackingStart == now)
        #expect(kept.manualEvents.map(\.amount) == [180, 270])
        #expect(kept.baselineQuantity == 450)
        #expect(kept.currentQuantity == 447)
        #expect(InventoryService.mergeDuplicateItems(in: ctx).isEmpty)
    }

    @Test
    func `mergeDuplicateItems converts a duplicate into the keeper's unit`() throws {
        let ctx = try makeContext()
        let keeper = makeItem(ctx, unit: "mg", initial: 500)
        keeper.createdAt = now
        let dup = makeItem(ctx, unit: "g", initial: 1)
        dup.createdAt = now.addingTimeInterval(60)

        InventoryService.mergeDuplicateItems(in: ctx)

        #expect(try allItems(ctx).count == 1)
        #expect(keeper.unit == "mg")
        #expect(keeper.currentQuantity == 1_500)
    }

    @Test
    func `mergeDuplicateItems leaves an unreconcilable duplicate alone`() throws {
        let ctx = try makeContext()
        let keeper = makeItem(ctx, unit: "mg", initial: 500)
        keeper.createdAt = now
        let dup = makeItem(ctx, unit: "mL", initial: 30)
        dup.createdAt = now.addingTimeInterval(60)

        #expect(InventoryService.mergeDuplicateItems(in: ctx).isEmpty)
        #expect(try allItems(ctx).count == 2)
    }

    // MARK: - Count × strength

    @Test
    func `A scanned pack opens as a count at its strength and is stored that way`() throws {
        let ctx = try makeContext()
        let draft = InventoryAmountDraft(
            prefill: InventoryPrefill(count: 28, unit: "tabs", strengthMG: 36, note: nil),
            existingItem: nil,
        )
        #expect(draft.mode == .pieces)
        let stated = draft.stated
        #expect(stated.amount == 28)
        #expect(stated.unit == "tabs")
        #expect(stated.unitStrengthMG == 36)

        let item = InventoryService.create(
            substance: drug, saltForm: nil, unit: stated.unit, initial: stated.amount,
            threshold: nil, setBaseline: false, unitStrengthMG: stated.unitStrengthMG, in: ctx,
        )
        #expect(item.unit == "tabs")
        #expect(item.currentQuantity == 28)
        #expect(item.unitStrengthMG == 36)
        #expect(item.doseSize == nil)
    }

    @Test
    func `A bare piece count defaults to tabs, a liquid stays an amount`() {
        let pieces = InventoryAmountDraft(prefill: InventoryPrefill(count: 30, unit: nil, strengthMG: nil, note: nil), existingItem: nil)
        #expect(pieces.mode == .pieces)
        #expect(pieces.countUnit == "tabs")
        #expect(pieces.strengthMG == 0)

        let liquid = InventoryAmountDraft(prefill: InventoryPrefill(count: 118, unit: "mL", strengthMG: nil, note: nil), existingItem: nil)
        #expect(liquid.mode == .amount)
        #expect(liquid.stated.unit == "mL")
        #expect(liquid.stated.amount == 118)
    }

    @Test
    func `A restock from a scanned box adopts a counted item's unit and fills its strength`() throws {
        let ctx = try makeContext()
        let caps = makeItem(ctx, unit: "caps", initial: 10)
        let draft = InventoryAmountDraft(
            prefill: InventoryPrefill(count: 30, unit: "tabs", strengthMG: 3, note: nil),
            existingItem: caps,
        )
        #expect(draft.mode == .pieces)
        #expect(draft.countUnit == "caps")
        #expect(draft.restockAmount(for: caps) == 30)

        InventoryService.restock(caps, amount: 30, note: nil, setBaseline: false, unitStrengthMG: 3, in: ctx)
        #expect(caps.unitStrengthMG == 3)
        #expect(caps.currentQuantity == 40)
    }

    @Test
    func `unitStrengthMG survives an export round-trip`() throws {
        let ctx = try makeContext()
        InventoryService.create(
            substance: drug, saltForm: nil, unit: "tabs", initial: 28,
            threshold: nil, setBaseline: false, unitStrengthMG: 36, in: ctx,
        )
        try ctx.save()
        let data = try DataExportImport.exportJSON(context: ctx)
        try DataExportImport.deleteAll(context: ctx)
        try ctx.save()

        try DataExportImport.importJSON(data: data, context: ctx)

        let item = try #require(try allItems(ctx).first)
        #expect(item.unit == "tabs")
        #expect(item.unitStrengthMG == 36)
        #expect(item.currentQuantity == 28)
    }

    @Test
    func `A restock stated as a box reconciles into the item's unit`() throws {
        let ctx = try makeContext()
        let milligrams = makeItem(ctx, unit: "mg", initial: 90)
        let draft = InventoryAmountDraft(prefill: nil, existingItem: milligrams)
        draft.mode = .pieces
        draft.count = 30
        draft.strengthMG = 3
        #expect(draft.restockAmount(for: milligrams) == 90)

        let liquid = makeItem(ctx, substance: "ZZLiquid", unit: "mL", initial: 30)
        #expect(draft.restockAmount(for: liquid) == nil)
    }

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
