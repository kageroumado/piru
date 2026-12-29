import Foundation
import SwiftData
import Testing
@testable import Piru

/// `QuickLogManager.seedIfNeeded(history:context:)` populates the curated chips
/// from the screen's recent-window history. These tests pin its behaviour: it
/// ranks each (substance, route) group's measurements by frequency, caps each
/// group at `perGroupLimit`, is idempotent while the table is populated, and —
/// crucially — re-seeds when the table is empty so a store reset/restore brings
/// the chips back (the seed is keyed purely off the table's emptiness, with no
/// cross-store `UserDefaults` flag that could outlive the store and suppress it).
///
/// `@MainActor` so the `ModelContainer` builds serialize with the app's other
/// container suites — see ``StoreRecoveryTests`` for why.
@Suite("QuickLogSeed")
@MainActor
struct QuickLogSeedTests {
    /// A fresh in-memory container on the current schema.
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    @Test
    func `seeds curated chips from history, frequency-ranked`() throws {
        let ctx = try makeContext()

        // Caffeine 100 mg logged 3×, 50 mg once — both in one (oral) group.
        for _ in 0 ..< 3 {
            ctx.insert(DoseEntry(substance: "Caffeine", amount: 100, route: .oral))
        }
        ctx.insert(DoseEntry(substance: "Caffeine", amount: 50, route: .oral))
        try ctx.save()

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)

