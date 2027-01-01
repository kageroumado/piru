import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Piru

/// The strip resolves a long log in chunks with a yield between them. A
/// commit during a yield can delete the doses still to be read, and a
/// deleted dose's fields trap once the deletion is saved, so the resolver
/// asks whether to stop after every yield and skips doses whose context is
/// gone.
@MainActor
@Suite("Timeline strip resolve", .serialized)
struct TimelineStripResolveTests {
    private func makeContext() throws -> (ModelContext, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (ModelContext(container), container)
    }

    /// The shared stores every dose is resolved from. Another suite in this
    /// process can move them between two resolves, and then no dose is kept:
    /// the kept count is checked only when none did.
    private var sharedInputs: String {
        "\(CustomSubstanceStore.shared.revision)|\(UserProfileStore.shared.effectiveWeightKg)|\(SubstanceStore.shared.dataSignature)"
    }

    private func doses(_ count: Int, in context: ModelContext) throws -> [DoseEntry] {
        let start = DebugClock.now.addingTimeInterval(-Double(count) * 3_600)
        let entries = (0 ..< count).map { index in
            DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: start.addingTimeInterval(Double(index) * 3_600))
        }
        for entry in entries {
            context.insert(entry)
        }
        try context.save()
        return entries
    }

    @Test
    func `A wipe during a yield stops the resolve before it reads another dose`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let entries = try doses(600, in: context)

        var checks = 0
        let resolved = await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:],
            shouldStop: {
                checks += 1
                // What Delete Everything does between two chunks.
                for entry in entries {
                    context.delete(entry)
                }
                try? context.save()
                return true
            },
        )

        #expect(resolved == nil)
        #expect(checks == 1)
    }

    @Test
    func `Doses deleted and saved are skipped`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let entries = try doses(10, in: context)
        for entry in entries.prefix(4) {
            context.delete(entry)
        }
        try context.save()

        let resolved = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], shouldStop: { false },
        ))

        #expect(resolved.items.count == 6)
    }

    @Test
    func `A resolve that is never stopped reads every chunk`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let entries = try doses(600, in: context)

        var checks = 0
        let resolved = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:],
            shouldStop: {
                checks += 1
                return false
            },
        ))

        #expect(resolved.items.count == 600)
        #expect(checks == 2)
    }

    /// A resolve handed an earlier one keeps the doses nothing has moved
    /// for. Its answer is the one a resolve from the models gives: after an
    /// edit, a move in time, a deletion and a new dose, with the clock run on.
    @Test
    func `A resolve that keeps an earlier one's doses answers as one from the models`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        var entries = try doses(600, in: context)
        let now = DebugClock.now
        let inputs = sharedInputs
        let first = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: now, shouldStop: { false },
        ))
        #expect(first.keptCount == 0)

        entries[10].amount = 250
        entries[20].timestamp = entries[20].timestamp.addingTimeInterval(-1_800)
        entries[40].isBackgroundMed = true
        context.delete(entries[30])
        let added = DoseEntry(substance: "Caffeine", amount: 80, unit: "mg", timestamp: now.addingTimeInterval(-600))
        context.insert(added)
        try context.save()
        entries.remove(at: 30)
        entries.append(added)
        let later = now.addingTimeInterval(3 * 3_600)

        let kept = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], reusing: first, now: later, shouldStop: { false },
        ))
        let fresh = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: later, shouldStop: { false },
        ))

        if sharedInputs == inputs {
            #expect(kept.keptCount > 400)
        }
        #expect(kept.items == fresh.items)
        #expect(kept.states == fresh.states)
        #expect(kept.remainingFractions == fresh.remainingFractions)
        #expect(kept.days == fresh.days)
        #expect(kept.sessionIDs == fresh.sessionIDs)
        #expect(kept.protecting == fresh.protecting)
    }

    @Test
    func `A recolored substance is resolved again and the others keep their results`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        var entries = try doses(300, in: context)
        let now = DebugClock.now
        let others = (0 ..< 40).map { index in
            DoseEntry(substance: "Amphetamine", amount: 10, unit: "mg", timestamp: now.addingTimeInterval(-Double(index + 10) * 86_400))
        }
        for entry in others {
            context.insert(entry)
        }
        try context.save()
        entries += others
        let inputs = sharedInputs
        let first = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: now, shouldStop: { false },
        ))
        let recolored: [String: Color] = ["caffeine": .red]

        let kept = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: recolored, sessions: [:], reusing: first, now: now, shouldStop: { false },
        ))
        let fresh = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: recolored, sessions: [:], now: now, shouldStop: { false },
        ))

        if sharedInputs == inputs {
            #expect(kept.keptCount > 0)
        }
        #expect(kept.keptCount <= others.count)
        #expect(kept.items == fresh.items)
        #expect(kept.states == fresh.states)
        #expect(kept.remainingFractions == fresh.remainingFractions)
        #expect(kept.days == fresh.days)
    }

    /// A dose's title and its curve's name follow Library Mode, which no
    /// field of the dose records. Forty doses resolve in one chunk, so the
    /// switch is seen by no other test on the main actor.
    @Test
    func `A Library Mode switch resolves every dose again`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        let entries = (0 ..< 40).map { index in
            DoseEntry(substance: "Acetaminophen", amount: 500, unit: "mg", timestamp: now.addingTimeInterval(-Double(index + 3) * 86_400))
        }
        for entry in entries {
            context.insert(entry)
        }
        try context.save()

        let wasActive = LocalBrandName.isActive
        defer { LocalBrandName.setActive(wasActive) }
        LocalBrandName.setActive(false)
        let first = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: now, shouldStop: { false },
        ))
        let unmoved = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], reusing: first, now: now, shouldStop: { false },
        ))
        #expect(unmoved.keptCount > 0)

        LocalBrandName.setActive(true)
        let kept = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], reusing: first, now: now, shouldStop: { false },
        ))
        let fresh = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: now, shouldStop: { false },
        ))

        #expect(kept.keptCount == 0)
        #expect(kept.items == fresh.items)
        #expect(kept.states == fresh.states)
    }

    @Test
    func `A clock run back keeps nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let entries = try doses(100, in: context)
        let now = DebugClock.now
        let first = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: now, shouldStop: { false },
        ))

        let earlier = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], reusing: first, now: now.addingTimeInterval(-3_600), shouldStop: { false },
        ))

        #expect(earlier.keptCount == 0)
    }

    /// Told which doses the commits since its last resolve touched, a resolve
    /// keeps the settled rest without reading them, and answers as one from
    /// the models.
    @Test
    func `A resolve told which doses moved answers as one from the models`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        var entries = try doses(600, in: context)
        let now = DebugClock.now
        let inputs = sharedInputs
        var readFrom: [Int] = []
        let first = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], logRevision: 1,
            readTouchedDoses: { readFrom.append($0); return [] }, now: now, shouldStop: { false },
        ))
        #expect(readFrom.isEmpty)

        entries[10].amount = 250
        entries[20].timestamp = entries[20].timestamp.addingTimeInterval(-1_800)
        entries[40].isBackgroundMed = true
        context.delete(entries[30])
        let added = DoseEntry(substance: "Caffeine", amount: 80, unit: "mg", timestamp: now.addingTimeInterval(-600))
        context.insert(added)
        try context.save()
        let touched: Set<PersistentIdentifier> = [
            entries[10].persistentModelID, entries[20].persistentModelID, entries[40].persistentModelID,
            entries[30].persistentModelID, added.persistentModelID,
        ]
        entries.remove(at: 30)
        entries.append(added)
        let later = now.addingTimeInterval(3 * 3_600)

        let kept = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], reusing: first, logRevision: 2,
            readTouchedDoses: { readFrom.append($0); return touched }, now: later, shouldStop: { false },
        ))
        let fresh = try #require(await TimelineStripBuilder.resolve(
            entries, colors: [], colorMap: [:], sessions: [:], now: later, shouldStop: { false },
        ))

        if sharedInputs == inputs {
            #expect(readFrom == [1])
            #expect(kept.keptCount > 400)
        }
        #expect(kept.items == fresh.items)
        #expect(kept.states == fresh.states)
        #expect(kept.remainingFractions == fresh.remainingFractions)
        #expect(kept.days == fresh.days)
        #expect(kept.sessionIDs == fresh.sessionIDs)
        #expect(kept.protecting == fresh.protecting)
    }
}
