import Foundation
import SwiftData
import Testing
@testable import Piru

extension InventoryTests {
    @MainActor
    @Suite("Items, baselines and run-out")
    struct ItemsTests {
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
    }
}