        let seeded = try ctx.fetch(FetchDescriptor<QuickLogDose>())
        #expect(seeded.count == 2) // two distinct measurements, one group
        let frequent = seeded.min { $0.sortOrder < $1.sortOrder } // rank 0
        #expect(frequent?.amount == 100) // the 3× measure ranks first
    }

    @Test
    func `caps each (substance, route) group at perGroupLimit`() throws {
        let ctx = try makeContext()

        // More distinct measurements than the cap, all in one group.
        for amount in stride(from: 10.0, through: 10.0 * Double(QuickLogDose.perGroupLimit + 4), by: 10) {
            ctx.insert(DoseEntry(substance: "Test", amount: amount, route: .oral))
        }
        try ctx.save()

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)

        let seeded = try ctx.fetch(FetchDescriptor<QuickLogDose>())
        #expect(seeded.count == QuickLogDose.perGroupLimit)
    }

    @Test
    func `is idempotent while populated — a second call adds nothing`() throws {
        let ctx = try makeContext()
        ctx.insert(DoseEntry(substance: "Caffeine", amount: 100, route: .oral))
        try ctx.save()

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)
        let afterFirst = try ctx.fetchCount(FetchDescriptor<QuickLogDose>())
        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)
        let afterSecond = try ctx.fetchCount(FetchDescriptor<QuickLogDose>())

        #expect(afterFirst == 1)
        #expect(afterSecond == afterFirst) // a populated table is left untouched
    }

    @Test
    func `splits the same substance across routes into distinct groups`() throws {
        let ctx = try makeContext()
        ctx.insert(DoseEntry(substance: "Ketamine", amount: 50, route: .oral))
        ctx.insert(DoseEntry(substance: "Ketamine", amount: 50, route: .insufflation))
        try ctx.save()

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)

        let seeded = try ctx.fetch(FetchDescriptor<QuickLogDose>())
        #expect(Set(seeded.map(\.route)) == [.oral, .insufflation])
    }

    /// Regression: after a store reset/restore the curated table is empty while
    /// the dose history is intact. Seeding must run again rather than be blocked
    /// by a stale "already seeded" marker — the bug where the quick-log list came
    /// back empty after a delete-all → import (or a mid-cycle schema-change wipe).
    @Test
    func `re-seeds when the table is emptied but history remains`() throws {
        let ctx = try makeContext()
        ctx.insert(DoseEntry(substance: "Caffeine", amount: 100, route: .oral))
        try ctx.save()

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)
        #expect(try ctx.fetchCount(FetchDescriptor<QuickLogDose>()) == 1)

        // Simulate the store reset that wiped the curated rows but not the doses.
        try ctx.delete(model: QuickLogDose.self)
        try ctx.save()
        #expect(try ctx.fetchCount(FetchDescriptor<QuickLogDose>()) == 0)

        try QuickLogManager.seedIfNeeded(history: ctx.fetch(FetchDescriptor<DoseEntry>()), context: ctx)
        #expect(try ctx.fetchCount(FetchDescriptor<QuickLogDose>()) == 1) // healed
    }

    /// A brand-new user with no dose history has nothing to seed — the empty
    /// table must stay empty rather than the guard mis-firing.
    @Test
    func `does not seed when there is no history`() throws {
        let ctx = try makeContext()
        QuickLogManager.seedIfNeeded(history: [], context: ctx)
        #expect(try ctx.fetchCount(FetchDescriptor<QuickLogDose>()) == 0)
    }

    // MARK: - Edit synchronization

    /// Regression (QA2-P2-01 / QA3-P2-01): editing a mistyped entry from
    /// 12075 mg to 120 mg must replace the stale 12075 mg QuickLogDose chip so
    /// the typo never lingers on Previous Substances or prefilled search staging.
    @Test
    func `editing a mistyped dose replaces its stale QuickLogDose chip`() throws {
        let ctx = try makeContext()
        let entry = DoseEntry(substance: "MDMA", amount: 12_075, unit: "mg", route: .oral)
        ctx.insert(entry)
        QuickLogManager.record(
            [QuickLogManager.LoggedDose(substance: "MDMA", route: .oral, amount: 12_075, unit: "mg")],
            fixedOrder: false,
            context: ctx,
        )

        let beforeRevision = DoseLogService.shared.revision
        let previous = DoseLogService.QuickLogEditSnapshot(entry)
        entry.amount = 120
        try ctx.save()
        DoseLogService.shared.syncQuickLogAfterEdit(from: previous, to: entry, in: ctx, fixedOrder: false)

        let chips = try ctx.fetch(FetchDescriptor<QuickLogDose>())
        #expect(chips.count == 1)
        #expect(chips.first?.amount == 120)
        #expect(chips.first?.unit == "mg")
        #expect(chips.first?.route == .oral)
        #expect(!chips.contains { $0.amount == 12_075 })
        #expect(DoseLogService.shared.revision > beforeRevision)
    }

    @Test
    func `editing a mistyped dose prunes the typo chip when the corrected chip already exists`() throws {
        let ctx = try makeContext()
        let good = DoseEntry(substance: "Methylphenidate", amount: 10, unit: "mg", route: .oral)
        let typo = DoseEntry(substance: "Methylphenidate", amount: 1_015, unit: "mg", route: .oral)
        ctx.insert(good)
        ctx.insert(typo)
        QuickLogManager.record(
            [
                QuickLogManager.LoggedDose(substance: "Methylphenidate", route: .oral, amount: 10, unit: "mg"),
                QuickLogManager.LoggedDose(substance: "Methylphenidate", route: .oral, amount: 1_015, unit: "mg"),
            ],
            fixedOrder: false,
            context: ctx,
        )

        let previous = DoseLogService.QuickLogEditSnapshot(typo)
        typo.amount = 10
        try ctx.save()
        DoseLogService.shared.syncQuickLogAfterEdit(from: previous, to: typo, in: ctx, fixedOrder: false)

        let chips = try ctx.fetch(FetchDescriptor<QuickLogDose>())
        #expect(chips.count == 1)
        #expect(chips.first?.amount == 10)
        #expect(!chips.contains { $0.amount == 1_015 })
    }

    @Test
    func `editing one of two identical entries keeps the shared chip and adds the edited measurement`() throws {
        let ctx = try makeContext()
        let first = DoseEntry(substance: "MDMA", amount: 100, unit: "mg", route: .oral)
        let second = DoseEntry(substance: "MDMA", amount: 100, unit: "mg", route: .oral)
        ctx.insert(first)
        ctx.insert(second)
        QuickLogManager.record(
            [QuickLogManager.LoggedDose(substance: "MDMA", route: .oral, amount: 100, unit: "mg")],
            fixedOrder: false,
            context: ctx,
        )

        let previous = DoseLogService.QuickLogEditSnapshot(second)
        second.amount = 120
        try ctx.save()
        DoseLogService.shared.syncQuickLogAfterEdit(from: previous, to: second, in: ctx, fixedOrder: false)

        let amounts = try Set(ctx.fetch(FetchDescriptor<QuickLogDose>()).map(\.amount))
        #expect(amounts == [100, 120])
    }

    @Test
    func `editing a lone mistyped dose to unknown amount removes the stale chip`() throws {
        let ctx = try makeContext()
        let entry = DoseEntry(substance: "MDMA", amount: 12_075, unit: "mg", route: .oral)
        ctx.insert(entry)
        QuickLogManager.record(
            [QuickLogManager.LoggedDose(substance: "MDMA", route: .oral, amount: 12_075, unit: "mg")],
            fixedOrder: false,
            context: ctx,
        )

        let previous = DoseLogService.QuickLogEditSnapshot(entry)
        entry.amount = 0
        entry.isUnknownDose = true
        try ctx.save()
        DoseLogService.shared.syncQuickLogAfterEdit(from: previous, to: entry, in: ctx, fixedOrder: false)

        #expect(try ctx.fetchCount(FetchDescriptor<QuickLogDose>()) == 0)
    }
}
